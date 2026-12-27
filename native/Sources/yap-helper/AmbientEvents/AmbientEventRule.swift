import CryptoKit
import Foundation

// Ambient Events: "tell me when Pooja talks about chocolates". The files of this folder are the same
// on the iPhone (`ios/YapCore/Sources/YapCore/AmbientEvents`) and on the Mac
// (`native/Sources/yap-helper/AmbientEvents`). A test holds them to each other, byte for byte.

/// One thing to watch for, as it is saved.
///
/// Who speaks is only ever told by voice (`Speaker.voiceprintId`), never by a language model. A rule
/// somebody else wrote does nothing until the user approves it, and changing anything in it after
/// that takes the approval away (`AmbientEventSealer`).
public struct AmbientEventRule: Codable, Equatable, Identifiable, Sendable {
    public static let currentSchemaVersion = 1
    public static let maxTerms = 48
    public static let maxTermLength = 60
    public static let maxSourceLength = 280
    /// Under this, two different voices begin to pass for one.
    public static let minSpeakerCosine = 0.5

    public enum Kind: String, Codable, CaseIterable, Sendable {
        case name, topic, sound
    }

    public struct Speaker: Codable, Equatable, Sendable {
        public var voiceprintId: String
        public var minCosine: Double
        /// For showing the rule only. Nothing is matched by it.
        public var name: String?

        public init(voiceprintId: String, minCosine: Double, name: String? = nil) {
            self.voiceprintId = voiceprintId
            self.minCosine = minCosine
            self.name = name
        }
    }

    /// Close in meaning also opens the second look, without one of the words.
    public struct Meaning: Codable, Equatable, Sendable {
        public var minCosine: Double
        public init(minCosine: Double) { self.minCosine = minCosine }
    }

    public struct Sound: Codable, Equatable, Sendable {
        /// The recorded example (`AmbientSoundTemplate.id`). It is made from the example itself, so a
        /// rule cannot be pointed at another sound under the same name. Nil: by `cedClassHints` alone.
        public var templateID: String?
        /// AudioSet labels, as CED-Tiny spells them.
        public var cedClassHints: [String]
        public var spectralFingerprint: [Float]
        public var minCosine: Double
        /// 0…1, as found when it was recorded.
        public var reliabilityScore: Double

        public init(
            templateID: String? = nil, cedClassHints: [String] = [], spectralFingerprint: [Float] = [],
            minCosine: Double = 0.8, reliabilityScore: Double = 0
        ) {
            self.templateID = templateID
            self.cedClassHints = cedClassHints
            self.spectralFingerprint = spectralFingerprint
            self.minCosine = minCosine
            self.reliabilityScore = reliabilityScore
        }
    }

    public struct When: Codable, Equatable, Sendable {
        /// Only with headphones on, only without, or nil for either.
        public var headphones: Bool?
        public init(headphones: Bool? = nil) { self.headphones = headphones }
    }

    /// A yes or no question for a model on this device, asked once the words matched. Of a sound it is
    /// asked with the recording, of a model that can hear.
    public struct Verify: Codable, Equatable, Sendable {
        /// What becomes of it when the model will not or cannot answer.
        public enum OnRefusal: String, Codable, CaseIterable, Sendable {
            /// Shown to the user as a maybe. No hook runs and no agent wakes.
            case tentative
            case ignore
        }

        public var question: String
        public var onRefusal: OnRefusal

        public init(question: String, onRefusal: OnRefusal = .tentative) {
            self.question = question
            self.onRefusal = onRefusal
        }
    }

    public enum Action: String, Codable, CaseIterable, Sendable {
        case notify
        case agentWake = "agent_wake"
        case airpodsWhisper = "airpods_whisper"
        case hook
        case bookmarkMoment = "bookmark_moment"
        /// A quiet banner that may come before the second look is over.
        case liveActivityBanner = "live_activity_banner"

        /// It leaves Yap, for a program that may act on it: only ever for something confirmed.
        public var isExternal: Bool { self == .agentWake || self == .hook }

        public var label: String {
            switch self {
            case .notify: return "notify"
            case .agentWake: return "wake agent"
            case .airpodsWhisper: return "whisper"
            case .hook: return "run hook"
            case .bookmarkMoment: return "bookmark"
            case .liveActivityBanner: return "banner"
            }
        }
    }

    public struct Privacy: Codable, Equatable, Sendable {
        /// What was said may be in the event. Off unless the user says so.
        public var includeText: Bool
        public init(includeText: Bool = false) { self.includeText = includeText }
    }

    public enum ApprovalState: String, Codable, Sendable {
        case pending, approved, rejected
    }

    public var schemaVersion: Int
    public var id: String
    /// The line the user or an agent wrote.
    public var source: String
    public var kind: Kind
    public var speaker: Speaker?
    public var words: [String]
    public var phrases: [String]
    public var meaning: Meaning?
    public var sound: Sound?
    public var when: When
    public var verify: Verify?
    public var actions: [Action]
    public var cooldownSeconds: Double
    public var expiresAt: Date?
    public var privacy: Privacy
    /// "user", "cli", or the name an agent gave itself.
    public var createdBy: String
    public var createdAt: Date
    public var approvalState: ApprovalState
    /// Over every other field. Nil until approved.
    public var seal: String?

