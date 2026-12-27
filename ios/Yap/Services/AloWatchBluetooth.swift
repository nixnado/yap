import CoreBluetooth
import Foundation
#if canImport(YapWatch)
import YapWatch
#endif

/// Bluetooth for the user's watch, and the only file that knows of it. What to do and when is decided by
/// `AloWatchManager`, which is unit tested. The iPhone and the Mac have the same file, and a test on the Mac compares the
/// two.
///
/// It looks for watches and for nothing else, keeps no list of what is around, and logs nothing.
@MainActor
final class AloWatchBluetooth: NSObject, AloWatchRadio {
    private static let services = Set(AloWatchPort.allCases.map(\.service)).map { CBUUID(string: $0) }
    private static let alo = CBUUID(string: AloWatchUUID.alo)
    private static let pebble = CBUUID(string: AloWatchUUID.pebble)
    private static let ports = Dictionary(uniqueKeysWithValues: AloWatchPort.allCases.map { (CBUUID(string: $0.uuid), $0) })
    /// What one packet of the watch's holds.
    private static let longest = 244

    var onEvent: ((AloRadioEvent) -> Void)?

    private var central: CBCentralManager?
    /// Kept, or the system lets go of them.
    private var found: [UUID: CBPeripheral] = [:]
    private var watch: CBPeripheral?
    private var characteristics: [AloWatchPort: CBCharacteristic] = [:]
    private var servicesToCome = 0
    private var outbox: [Data] = []

    var wasAsked: Bool { CBManager.authorization != .notDetermined }

    var writeLimit: Int { min(Self.longest, watch?.maximumWriteValueLength(for: .withoutResponse) ?? 20) }

    static func power(_ state: CBManagerState) -> AloRadioPower {
        switch state {
        case .poweredOn: return .on
        case .poweredOff: return .off
        case .unauthorized: return .denied
        case .unsupported: return .unsupported
        case .unknown, .resetting: return .unknown
        @unknown default: return .unknown
        }
    }

    // MARK: - What It Is Told

    func powerUp() {
        guard central == nil else { return }
        // That Bluetooth is off is said on the page of the watch, not by the system in an alert.
        central = CBCentralManager(delegate: self, queue: nil, options: [CBCentralManagerOptionShowPowerAlertKey: false])
    }

    func look(known: UUID?, unpaired: Bool) {
        guard let central, central.state == .poweredOn else { return }
        central.stopScan()
        if let known, let watch = central.retrievePeripherals(withIdentifiers: [known]).first {
            // Known: it is connected to as soon as it is near, however long that takes.
            return sight(watch, name: nil, isLinked: false)
        }
        // Linked with this device already, through the system or the Pebble app, a watch does not advertise.
        for watch in central.retrieveConnectedPeripherals(withServices: unpaired ? [Self.alo, Self.pebble] : [Self.alo]) {
            sight(watch, name: nil, isLinked: true)
        }
        central.scanForPeripherals(withServices: unpaired ? [Self.alo, Self.pebble] : [Self.alo])
    }

    func stopLooking() {
        guard let central, central.state == .poweredOn else { return }
        central.stopScan()
    }

    private func sight(_ watch: CBPeripheral, name: String?, isLinked: Bool) {
        found[watch.identifier] = watch
        onEvent?(.sighted(AloWatchSighting(id: watch.identifier, name: name ?? watch.name ?? "Pebble", isLinked: isLinked)))
    }

    func connect(_ id: UUID) {
        guard let central, central.state == .poweredOn, let next = found[id] else { return }
        if let watch, watch !== next { central.cancelPeripheralConnection(watch) }
        found = [id: next]
        watch = next
        next.delegate = self
        central.connect(next)
    }

    func disconnect() {
        guard let watch else { return }
        letGo()
        guard let central, central.state == .poweredOn else { return }
        central.cancelPeripheralConnection(watch)
    }

    private func letGo() {
        watch = nil
        characteristics = [:]
        servicesToCome = 0
        outbox = []
    }

    func read(_ port: AloWatchPort) {
        guard let watch, watch.state == .connected, let characteristic = characteristics[port] else { return failed(port) }
        watch.readValue(for: characteristic)
    }

