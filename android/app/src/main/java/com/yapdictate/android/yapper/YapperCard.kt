package com.yapdictate.android.yapper

import com.yapdictate.android.yapper.YapperFailure.Why
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import java.net.URI
import java.nio.ByteBuffer
import java.text.BreakIterator
import java.util.Locale

/** Names as they may be shown: one line, without control characters or marks that turn text around. */
internal object YapperName {
    const val NAME = 48
    const val LINE = 60
    private const val NAME_BYTES = 96
    private const val LINE_BYTES = 120
    private const val MONOGRAM_BYTES = 16

    /** Where each thing you'd call a letter ends, whatever it's made of. */
    private fun ends(text: String): List<Int> = BreakIterator.getCharacterInstance(Locale.ROOT).run { setText(text); generateSequence { next().takeIf { it != BreakIterator.DONE } }.toList() }

    private fun clean(raw: String, limit: Int, bytes: Int): String {
        val shown = StringBuilder()
        raw.codePoints().filter { c -> !isHidden(c) }.forEach(shown::appendCodePoint)
        val line = shown.trim(::isSpace).toString()
        val ends = ends(line).take(limit).toMutableList()
        while (ends.isNotEmpty() && line.substring(0, ends.last()).toByteArray().size > bytes) ends.removeAt(ends.lastIndex)
        // Cutting it may have left a space at the end. Cleaning it twice has to be the same as once.
        return line.substring(0, ends.lastOrNull() ?: 0).trim(::isSpace)
    }

    private fun isHidden(c: Int) = when (Character.getType(c).toByte()) {
        Character.CONTROL, Character.FORMAT, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR, Character.SURROGATE -> true
        else -> false
    }
    private fun isSpace(c: Char) = c == '\t' || Character.getType(c) == Character.SPACE_SEPARATOR.toInt()

    fun name(raw: String) = clean(raw, NAME, NAME_BYTES)
    fun line(raw: String) = clean(raw, LINE, LINE_BYTES)
    fun monogram(raw: String) = clean(raw, 2, MONOGRAM_BYTES)

    /** "AB" for Ana Banerjee. */
    fun initials(name: String): String {
        fun first(word: String) = word.substring(0, ends(word).firstOrNull() ?: 0)
        val parts = name.split(Regex("\\s+")).filter { it.isNotEmpty() }
        return monogram((if (parts.size > 1) first(parts[0]) + first(parts[1]) else first(name)).uppercase(Locale.ROOT))
    }
}

/**
 * What one person hands another: two keys, a name, a line, a colour and a monogram, signed by the
 * identity key. A port of `YapperCard.swift`.
 *
 *   version 1 ‖ IK (32) ‖ DK (32) ‖ revision (4) ‖ colour (1)
 *   ‖ monogram ‖ name ‖ line, each with its length in one byte ‖ signature (64)
 *
 * There's no photo in it and no voice, and no room for one: a card is passed on by whoever has it.
 */
@Serializable(CardAsBytes::class)
class YapperCard private constructor(
    val identityKey: Bytes, val discoveryKey: Bytes,
    /** Goes up with every change. Of two cards of one person the higher is the one they mean. */
    val revision: UInt,
    val color: Int, val monogram: String, val name: String, val line: String,
    /** The card as it was signed. */
    val data: Bytes,
) {
    val id: String by lazy { YapperId.id(identityKey) }
    val badge: YapperBadge by lazy { YapperBadge(identityKey) }

    internal fun isOf(root: YapperRoot) = root.identityKey == identityKey && root.discoveryKey == discoveryKey

    override fun equals(other: Any?) = other is YapperCard && other.data == data
    override fun hashCode() = data.hashCode()
    override fun toString() = "YapperCard(${data.size} bytes)"

    companion object {
        private const val VERSION = 1
        internal const val MAX_BYTES = 400
        /** What [color] stands for. */
        val palette = listOf(0xFF1561FE, 0xFFD9A21B, 0xFF4F9D5B, 0xFF2F9C95, 0xFFFF6B70, 0xFF6B5BD2, 0xFFB4539A, 0xFF6E6A62)

        internal fun make(root: YapperRoot, name: String, line: String = "", color: Int = 0, monogram: String = "", revision: UInt): YapperCard {
            val clean = YapperName.name(name).ifEmpty { fail(Why.NO_NAME) }
            if (color !in palette.indices) fail(Why.MALFORMED)
            val body = YapperWriter().byte(VERSION).raw(root.identityKey).raw(root.discoveryKey).int(revision).byte(color)
                .short(YapperName.monogram(monogram).ifEmpty { YapperName.initials(clean) }).short(clean).short(YapperName.line(line)).data
            return read(body + root.sign(body, "card"))
        }

        /** Throws unless the holder of the key in it signed exactly these bytes, written the one way there is to write them. */
        internal fun read(data: ByteArray): YapperCard {
            if (data.isEmpty()) fail(Why.MALFORMED)
            if (data[0].toInt() != VERSION) fail(Why.NEWER)
            if (data.size <= YapperId.SIGNATURE_BYTES || data.size > MAX_BYTES) fail(Why.MALFORMED)
            val body = data.copyOf(data.size - YapperId.SIGNATURE_BYTES)
            val from = YapperReader(body.copyOfRange(1, body.size))
            val card = YapperCard(Bytes(from.take(YapperId.KEY_BYTES)), Bytes(from.take(YapperId.KEY_BYTES)), from.int(), from.byte(), from.short(), from.short(), from.short(), Bytes(data.copyOf()))
            if (!from.isAtEnd || card.color !in palette.indices || card.name.isEmpty() || card.monogram.isEmpty() ||
                card.name != YapperName.name(card.name) || card.line != YapperName.line(card.line) || card.monogram != YapperName.monogram(card.monogram)
            ) fail(Why.MALFORMED)
            if (!YapperId.isSigned(body, data.copyOfRange(body.size, data.size), card.identityKey, "card")) fail(Why.NOT_AUTHENTIC)
            return card
        }

        /** The one of two cards of one person that they mean. The same whichever is asked about first. */
        internal fun later(a: YapperCard, b: YapperCard): YapperCard = if (a.revision != b.revision) (if (a.revision > b.revision) a else b) else if (a.data < b.data) b else a
    }
}

