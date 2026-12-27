import Foundation

/// The Pebble Protocol over Bluetooth LE (PPoGATT), the phone's side of it: a stream of bytes cut into numbered
/// packets, sent in a window and acknowledged. It has no clock and no radio. It is told what came in and what time it
/// is, and says what to do.
///
/// Either side may start over at any time with a reset, and what was on its way is then lost. Whoever sends a
/// transfer has to notice that and begin again: `Event.closed`.
public struct PebblePPoGATT: Sendable {
    enum Kind: UInt8 {
        case data = 0
        case ack = 1
        case resetRequest = 2
        case resetComplete = 3
    }

    public enum Event: Equatable, Sendable {
        /// One write without response.
        case write(Data)
        /// Bytes of the stream, in order.
        case received(Data)
        case opened
        /// What was on its way is lost. It tries again by itself unless `isFinal`.
        case closed(isFinal: Bool)
        /// Packets that are answers to nothing this side sent: another app has the watch's protocol open.
        case crowded
    }

    public struct Timing: Sendable {
        public var acknowledge: TimeInterval = 4
        public var reset: TimeInterval = 5
        public var maxRetries = 3
        public var maxResets = 5
        public init() {}
    }

    static let modulus: UInt8 = 32
    static let version: UInt8 = 1
    /// What this side asks for. The watch takes the smaller of its own and this.
    static let window: UInt8 = 25
    /// Of a watch that does not say.
    static let fallbackWindow = 4

    private enum State: Equatable {
        case closed
        /// A reset was asked for here.
        case asking
        /// The watch asked for one, and was answered.
        case answering
        case open
    }

    private struct Flight {
        let number: UInt8
        let packet: Data
    }

    private let timing: Timing
    private var state = State.closed
    private var nextOut: UInt8 = 0
    private var nextIn: UInt8 = 0
    private var sendWindow = Self.fallbackWindow
    private var flights: [Flight] = []
    private var waiting = Data()
    private var retries = 0
    private var resets = 0
    private var strangers = 0
    private var deadline: TimeInterval?

    /// The most bytes one write may have.
    public var writeLimit = 20

    public init(timing: Timing = Timing()) { self.timing = timing }

    public var isOpen: Bool { state == .open }
    /// When `tick` has something to do next.
    public var nextDeadline: TimeInterval? { deadline }
    /// Nothing is on its way out.
    public var isIdle: Bool { flights.isEmpty && waiting.isEmpty }

    private static func header(_ kind: Kind, _ number: UInt8 = 0) -> UInt8 { number << 3 | kind.rawValue }

    // MARK: - Opening

    /// Asks for a new session.
    public mutating func start(at now: TimeInterval) -> [Event] {
        resets = 0
        return ask(at: now)
    }

    private mutating func ask(at now: TimeInterval) -> [Event] {
        clear()
        state = .asking
        deadline = now + timing.reset
        // Twelve characters of a serial number, which an app has none of.
        return [.write(Data([Self.header(.resetRequest), Self.version]) + Data(count: 12))]
    }

    private mutating func clear() {
        (nextOut, nextIn, retries, strangers) = (0, 0, 0, 0)
        (flights, waiting, deadline) = ([], Data(), nil)
    }

    private var complete: Event { .write(Data([Self.header(.resetComplete), Self.window, Self.window])) }

    private mutating func startOver(at now: TimeInterval) -> [Event] {
        let wasOpen = state == .open
        resets += 1
        guard resets < timing.maxResets else {
            clear()
            state = .closed
            return [.closed(isFinal: true)]
        }
        return (wasOpen ? [.closed(isFinal: false)] : []) + ask(at: now)
    }

    /// The link is gone, or this side is done with it.
    public mutating func stop() {
        clear()
        state = .closed
    }

    // MARK: - What came in

    public mutating func receive(_ packet: Data, at now: TimeInterval) -> [Event] {
        guard let first = packet.first, let kind = Kind(rawValue: first & 7) else { return [] }
        let number = first >> 3, payload = Data(packet.dropFirst())
        switch (kind, state) {
        case (.resetRequest, .closed): return []
        case (.resetRequest, _):
            // Asked for by the watch, which has lost its place.
            let wasOpen = state == .open
            clear()
            state = .answering
            deadline = now + timing.reset
            return (wasOpen ? [.closed(isFinal: false)] : []) + [complete]
        case (.resetComplete, .asking), (.resetComplete, .answering):
            let answers = state == .asking
            state = .open
            deadline = nil
            sendWindow = payload.first.map { max(1, min(Int($0), Int(Self.window))) } ?? Self.fallbackWindow
            return (answers ? [complete] : []) + [.opened] + pump(at: now)
        case (.resetComplete, .open): return [.crowded]
        case (.data, .open): return data(number, payload)
        case (.ack, .open): return acknowledged(number, at: now)
        default: return []
        }
    }

    private mutating func data(_ number: UInt8, _ payload: Data) -> [Event] {
        guard number == nextIn else {
            // Again, or after one that was lost: the last one that was in order is acknowledged once more.
            return [.write(Data([Self.header(.ack, (nextIn &+ Self.modulus &- 1) % Self.modulus)]))]
        }
        nextIn = (nextIn + 1) % Self.modulus
        return [.write(Data([Self.header(.ack, number)]))] + (payload.isEmpty ? [] : [.received(payload)])
    }

    private mutating func acknowledged(_ number: UInt8, at now: TimeInterval) -> [Event] {
        guard let place = flights.firstIndex(where: { $0.number == number }) else {
            // The last one again is a watch that missed something: the timeout sends it once more.
            let last = ((flights.first?.number ?? nextOut) &+ Self.modulus &- 1) % Self.modulus
            guard number != last else { return [] }
            strangers += 1
            return strangers >= 3 ? [.crowded] : []
        }
        flights.removeSubrange(...place)
        (retries, resets, strangers) = (0, 0, 0)
        deadline = flights.isEmpty ? nil : now + timing.acknowledge
        return pump(at: now)
    }

    // MARK: - What goes out

    public mutating func send(_ data: Data, at now: TimeInterval) -> [Event] {
        guard state == .open else { return [] }
        waiting.append(data)
        return pump(at: now)
    }

    private mutating func pump(at now: TimeInterval) -> [Event] {
        guard state == .open else { return [] }
        var events: [Event] = []
        while !waiting.isEmpty, flights.count < sendWindow {
            let piece = Data(waiting.prefix(max(1, writeLimit - 1)))
            waiting = Data(waiting.dropFirst(piece.count))
            let packet = Data([Self.header(.data, nextOut)]) + piece
            flights.append(Flight(number: nextOut, packet: packet))
            nextOut = (nextOut + 1) % Self.modulus
            events.append(.write(packet))
        }
        if deadline == nil, !flights.isEmpty { deadline = now + timing.acknowledge }
        return events
    }

    /// Sends again what was not acknowledged in time, and starts over when that does not help.
    public mutating func tick(at now: TimeInterval) -> [Event] {
        guard let deadline, now >= deadline else { return [] }
        guard state == .open else { return startOver(at: now) }
        retries += 1
        guard retries <= timing.maxRetries else { return startOver(at: now) }
        self.deadline = now + timing.acknowledge
        return flights.map { .write($0.packet) }
    }
}