    public init(
        id: String = AmbientEventRule.makeID(), source: String, kind: Kind, speaker: Speaker? = nil, words: [String] = [],
        phrases: [String] = [], meaning: Meaning? = nil, sound: Sound? = nil, when: When = When(), verify: Verify? = nil,
        actions: [Action] = [.notify], cooldownSeconds: Double = 60, expiresAt: Date? = nil, privacy: Privacy = Privacy(),
        createdBy: String = "user", createdAt: Date = Date(), approvalState: ApprovalState = .pending, seal: String? = nil
    ) {
        schemaVersion = Self.currentSchemaVersion
        self.id = id
        self.source = source
        self.kind = kind
        self.speaker = speaker
        self.words = words
        self.phrases = phrases
        self.meaning = meaning
        self.sound = sound
        self.when = when
        self.verify = verify
        self.actions = actions
        self.cooldownSeconds = cooldownSeconds
        self.expiresAt = expiresAt.map(Self.wholeSeconds)
        self.privacy = privacy
        self.createdBy = createdBy
        self.createdAt = Self.wholeSeconds(createdAt)
        self.approvalState = approvalState
        self.seal = seal
    }

    /// Says nothing about the rule: it is in events that go out under Privacy Lock.
    public static func makeID() -> String {
        "ev-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(8)
    }

    /// Dates are saved to the second, and what is sealed has to read back the same.
    private static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded(.down))
    }

    // MARK: Reading

    /// Everything but the seal has to be there and known: leaving out what is not understood would
    /// change what was approved.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        id = try c.decode(String.self, forKey: .id)
        source = try c.decode(String.self, forKey: .source)
        kind = try c.decode(Kind.self, forKey: .kind)
        speaker = try c.decodeIfPresent(Speaker.self, forKey: .speaker)
        words = try c.decodeIfPresent([String].self, forKey: .words) ?? []
        phrases = try c.decodeIfPresent([String].self, forKey: .phrases) ?? []
        meaning = try c.decodeIfPresent(Meaning.self, forKey: .meaning)
        sound = try c.decodeIfPresent(Sound.self, forKey: .sound)
        when = try c.decodeIfPresent(When.self, forKey: .when) ?? When()
        verify = try c.decodeIfPresent(Verify.self, forKey: .verify)
        actions = try c.decode([Action].self, forKey: .actions)
        cooldownSeconds = try c.decode(Double.self, forKey: .cooldownSeconds)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        privacy = try c.decodeIfPresent(Privacy.self, forKey: .privacy) ?? Privacy()
        createdBy = try c.decode(String.self, forKey: .createdBy)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        approvalState = try c.decodeIfPresent(ApprovalState.self, forKey: .approvalState) ?? .pending
        seal = try c.decodeIfPresent(String.self, forKey: .seal)
        if let problem = problem {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: problem))
        }
    }

    public static func encoder(pretty: Bool = false) -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = pretty ? [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted] : [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func isValidID(_ raw: String) -> Bool {
        (1...64).contains(raw.count)
            && raw.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
    }

    /// Why it cannot be used, in words for whoever wrote it. Nil when it can.
    public var problem: String? {
        guard schemaVersion == Self.currentSchemaVersion else { return "schemaVersion \(schemaVersion) is not one this Yap knows" }
        guard Self.isValidID(id) else { return "the id must be letters, digits, '-' or '_'" }
        guard !source.isEmpty, source.count <= Self.maxSourceLength else { return "the line is empty or too long" }
        let terms = words + phrases
        guard terms.count <= Self.maxTerms else { return "at most \(Self.maxTerms) words" }
        guard terms.allSatisfy({ (1...Self.maxTermLength).contains($0.count) && !AmbientEventText.tokens($0).isEmpty }) else {
            return "a word is empty or too long"
        }
        guard cooldownSeconds.isFinite, (0...604_800).contains(cooldownSeconds) else { return "the cooldown must be 0 seconds to a week" }
        guard !actions.isEmpty, Set(actions).count == actions.count else { return "it needs an action, each only once" }
        if let speaker {
            guard !speaker.voiceprintId.isEmpty else { return "it is not known whose voice is meant" }
            guard speaker.minCosine.isFinite, (Self.minSpeakerCosine...1).contains(speaker.minCosine) else {
                return "a voice has to match \(Self.minSpeakerCosine) to 1"
            }
        }
        if let meaning {
            guard meaning.minCosine.isFinite, (0...1).contains(meaning.minCosine) else { return "meaning has to match 0 to 1" }
            guard verify != nil else { return "matching by meaning needs a question to check it with" }
        }
        if let verify { guard (1...400).contains(verify.question.count) else { return "the question is empty or too long" } }
        switch kind {
        case .name, .topic:
            guard sound == nil else { return "only a sound rule has a sound" }
            // "When Pooja speaks" has no word, and needs none.
            guard !terms.isEmpty || (kind == .topic && speaker != nil) else { return "there is no word to listen for" }
        case .sound:
            guard let sound else { return "there is no sound to listen for" }
            guard sound.templateID != nil || !sound.cedClassHints.isEmpty else { return "there is no sound to listen for" }
            guard sound.minCosine.isFinite, (0.1...1).contains(sound.minCosine), sound.reliabilityScore.isFinite else {
                return "a sound has to match 0.1 to 1"
            }
            guard speaker == nil, terms.isEmpty, meaning == nil else { return "a sound has no speaker and no words" }
            guard !actions.contains(.bookmarkMoment) else { return "a bookmark marks what was said, so it doesn’t go with a sound" }
        }
        return nil
    }

    public func isExpired(at now: Date) -> Bool { expiresAt.map { $0 <= now } ?? false }

    // MARK: Showing

    /// "Pooja · chocolate, cocoa, Lindt… · notify"
    public func summary(maxTerms: Int = 3) -> String {
        var parts: [String] = []
        if let speaker { parts.append(speaker.name ?? "One voice") }
        switch kind {
        case .name:
            parts.append("says " + (words + phrases).prefix(maxTerms).joined(separator: ", "))
        case .topic:
            let terms = words + phrases
            parts.append(terms.isEmpty ? "anything" : terms.prefix(maxTerms).joined(separator: ", ") + (terms.count > maxTerms ? "…" : ""))
        case .sound:
            let hints = sound?.cedClassHints ?? []
            parts.append(sound?.templateID != nil ? "your recorded sound" : hints.prefix(maxTerms).joined(separator: ", ").lowercased())
        }
        if let on = when.headphones { parts.append(on ? "headphones on" : "headphones off") }
        parts.append(actions.map(\.label).joined(separator: ", "))
        return parts.joined(separator: " · ")
    }

    /// Both lists in one line, for a text field.
    public var termsLine: String { (words + phrases).joined(separator: ", ") }

    /// Takes over what the user made of `termsLine`.
    public mutating func setTerms(_ line: String) {
        let terms = AmbientEventText.terms(line)
        words = terms.filter { AmbientEventText.tokens($0).count == 1 }
        phrases = terms.filter { AmbientEventText.tokens($0).count > 1 }
    }
}