/** As its bytes, and checked again whenever it's read. */
internal object CardAsBytes : KSerializer<YapperCard> {
    override val descriptor = PrimitiveSerialDescriptor("yapper.Card", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: YapperCard) = BytesAsBase64.serialize(encoder, value.data)
    override fun deserialize(decoder: Decoder) = try { YapperCard.read(BytesAsBase64.deserialize(decoder).raw) } catch (e: YapperFailure) { throw SerializationException("not a card: ${e.why}") }
}

/** The picture of a key: five by five, the same left and right, in two hues. It helps to tell people apart, and proves nothing. */
class YapperBadge(identityKey: Bytes) {
    /** Row by row. */
    val cells: List<Boolean>
    /** 0 to 1. */
    val hue: Float
    val secondHue: Float

    init {
        val bytes = YapperId.hash("badge", identityKey.raw).map { it.toInt() and 0xFF }
        val bits = bytes[0] shl 8 or bytes[1]
        cells = List(SIDE * SIDE) { cell -> bits shr (cell / SIDE * 3 + minOf(cell % SIDE, SIDE - 1 - cell % SIDE)) and 1 == 1 }
        hue = bytes[2] / 256f
        secondHue = (hue + 0.25f + bytes[3] / 512f) % 1f
    }

    companion object { const val SIDE = 5 }
}

/** Two people read this out to each other: it's only the same on both sides when each has the other's real key. */
internal object YapperSafetyCode {
    fun code(one: Bytes, other: Bytes): String {
        val (a, b) = listOf(one, other).sorted()
        val from = ByteBuffer.wrap(YapperId.hash("safety-code", a.raw, b.raw))
        return List(4) { "%05d".format(Locale.ROOT, java.lang.Long.remainderUnsigned(from.long, 100_000L)) }.joinToString(" ")
    }
}

/**
 * "I was that one, and now I am this one", signed by both. 201 bytes: version, old IK (32), new IK
 * (32), when (8), the old key's signature and the new key's (64 each).
 */
@Serializable(MoveAsBytes::class)
class YapperMove private constructor(val oldKey: Bytes, val newKey: Bytes, val movedAt: ULong, val data: Bytes) {
    override fun equals(other: Any?) = other is YapperMove && other.data == data
    override fun hashCode() = data.hashCode()

    companion object {
        internal const val BYTES = 201

        internal fun make(from: YapperRoot, to: YapperRoot, atSeconds: Long): YapperMove {
            val body = YapperWriter().byte(1).raw(from.identityKey).raw(to.identityKey).long(atSeconds).data
            return read(body + from.sign(body, "moved-from") + to.sign(body, "moved-to"))
        }

        internal fun read(data: ByteArray): YapperMove {
            if (data.isEmpty()) fail(Why.MALFORMED)
            if (data[0].toInt() != 1) fail(Why.NEWER)
            if (data.size != BYTES) fail(Why.MALFORMED)
            val from = YapperReader(data.copyOfRange(1, data.size))
            val move = YapperMove(Bytes(from.take(32)), Bytes(from.take(32)), from.long().toULong(), Bytes(data.copyOf()))
            val body = data.copyOf(BYTES - 2 * YapperId.SIGNATURE_BYTES)
            if (move.oldKey == move.newKey) fail(Why.MALFORMED)
            if (!YapperId.isSigned(body, from.take(64), move.oldKey, "moved-from") || !YapperId.isSigned(body, from.take(64), move.newKey, "moved-to")) fail(Why.NOT_AUTHENTIC)
            return move
        }
    }
}

