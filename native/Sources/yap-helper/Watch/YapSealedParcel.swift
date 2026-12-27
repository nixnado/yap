import CryptoKit
import Foundation

// A small secret that this user's iPhone and Mac share, on its way between the two. `POST /v1/sync/watch-key`, asked by
// the iPhone.
//
// It goes like a Yapper ID does (`YapperHandoff`): only over a pairing that is held to encryption, and sealed once more
// from the lasting key of one device to that of the other, so that the pairing's token does not open it. Nobody is
// asked: pairing the two was the yes, and it opens nothing but the user's own watch. What is in it is not known here.
//
// The iPhone and the Mac have the same file, and a test on the Mac compares the two.

public enum YapSealedParcel {
    public static let path = "/v1/sync/watch-key"
    public static let maxBodyBytes = 16 * 1024
    static let nonceBytes = 16
    private static let suite = HPKE.Ciphersuite.Curve25519_SHA256_ChachaPoly

    public typealias PrivateKey = Curve25519.KeyAgreement.PrivateKey

    enum Failure: Error { case notAuthentic }

    enum Direction: UInt8, Sendable {
        case toMac = 1
        case toPhone = 2
    }

    struct Envelope: Codable, Equatable, Sendable {
        var encapsulatedKey: Data
        var ciphertext: Data
    }

    struct Request: Codable, Equatable, Sendable {
        /// New for every request, so that an old answer is not one to this.
        var nonce: Data
        var envelope: Envelope
        /// This iPhone is looking for its watch, which has room for one of the two. The Mac lets go of it.
        var wantsWatch: Bool?
    }

    struct Answer: Codable, Equatable, Sendable {
        var envelope: Envelope
    }

    /// Bound into the envelope: which way it goes, between which two devices, and for which request.
    private static func info(_ direction: Direction, phone: Data, mac: Data, nonce: Data) -> Data {
        Data("yap watch key 1".utf8) + Data([direction.rawValue]) + phone + mac + nonce
    }

    static func seal(_ parcel: Data, _ direction: Direction, from mine: PrivateKey, to theirs: Data, nonce: Data) throws -> Envelope {
        let own = mine.publicKey.rawRepresentation, isToMac = direction == .toMac
        var sender = try HPKE.Sender(
            recipientKey: Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs), ciphersuite: suite,
            info: info(direction, phone: isToMac ? own : theirs, mac: isToMac ? theirs : own, nonce: nonce), authenticatedBy: mine)
        return Envelope(encapsulatedKey: sender.encapsulatedKey, ciphertext: try sender.seal(parcel))
    }

    /// Throws unless the other device sealed it for this one, this way and for this request.
    static func open(_ envelope: Envelope, _ direction: Direction, with mine: PrivateKey, from theirs: Data, nonce: Data) throws -> Data {
        let own = mine.publicKey.rawRepresentation, isToMac = direction == .toMac
        guard nonce.count == nonceBytes, let sender = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirs),
              var recipient = try? HPKE.Recipient(
                privateKey: mine, ciphersuite: suite,
                info: info(direction, phone: isToMac ? theirs : own, mac: isToMac ? own : theirs, nonce: nonce),
                encapsulatedKey: envelope.encapsulatedKey, authenticatedBy: sender),
              let parcel = try? recipient.open(envelope.ciphertext) else { throw Failure.notAuthentic }
        return parcel
    }
}
