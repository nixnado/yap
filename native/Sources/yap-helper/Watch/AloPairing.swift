import CryptoKit
import Foundation
#if canImport(YapCore)
import YapCore
#endif

/// What a user's devices and their watch both know. Whoever has it is the user, as far as the watch can tell. In the
/// Keychain and nowhere else: it cannot be printed, and it has no way into a file but `AloWatchKeyStore`.
public struct AloWatchKey: Equatable, Sendable, YapperSecret {
    static let size = 32
    let data: Data

    init?(_ data: Data) {
        guard data.count == Self.size else { return nil }
        self.data = Data(data)
    }

    var key: SymmetricKey { SymmetricKey(data: data) }

    /// Which key this is, for two devices to compare. Says nothing about the key itself.
    var fingerprint: Data { Data(HMAC<SHA256>.authenticationCode(for: Data("alo key id".utf8), using: key).prefix(8)) }
}

/// The parts of frames that are in the clear: pairing, and opening a session.
enum AloClearFrame {
    static func make(_ op: AloOp, _ payload: Data = Data(), version: UInt8 = 1) -> Data { Data([version, 0, op.rawValue]) + payload }

    static func read(_ frame: Data) -> (version: UInt8, op: AloOp, payload: Data)? {
        let head = [UInt8](frame.prefix(3))
        guard head.count == 3, head[1] == 0, let op = AloOp(rawValue: head[2]) else { return nil }
        return (head[0], op, Data(frame.dropFirst(3)))
    }
}

func aloHash(_ label: String, _ parts: Data...) -> Data { Data(SHA256.hash(data: parts.reduce(Data(label.utf8), +))) }

func aloProof(_ label: String, _ transcript: Data = Data(), key: SymmetricKey) -> Data {
    Data(HMAC<SHA256>.authenticationCode(for: Data(label.utf8) + transcript, using: key).prefix(16))
}

/// Is as slow for a proof that is nearly right as for one that is not.
func aloIsSame(_ a: Data, _ b: Data) -> Bool {
    // With the brackets: Swift reads `|` and `^` from left to right, and a later byte could then hide an earlier one.
    a.count == b.count && zip(a, b).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
}

/// Makes a watch key with a watch, with the same six digits on both. Once for a user, and only from the device the
/// watch is paired with.
struct AloPairing {
    enum Step: Equatable {
        case write(Data)
        /// To be compared with the watch, on which the wearer then taps.
        case code(String)
        /// Checked by both. Only now it may be kept.
        case paired(AloWatchKey)
        case failed(AloPairFailure)
    }

    private enum State {
        case starting
        case waitingForKey
        case waitingForReveal(watch: Data, commitment: Data)
        case waitingForWearer(shared: SharedSecret, transcript: Data)
        case waitingForDone(key: AloWatchKey, transcript: Data)
        case over
    }

    private let mine: P256.KeyAgreement.PrivateKey
    private let nonce: Data
    private var state = State.starting

    init(mine: P256.KeyAgreement.PrivateKey = .init(), nonce: Data = AloSession.random(16)) {
        self.mine = mine
        self.nonce = nonce
    }

    mutating func start() -> [Step] {
        state = .waitingForKey
        return [.write(AloClearFrame.make(.pairStart, mine.publicKey.rawRepresentation))]
    }

    mutating func cancel() -> [Step] { end(.declined) }

    private mutating func end(_ reason: AloPairFailure) -> [Step] {
        if case .over = state { return [] }
        state = .over
        return [.write(AloClearFrame.make(.pairAbort, Data([reason.rawValue]))), .failed(reason)]
    }

    mutating func receive(_ op: AloOp, _ payload: Data) -> [Step] {
        if op == .pairAbort {
            if case .over = state { return [] }
            state = .over
            return [.failed(payload.first.flatMap(AloPairFailure.init) ?? .failed)]
        }
        let own = mine.publicKey.rawRepresentation
        switch (state, op) {
        case (.waitingForKey, .pairKey) where payload.count == 96:
            state = .waitingForReveal(watch: Data(payload.prefix(64)), commitment: Data(payload.suffix(32)))
            return [.write(AloClearFrame.make(.pairReveal, nonce))]
        case (.waitingForReveal(let watch, let commitment), .pairReveal) where payload.count == 16:
            // Before any code is shown: a watch that could still choose its number could choose the code.
            guard aloIsSame(aloHash("alo1 commit", watch, own, payload), commitment),
                  let theirs = try? P256.KeyAgreement.PublicKey(rawRepresentation: watch),
                  let shared = try? mine.sharedSecretFromKeyAgreement(with: theirs) else { return end(.mismatch) }
            let transcript = aloHash("alo1 pair", own, watch, nonce, payload)
            state = .waitingForWearer(shared: shared, transcript: transcript)
            let number = aloHash("alo1 code", transcript).prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } % 1_000_000
            return [.code(String(format: "%06d", number))]
        case (.waitingForWearer(let shared, let transcript), .pairConfirm):
            let confirm = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript, sharedInfo: Data("alo1 confirm".utf8), outputByteCount: 32)
            let secret = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: transcript, sharedInfo: Data("alo1 key".utf8), outputByteCount: 32)
            guard aloIsSame(payload, aloProof("watch", transcript, key: confirm)), let key = AloWatchKey(secret.withUnsafeBytes { Data($0) })
            else { return end(.mismatch) }
            state = .waitingForDone(key: key, transcript: transcript)
            return [.write(AloClearFrame.make(.pairFinish, aloProof("host", transcript, key: confirm)))]
        case (.waitingForDone(let key, let transcript), .pairDone):
            guard aloIsSame(payload, aloProof("alo1 done", transcript, key: key.key)) else { return end(.mismatch) }
            state = .over
            return [.paired(key)]
        case (.over, _): return []
        default: return end(.mismatch)
        }
    }
}