// MARK: - Approval

/// The key an approval is made with. It is this device's own and in its Keychain.
public protocol AmbientEventKeyProviding: Sendable {
    func ambientEventKey() throws -> SymmetricKey
}

public struct AmbientEventFixedKey: AmbientEventKeyProviding {
    private let key: SymmetricKey
    public init(_ key: SymmetricKey = SymmetricKey(size: .bits256)) { self.key = key }
    public func ambientEventKey() throws -> SymmetricKey { key }
}

public enum AmbientEventApproval: String, Codable, Equatable, Sendable {
    case approved, pending, rejected
    /// It was approved, and is not what was approved any more. Never runs.
    case changed
}

/// Approves a rule by sealing all of it, so that no script can change what the user said yes to.
public struct AmbientEventSealer: Sendable {
    /// The Mac seals its hooks with the same key: neither seal is ever good for the other.
    private static let domain = Data("yap.ambient-event.v1\n".utf8)
    private let keys: any AmbientEventKeyProviding

    public init(keys: any AmbientEventKeyProviding) { self.keys = keys }

    private func signed(_ rule: AmbientEventRule) throws -> Data {
        var bare = rule
        bare.seal = nil
        return Self.domain + (try AmbientEventRule.encoder().encode(bare))
    }

    public func approved(_ rule: AmbientEventRule) throws -> AmbientEventRule {
        var rule = rule
        rule.approvalState = .approved
        let mac = HMAC<SHA256>.authenticationCode(for: try signed(rule), using: try keys.ambientEventKey())
        rule.seal = mac.map { String(format: "%02x", $0) }.joined()
        return rule
    }

    /// Not being able to tell is not an approval.
    public func approval(of rule: AmbientEventRule) -> AmbientEventApproval {
        switch rule.approvalState {
        case .rejected: return .rejected
        case .pending: return .pending
        case .approved: break
        }
        guard let seal = rule.seal.flatMap(Self.bytes), let data = try? signed(rule), let key = try? keys.ambientEventKey(),
              HMAC<SHA256>.isValidAuthenticationCode(seal, authenticating: data, using: key) else { return .changed }
        return .approved
    }

    private static func bytes(_ hex: String) -> Data? {
        let digits = Array(hex.utf8)
        guard digits.count == 64 else { return nil }
        var out = Data(capacity: 32)
        for index in stride(from: 0, to: digits.count, by: 2) {
            guard let byte = UInt8(String(decoding: digits[index...(index + 1)], as: UTF8.self), radix: 16) else { return nil }
            out.append(byte)
        }
        return out
    }
}
