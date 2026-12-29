package com.yapdictate.android.mesh

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import com.yapdictate.android.core.SyncPlace
import com.yapdictate.android.core.placeOf
import com.yapdictate.android.yapper.hex
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.util.concurrent.Executors

/** By name, and never more than [most]: the one that was put here first goes. */
internal class MeshFew<T>(private val most: Int) : LinkedHashMap<String, T>() {
    override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, T>?): Boolean = size > most
}

/**
 * Who is still to be asked where they are, one at a time and everyone once, however often the network names them.
 * The oldest go when there are more than [most]: they're likely gone.
 */
internal class MeshAsking<T>(most: Int) {
    private val waiting = MeshFew<T>(most)
    private var asked: String? = null
    private var isGone = false
    val count: Int get() = waiting.size

    /** Named again they keep their place, with what was said last. */
    fun add(name: String, what: T) { waiting[name] = what }
    /** Whom to ask now. Nobody while somebody else is being asked. */
    fun next(): Pair<String, T>? {
        if (asked != null) return null
        val name = waiting.keys.firstOrNull() ?: return null
        asked = name; isGone = false
        return waiting.remove(name)?.let { name to it }
    }
    fun lost(name: String) { waiting.remove(name); if (name == asked) isGone = true }
    /** Whoever was asked has answered, or won't. False if they left in the meantime: then the answer is of no use. */
    fun done(): Boolean { asked = null; return !isGone }
    fun clear() { waiting.clear(); asked = null; isGone = false }
}

/**
 * Bonjour on the Wi-Fi this phone is on. While it's stopped there's no record, no open port and no question on
 * the network. An iPhone also does this without a network, over Wi-Fi of Apple's own, which Android can't join.
 */
internal class MeshNearby(context: Context) : MeshTransport {
    private val nsd = context.getSystemService(NsdManager::class.java)
    private val networks = context.getSystemService(ConnectivityManager::class.java)
    private val multicast = context.getSystemService(WifiManager::class.java).createMulticastLock("yap-chats").apply { setReferenceCounted(false) }
    private val executor = Executors.newSingleThreadExecutor { Thread(it, "yap-nearby-nsd").apply { isDaemon = true } }
    private val dialling = Dialling()

    private class Found(val ad: MeshAd, val places: List<InetSocketAddress>)

    // All of this under the lock of this object. A callback of something that was stopped meanwhile finds that it isn't the one any more.
    private var seen: ((MeshSeen) -> Unit)? = null
    private var ad: MeshAd? = null
    private var listening: Listening? = null
    private var shown: NsdManager.RegistrationListener? = null
    private var looking: NsdManager.DiscoveryListener? = null
    private val followed = HashMap<String, Any>()
    private val found = MeshFew<Found>(MOST)
    private val toResolve = MeshAsking<NsdServiceInfo>(MOST)
    private var onNetwork: ConnectivityManager.NetworkCallback? = null

    @Synchronized override fun start(ad: MeshAd, seen: (MeshSeen) -> Unit) {
        val isNew = this.seen == null
        this.seen = seen; this.ad = ad
        if (isNew) { runCatching { multicast.acquire() }; watchNetwork() }
        if (listening?.isOpen != true) listening = try { Listening { channel -> take(channel) } } catch (e: java.io.IOException) { null }
        show()
        if (looking == null) look()
        report()
    }

    @Synchronized override fun stop() {
        seen = null; ad = null
        listening?.close(); listening = null
        unshow(); unlook()
        onNetwork?.let { runCatching { networks.unregisterNetworkCallback(it) } }; onNetwork = null
        dialling.stop()
        runCatching { if (multicast.isHeld) multicast.release() }
    }

    override suspend fun dial(id: String): MeshChannel = dialling.connect(synchronized(this) { if (seen == null) emptyList() else found[id]?.places ?: emptyList() })

    private fun take(channel: MeshChannel) { synchronized(this) { seen }?.invoke(MeshSeen.Incoming(channel)) ?: channel.close() }
    private fun report() { seen?.invoke(MeshSeen.Available(listening != null && shown != null && looking != null)) }

    /** Another Wi-Fi is another room: nobody of before is here, and nobody here has heard of this phone. */
    private fun watchNetwork() {
        val callback = object : ConnectivityManager.NetworkCallback() {
            private var last: Network? = null
            override fun onAvailable(network: Network) {
                synchronized(this@MeshNearby) {
                    if (onNetwork !== this) return
                    if (last != null && last != network) { unlook(); look(); show(); tell() }
                    last = network
                }
            }
        }
        onNetwork = callback
        runCatching { networks.registerNetworkCallback(NetworkRequest.Builder().addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build(), callback) }
    }

    // ---------- being seen ----------

    private fun unshow() { shown?.let { runCatching { nsd.unregisterService(it) } }; shown = null }

