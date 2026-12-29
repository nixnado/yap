package com.yapdictate.android.yapper

import com.google.crypto.tink.subtle.Ed25519Sign
import com.google.crypto.tink.subtle.X25519
import com.yapdictate.android.core.SealedSync
import com.yapdictate.android.yapper.YapperFailure.Why

/** What a device of somebody's is. The numbers are those of `YapperDeviceKind` on the iPhone and the Mac. */
enum class YapperDeviceKind(internal val code: Int, val label: String) {
    IPHONE(1, "iPhone"), MAC(2, "Mac"), IPAD(3, "iPad"), ANDROID(4, "Android phone");

    internal companion object { fun of(code: Int) = entries.firstOrNull { it.code == code } }
}

/** X25519. Null for a key that agrees on nothing. */
internal fun agreed(mine: ByteArray, theirs: ByteArray): ByteArray? = Curves.agrees.agree(mine, theirs)

/**
 * The keys of this one phone. Made here, kept here, and never sent, not even to another device of the
 * same person.
 */
internal class YapperDeviceKeys(val deviceId: Bytes, private val sign: ByteArray, private val box: ByteArray) {
    constructor() : this(Bytes(SealedSync.randomBytes(16)), SealedSync.randomBytes(32), SealedSync.randomBytes(32))

    val signPublic: Bytes by lazy { Bytes(Ed25519Sign.KeyPair.newKeyPairFromSeed(sign).publicKey) }
    val boxPublic: Bytes by lazy { Bytes(X25519.publicFromPrivate(box)) }
    /** Only ever sealed. */
    val data: ByteArray get() = deviceId.raw + sign + box

    fun sign(message: ByteArray, purpose: String): ByteArray = Curves.signs.sign(sign, YapperId.label(purpose) + message)
    fun agree(theirs: ByteArray): ByteArray? = agreed(box, theirs)

    /** Says that this device is that person's. Good for a year. */
    fun certificate(kind: YapperDeviceKind, by: YapperRoot, nowSeconds: Long, lifetime: Long = YapperDeviceCert.LIFETIME): YapperDeviceCert {
        val body = YapperDeviceCert.body(kind, deviceId, signPublic, boxPublic, nowSeconds, nowSeconds + lifetime)
        return YapperDeviceCert.read(body + by.sign(by.identityKey.raw + body, YapperDeviceCert.PURPOSE))
    }

    override fun toString() = "YapperDeviceKeys(redacted)"

    companion object {
        fun read(data: ByteArray): YapperDeviceKeys {
            if (data.size != 80) fail(Why.MALFORMED)
            return YapperDeviceKeys(Bytes(data.copyOf(16)), data.copyOfRange(16, 48), data.copyOfRange(48, 80))
        }
    }
}

/**
 * 162 bytes, big-endian: version, kind, device id (16), signing key (32), box key (32), issued at (8),
 * expires at (8), and IK's signature (64) over IK itself and everything before.
 */
internal class YapperDeviceCert private constructor(
    val deviceId: Bytes, val kind: YapperDeviceKind, val signPublic: Bytes, val boxPublic: Bytes, val issuedAt: Long, val expiresAt: Long, val data: Bytes,
) {
    private val signed get() = data.raw.copyOf(BYTES - YapperId.SIGNATURE_BYTES)
    private val signature get() = data.raw.copyOfRange(BYTES - YapperId.SIGNATURE_BYTES, BYTES)

    /** Whether the person with this key said that this device is theirs, whenever that was. */
    fun isAuthentic(identityKey: Bytes): Boolean =
        checked.isIt(identityKey.raw + data.raw) { YapperId.isSigned(identityKey.raw + signed, signature, identityKey, PURPOSE) } && expiresAt > issuedAt && expiresAt - issuedAt <= MAX_LIFETIME

    fun isInTime(nowSeconds: Long): Boolean = nowSeconds >= issuedAt - MAX_SKEW && nowSeconds < expiresAt
    fun isGood(identityKey: Bytes, nowSeconds: Long): Boolean = isInTime(nowSeconds) && isAuthentic(identityKey)
    fun needsRenewal(nowSeconds: Long): Boolean = nowSeconds > expiresAt - RENEWAL || nowSeconds < issuedAt

    override fun equals(other: Any?) = other is YapperDeviceCert && other.data == data
    override fun hashCode() = data.hashCode()
    override fun toString() = "YapperDeviceCert($kind)"

    companion object {
        const val PURPOSE = "device-cert"
        /** The same few certificates come with every message. What was found out about one stays true. */
        private val checked = Checked()
        const val BYTES = 162
        const val LIFETIME = 365 * 86_400L
        private const val MAX_LIFETIME = 400 * 86_400L
        /** Renewed when it has less than this left. */
        private const val RENEWAL = 60 * 86_400L
        private const val MAX_SKEW = 86_400L

        fun body(kind: YapperDeviceKind, id: Bytes, sign: Bytes, box: Bytes, issuedAt: Long, expiresAt: Long): ByteArray =
            YapperWriter().byte(1).byte(kind.code).raw(id).raw(sign).raw(box).long(issuedAt).long(expiresAt).data

        /** Reads it without believing it: see [isAuthentic]. */
        fun read(data: ByteArray): YapperDeviceCert {
            if (data.isEmpty()) fail(Why.MALFORMED)
            if (data[0] != 1.toByte()) fail(Why.NEWER)
            if (data.size != BYTES) fail(Why.MALFORMED)
            val from = YapperReader(data.copyOfRange(1, data.size))
            val kind = YapperDeviceKind.of(from.byte()) ?: fail(Why.MALFORMED)
            return YapperDeviceCert(Bytes(from.take(16)), kind, Bytes(from.take(32)), Bytes(from.take(32)), from.long(), from.long(), Bytes(data.copyOf()))
        }

        /**
         * The id of a device of a kind that's newer than this alo, if [identityKey] really signed for it.
         * Such a device is left out, and the rest of the person's list still counts.
         */
        fun unknownKind(data: ByteArray, identityKey: Bytes): Bytes? {
            if (data.size != BYTES || data[0] != 1.toByte() || data[1] == 0.toByte() || YapperDeviceKind.of(data[1].toInt() and 0xFF) != null) return null
            val from = YapperReader(data.copyOfRange(2, data.size))
            val id = Bytes(from.take(16)); val sign = Bytes(from.take(32)); val box = Bytes(from.take(32))
            // Any known kind will do here: what's signed is the bytes as they came.
            val read = YapperDeviceCert(id, YapperDeviceKind.ANDROID, sign, box, from.long(), from.long(), Bytes(data.copyOf()))
            return if (read.isAuthentic(identityKey)) id else fail(Why.NOT_AUTHENTIC)
        }
    }
}

