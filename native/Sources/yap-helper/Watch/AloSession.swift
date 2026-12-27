import CryptoKit
import Foundation

/// One session with a watch: both sides show that they know the watch key, and from then on every frame is sealed.
///
/// In version 2 the keys of a session also come out of an exchange that both sides forget at once (X25519). Whoever
/// recorded the radio today and gets hold of the watch key tomorrow can then read nothing of it. That matters most on
/// a Mac, whose link to the watch has no encryption of its own.
struct AloSession {
    static let newest: UInt8 = 2

    enum Step: Equatable {
        case write(Data)
        /// The watch has shown that it is the user's. What comes with it is the first thing it said.
        case opened(AloWatchStatus)
        case message(AloMessage)
        case failed(AloAuthFailure)
    }

    private enum State {
        case idle
        case waitingForChallenge
        /// The keys are there. The watch has yet to say something with them.
        case waitingForStatus
        case open
        case over
    }

    let version: UInt8
    private let watchKey: AloWatchKey
    private let nonce: Data
    /// Only in version 2, and only until the keys are made.
    private var ephemeral: Curve25519.KeyAgreement.PrivateKey?
    private var state = State.idle
    private var toWatch = SymmetricKey(size: .bits128)
    private var fromWatch = SymmetricKey(size: .bits128)
    private var sent: [AloChannel: UInt32] = [:]
    private var heard: [AloChannel: UInt32] = [:]

    init(
        key: AloWatchKey, version: UInt8, nonce: Data = AloSession.random(16), ephemeral: Curve25519.KeyAgreement.PrivateKey = .init()
    ) {
        watchKey = key
        self.version = version
        self.nonce = nonce
        self.ephemeral = version >= 2 ? ephemeral : nil
    }

    static func random(_ count: Int) -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    var isOpen: Bool { if case .open = state { return true } else { return false } }

    // MARK: - Opening

    mutating func start() -> [Step] {
        state = .waitingForChallenge
        return [.write(AloClearFrame.make(.authHello, nonce + (ephemeral?.publicKey.rawRepresentation ?? Data()), version: version))]
    }

    private mutating func fail(_ reason: AloAuthFailure) -> [Step] {
        state = .over
        ephemeral = nil
        return [.failed(reason)]
    }

    private mutating func challenged(_ payload: Data) -> [Step] {
        let theirNonce = Data(payload.prefix(16)), proof = Data(payload.suffix(16))
        let secret: SymmetricKey, salt: Data, label: String
        if version >= 2 {
            guard payload.count == 64, let mine = ephemeral else { return fail(.wrongProof) }
            let theirKey = Data(payload.dropFirst(16).prefix(32))
            // Throws for the few keys that would lead to a secret that anybody knows.
            guard let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: theirKey),
                  let shared = try? mine.sharedSecretFromKeyAgreement(with: theirs) else { return fail(.wrongProof) }
            secret = SymmetricKey(data: shared.withUnsafeBytes { Data($0) } + watchKey.data)
            salt = aloHash("alo2 session", nonce, theirNonce, mine.publicKey.rawRepresentation, theirKey)
            label = "alo2"
            ephemeral = nil
        } else {
            guard payload.count == 32 else { return fail(.wrongProof) }
            (secret, salt, label) = (watchKey.key, nonce + theirNonce, "alo1")
        }
        func key(_ name: String, _ count: Int) -> SymmetricKey {
            HKDF<SHA256>.deriveKey(inputKeyMaterial: secret, salt: salt, info: Data("\(label) \(name)".utf8), outputByteCount: count)
        }
        let auth = key("auth", 32)
        // Before anything is shown to it: only the user's own watch can answer this.
        guard aloIsSame(proof, aloProof("watch", key: auth)) else { return fail(.wrongProof) }
        (toWatch, fromWatch) = (key("to watch", 16), key("from watch", 16))
        state = .waitingForStatus
        return [.write(AloClearFrame.make(.authProof, aloProof("host", key: auth), version: version))]
    }

    // MARK: - Frames

    /// A notification of the control characteristic. Anything that is not right is nothing at all.
    mutating func receive(_ frame: Data) -> [Step] {
        if let (theirVersion, op, payload) = AloClearFrame.read(frame) {
            switch (state, op) {
            case (.waitingForChallenge, .authChallenge) where theirVersion == version: return challenged(payload)
            case (.waitingForChallenge, .authFail), (.waitingForStatus, .authFail):
                return fail(payload.first.flatMap(AloAuthFailure.init) ?? .wrongProof)
            // In the clear, and so from anybody: an open session does not listen to it.
            default: return []
            }
        }
        guard let plain = open(frame, .control), let message = AloMessage(plain) else { return [] }
        switch state {
        case .waitingForStatus:
            guard case .status(let status) = message else { return [] }
            state = .open
            return [.opened(status)]
        case .open: return [.message(message)]
        default: return []
        }
    }

    /// A notification of the audio characteristic. Nil for anything that is not of this session.
    mutating func receive(audio frame: Data) -> Data? { isOpen ? open(frame, .audio) : nil }

    private static func nonce(_ direction: UInt8, _ channel: AloChannel, _ counter: UInt32) throws -> AES.GCM.Nonce {
        var data = Data([direction, channel.rawValue]) + Data(count: 6)
        data.little(counter)
        return try AES.GCM.Nonce(data: data)
    }

    private mutating func open(_ frame: Data, _ channel: AloChannel) -> Data? {
        let frame = Data(frame)
        guard frame.count > 22, frame[0] == version, frame[1] == 1 else { return nil }
        switch state {
        case .waitingForStatus, .open: break
        default: return nil
        }
        var reader = AloByteReader(Data(frame.dropFirst(2)))
        guard let counter = try? reader.little(UInt32.self), counter > heard[channel, default: 0],
              let nonce = try? Self.nonce(2, channel, counter),
              let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: Data(frame[6..<(frame.count - 16)]), tag: Data(frame.suffix(16))),
              let plain = try? AES.GCM.open(box, using: fromWatch, authenticating: Data(frame.prefix(6))) else { return nil }
        heard[channel] = counter
        return plain
    }

    /// Nil without an open session.
    mutating func seal(_ command: AloCommand) -> Data? {
        let channel = command.channel, counter = sent[channel, default: 0]
        // Never the same number twice under one key.
        guard isOpen, counter < .max else { return nil }
        sent[channel] = counter + 1
        var head = Data([version, 1])
        head.little(counter + 1)
        guard let nonce = try? Self.nonce(1, channel, counter + 1),
              let box = try? AES.GCM.seal(command.plain(in: version), using: toWatch, nonce: nonce, authenticating: head) else { return nil }
        return head + box.ciphertext + box.tag
    }

    mutating func close() {
        state = .over
        ephemeral = nil
        (toWatch, fromWatch) = (SymmetricKey(size: .bits128), SymmetricKey(size: .bits128))
    }
}
