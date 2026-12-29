package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperCard
import com.yapdictate.android.yapper.YapperDeviceKind
import com.yapdictate.android.yapper.YapperName

/** What became of a message of one's own. */
sealed interface MeshState {
    /** Nobody it's for has it. [elsewhere]: another device of one's own has it too, and may meet them first. */
    data class Waiting(val elsewhere: Boolean) : MeshState
    data class Delivered(val atMillis: Long) : MeshState
    data class Read(val atMillis: Long) : MeshState
    /** Their device couldn't open it, however often it was sealed anew. */
    data object NotSent : MeshState
}

/** Why there's only the place of a message left. Of two reasons the one with the larger [weight] is told. */
enum class MeshRemoval(internal val code: Int, internal val weight: Int) {
    DELETED(1, 3), TAKEN_BACK(2, 4), EXPIRED(3, 2),
    /** Whoever sent this place along didn't have the words any more. */
    MISSING(4, 1),
    /** Deleted by this person, for themselves. */
    HIDDEN(5, 5);

    internal companion object { fun of(code: Int) = entries.firstOrNull { it.code == code } }
}

/** Something that happened in a chat, told in a line of its own. */
enum class MeshEvent(internal val code: Int) {
    SCREENSHOTS_ALLOWED(1), SCREENSHOTS_OFF(2), SCREENSHOT_TAKEN(3);

    internal companion object { fun of(body: ByteArray) = entries.firstOrNull { it.code == body.firstOrNull()?.toInt() } }
}

enum class MeshMediaKind(internal val code: Int) { PHOTO(1), VOICE(2), MOMENT(3), CLIP(4), VIDEO(5), FILE(6), MEETING(7) }

/** What comes with a photo, a voice note or a file. The file itself stays on the iPhone or the Mac for now. */
data class MeshMedia(
    val kind: MeshMediaKind, val caption: String, val durationMillis: Long, val name: String, val title: String,
    /** A small JPEG, or nothing. */
    val thumbnail: Bytes, val transcript: String?,
)

sealed interface MeshBody {
    data class Text(val text: String) : MeshBody
    data class Media(val media: MeshMedia) : MeshBody
    /** [was]: what it was, if it wasn't text. */
    data class Removed(val why: MeshRemoval, val was: MeshMediaKind?) : MeshBody
    data class Event(val event: MeshEvent) : MeshBody
    /** Something from a newer alo. */
    data object Unsupported : MeshBody
}

data class MeshReaction(val isMine: Boolean, val emoji: String)

/** The message that's answered. [body] is null when it isn't there any more. */
data class MeshQuote(val id: Bytes, val isMine: Boolean, val body: MeshBody?)

data class MeshMessage(
    val id: Bytes, val conversation: Bytes, val isMine: Boolean, val atMillis: Long, val body: MeshBody, val quote: MeshQuote?,
    /** Only of one's own. */
    val state: MeshState?, val editedAtMillis: Long?, val reactions: List<MeshReaction>, val isUnread: Boolean,
) { override fun toString() = "MeshMessage(redacted)" }

/** One chat. [peer] is the alo ID of the other person. */
data class MeshChat(
    val id: Bytes, val peer: String, val card: YapperCard, val last: MeshMessage?, val unread: Int, val atMillis: Long,
    val isPinned: Boolean, val isMuted: Boolean, val draft: String,
    /** Off for every chat. Both have to allow them, and it's told in the chat. */
    val allowsScreenshots: Boolean, val iAllowScreenshots: Boolean,
) { override fun toString() = "MeshChat(redacted)" }

/** A message that has just come, for a notification. */
data class MeshArrival(val message: MeshMessage, val card: YapperCard, val isMuted: Boolean) { override fun toString() = "MeshArrival(redacted)" }

data class MeshDevice(val id: Bytes, val kind: YapperDeviceKind, val lastLinkMillis: Long?)

/**
 * What an op of a photo, a voice note or a file says: `YapMeshMediaBody` and `YapMeshAttachment`, as far as
 * it's shown here.
 */
internal class MeshMediaBody(val media: MeshMedia, val replyTo: Bytes?, val owner: Bytes, val expires: Long?) {
    companion object {
        private fun MeshReader.short(): String = take(byte()).text()

        fun read(body: ByteArray): MeshMediaBody {
            val all = MeshReader(body)
            val reply = all.bytes(MeshOp.ID).takeIf { id -> id.raw.any { it != 0.toByte() } }
            val from = MeshReader(all.long(MeshOp.MAX_BODY)); val caption = all.rest().text()
            val version = from.byte().also { if (it !in 1..2) refuse(MeshFailure.Why.NEWER) }
            from.take(16)
            val code = from.byte(); val kind = MeshMediaKind.entries.firstOrNull { it.code == code } ?: refuse(MeshFailure.Why.NEWER)
            if (version == 2) from.bounded() else from.u32()
            from.take(32 + 32) // the digest of the file, and its key
            from.short(); from.u32(); from.u32()
            val duration = from.u32(); val thumbnail = Bytes(from.long(12 * 1_024))
            from.long(30)
            val transcript = from.long(MeshOp.MAX_BODY).takeIf { it.isNotEmpty() }?.let(::transcript)
            val owner = from.bytes(32)
            from.byte(); from.bounded(); from.byte()
            val title = YapperName.name(from.short())
            from.u32(); from.u32()
            val voices = from.byte(); val named = from.byte().also { if (it > 16 || it > voices) refuse(MeshFailure.Why.MALFORMED) }
            repeat(named) { from.short() }
            val expires = from.bounded().takeIf { it != 0L }
            from.byte()
            val name = if (version == 2) YapperName.name(from.short().substringAfterLast('/').substringAfterLast('\\')) else ""
            return MeshMediaBody(MeshMedia(kind, caption, duration, name, title, thumbnail, transcript), reply, owner, expires)
        }

        /** Only the words. */
        fun transcript(data: ByteArray): String = MeshReader(data).run {
            short(); short()
            List(u16()) { byte(); long(24_000).text() }.joinToString(" ").also { end() }
        }
    }
}
