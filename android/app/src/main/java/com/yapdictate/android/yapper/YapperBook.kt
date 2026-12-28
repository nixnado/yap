package com.yapdictate.android.yapper

import com.yapdictate.android.yapper.YapperFailure.Why
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

/** How sure it is that a card is that person's. Only ever goes up by itself. */
@Serializable(TrustAsNumber::class)
enum class YapperTrust(internal val number: Int, val label: String) {
    /** Only as good as the chat it came through. */
    LINK(1, "Added from a link"),
    /** Read off their screen: nobody was in between. */
    SCANNED(2, "Scanned in person"),
    /** The two compared their numbers as well. */
    VERIFIED(3, "Checked in person"),
}

internal object TrustAsNumber : KSerializer<YapperTrust> {
    override val descriptor = PrimitiveSerialDescriptor("yapper.Trust", PrimitiveKind.INT)
    override fun serialize(encoder: Encoder, value: YapperTrust) = encoder.encodeInt(value.number)
    override fun deserialize(decoder: Decoder) = decoder.decodeInt().let { n -> YapperTrust.entries.firstOrNull { it.number == n } ?: throw SerializationException("no such trust") }
}

/** Which photo somebody has, without the photo. This phone keeps none, and passes on what the Mac says of them. */
@Serializable
data class YapperAvatar(val hash: Bytes? = null, val revision: ULong) {
    internal companion object {
        fun later(a: YapperAvatar?, b: YapperAvatar?): YapperAvatar? =
            listOfNotNull(a, b).filter { it.hash == null || it.hash.size == 32 }.maxWithOrNull(compareBy({ it.revision }, { it.hash?.raw?.hex().orEmpty() }))
    }
}

/** Whose voice on the Mac a contact is. The same: only passed on. */
@Serializable
data class YapperVoiceLink(val ids: List<String>, val revision: ULong) {
    internal companion object {
        fun later(a: YapperVoiceLink?, b: YapperVoiceLink?): YapperVoiceLink? = listOfNotNull(a, b).maxWithOrNull(compareBy({ it.revision }, { it.ids.joinToString(",") }))
    }
}

/** Dates are as Swift writes them: seconds since the beginning of 2001. */
internal fun swiftDate(millis: Long): Double = millis / 1000.0 - 978_307_200.0

@Serializable
data class YapperContact(
    val card: YapperCard,
    val trust: YapperTrust,
    val addedAt: Double,
    val changedAt: Double,
    /** The identity keys they had before, the newest last. */
    val formerKeys: List<Bytes> = emptyList(),
    val avatar: YapperAvatar? = null,
    val voice: YapperVoiceLink? = null,
) {
    val id: String get() = card.id
    val name: String get() = card.name
    /** Theirs now, and those they had. */
    val allIds: List<String> get() = listOf(id) + formerKeys.map(YapperId::id)
}

/** A list somebody made on their Mac. There's no place for them here, and they're kept for it. */
@Serializable
data class YapperTeam(val id: String, val name: String, val members: List<String>, val changedAt: Double)

/** What became of a card. */
sealed interface Taken {
    val contact: YapperContact
    data class Added(override val contact: YapperContact) : Taken
    /** A newer card, or seen in person now. */
    data class Updated(override val contact: YapperContact) : Taken
    data class Unchanged(override val contact: YapperContact) : Taken
    /** They have another ID now, and signed for it with the old one. */
    data class Moved(override val contact: YapperContact) : Taken
}

/**
 * The contacts of one person, and the teams they put them in. A port of `YapperBook.swift`, written the
 * same way, since it goes sealed to this person's own devices and comes back from them.
 */
