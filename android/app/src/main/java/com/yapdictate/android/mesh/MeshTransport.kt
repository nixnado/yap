package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperTag
import com.yapdictate.android.yapper.hex
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.DataInputStream
import java.net.Socket
import java.util.Base64

/** What anybody in reach can see of this phone. The token is another one every ten minutes, and is also the name of the service. */
internal class MeshAd(val token: Bytes, val ownTag: Bytes, val tags: List<Bytes>) {
    /** As a Bonjour record. Never a name: alo on Android only shows itself to contacts. */
    val record: Map<String, String> get() = mapOf("v" to "1", "id" to token.raw.hex(), "o" to ownTag.raw.hex()) +
        tags.chunked(IN_ONE_KEY).mapIndexed { i, some -> "t$i" to Base64.getEncoder().encodeToString(some.fold(ByteArray(0)) { all, tag -> all + tag.raw }) }

    companion object {
        private const val IN_ONE_KEY = 45

        /** Null when it isn't one of these. */
        fun read(record: Map<String, String>): MeshAd? {
            fun hex(key: String, count: Int): Bytes? = record[key]?.takeIf { it.length == count * 2 && it.all { c -> c in '0'..'9' || c in 'a'..'f' || c in 'A'..'F' } }?.chunked(2)?.map { it.toInt(16).toByte() }?.let { Bytes(it.toByteArray()) }
            val token = hex("id", MeshHello.TOKEN) ?: return null
            val own = hex("o", YapperTag.BYTES) ?: return null
            val tags = (0..2).map { record["t$it"] }.takeWhile { it != null && it.length <= 255 }.flatMap { text ->
                val packed = try { Base64.getDecoder().decode(text) } catch (e: IllegalArgumentException) { return@flatMap emptyList() }
                (0..packed.size - YapperTag.BYTES step YapperTag.BYTES).map { Bytes(packed.copyOfRange(it, it + YapperTag.BYTES)) }
            }
            return MeshAd(token, own, tags)
        }
    }
}

/** Something that looks like an alo nearby. A hint and no more. [id] is the transport's own name for it. */
internal class MeshSighting(val id: String, val ad: MeshAd)

/** Whole messages, one way and the other. Knows nothing of what's in them. */
internal interface MeshChannel {
    suspend fun send(bytes: ByteArray)
    /** Throws when the message says that it's longer than [limit], without waiting for it. */
    suspend fun receive(limit: Int): ByteArray
    /** At once, from any thread. Whoever waits for a message gets an error. */
    fun close()
}

internal sealed interface MeshSeen {
    /** All there are now. */
    class Sighted(val all: List<MeshSighting>) : MeshSeen
    class Incoming(val channel: MeshChannel) : MeshSeen
    /** Whether the network can be used at all. */
    class Available(val isIt: Boolean) : MeshSeen
}

internal interface MeshTransport {
    /** Shows [ad] and looks for others, in place of what it did before. What was dialled or taken in already goes on. */
    fun start(ad: MeshAd, seen: (MeshSeen) -> Unit)
    suspend fun dial(id: String): MeshChannel
    /** No record, no listener and no looking, when this returns. */
    fun stop()
}

/** Messages over one connection, each with its length in front, two bytes. */
internal class SocketChannel(private val socket: Socket) : MeshChannel {
    init { socket.tcpNoDelay = true; socket.keepAlive = true }
    private val from = DataInputStream(socket.getInputStream().buffered())
    private val to = socket.getOutputStream()

    override suspend fun send(bytes: ByteArray) {
        if (bytes.size > 0xFFFF) refuse(MeshFailure.Why.TOO_LARGE)
        // In one piece, so that it goes in as few packets as it can.
        withContext(Dispatchers.IO) { to.write(MeshWriter().u16(bytes.size).raw(bytes).data); to.flush() }
    }
    override suspend fun receive(limit: Int): ByteArray = withContext(Dispatchers.IO) {
        val size = from.readUnsignedShort()
        if (size > limit) refuse(MeshFailure.Why.TOO_LARGE)
        ByteArray(size).also(from::readFully)
    }
    override fun close() { runCatching { socket.close() } }
}

/** Connections that are still being made, so that whoever stops can end them. */
internal class Dialling {
    private val pending = java.util.Collections.newSetFromMap(java.util.concurrent.ConcurrentHashMap<Socket, Boolean>())

    /** The first of [places] that answers. */
    suspend fun connect(places: List<java.net.InetSocketAddress>): MeshChannel {
        var problem: Exception = java.io.IOException("nowhere to go")
        for (place in places) {
            val socket = Socket(); var isMade = false
            pending += socket
            try {
                withContext(Dispatchers.IO) { socket.connect(place, CONNECT_MS) }
                // Not there any more: it was stopped in the moment in which it connected.
                if (!pending.remove(socket)) throw java.io.IOException("stopped")
                isMade = true
                return SocketChannel(socket)
            } catch (e: java.io.IOException) { problem = e } finally { if (!isMade) { pending -= socket; socket.close() } }
        }
        throw problem
    }

    fun stop() { pending.toList().forEach { pending -= it; runCatching { it.close() } } }
    private companion object { const val CONNECT_MS = 5_000 }
}

/** An open port, for as long as it's wanted. */
internal class Listening(private val taken: (MeshChannel) -> Unit) {
    private val server = java.net.ServerSocket(0)
    val port: Int get() = server.localPort
    val isOpen: Boolean get() = !server.isClosed

    init {
        kotlin.concurrent.thread(name = "yap-nearby", isDaemon = true) {
            while (true) { val socket = try { server.accept() } catch (e: java.io.IOException) { break }; try { taken(SocketChannel(socket)) } catch (e: java.io.IOException) { runCatching { socket.close() } } }
            close()
        }
    }

    fun close() { runCatching { server.close() } }
}
