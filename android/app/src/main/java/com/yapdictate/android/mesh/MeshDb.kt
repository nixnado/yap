package com.yapdictate.android.mesh

import android.database.sqlite.SQLiteCursor
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteProgram
import com.yapdictate.android.yapper.Bytes
import java.io.File

/** One row of an answer, by the number of the column. */
internal interface MeshRow {
    fun blob(at: Int): Bytes
    fun int(at: Int): Long
    fun isNull(at: Int): Boolean
    fun blobOrNull(at: Int): Bytes? = if (isNull(at)) null else blob(at)
    fun intOrNull(at: Int): Long? = if (isNull(at)) null else int(at)
    fun flag(at: Int): Boolean = int(at) == 1L
}

/**
 * The file chats are in. Ids, clocks and counters are in the clear, so that they can be looked up; words,
 * names and keys are sealed once more with [key]. Used on one thread. The SQL keeps to what SQLite 3.22
 * knows, which is the one in Android 10. Values are Long, Int, Boolean, String, [Bytes] or null.
 */
internal abstract class MeshDb(private val key: ByteArray) {
    abstract fun <T> all(sql: String, vararg values: Any?, row: (MeshRow) -> T): List<T>
    /** How many rows are another now. */
    abstract fun run(sql: String, vararg values: Any?): Int
    abstract fun execute(sql: String)
    abstract fun close()

    fun <T> first(sql: String, vararg values: Any?, row: (MeshRow) -> T): T? = all(sql, *values, row = row).firstOrNull()
    fun int(sql: String, vararg values: Any?): Long = first(sql, *values) { it.int(0) } ?: 0
    fun has(sql: String, vararg values: Any?): Boolean = int("SELECT EXISTS ($sql)", *values) == 1L

    /** All of it, or none. */
    fun <T> transaction(body: () -> T): T = begun("BEGIN IMMEDIATE", "COMMIT", "ROLLBACK", body)
    /** Part of a transaction, which goes on when this fails. */
    fun <T> attempt(body: () -> T): T = begun("SAVEPOINT attempt", "RELEASE attempt", "ROLLBACK TO attempt", body, after = "RELEASE attempt")

    private fun <T> begun(begin: String, end: String, undo: String, body: () -> T, after: String? = null): T {
        execute(begin)
        return try { body().also { execute(end) } } catch (e: Throwable) {
            runCatching { execute(undo); after?.let(::execute) }
            throw e
        }
    }

    private fun associated(table: String, row: ByteArray) = "$table/".toByteArray() + row
    /** What holds words or a key. Bound to its table and row, so that it can't be put anywhere else. */
    fun seal(plain: ByteArray, table: String, row: ByteArray): Bytes = Mesh.random(12).let { Bytes(it + Mesh.seal(key, it, associated(table, row), plain)) }
    fun open(sealed: Bytes, table: String, row: ByteArray): ByteArray {
        if (sealed.size < 28) refuse(MeshFailure.Why.UNREADABLE)
        return try { Mesh.open(key, sealed.raw.copyOf(12), associated(table, row), sealed.raw.copyOfRange(12, sealed.size)) } catch (e: MeshFailure) { refuse(MeshFailure.Why.UNREADABLE) }
    }
}

/** On the phone. */
internal class PhoneDb(file: File, key: ByteArray) : MeshDb(key) {
    private val db: SQLiteDatabase = SQLiteDatabase.openDatabase(
        file, SQLiteDatabase.OpenParams.Builder().addOpenFlags(SQLiteDatabase.CREATE_IF_NECESSARY).setJournalMode("TRUNCATE").setSynchronousMode("NORMAL")
            // A file that can't be read is left as it is: it's not for alo to decide that it can go.
            .setErrorHandler { throw MeshFailure(MeshFailure.Why.UNREADABLE) }.build(),
    )

    init {
        db.setForeignKeyConstraintsEnabled(true)
        // What's deleted is written over. There's one connection only, without a log beside the file, so this holds for all of it.
        for (pragma in listOf("secure_delete = ON", "temp_store = MEMORY")) all("PRAGMA $pragma") { }
    }

    private fun SQLiteProgram.bind(values: Array<out Any?>) = values.forEachIndexed { i, value ->
        when (value) {
            null -> bindNull(i + 1)
            is Bytes -> bindBlob(i + 1, value.raw)
            is String -> bindString(i + 1, value)
            is Boolean -> bindLong(i + 1, if (value) 1 else 0)
            is Number -> bindLong(i + 1, value.toLong())
            else -> error("can't be kept")
        }
    }

    // Android's own way of asking only takes strings, and most of what's asked for here is bytes.
    override fun <T> all(sql: String, vararg values: Any?, row: (MeshRow) -> T): List<T> =
        db.rawQueryWithFactory({ _, driver, table, query -> query.bind(values); SQLiteCursor(driver, table, query) }, sql, null, "").use { c ->
            val here = object : MeshRow {
                override fun blob(at: Int) = Bytes(c.getBlob(at) ?: ByteArray(0))
                override fun int(at: Int) = c.getLong(at)
                override fun isNull(at: Int) = c.isNull(at)
            }
            buildList(c.count) { while (c.moveToNext()) add(row(here)) }
        }

    override fun run(sql: String, vararg values: Any?): Int = db.compileStatement(sql).use { it.bind(values); it.executeUpdateDelete() }
    override fun execute(sql: String) = when (sql) {
        // Android keeps count of these itself, and wants to be asked for them its own way.
        "BEGIN IMMEDIATE" -> db.beginTransactionNonExclusive()
        "COMMIT" -> { db.setTransactionSuccessful(); db.endTransaction() }
        "ROLLBACK" -> db.endTransaction()
        // The semicolon keeps Android from taking it for the end of everything.
        "ROLLBACK TO attempt" -> db.execSQL(";$sql")
        else -> db.execSQL(sql)
    }
    override fun close() = db.close()
}