    func subscribe(_ port: AloWatchPort, _ isOn: Bool) {
        guard let watch, watch.state == .connected, let characteristic = characteristics[port] else { return failed(port) }
        // On already for this app: nothing would come back.
        if isOn, characteristic.isNotifying { return later(.subscribed(port, isOn: true)) }
        watch.setNotifyValue(isOn, for: characteristic)
    }

    private func failed(_ port: AloWatchPort) { later(.failed(port)) }

    /// Whoever asked is not done asking yet.
    private func later(_ event: AloRadioEvent) {
        Task { @MainActor [weak self] in self?.onEvent?(event) }
    }

    func write(_ data: Data, to port: AloWatchPort) {
        guard let watch, watch.state == .connected, let characteristic = characteristics[port] else { return }
        guard port == .protocolToWatch else { return watch.writeValue(data, for: characteristic, type: .withResponse) }
        outbox.append(data)
        flush()
    }

    /// As many as the system takes now. It says when it takes more.
    private func flush() {
        guard let watch, let characteristic = characteristics[.protocolToWatch] else { return }
        while !outbox.isEmpty, watch.canSendWriteWithoutResponse { watch.writeValue(outbox.removeFirst(), for: characteristic, type: .withoutResponse) }
    }

    func readStrength() {
        guard let watch, watch.state == .connected else { return }
        watch.readRSSI()
    }

    /// The number of the error as the watch gave it. Nil for one of this side's.
    private static func number(_ error: Error?) -> UInt8? {
        guard let error = error as NSError? else { return nil }
        return error.domain == CBATTErrorDomain ? UInt8(clamping: error.code) : 0xFF
    }
}

// MARK: - Finding It

extension AloWatchBluetooth: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central else { return }
        if central.state != .poweredOn {
            // Every one of them is of no use after that.
            letGo()
            found = [:]
        }
        onEvent?(.power(Self.power(central.state)))
    }

    func centralManager(
        _ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber
    ) {
        sight(peripheral, name: advertisementData[CBAdvertisementDataLocalNameKey] as? String, isLinked: false)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === watch else { return central.cancelPeripheralConnection(peripheral) }
        peripheral.discoverServices(Self.services)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) { gone(peripheral) }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) { gone(peripheral) }

    private func gone(_ peripheral: CBPeripheral) {
        // One that was let go of here is no news.
        guard peripheral === watch else { return }
        letGo()
        onEvent?(.disconnected(peripheral.identifier))
    }
}

// MARK: - Talking to It

extension AloWatchBluetooth: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === watch else { return }
        let services = (peripheral.services ?? []).filter { Self.services.contains($0.uuid) }
        characteristics = [:]
        servicesToCome = services.count
        guard error == nil, !services.isEmpty else { return ready(peripheral) }
        services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral === watch, servicesToCome > 0 else { return }
        for characteristic in service.characteristics ?? [] {
            if let port = Self.ports[characteristic.uuid] { characteristics[port] = characteristic }
        }
        servicesToCome -= 1
        if servicesToCome == 0 { ready(peripheral) }
    }

    private func ready(_ peripheral: CBPeripheral) { onEvent?(.connected(peripheral.identifier, Set(characteristics.keys))) }

    /// `alo os` was installed, or taken off again.
    func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
        guard peripheral === watch else { return }
        outbox = []
        peripheral.discoverServices(Self.services)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === watch, let port = Self.ports[characteristic.uuid] else { return }
        onEvent?(error == nil ? .subscribed(port, isOn: characteristic.isNotifying) : .failed(port))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === watch, let port = Self.ports[characteristic.uuid] else { return }
        guard error == nil, let value = characteristic.value else {
            onEvent?(.failed(port))
            return
        }
        onEvent?(.value(port, value))
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard peripheral === watch, let port = Self.ports[characteristic.uuid] else { return }
        onEvent?(.written(port, error: Self.number(error)))
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if peripheral === watch { flush() }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral === watch, error == nil else { return }
        onEvent?(.strength(RSSI.intValue))
    }
}