/**
 * How contacts know each other in what anybody nearby can hear: four bytes for each of them, others every
 * ten minutes and with every token. Whoever only has somebody's card, and isn't in their contacts, can
 * make nothing of them. A hint and no more: only a handshake says who it is.
 */
internal object YapperTag {
    const val BYTES = 4
    const val BUCKET_SECONDS = 600L
    /** How many go out, whatever the number of contacts. */
    private val PADDED = listOf(16, 64, 128)

    fun bucket(nowSeconds: Long) = nowSeconds / BUCKET_SECONDS

    fun tag(key: ByteArray, sender: ByteArray, token: ByteArray, bucket: Long): Bytes =
        Bytes(SealedSync.hmac(key, YapperWriter().raw(YapperId.label("tag")).raw(sender).int(token.size.toUInt()).raw(token).long(bucket).data).copyOf(BYTES))

    fun tags(keys: YapperMeshKeys, contacts: List<YapperCard>, token: ByteArray, nowSeconds: Long): List<Bytes> {
        val bucket = bucket(nowSeconds)
        val real = contacts.shuffled().take(PADDED.last()).mapNotNull { card -> keys.pairKey(card)?.let { tag(it, keys.card.identityKey.raw, token, bucket) } }
        val count = PADDED.first { real.size <= it }
        return (real + List(count - real.size) { Bytes(SealedSync.randomBytes(BYTES)) }).shuffled()
    }

    fun matches(tags: Collection<Bytes>, keys: YapperMeshKeys, contacts: List<YapperCard>, token: ByteArray, nowSeconds: Long): List<YapperCard> {
        val heard = tags.toHashSet(); val now = bucket(nowSeconds)
        return contacts.filter { card -> keys.pairKey(card)?.let { key -> (now - 1..now + 1).any { tag(key, card.identityKey.raw, token, it) in heard } } == true }
    }

    fun ownDevices(keys: YapperMeshKeys, token: ByteArray, bucket: Long): Bytes = tag(keys.ownDevicesKey, ByteArray(0), token, bucket)
}

/**
 * The keys of this phone at work, for chats. It signs, agrees and derives, and hands no private key out.
 * Held only while Privacy Lock is off.
 */
internal class YapperMeshKeys(val card: YapperCard, val certificate: YapperDeviceCert, private val device: YapperDeviceKeys, private val root: YapperRoot) {
    init {
        if (!card.isOf(root) || certificate.deviceId != device.deviceId || certificate.signPublic != device.signPublic || certificate.boxPublic != device.boxPublic) fail(Why.NOT_AUTHENTIC)
    }

    val deviceId: Bytes get() = certificate.deviceId
    val ownDevicesKey: ByteArray by lazy { YapperId.derive(root.seed.raw, "own-devices") }
    private val pairs = HashMap<Bytes, ByteArray?>()

    /** Everything chats sign is for a purpose of its own: with this nobody can make a card, a certificate or a move. */
    private fun checked(purpose: String) = purpose.also { require(it.startsWith("mesh-")) }

    /** As this device. */
    fun sign(message: ByteArray, purpose: String): ByteArray = device.sign(message, checked(purpose))
    /** As this person, on whichever device. For the list of their devices, and nothing else. */
    fun signAsIdentity(message: ByteArray, purpose: String): ByteArray = root.sign(message, checked(purpose))
    fun agree(theirs: ByteArray): ByteArray? = device.agree(theirs)

    /** What only this person and the owner of [card] can work out. */
    fun pairKey(card: YapperCard): ByteArray? = synchronized(pairs) {
        pairs.getOrPut(card.discoveryKey) {
            val (first, second) = listOf(root.discoveryKey, card.discoveryKey).sorted()
            root.agreeToMeet(card.discoveryKey.raw)?.let { YapperId.derive(it, "contact-pair", first.raw + second.raw) }
        }
    }

    override fun toString() = "YapperMeshKeys(redacted)"
}

/** Whether something is so, for the last few it was asked of. Holds only hashes of them. */
internal class Checked {
    private val known = object : LinkedHashMap<Bytes, Boolean>(64, 0.75f, true) { override fun removeEldestEntry(eldest: Map.Entry<Bytes, Boolean>?) = size > 256 }
    fun isIt(what: ByteArray, find: () -> Boolean): Boolean {
        val key = Bytes(java.security.MessageDigest.getInstance("SHA-256").digest(what))
        synchronized(known) { known[key] }?.let { return it }
        return find().also { synchronized(known) { known[key] = it } }
    }
}