    private fun show() {
        unshow()
        val ad = ad ?: return; val port = listening?.port ?: return
        val info = NsdServiceInfo().apply { serviceName = ad.token.raw.hex(); serviceType = SERVICE; setPort(port); for ((key, value) in ad.record) setAttribute(key, value) }
        val listener = object : NsdManager.RegistrationListener {
            override fun onServiceRegistered(info: NsdServiceInfo) {}
            override fun onServiceUnregistered(info: NsdServiceInfo) {}
            override fun onUnregistrationFailed(info: NsdServiceInfo, code: Int) {}
            override fun onRegistrationFailed(info: NsdServiceInfo, code: Int) { synchronized(this@MeshNearby) { if (shown === this) { shown = null; report() } } }
        }
        shown = listener
        try { nsd.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener) } catch (e: RuntimeException) { shown = null }
    }

    // ---------- looking ----------

    private fun unlook() {
        looking?.let { runCatching { nsd.stopServiceDiscovery(it) } }; looking = null
        if (Build.VERSION.SDK_INT >= 34) followed.values.forEach { runCatching { nsd.unregisterServiceInfoCallback(it as NsdManager.ServiceInfoCallback) } }
        followed.clear(); found.clear(); toResolve.clear()
    }

    private fun look() {
        val listener = object : NsdManager.DiscoveryListener {
            private fun here(what: () -> Unit) = synchronized(this@MeshNearby) { if (looking === this) what() }
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStopDiscoveryFailed(type: String, code: Int) {}
            override fun onStartDiscoveryFailed(type: String, code: Int) = here { looking = null; report() }
            override fun onServiceFound(info: NsdServiceInfo) = here { if (info.serviceName != ad?.token?.raw?.hex()) if (Build.VERSION.SDK_INT >= 34) follow(info) else { toResolve.add(info.serviceName, info); resolveNext() } }
            override fun onServiceLost(info: NsdServiceInfo) = here { lost(info.serviceName) }
        }
        looking = listener
        try { nsd.discoverServices(SERVICE, NsdManager.PROTOCOL_DNS_SD, listener) } catch (e: RuntimeException) { looking = null }
    }

    private fun lost(name: String) {
        toResolve.lost(name)
        followed.remove(name)?.let { if (Build.VERSION.SDK_INT >= 34) runCatching { nsd.unregisterServiceInfoCallback(it as NsdManager.ServiceInfoCallback) } }
        if (found.remove(name) != null) tell()
    }

    private fun follow(info: NsdServiceInfo) {
        if (Build.VERSION.SDK_INT < 34) return
        val name = info.serviceName
        if (name in followed || followed.size >= MOST) return
        val callback = object : NsdManager.ServiceInfoCallback {
            override fun onServiceInfoCallbackRegistrationFailed(code: Int) { synchronized(this@MeshNearby) { if (followed[name] === this) followed.remove(name) } }
            override fun onServiceUpdated(info: NsdServiceInfo) { synchronized(this@MeshNearby) { if (followed[name] === this) keep(name, info, info.hostAddresses) } }
            override fun onServiceLost() { synchronized(this@MeshNearby) { if (followed[name] === this) lost(name) } }
            override fun onServiceInfoCallbackUnregistered() {}
        }
        followed[name] = callback
        runCatching { nsd.registerServiceInfoCallback(info, executor, callback) }.onFailure { followed.remove(name) }
    }

    /** Before Android 14 only one can be asked about at a time. */
    @Suppress("DEPRECATION")
    private fun resolveNext() {
        val (name, info) = toResolve.next() ?: return
        val whose = looking
        fun done(what: () -> Unit) = synchronized(this) { if (looking === whose && whose != null) { if (toResolve.done()) what(); resolveNext() } }
        runCatching {
            nsd.resolveService(info, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, code: Int) = done { }
                override fun onServiceResolved(resolved: NsdServiceInfo) = done { keep(name, resolved, listOfNotNull(resolved.host)) }
            })
        }.onFailure { toResolve.done() }
    }

    private fun keep(name: String, info: NsdServiceInfo, hosts: List<InetAddress>) {
        val ad = MeshAd.read(info.attributes.mapValues { (_, value) -> value?.let { String(it, Charsets.UTF_8) } ?: "" }) ?: return
        // Only ever somebody in the same room: whatever the record says, nothing is dialled that isn't on this network.
        val places = hosts.filter { !it.isLoopbackAddress && placeOf(it) != SyncPlace.Public }.sortedBy { it !is Inet4Address }.map { InetSocketAddress(it, info.port) }
        if (places.isEmpty() || info.port !in 1..65_535) return
        // Whoever was heard of last is the last to go.
        found.remove(name); found[name] = Found(ad, places)
        tell()
    }

    private fun tell() { seen?.invoke(MeshSeen.Sighted(found.map { (name, one) -> MeshSighting(name, one.ad) })) }

    companion object {
        const val SERVICE = "_yap-mesh._tcp"
        /** Of what a network can have this phone look after. */
        private const val MOST = 200
    }
}