@Serializable
data class YapperBook(
    val contacts: List<YapperContact> = emptyList(),
    val teams: List<YapperTeam> = emptyList(),
    /** When somebody, or a team, was taken out: so that another device doesn't bring them back. */
    internal val removed: Map<String, Double> = emptyMap(),
) {
    fun contact(id: String): YapperContact? = contacts.firstOrNull { id in it.allIds }
    val sorted: List<YapperContact> get() = contacts.sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER, YapperContact::name).thenBy { it.id })

    /** Takes in a card that somebody handed over. [you] is one's own identity key. */
    internal fun take(share: YapperShare, trust: YapperTrust, you: Bytes?, now: Double): Pair<YapperBook, Taken> {
        val card = share.card
        if (card.identityKey == you) fail(Why.YOURSELF)
        // Unless the key they have now says that they went back.
        if (contacts.any { card.identityKey in it.formerKeys && it.card.identityKey !in share.formerKeys }) fail(Why.ANOTHER_KEY)
        val former = contacts.filter { it.card.identityKey in share.formerKeys }
        val known = contacts.firstOrNull { it.card.identityKey == card.identityKey }
        if (known != null) {
            // Both keys come from one seed, so this isn't a card of alo's.
            if (known.card.discoveryKey != card.discoveryKey) fail(Why.ANOTHER_KEY)
            val next = known.copy(card = if (card.revision > known.card.revision) card else known.card, trust = maxOf(known.trust, trust))
            if (next == known && former.isEmpty()) return this to Taken.Unchanged(known)
            val changed = next.copy(changedAt = now)
            val book = copy(contacts = contacts.map { if (it === known) changed else it })
            return if (former.isEmpty()) book to Taken.Updated(changed) else book.join(former, changed.id, share)
        }
        if (former.isNotEmpty()) {
            // The old key signed for the new one, so what was known of the old one holds for it.
            val next = former.first().run { copy(card = card, trust = maxOf(this.trust, trust), changedAt = now) }
            return copy(contacts = contacts + next).join(former, next.id, share)
        }
        if (contacts.size >= CONTACTS) fail(Why.FULL)
        val again = card.id in removed
        val new = YapperContact(
            card, trust, now, now, share.formerKeys,
            // The photo and the voice went with them, and another device that still has them doesn't bring them back.
            avatar = if (again) YapperAvatar(null, millis(now)) else null, voice = if (again) YapperVoiceLink(emptyList(), millis(now)) else null
        )
        return copy(contacts = contacts + new, removed = removed - card.id) to Taken.Added(new)
    }

    private fun millis(now: Double): ULong = ((now + 978_307_200.0) * 1000).toLong().toULong()

    /** [old] are who [id] was before. */
    private fun join(old: List<YapperContact>, id: String, share: YapperShare): Pair<YapperBook, Taken> {
        val gone = old.map { it.id }.toSet()
        val now = contacts.first { it.id == id }
        val next = now.copy(
            trust = maxOf(now.trust, old.maxOf { it.trust }), addedAt = minOf(now.addedAt, old.minOf { it.addedAt }),
            avatar = old.fold(now.avatar) { a, o -> YapperAvatar.later(a, o.avatar) }, voice = old.fold(now.voice) { v, o -> YapperVoiceLink.later(v, o.voice) },
            formerKeys = (now.formerKeys + old.flatMap { it.formerKeys + it.card.identityKey } + share.formerKeys).distinct() - now.card.identityKey
        )
        val book = copy(
            contacts = contacts.filter { it.id !in gone }.map { if (it.id == id) next else it },
            teams = teams.map { t -> if (t.members.none { it in gone }) t else t.copy(members = t.members.map { if (it in gone) id else it }.distinct().sorted()) }
        )
        return book to Taken.Moved(next)
    }

    /**
     * The two compared their numbers and they were the same, or it turned out that they weren't. [id] is
     * the one they have now: what was compared says nothing of another that came meanwhile.
     */
    internal fun verified(isSame: Boolean, id: String, now: Double): YapperBook {
        if (contacts.none { it.id == id }) fail(Why.UNKNOWN)
        return copy(contacts = contacts.map { if (it.id != id) it else it.copy(trust = if (isSame) YapperTrust.VERIFIED else minOf(it.trust, YapperTrust.LINK), changedAt = now) })
    }

    internal fun without(id: String, now: Double): YapperBook = if (contacts.none { it.id == id }) this else copy(
        contacts = contacts.filter { it.id != id },
        teams = teams.map { t -> if (id !in t.members) t else t.copy(members = t.members - id, changedAt = now) },
        removed = trimmed(removed + (id to now))
    )

    private fun trimmed(removed: Map<String, Double>) = if (removed.size <= REMOVED) removed else removed.entries.sortedByDescending { it.value }.take(REMOVED).associate { it.key to it.value }

    /**
     * Puts the two books together. Of what both have, the later is kept, and who was taken out of one
     * since they were last changed is taken out of both.
     */
    internal fun merged(other: YapperBook, you: Bytes?): YapperBook {
        val gone = (removed.keys + other.removed.keys).associateWith { maxOf(removed[it] ?: Double.NEGATIVE_INFINITY, other.removed[it] ?: Double.NEGATIVE_INFINITY) }
        val byId = LinkedHashMap<String, YapperContact>()
        for (c in contacts + other.contacts) {
            if (c.card.identityKey == you) continue
            val known = byId[c.id]
            if (known == null) { byId[c.id] = c; continue }
            // Nothing decides between two discovery keys of one identity but who was here first.
            if (known.card.discoveryKey != c.card.discoveryKey) continue
            val later = if (c.changedAt > known.changedAt) c else known
            byId[c.id] = known.copy(
                card = YapperCard.later(known.card, c.card),
                // Also down: somebody whose numbers turned out not to match isn't checked by the other device.
                trust = later.trust, addedAt = minOf(known.addedAt, c.addedAt), changedAt = later.changedAt,
                formerKeys = (known.formerKeys + c.formerKeys).distinct(), avatar = YapperAvatar.later(known.avatar, c.avatar), voice = YapperVoiceLink.later(known.voice, c.voice)
            )
        }
        // Those who have moved aren't brought back as who they were. When each of two says that it was the
        // other, the later one is right.
        val successors = HashMap<String, String>()
        for (c in byId.values.sortedWith(compareBy({ it.changedAt }, { it.id }))) for (was in c.formerKeys.map(YapperId::id)) {
            successors[was] = c.id
            if (successors[c.id] == was) successors.remove(c.id)
        }
        val kept = byId.values.filter { it.id !in successors && (gone[it.id] ?: Double.NEGATIVE_INFINITY) < it.changedAt }
            .sortedWith(compareByDescending<YapperContact> { it.changedAt }.thenByDescending { it.id }).take(CONTACTS)
        val known = kept.map { it.id }.toSet()
        val teamsById = LinkedHashMap<String, YapperTeam>()
        for (t in teams + other.teams) {
            val team = t.copy(name = YapperName.name(t.name))
            if (team.name.isNotEmpty() && teamsById[t.id].let { it == null || it.changedAt < t.changedAt }) teamsById[t.id] = team
        }
        val together = teamsById.values.filter { (gone[it.id] ?: Double.NEGATIVE_INFINITY) < it.changedAt }
            .map { t -> t.copy(members = t.members.map { successors[it] ?: it }.filter { it in known }.distinct().sorted()) }
            .sortedWith(compareBy({ it.name }, { it.id })).take(TEAMS)
        return YapperBook(kept, together, trimmed(gone))
    }

    internal companion object {
        const val CONTACTS = 1_000
        const val TEAMS = 100
        const val REMOVED = 1_000
    }
}
