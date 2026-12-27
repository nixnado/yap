import Foundation

// What the camera has understood of the scene, and the three places it says so: the shape of the
// shutter, the caret beside it, and one short line.
//
// The shutter is a promise. Whatever it shows as it is pressed is what is done with the photo, so
// its shape is settled at the press (`YapCameraShutterLatch`) and nothing seen after that changes it.
// The user can always say otherwise before pressing (`YapCameraByHand`).
//
// Nothing here looks at a picture, and nothing here knows who anybody is.

// MARK: - What Was Seen

/// The scene as it is known right now. Everything is off until something has looked.
public struct YapCameraScene: Equatable, Sendable {
    /// Something there is to say that is about neither privacy, a payment, a page nor a room of the user's.
    /// In the order they come before one another.
    public enum Remark: Equatable, Sendable {
        /// The iPhone was turned round a room Yap does not know (`YapRoomSweepDetector`).
        case keepRoom
        /// "You stood here on 14 March" (`YapSameWindowPolicy`).
        case sameWindow(String)
        /// It is dark and the iPhone lies still (`YapDarkAndStillDetector`).
        case longExposure
        case wipeLens(String)

        fileprivate var rank: Int {
            switch self {
            case .keepRoom: return 0
            case .sameWindow: return 1
            case .longExposure: return 2
            case .wipeLens: return 3
            }
        }
    }

    /// Privacy Lock is on in the saved settings, or there is no telling. On until it is known.
    public var isPrivacyLocked: Bool
    /// Somebody nearby is in Ghost Mode, or this iPhone is. Never who, and never how many.
    public var isGhostNearby: Bool
    /// Ambient Listening is taking in what is said.
    public var isAmbientListening: Bool
    /// A page has held still in the picture.
    public var hasSettledPage: Bool
    /// The page has something on it that is nobody else's to see (`YapSensitivePaperPolicy`).
    public var hasSensitivePaper: Bool
    /// A code for a payment is in the picture.
    public var hasPaymentCode: Bool
    /// The name the user gave the Space this is, when it is one of theirs.
    public var knownRoom: String?
    public var remarks: [Remark]

    public init(
        isPrivacyLocked: Bool = true, isGhostNearby: Bool = false, isAmbientListening: Bool = false,
        hasSettledPage: Bool = false, hasSensitivePaper: Bool = false, hasPaymentCode: Bool = false,
        knownRoom: String? = nil, remarks: [Remark] = []
    ) {
        self.isPrivacyLocked = isPrivacyLocked
        self.isGhostNearby = isGhostNearby
        self.isAmbientListening = isAmbientListening
        self.hasSettledPage = hasSettledPage
        self.hasSensitivePaper = hasSensitivePaper
        self.hasPaymentCode = hasPaymentCode
        self.knownRoom = knownRoom
        self.remarks = remarks
    }
}

/// What the user has said about the next photo, over whatever the camera makes of it.
public struct YapCameraByHand: Equatable, Sendable {
    public enum Mode: String, CaseIterable, Sendable {
        /// The camera says what it is.
        case auto
        /// A photo, whatever is in it.
        case photo
        /// A page, also when no edge was found.
        case page

        public var title: String {
            switch self {
            case .auto: return "Auto"
            case .photo: return "Photo"
            case .page: return "Page"
            }
        }
    }

    /// Stays until it is changed or the camera is closed.
    public var mode: Mode
    /// This page is to be taken as it lies. For the one in the picture and no other.
    public var keepsPageAsItIs: Bool
    /// The line that said it would be locked was tapped. For the paper in the picture and no other.
    public var refusesLock: Bool

    public init(mode: Mode = .auto, keepsPageAsItIs: Bool = false, refusesLock: Bool = false) {
        self.mode = mode
        self.keepsPageAsItIs = keepsPageAsItIs
        self.refusesLock = refusesLock
    }

    /// Another paper, or none: what was said of the last one is not said of this one.
    public mutating func paperLeft() { self = YapCameraByHand(mode: mode) }

    fileprivate func wantsPage(_ hasSettledPage: Bool) -> Bool {
        switch mode {
        case .auto: return hasSettledPage && !keepsPageAsItIs
        case .photo: return false
        case .page: return true
        }
    }
}

// MARK: - What Is Shown

public enum YapCameraShutterShape: String, CaseIterable, Codable, Sendable {
    /// A photo.
    case circle
    /// A page, laid flat as it is taken.
    case sheet
    /// Something private: locked as it is taken.
    case closedLock
    /// Somebody nearby is in Ghost Mode: clips have no sound.
    case hollow

    public var flattensPage: Bool { self == .sheet }
    public var locksPhoto: Bool { self == .closedLock }

    /// For VoiceOver, which cannot see the shape.
    public var spoken: String {
        switch self {
        case .circle: return "Take Photo"
        case .sheet: return "Take Page"
        case .closedLock: return "Take Locked Photo"
        case .hollow: return "Take Photo. Clips are silent."
        }
    }
}

