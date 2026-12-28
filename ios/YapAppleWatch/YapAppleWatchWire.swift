import Foundation

/// Shared WatchConnectivity wire protocol between the iPhone `alo` app (`Yap`) and `alo` for Apple Watch (`YapAppleWatch`).
///
/// Privacy Lock invariant:
/// - `YapAppleWatchState` defaults to `isPrivacyLocked = true` (fail-closed).
/// - Whenever `isPrivacyLocked` is true (or unreadable on iPhone), `scrubbedForPrivacyLock()` strips every moment,
///   catch-up summary, Makima answer, and alo ID display name before serialization.
/// - No transcripts, raw audio, or secrets are ever logged.
enum YapAppleWatchWire {
    static let statePayloadKey = "alo_watch_state_v1"
    static let commandPayloadKey = "alo_watch_cmd_v1"
    static let replyPayloadKey = "alo_watch_reply_v1"

    static let transferKindKey = "alo_watch_transfer_kind"
    static let transferStartedAtKey = "alo_watch_started_at"
    static let transferDurationKey = "alo_watch_duration"
    static let transferRequestIDKey = "alo_watch_request_id"

    enum AudioTransferKind: String, Codable, Sendable {
        case jot
        case makima
    }

    enum MotionState: String, Codable, Sendable {
        case unknown
        case still
        case walking
        case running
        case inTransit

        var label: String {
            switch self {
            case .unknown: return "Ready"
            case .still: return "Still"
            case .walking: return "Walking"
            case .running: return "Running"
            case .inTransit: return "In Transit"
            }
        }

        var symbolName: String {
            switch self {
            case .unknown: return "applewatch"
            case .still: return "figure.stand"
            case .walking: return "figure.walk"
            case .running: return "figure.run"
            case .inTransit: return "car.fill"
            }
        }
    }

    struct MomentPreview: Codable, Equatable, Identifiable, Sendable {
        let id: String
        let timeLabel: String
        let speaker: String?
        let snippet: String
        let isMarked: Bool
    }

    struct CatchUpPayload: Codable, Equatable, Sendable {
        let windowMinutes: Int
        let headline: String
        let bullets: [String]
        let generatedAt: TimeInterval
    }

    struct MakimaReplyPayload: Codable, Equatable, Sendable {
        let question: String
        let answer: String
        let by: String?
        let generatedAt: TimeInterval
    }

    struct State: Codable, Equatable, Sendable {
        var isPrivacyLocked: Bool
        var isGhostModeOn: Bool
        var isGhostPaused: Bool
        var isAmbientListening: Bool
        var isAmbientPaused: Bool
        var isMeetingRecording: Bool
        var isSpeakingCatchUp: Bool
        var todayMomentsCount: Int
        var todayMarksCount: Int
        var recentMoments: [MomentPreview]
        var latestCatchUp: CatchUpPayload?
        var latestMakimaReply: MakimaReplyPayload?
        var isMakimaThinking: Bool
        var aloDisplayName: String?
        var statusNote: String?
        var updatedAt: TimeInterval

        /// Fail-closed default used before the iPhone confirms unlock state.
        static var lockedDefault: State {
            State(
                isPrivacyLocked: true,
                isGhostModeOn: false,
                isGhostPaused: false,
                isAmbientListening: false,
                isAmbientPaused: false,
                isMeetingRecording: false,
                isSpeakingCatchUp: false,
                todayMomentsCount: 0,
                todayMarksCount: 0,
                recentMoments: [],
                latestCatchUp: nil,
                latestMakimaReply: nil,
                isMakimaThinking: false,
                aloDisplayName: nil,
                statusNote: nil,
                updatedAt: 0
            )
        }

        /// Enforces fail-closed scrubbing whenever Privacy Lock is engaged.
        func scrubbedForPrivacyLock() -> State {
            guard isPrivacyLocked else { return self }
            return State(
                isPrivacyLocked: true,
                isGhostModeOn: isGhostModeOn,
                isGhostPaused: isGhostPaused,
                isAmbientListening: false,
                isAmbientPaused: false,
                isMeetingRecording: false,
                isSpeakingCatchUp: false,
                todayMomentsCount: 0,
                todayMarksCount: 0,
                recentMoments: [],
                latestCatchUp: nil,
                latestMakimaReply: nil,
                isMakimaThinking: false,
                aloDisplayName: nil,
                statusNote: nil,
                updatedAt: updatedAt
            )
        }
    }

    enum Command: Codable, Equatable, Sendable {
        case requestState
        case mark(timestamp: TimeInterval)
        case strikeThat(seconds: TimeInterval, timestamp: TimeInterval)
        case toggleAmbient
        case toggleGhost
        case engagePrivacyLock
        case stopSpeaking
        case requestCatchUp(minutes: Int)
        case askMakima(question: String, requestID: String)
        case quickJotText(text: String, startedAt: TimeInterval, duration: TimeInterval)
        case sensorContext(motion: MotionState, batteryPercent: Int?, timestamp: TimeInterval)

        /// Whether this command is allowed to execute even while Privacy Lock is active.
        var allowedWhilePrivacyLocked: Bool {
            switch self {
            case .requestState, .engagePrivacyLock, .strikeThat, .stopSpeaking:
                return true
            case .mark, .toggleAmbient, .toggleGhost, .requestCatchUp, .askMakima, .quickJotText, .sensorContext:
                return false
            }
        }
    }

    struct Reply: Codable, Equatable, Sendable {
        let ok: Bool
        let feedback: String?
        let state: State?
    }

    static func encode<T: Encodable>(_ value: T) -> Data? {
        try? JSONEncoder().encode(value)
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }

    static func stateContextDictionary(_ state: State) -> [String: Any]? {
        let safe = state.scrubbedForPrivacyLock()
        guard let data = encode(safe) else { return nil }
        return [statePayloadKey: data]
    }

    static func decodeState(from dictionary: [String: Any]) -> State? {
        guard let data = dictionary[statePayloadKey] as? Data,
              let decoded = decode(State.self, from: data) else { return nil }
        return decoded.scrubbedForPrivacyLock()
    }

    static func commandDictionary(_ command: Command) -> [String: Any]? {
        guard let data = encode(command) else { return nil }
        return [commandPayloadKey: data]
    }

    static func decodeCommand(from dictionary: [String: Any]) -> Command? {
        guard let data = dictionary[commandPayloadKey] as? Data else { return nil }
        return decode(Command.self, from: data)
    }

    static func replyDictionary(_ reply: Reply) -> [String: Any]? {
        let safeReply = Reply(
            ok: reply.ok,
            feedback: reply.feedback,
            state: reply.state?.scrubbedForPrivacyLock()
        )
        guard let data = encode(safeReply) else { return nil }
        return [replyPayloadKey: data]
    }

    static func decodeReply(from dictionary: [String: Any]) -> Reply? {
        guard let data = dictionary[replyPayloadKey] as? Data,
              let decoded = decode(Reply.self, from: data) else { return nil }
        return Reply(
            ok: decoded.ok,
            feedback: decoded.feedback,
            state: decoded.state?.scrubbedForPrivacyLock()
        )
    }
}
