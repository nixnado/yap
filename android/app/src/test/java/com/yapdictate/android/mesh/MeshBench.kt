package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceKeys
import com.yapdictate.android.yapper.YapperDeviceKind
import com.yapdictate.android.yapper.YapperMeshKeys
import com.yapdictate.android.yapper.YapperRoot
import java.io.File
import java.sql.Connection
import java.sql.DriverManager
import java.sql.ResultSet

/** The same SQL as on the phone, in SQLite on a computer. */
internal class TestDb(file: File, key: ByteArray) : MeshDb(key) {
    private val db: Connection = DriverManager.getConnection("jdbc:sqlite:${file.path}")

    init { for (p in listOf("journal_mode = TRUNCATE", "secure_delete = ON", "foreign_keys = ON", "temp_store = MEMORY", "synchronous = OFF")) execute("PRAGMA $p") }

    private fun bound(sql: String, values: Array<out Any?>) = db.prepareStatement(sql).also { s ->
        values.forEachIndexed { i, v -> when (v) { null -> s.setNull(i + 1, java.sql.Types.NULL); is Bytes -> s.setBytes(i + 1, v.raw); is Boolean -> s.setLong(i + 1, if (v) 1 else 0); is Number -> s.setLong(i + 1, v.toLong()); else -> s.setString(i + 1, v as String) } }
    }
    private class Row(private val r: ResultSet) : MeshRow {
        override fun blob(at: Int) = Bytes(r.getBytes(at + 1) ?: ByteArray(0))
        override fun int(at: Int) = r.getLong(at + 1)
        override fun isNull(at: Int) = r.getObject(at + 1) == null
    }

    override fun <T> all(sql: String, vararg values: Any?, row: (MeshRow) -> T): List<T> = bound(sql, values).use { s -> s.executeQuery().use { r -> val here = Row(r); buildList { while (r.next()) add(row(here)) } } }
    override fun run(sql: String, vararg values: Any?): Int = bound(sql, values).use { it.executeUpdate() }
    override fun execute(sql: String) { db.createStatement().use { it.execute(sql) } }
    override fun close() = db.close()
}

/** Devices of made-up people. What's exchanged is handed over by the test. */
internal object MeshBench {
    const val START = 1_800_000_000_000L

    class Person(name: String) {
        val root = YapperRoot()
        val card = YapperCard.make(root, name, revision = 1u)
        val identity get() = card.identityKey
        fun keys(kind: YapperDeviceKind = YapperDeviceKind.ANDROID, at: Long = START, device: YapperDeviceKeys = YapperDeviceKeys()) = YapperMeshKeys(card, device.certificate(kind, root, at / 1_000), device, root)
    }

    class Device(private val folder: File, val person: Person, val contacts: List<Person>, var clock: Long = START, kind: YapperDeviceKind = YapperDeviceKind.ANDROID) {
        val keys = person.keys(kind)
        private val key = Mesh.random(32)
        private val file = File(folder, "${java.util.UUID.randomUUID()}.db")
        var isLocked = false
        /** Asked every time that the lock is. */
        var asked: () -> Unit = {}
        var room = open(); private set
        val path: File get() = file

        private fun open() = MeshMailroom(MeshStore(TestDb(file, key), person.identity, clock), keys, contacts.map { it.card }, { asked(); isLocked }) { clock }
        fun reopen() { room.db.close(); room = open() }
        /** As after alo was deleted and installed again: the keys are there, and the chats aren't. */
        fun loseChats() { room.db.close(); file.delete(); room = open() }
        fun close() { room.db.close(); file.delete() }

        fun peer() = MeshPeer(person.identity, MeshHello(keys.certificate, room.roster, 1, Bytes(ByteArray(8)), "test"))
        fun say(text: String, to: Person, replyTo: Bytes? = null) = room.send(text, to.identity, replyTo)
        fun chat(with: Person) = Mesh.conversation(person.identity, with.identity)
        fun messages(with: Person) = room.store.messages(chat(with), 100_000)
        fun texts(with: Person) = messages(with).map { it.words }
        fun order(with: Person) = room.db.all("SELECT t, depth, id FROM ops WHERE conversation = ?1 ORDER BY t, depth, author_device, seq, id", chat(with)) { Triple(it.int(0), it.int(1), it.blob(2)) }
        fun count(sql: String) = room.db.int(sql)
        fun info(with: Person) = room.store.chats().firstOrNull { it.id == chat(with) }
    }

    val MeshMessage.words: String get() = when (val b = body) { is MeshBody.Text -> b.text; is MeshBody.Removed -> "(${b.why})"; is MeshBody.Event -> "(${b.event})"; is MeshBody.Media -> "(${b.media.kind})"; MeshBody.Unsupported -> "?" }

    /** Two devices are in reach until neither has anything more to say. [loses] drops a frame on its way, and [limit] ends it after so many. */
    fun meet(a: Device, b: Device, limit: Int = Int.MAX_VALUE, loses: (MeshFrame) -> Boolean = { false }): List<MeshFrame> {
        val devices = listOf(a, b); val links = listOf(a.room.begin(b.peer()), b.room.begin(a.peer()))
        val said = ArrayList<MeshFrame>(); val toward = List(2) { ArrayDeque<MeshFrame>() }
        fun pump() = repeat(2) { toward[1 - it] += devices[it].room.pump(links[it]) }
        pump()
        while (said.size < limit) {
            val side = toward.indexOfFirst { it.isNotEmpty() }
            if (side < 0) { pump(); if (toward.all { it.isEmpty() }) return said; continue }
            check(said.size < 50_000) { "they'd talk for as long as they're near" }
            // Through its bytes, as over a link.
            val frame = MeshFrame.read(toward[side].removeFirst().bytes)
            said += frame
            if (!loses(frame)) toward[1 - side] += devices[side].room.handle(frame, links[side]).frames
        }
        return said
    }
}