public enum YapCameraCaretState: String, CaseIterable, Sendable {
    /// Nothing is listening.
    case still
    /// Ambient hears what is said.
    case breathing
    /// Somebody nearby is in Ghost Mode, and nothing is heard.
    case hollow
}

/// The line beside the caret.
public struct YapCameraStatusLine: Equatable, Sendable {
    /// In the order they come before one another.
    public enum Topic: Int, Comparable, CaseIterable, Sendable {
        case privacy, payment, page, room, other

        public static func < (one: Topic, other: Topic) -> Bool { one.rawValue < other.rawValue }
    }

    /// What a tap on it does.
    public enum Tap: Equatable, Sendable {
        case refuseLock, takePageAsItIs, openRoom, keepRoom, startLongExposure
    }

    public let topic: Topic
    public let text: String
    public let tap: Tap?
    /// Held down, it shows the photo from before over the picture.
    public let showsEarlierPhoto: Bool

    public init(topic: Topic, text: String, tap: Tap? = nil, showsEarlierPhoto: Bool = false) {
        self.topic = topic
        self.text = text
        self.tap = tap
        self.showsEarlierPhoto = showsEarlierPhoto
    }
}

public struct YapCameraUnderstanding: Equatable, Sendable {
    public var shutter: YapCameraShutterShape
    public var caret: YapCameraCaretState
    /// `nil` when the scene has not earned one, which is most of the time.
    public var line: YapCameraStatusLine?

    public init(shutter: YapCameraShutterShape = .circle, caret: YapCameraCaretState = .still, line: YapCameraStatusLine? = nil) {
        self.shutter = shutter
        self.caret = caret
        self.line = line
    }

    public static let nothing = YapCameraUnderstanding()
}

// MARK: - Policy

public enum YapCameraUnderstandingPolicy {
    public static let sensitivePaper = "Looks private. Will be locked."
    public static let ghostNearby = "Clips are silent"
    public static let payment = "Payment code"
    public static let page = "Page. Will be flattened."
    public static let longExposure = "Dark and still. Long exposure?"

    /// A room's name is the user's own, and can be any length.
    static let roomNameLimit = 24

    /// Under Privacy Lock there is nothing: not that a page was seen, nor that anybody is near.
    public static func understanding(of scene: YapCameraScene, byHand: YapCameraByHand = YapCameraByHand()) -> YapCameraUnderstanding {
        guard !scene.isPrivacyLocked else { return .nothing }
        return YapCameraUnderstanding(shutter: shutter(for: scene, byHand), caret: caret(for: scene), line: line(for: scene, byHand))
    }

    /// The lock comes before everything, also before a mode set by hand: only a tap on its line takes it back.
    /// Ghost Mode comes before a page the camera found, which can be laid flat afterwards, and after one the
    /// user asked for. The caret says it in any case.
    private static func shutter(for scene: YapCameraScene, _ byHand: YapCameraByHand) -> YapCameraShutterShape {
        if scene.hasSensitivePaper, !byHand.refusesLock { return .closedLock }
        if byHand.mode == .page { return .sheet }
        if scene.isGhostNearby { return .hollow }
        return byHand.wantsPage(scene.hasSettledPage) ? .sheet : .circle
    }

    private static func caret(for scene: YapCameraScene) -> YapCameraCaretState {
        if scene.isGhostNearby { return .hollow }
        return scene.isAmbientListening ? .breathing : .still
    }

    private static func line(for scene: YapCameraScene, _ byHand: YapCameraByHand) -> YapCameraStatusLine? {
        if scene.hasSensitivePaper, !byHand.refusesLock {
            return YapCameraStatusLine(topic: .privacy, text: sensitivePaper, tap: .refuseLock)
        }
        if scene.isGhostNearby { return YapCameraStatusLine(topic: .privacy, text: ghostNearby) }
        if scene.hasPaymentCode { return YapCameraStatusLine(topic: .payment, text: payment) }
        if scene.hasSettledPage, byHand.mode == .auto, !byHand.keepsPageAsItIs {
            return YapCameraStatusLine(topic: .page, text: page, tap: .takePageAsItIs)
        }
        if let room = scene.knownRoom.flatMap(roomName) { return YapCameraStatusLine(topic: .room, text: room, tap: .openRoom) }
        switch scene.remarks.min(by: { $0.rank < $1.rank }) {
        case .keepRoom: return YapCameraStatusLine(topic: .other, text: YapRoomSweepDetector.title, tap: .keepRoom)
        case .sameWindow(let text): return YapCameraStatusLine(topic: .other, text: text, showsEarlierPhoto: true)
        case .longExposure: return YapCameraStatusLine(topic: .other, text: longExposure, tap: .startLongExposure)
        case .wipeLens(let text): return YapCameraStatusLine(topic: .other, text: text)
        case nil: return nil
        }
    }

