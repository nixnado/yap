package com.yapdictate.android.ghost

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.PowerManager

/**
 * Bluetooth for Ghost Mode, and the only file that knows of it. When to do what is decided by
 * [GhostRadio]. One for the whole app, made and used on the main thread. Never this phone's name in
 * what goes out, and nobody else's asked for. Nothing here is logged.
 */
// Every call goes through [guarded], as a permission can be taken back at any moment.
@SuppressLint("MissingPermission")
class GhostBluetooth(context: Context) : GhostHardware {
    private val context = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val manager: BluetoothManager? = this.context.getSystemService(BluetoothManager::class.java)
    private val adapter: BluetoothAdapter? =
        manager?.adapter?.takeIf { this.context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) }
    private val awake = this.context.getSystemService(PowerManager::class.java)
        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "yap:ghost").apply { setReferenceCounted(false) }

    override var onEvent: ((GhostEvent) -> Unit)? = null
    override var onRequest: ((reader: String, offset: Int) -> ByteArray?)? = null

    /** As the scanner found them: a device knows what kind of address it has, and the address alone doesn't say. */
    private val devices = HashMap<String, BluetoothDevice>()
    private val readings = HashMap<String, Reading>()
    private var publication: Publication? = null
    private var isScanning = false
    /** Only found out by trying. */
    private var isMute = false

    init {
        if (adapter != null) {
            val changes = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
            // Without location nobody is found before Android 12.
            if (Build.VERSION.SDK_INT < 31) changes.addAction(LocationManager.MODE_CHANGED_ACTION)
            this.context.registerReceiver(object : BroadcastReceiver() {
                override fun onReceive(context: Context, intent: Intent) = say(GhostEvent.Power(power))
            }, changes)
        }
    }

    override val power: GhostPower
        get() = when (adapter?.state) {
            null -> GhostPower.NONE
            BluetoothAdapter.STATE_ON -> GhostPower.ON
            BluetoothAdapter.STATE_OFF -> GhostPower.OFF
            else -> GhostPower.CHANGING
        }

    private fun has(vararg permissions: String) =
        permissions.all { context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED }

    override val mayAnnounce: Boolean
        get() = Build.VERSION.SDK_INT < 31 || has(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT)

    override val mayListen: Boolean
        get() = if (Build.VERSION.SDK_INT >= 31) has(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else has(Manifest.permission.ACCESS_FINE_LOCATION) && context.getSystemService(LocationManager::class.java).isLocationEnabled

    override val canAnnounce: Boolean get() = !isMute && adapter?.isMultipleAdvertisementSupported == true

    @SuppressLint("WakelockTimeout") // It ends with the window, at the latest when the recording does.
    override fun stayAwake(on: Boolean) {
        if (on) awake.acquire() else if (awake.isHeld) awake.release()
    }

    private fun say(event: GhostEvent) {
        onEvent?.invoke(event)
    }

    /** Told a moment later, never while [GhostRadio] is still busy with what it asked for. */
    private inline fun guarded(step: () -> Unit) {
        try {
            step()
        } catch (e: SecurityException) {
            main.post { say(GhostEvent.Refused) }
        } catch (e: IllegalStateException) {
            // Bluetooth went off just now, and that is on its way.
        }
    }

    // ---- being found ----

    override fun publish() {
        unpublish()
        val next = Publication()
        publication = next
        guarded(next::open)
    }

    override fun unpublish() {
        val last = publication ?: return
        publication = null
        guarded(last::close)
    }

    /** The service that holds the frame, and then the advertisement that leads to it. */
    private inner class Publication : BluetoothGattServerCallback() {
        private var server: BluetoothGattServer? = null

        private val advertising = object : AdvertiseCallback() {
            override fun onStartSuccess(settings: AdvertiseSettings) = tell(true)
            override fun onStartFailure(error: Int) {
                if (error == ADVERTISE_FAILED_FEATURE_UNSUPPORTED) isMute = true
                tell(false)
            }
        }

        fun open() {
            // With no value in it, every reading is asked for.
            val service = BluetoothGattService(GhostBeacon.SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
            service.addCharacteristic(
                BluetoothGattCharacteristic(GhostBeacon.FRAME, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ)
            )
            server = manager?.openGattServer(context, this)
            if (server?.addService(service) != true) main.post { tell(false) }
        }

        fun close() {
            // Closed even when the advertisement couldn't be.
            try {
                adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertising)
            } finally {
                server?.close()
                server = null
            }
        }

        private fun tell(worked: Boolean) {
            if (publication === this) say(GhostEvent.Published(worked))
        }

        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            main.post {
                if (publication !== this) return@post
                val advertiser = adapter?.bluetoothLeAdvertiser
                if (status != BluetoothGatt.GATT_SUCCESS || advertiser == null) return@post tell(false)
                guarded { advertiser.startAdvertising(SETTINGS, ADVERTISEMENT, advertising) }
            }
        }

        override fun onCharacteristicReadRequest(device: BluetoothDevice, requestId: Int, offset: Int, characteristic: BluetoothGattCharacteristic) {
            main.post {
                val frame = if (publication === this && characteristic.uuid == GhostBeacon.FRAME) onRequest?.invoke(device.address, offset) else null
                val status = when {
                    frame != null -> BluetoothGatt.GATT_SUCCESS
                    offset == 0 -> BluetoothGatt.GATT_READ_NOT_PERMITTED
                    else -> BluetoothGatt.GATT_INVALID_OFFSET
                }
                guarded { server?.sendResponse(device, requestId, status, offset, frame) }
            }
        }
    }

    // ---- looking for others ----

    private val scanning = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val address = result.device.address
            devices[address] = result.device
            say(GhostEvent.Sighted(address, result.rssi, isSure = result.scanRecord?.serviceUuids?.contains(SERVICE) == true))
        }

        override fun onScanFailed(error: Int) {
            if (error == SCAN_FAILED_ALREADY_STARTED) return
            isScanning = false
            say(GhostEvent.ScanFailed)
        }
    }

    override fun scan(eager: Boolean) = guarded {
        // Before Android 12 one begun behind other apps has no location and finds nobody: the one that runs is kept.
        if (isScanning && Build.VERSION.SDK_INT < 31) return@guarded
        val scanner = adapter?.bluetoothLeScanner ?: return@guarded
        val mode = if (eager) ScanSettings.SCAN_MODE_BALANCED else ScanSettings.SCAN_MODE_LOW_POWER
        scanner.stopScan(scanning)
        // With a filter it goes on while the screen is off.
        scanner.startScan(FILTERS, ScanSettings.Builder().setScanMode(mode).build(), scanning)
        isScanning = true
    }

    override fun stopScanning() {
        isScanning = false
        guarded { adapter?.bluetoothLeScanner?.stopScan(scanning) }
    }

    override fun keepOnly(beacons: Set<String>) {
        devices.keys.retainAll(beacons)
    }

    @Suppress("DEPRECATION") // What replaces it isn't there before Android 17.
    override fun read(beacon: String) {
        cancel(beacon)
        val reading = Reading(beacon)
        readings[beacon] = reading
        guarded { reading.gatt = devices[beacon]?.connectGatt(context, false, reading, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK, main) }
        if (reading.gatt == null) main.post { reading.finish(GhostEvent.Lost(beacon)) }
    }

    override fun cancel(beacon: String) {
        readings.remove(beacon)?.close()
    }

    /** One reading of one frame. The connection is over with it. Called on the main thread. */
    private inner class Reading(private val beacon: String) : BluetoothGattCallback() {
        var gatt: BluetoothGatt? = null

        fun close() = guarded {
            gatt?.disconnect()
            gatt?.close()
        }

        fun finish(event: GhostEvent) {
            if (readings[beacon] !== this) return
            cancel(beacon)
            say(event)
        }

        /** Goes on unless something went wrong, or nobody wants to know any more. */
        private fun next(status: Int, step: () -> Boolean) {
            if (readings[beacon] !== this) return
            var isGoingOn = false
            if (status == BluetoothGatt.GATT_SUCCESS) guarded { isGoingOn = step() }
            if (!isGoingOn) finish(GhostEvent.Lost(beacon))
        }

        override fun onConnectionStateChange(gatt: BluetoothGatt, status: Int, state: Int) {
            if (state == BluetoothProfile.STATE_CONNECTING || state == BluetoothProfile.STATE_DISCONNECTING) return
            next(status) {
                // How near it is now: a scan that goes easy on the battery seldom says.
                state == BluetoothProfile.STATE_CONNECTED && gatt.discoverServices().also { gatt.readRemoteRssi() }
            }
        }

        override fun onReadRemoteRssi(gatt: BluetoothGatt, rssi: Int, status: Int) {
            if (status == BluetoothGatt.GATT_SUCCESS && readings[beacon] === this) say(GhostEvent.Sighted(beacon, rssi, isSure = false))
        }

        override fun onServicesDiscovered(gatt: BluetoothGatt, status: Int) = next(status) {
            val frame = gatt.getService(GhostBeacon.SERVICE)?.getCharacteristic(GhostBeacon.FRAME)
            if (frame == null) finish(GhostEvent.Frame(beacon, null))
            frame == null || gatt.readCharacteristic(frame)
        }

        /** It was turned off, or on again, just now: what Android remembers of this device is out of date. */
        override fun onServiceChanged(gatt: BluetoothGatt) = next(BluetoothGatt.GATT_SUCCESS) { gatt.discoverServices() }

        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
            finish(if (status == BluetoothGatt.GATT_SUCCESS) GhostEvent.Frame(beacon, value) else GhostEvent.Lost(beacon))

        @Deprecated("What Android calls before 13")
        @Suppress("DEPRECATION")
        override fun onCharacteristicRead(gatt: BluetoothGatt, characteristic: BluetoothGattCharacteristic, status: Int) =
            onCharacteristicRead(gatt, characteristic, characteristic.value ?: ByteArray(0), status)
    }

    override fun release() {
        unpublish()
        stopScanning()
        readings.keys.toList().forEach(::cancel)
        devices.clear()
    }

    companion object {
        private val SERVICE = ParcelUuid(GhostBeacon.SERVICE)
        private val FILTERS = listOf(
            ScanFilter.Builder().setServiceUuid(SERVICE).build(),
            ScanFilter.Builder().setManufacturerData(GhostBeacon.APPLE, GhostBeacon.BACKGROUND_IPHONE, GhostBeacon.BACKGROUND_IPHONE_MASK).build(),
        )
        /** All there ever is in an advertisement of Yap's. */
        private val ADVERTISEMENT = AdvertiseData.Builder().addServiceUuid(SERVICE).setIncludeDeviceName(false).setIncludeTxPowerLevel(false).build()
        private val SETTINGS = AdvertiseSettings.Builder()
            .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
            .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_HIGH)
            .setConnectable(true).setTimeout(0).build()

        /** What to ask for before Ghost Mode is turned on, and when a recording starts. */
        val PERMISSIONS: Array<String>
            get() = if (Build.VERSION.SDK_INT >= 31) {
                arrayOf(Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN)
            } else {
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
            }
    }
}
