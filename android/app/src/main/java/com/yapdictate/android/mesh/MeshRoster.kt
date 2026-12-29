package com.yapdictate.android.mesh

import com.yapdictate.android.yapper.Bytes
import com.yapdictate.android.yapper.YapperDeviceCert
import com.yapdictate.android.yapper.YapperId
import com.yapdictate.android.yapper.YapperMeshKeys

/**
 * Which devices are a person's, said by that person. A card names somebody, and a message has to reach
 * devices.
 *
 *   version 1 ‖ IK (32) ‖ revision (4) ‖ how many (1) ‖ each: certificate (162) ‖ state (1) ‖ since (8)
 *   ‖ signature (64), by IK
 */
internal class MeshRoster private constructor(val identityKey: Bytes, val revision: Long, val entries: List<Entry>, val data: Bytes) {
    /** [since]: what a removed device wrote later than this counts for nothing. */
    data class Entry(val certificate: YapperDeviceCert, val isRemoved: Boolean, val since: Long) {
        val device: Bytes get() = certificate.deviceId

        /** Of two that were said of one device. The same whichever comes first. */
        fun merged(other: Entry): Entry {
            val later = compareValuesBy(other.certificate, certificate, { it.issuedAt }, { it.data }) > 0
            val best = if (later) other.certificate else certificate
            // Once removed, always removed.
            return if (isRemoved == other.isRemoved) Entry(best, isRemoved, minOf(since, other.since)) else Entry(best, true, if (isRemoved) since else other.since)
        }
    }

    fun entry(device: Bytes): Entry? = entries.firstOrNull { it.device == device }

    /** One's own, put together. Null when this one says all of it already. */
    fun merging(others: List<Entry>, keys: YapperMeshKeys, now: Long): MeshRoster? =
        merged(entries, others).let { if (it == entries) null else make(it, nextRevision(revision, now), keys) }

    companion object {
        const val MAX_DEVICES = 8
        private const val PURPOSE = "mesh-roster"
        const val MAX_BYTES = 38 + MAX_DEVICES * (YapperDeviceCert.BYTES + 9) + Mesh.SIGNATURE

        fun make(entries: List<Entry>, revision: Long, keys: YapperMeshKeys): MeshRoster {
            val sorted = trimmed(entries)
            val signed = MeshWriter().byte(1).raw(keys.card.identityKey).u32(revision).byte(sorted.size).apply {
                for (e in sorted) raw(e.certificate.data).byte(if (e.isRemoved) 2 else 1).u64(e.since)
            }.data
            return read(signed + keys.signAsIdentity(signed, PURPOSE))
        }

        /** Throws unless the person in it signed it, and every certificate in it. */
        fun read(data: ByteArray): MeshRoster {
            if (data.isEmpty()) refuse(MeshFailure.Why.MALFORMED)
            if (data[0] != 1.toByte()) refuse(MeshFailure.Why.NEWER)
            if (data.size > MAX_BYTES) refuse(MeshFailure.Why.TOO_LARGE)
            val from = MeshReader(data, 1)
            val identity = from.bytes(32); val revision = from.u32(); val count = from.byte()
            if (count !in 1..MAX_DEVICES) refuse(MeshFailure.Why.MALFORMED)
            val seen = HashSet<Bytes>(); val entries = ArrayList<Entry>()
            repeat(count) {
                val certificate = from.take(YapperDeviceCert.BYTES)
                val state = from.byte().also { if (it !in 1..2) refuse(MeshFailure.Why.MALFORMED) }
                val since = from.bounded()
                // A device of a kind from after this alo is left out, and the rest of the list still counts.
                val unknown = fromCard { YapperDeviceCert.unknownKind(certificate, identity) }
                if (unknown != null) seen += unknown
                else fromCard { YapperDeviceCert.read(certificate) }.let { seen += it.deviceId; entries += Entry(it, state == 2, since) }
            }
            val signature = from.take(Mesh.SIGNATURE)
            from.end()
            if (seen.size != count) refuse(MeshFailure.Why.MALFORMED)
            if (!YapperId.isSigned(data.copyOf(data.size - Mesh.SIGNATURE), signature, identity, PURPOSE) || !entries.all { it.certificate.isAuthentic(identity) }) refuse(MeshFailure.Why.NOT_AUTHENTIC)
            return MeshRoster(identity, revision, entries, Bytes(data))
        }

        /** In one order, and at most eight: the ones in use first, and of those removed the latest. */
        private fun trimmed(entries: List<Entry>): List<Entry> =
            entries.sortedWith(compareBy<Entry> { it.isRemoved }.thenBy { if (it.isRemoved) -it.since else it.since }.thenBy { it.device }).take(MAX_DEVICES)

        fun merged(a: List<Entry>, b: List<Entry>): List<Entry> =
            trimmed((a + b).groupingBy { it.device }.reduce { _, one, other -> one.merged(other) }.values.toList())

        /** Later than any that went before: minutes since 1970, or one more than the last. */
        fun nextRevision(last: Long, now: Long): Long = maxOf(now / 60_000, last + 1).coerceAtMost(0xFFFF_FFFFL)
    }
}