    private static func roomName(_ name: String) -> String? {
        let name = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty else { return nil }
        return name.count <= roomNameLimit ? name : name.prefix(roomNameLimit - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// What the shutter did not do is offered afterwards, in the pill: a page that was taken as an ordinary
    /// photo can still be laid flat, and one that was can have another.
    public enum PageOffer: String, Equatable, Sendable {
        case addPage = "Add Page"
        case layFlat = "Lay Flat"
    }

    public static func pageOffer(shutter: YapCameraShutterShape, wasFlattened: Bool, sawPage: Bool) -> PageOffer? {
        if shutter == .closedLock { return nil }
        return wasFlattened ? .addPage : sawPage ? .layFlat : nil
    }
}

// MARK: - The Press

/// Holds the shutter's shape still while it is down, and says when a new one is worth a tick.
public struct YapCameraShutterLatch: Equatable, Sendable {
    public private(set) var shape: YapCameraShutterShape = .circle
    public private(set) var isPressed = false
    /// What it would be by now, for when the finger is up.
    private var waiting: YapCameraShutterShape?

    public init() {}

    /// Returns whether the shape on the screen changed: one soft tick. Never in the middle of a press.
    public mutating func see(_ next: YapCameraShutterShape) -> Bool {
        guard !isPressed else {
            waiting = next
            return false
        }
        guard next != shape else { return false }
        shape = next
        return true
    }

    /// The finger is down. What is returned is what the photo gets.
    @discardableResult
    public mutating func press() -> YapCameraShutterShape {
        isPressed = true
        return shape
    }

    /// The finger is up, or was taken away. Returns whether the shape changes now.
    public mutating func release() -> Bool {
        guard isPressed else { return false }
        isPressed = false
        guard let next = waiting else { return false }
        waiting = nil
        return see(next)
    }

    /// Privacy Lock came on, or the camera is gone.
    public mutating func reset() { self = YapCameraShutterLatch() }
}

// MARK: - A Finger on the Picture

/// What one finger on the viewfinder means. Up or down at once is the exposure; a tap puts the focus there; held
/// still it reads what is in the picture; and held and then moved it turns the focus by hand.
public struct YapViewfinderTouch: Equatable, Sendable {
    public enum Meaning: Equatable, Sendable {
        case nothing
        case exposure
        case manualFocus
        case reading
    }

    /// How long a finger rests before it is held, and before what is under it is read.
    public static let holdDelay: TimeInterval = 0.35
    public static let readDelay: TimeInterval = 0.75
    /// How far a finger that lies still may wander.
    public static let slack = 12.0
    /// From one end of the focus to the other, in points.
    public static let focusTravel = 320.0

    public private(set) var meaning = Meaning.nothing
    private var downAt: TimeInterval?

    public init() {}

    public mutating func began(at time: TimeInterval) {
        meaning = .nothing
        downAt = time
    }

    /// Returns whether what it means has just been settled. Once it is, it stays that until the finger is up.
    public mutating func moved(x: Double, y: Double, at time: TimeInterval) -> Bool {
        guard let downAt, meaning == .nothing else { return false }
        let isHeld = time - downAt >= Self.holdDelay
        guard (x * x + y * y).squareRoot() > Self.slack else {
            guard time - downAt >= Self.readDelay else { return false }
            meaning = .reading
            return true
        }
        if isHeld { meaning = .manualFocus } else if abs(y) > abs(x) * 1.4 { meaning = .exposure } else { return false }
        return true
    }

    /// The finger is up. Returns whether it was a tap.
    public mutating func ended(x: Double, y: Double, at time: TimeInterval) -> Bool {
        defer { downAt = nil }
        guard let downAt, meaning == .nothing else { return false }
        return time - downAt < Self.holdDelay && (x * x + y * y).squareRoot() <= Self.slack
    }

    /// Where the lens goes for a finger that moved this far sideways.
    public static func focus(from start: Double, moved x: Double) -> Double { min(1, max(0, start + x / focusTravel)) }
}

/// Two fingers that go on closing past the widest lens close two bars over the picture, into the shape of two
/// frames of film side by side. Spread again, they open to whatever shape there was.
public struct YapPinchMatte: Equatable, Sendable {
    static let closesAt = 0.74
    static let opensAt = 1.18

    private var before: YapCameraAspectRatio?
    private var hasTurned = false

    public init() {}

    public mutating func began() { hasTurned = false }

    /// - Parameters:
    ///   - wanted: the zoom the fingers ask for, which can be wider than there is.
    ///   - widest: the widest there is.
    /// Returns the shape to change to. Once in a pinch.
    public mutating func pinched(to wanted: Double, widest: Double, ratio: YapCameraAspectRatio) -> YapCameraAspectRatio? {
        guard !hasTurned, wanted.isFinite, widest > 0 else { return nil }
        if ratio != .panorama, wanted <= widest * Self.closesAt {
            (before, hasTurned) = (ratio, true)
            return .panorama
        }
        if ratio == .panorama, let before, wanted >= widest * Self.opensAt {
            (self.before, hasTurned) = (nil, true)
            return before
        }
        return nil
    }
}