internal object MoveAsBytes : KSerializer<YapperMove> {
    override val descriptor = PrimitiveSerialDescriptor("yapper.Move", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: YapperMove) = BytesAsBase64.serialize(encoder, value.data)
    override fun deserialize(decoder: Decoder) = try { YapperMove.read(BytesAsBase64.deserialize(decoder).raw) } catch (e: YapperFailure) { throw SerializationException("not a move: ${e.why}") }
}

/**
 * What a code or a link holds: a card, and where its owner moved from, if they did.
 *
 *   the card, or "M" ‖ how many (1) ‖ the moves ‖ the card
 */
class YapperShare internal constructor(val card: YapperCard, moves: List<YapperMove> = emptyList()) {
    /** Every one of them leads to the card, by itself or by way of another. */
    val moves: List<YapperMove> = leading(card.identityKey, moves)
    /** Who the owner of the card used to be. */
    internal val formerKeys: List<Bytes> get() = moves.map { it.oldKey }

    internal val data: ByteArray get() = if (moves.isEmpty()) card.data.raw else moves.fold(byteArrayOf(MOVED, moves.size.toByte())) { all, m -> all + m.data.raw } + card.data.raw

    override fun equals(other: Any?) = other is YapperShare && other.card == card && other.moves == moves
    override fun hashCode() = card.hashCode()

    /** Opens alo, and is what a code holds. */
    val link: String get() = "yap://id/${YapperBase64.encode(data)}"
    /** Can be tapped in any messenger. What's after the # isn't sent to the site. */
    val webLink: String get() = "https://$WEB_HOST/id#${YapperBase64.encode(data)}"

    companion object {
        /** The one that every version so far can open. alo was called Yap, so both names are read. */
        private const val WEB_HOST = "yap.raj.how"
        private val webHosts = setOf(WEB_HOST, "alo.raj.how")
        private const val MAX_MOVES = 3
        private const val MAX_BYTES = 2 + MAX_MOVES * YapperMove.BYTES + YapperCard.MAX_BYTES
        private const val MAX_LINK = 1_500
        private const val MOVED = 'M'.code.toByte()

        /** Those of [moves] that end at [key], the latest first. */
        internal fun leading(key: Bytes, moves: List<YapperMove>): List<YapperMove> {
            val reached = hashSetOf(key)
            val rest = moves.sortedWith(compareByDescending<YapperMove> { it.movedAt }.thenByDescending { it.oldKey }).toMutableList()
            val kept = ArrayList<YapperMove>()
            while (kept.size < MAX_MOVES) {
                val next = rest.firstOrNull { it.newKey in reached && it.oldKey !in reached } ?: break
                rest -= next
                reached += next.oldKey
                kept += next
            }
            return kept
        }

        internal fun read(data: ByteArray): YapperShare {
            if (data.size > MAX_BYTES) fail(Why.MALFORMED)
            if (data.firstOrNull() != MOVED) return YapperShare(YapperCard.read(data))
            val from = YapperReader(data.copyOfRange(1, data.size))
            val count = from.byte()
            if (count !in 1..MAX_MOVES) fail(Why.MALFORMED)
            val moves = List(count) { YapperMove.read(from.take(YapperMove.BYTES)) }
            return YapperShare(YapperCard.read(from.rest()), moves).also { if (it.moves.size != count) fail(Why.NOT_AUTHENTIC) }
        }

        /** Whether [text] is a link to somebody's ID, whatever is in it: such a link is for nobody else to open. */
        fun isLink(text: String?): Boolean = text != null && place(text) != null

        /** The part of a link that is the card, or null if it isn't one of these. */
        private fun place(text: String): String? {
            val link = text.trim()
            if (link.length > MAX_LINK + 64) return null
            val uri = runCatching { URI(link) }.getOrNull() ?: return null
            if (uri.rawUserInfo != null || uri.port != -1 || uri.rawQuery != null) return null
            val host = uri.host?.lowercase(Locale.ROOT)
            return when (uri.scheme?.lowercase(Locale.ROOT)) {
                "yap", "alo" -> if (host == "id" && uri.rawFragment == null) uri.rawPath.orEmpty().removePrefix("/") else null
                "https" -> if (host in webHosts && uri.rawPath in setOf("/id", "/id/")) uri.rawFragment.orEmpty() else null
                else -> null
            }
        }

        /** From a code, or a link. Throws when there's no card in it that can be believed. */
        fun of(text: String): YapperShare = read(place(text)?.let(YapperBase64::decode) ?: fail(Why.MALFORMED))
    }
}
