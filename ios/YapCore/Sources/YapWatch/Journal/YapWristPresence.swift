import Foundation
import YapCore

/// Whether the wearer of the watch is where this iPhone is.
///
/// An iPhone that lies on a desk goes on listening after its owner has left the room, to people who never agreed to
/// it. The watch is on the owner's wrist, so it knows better. When the two disagree, or nobody can tell, the iPhone
/// stops listening: a gap in one's own journal is better than somebody else's words in it.
///
/// Without a watch, or with one that was not on a wrist to begin with, this says nothing and changes nothing.
public struct YapWristPresence: Equatable, Sendable {
    public enum Phone: Equatable, Sendable {
        /// It lies somewhere.
        case still
        /// It is being carried.
        case moving
        case unknown
    }

    /// How strong the watch is heard, in dBm. Weaker than `far` is another room; from `near` on it is this one. What
    /// is in between changes nothing, or a hand in front of the watch would.
    static let far = -88.0
    static let near = -78.0
    /// How long the signal has to be weak. Less when the wearer walks.
    static let patience: TimeInterval = 20
    static let patienceWalking: TimeInterval = 8
    /// A link that is lost for a moment is made again.
    static let grace: TimeInterval = 10
    static let graceWalking: TimeInterval = 4
    /// Two readings in a row before the wearer is taken to be back.
    static let returns = 2

    /// The watch was heard from while it was on a wrist, in this session of Ambient Listening.
    public private(set) var isArmed = false
    public private(set) var isAway = false
    /// From when on nobody can say that the wearer was still here. What was heard since goes with it.
    public private(set) var leftAt: Date?

    private var isConnected = false
    private var body: YapWatchBody?
    private var phone = Phone.unknown
    private var strength: Double?
    private var weakSince: Date?
    private var goneSince: Date?
    private var goodReadings = 0

    public init() {}

    private var isWalking: Bool { body == .walking || body == nil }

    // MARK: What is known

    /// Ambient Listening begins or ends. Each time is judged anew.
    public mutating func restart() {
        let known = (isConnected, body, phone)
        self = YapWristPresence()
        (isConnected, body, phone) = known
        arm()
    }

    private mutating func arm() { if isConnected, body?.isWorn == true { isArmed = true } }

    /// Where the watch is says nothing about anybody while it is on a table.
    private mutating func disarm() { (isArmed, isAway, leftAt, weakSince, goneSince, goodReadings) = (false, false, nil, nil, nil, 0) }

    public mutating func connected(at now: Date) {
        isConnected = true
        goneSince = nil
        // Being linked is not being near: that is for the next readings to say.
        (strength, weakSince, goodReadings) = (nil, nil, 0)
        arm()
    }

    public mutating func disconnected(at now: Date) {
        guard isConnected else { return }
        isConnected = false
        (strength, weakSince, goodReadings) = (nil, nil, 0)
        // Taken off, or put on its charger, and then switched off or out of reach.
        if body.map({ !$0.isWorn }) ?? false { return disarm() }
        goneSince = now
        decide(at: now)
    }

    public mutating func note(body next: YapWatchBody, at now: Date) {
        body = next
        // A watch that lies somewhere cannot say where its owner went. One that was away is not back by being taken
        // off: only somebody who is here can say so.
        if next == .offWrist || next == .onCharger {
            if !isAway { disarm() }
            return
        }
        arm()
        decide(at: now)
    }

    public mutating func note(phone next: Phone, at now: Date) {
        phone = next
        decide(at: now)
    }

    public mutating func note(strength reading: Double, at now: Date) {
        // 127 is how Core Bluetooth says that it does not know.
        guard isConnected, reading.isFinite, reading < 0 else { return }
        // Smoothed: one reading alone is off by ten at times.
        let smooth = strength.map { $0 * 0.6 + reading * 0.4 } ?? reading
        strength = smooth
        if smooth <= Self.far { if weakSince == nil { weakSince = now } } else { weakSince = nil }
        goodReadings = smooth >= Self.near ? goodReadings + 1 : 0
        if isAway, goodReadings >= Self.returns { (isAway, leftAt) = (false, nil) }
        decide(at: now)
    }

    /// Somebody unlocked this iPhone, or pressed a button in Yap: its owner is here, whatever the watch says.
    public mutating func ownerIsHere(at now: Date) {
        (isAway, leftAt) = (false, nil)
        weakSince = nil
        // Not armed again before the watch is heard from.
        if !isConnected { disarm() }
    }

    /// When `tick` has something to decide.
    public var nextDeadline: Date? {
        guard isArmed, !isAway, phone != .moving else { return nil }
        if let goneSince { return goneSince.addingTimeInterval(isWalking ? Self.graceWalking : Self.grace) }
        return weakSince?.addingTimeInterval(isWalking ? Self.patienceWalking : Self.patience)
    }

    public mutating func tick(at now: Date) { decide(at: now) }

    private mutating func decide(at now: Date) {
        guard isArmed, !isAway else { return }
        // Carried by whoever wears the watch, most likely: then it is only the link that is bad. An iPhone that does
        // not know whether it is being carried is taken to lie there.
        guard phone != .moving else {
            if goneSince != nil { goneSince = now }
            if weakSince != nil { weakSince = now }
            return
        }
        guard let deadline = nextDeadline, now >= deadline else { return }
        isAway = true
        leftAt = goneSince ?? weakSince
        goodReadings = 0
    }
}

/// Whether an iPhone lies somewhere or is being carried, from the direction of gravity alone. One in the pocket of
/// somebody who sits still counts as lying: the watch on their wrist is then near.
public struct YapStillness: Equatable, Sendable {
    /// Turned by more than about five degrees.
    static let turn = 0.996
    static let settles: TimeInterval = 4

    private var rest: (x: Double, y: Double, z: Double)?
    private var since: TimeInterval = 0

    public init() {}

    public static func == (a: YapStillness, b: YapStillness) -> Bool {
        a.since == b.since && a.rest?.x == b.rest?.x && a.rest?.y == b.rest?.y && a.rest?.z == b.rest?.z
    }

    /// - Parameter uptime: in seconds, of the reading.
    public mutating func note(x: Double, y: Double, z: Double, uptime: TimeInterval) -> YapWristPresence.Phone {
        let length = (x * x + y * y + z * z).squareRoot()
        guard length.isFinite, length > 0.5, length < 1.5 else {
            rest = nil
            return .moving
        }
        let now = (x: x / length, y: y / length, z: z / length)
        guard let rest, now.x * rest.x + now.y * rest.y + now.z * rest.z >= Self.turn else {
            let isFirst = self.rest == nil
            (self.rest, since) = (now, uptime)
            return isFirst ? .unknown : .moving
        }
        return uptime - since >= Self.settles ? .still : .unknown
    }
}
