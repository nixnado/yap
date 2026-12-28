import Foundation

/// The Pebble Protocol of one connected watch: messages out, and answers waited for. On the main thread. The radio
/// gives it packets and takes packets; it has nothing of Bluetooth in it.
///
/// It is open only while it is needed. The Pebble app talks to the watch the same way, over the same connection, and
/// two apps in one conversation understand nothing: see `Failure.crowded`.
@MainActor
public final class PebbleSession {
    public enum Failure: Error, Equatable, Sendable {
        /// The watch went away, or stopped answering.
        case lost
        case timeout
        /// Another app has a session of its own open with this watch.
        case crowded
        /// The watch said no.
        case refused
    }

    /// Sends one packet: a write without response.
    var write: (Data) -> Void = { _ in }
    /// Messages nobody waited for.
    var onMessage: (PebbleMessage) -> Void = { _ in }
    /// It is over, and not by `close`.
    var onLost: (Failure) -> Void = { _ in }

    private struct Waiter {
        let id: UUID
        let endpoint: UInt16
        let matches: (Data) -> Bool
        let answer: CheckedContinuation<Data, Error>
    }

    private var engine: PebblePPoGATT
    private var deframer = PebbleDeframer()
    private var waiters: [Waiter] = []
    private var openers: [CheckedContinuation<Void, Error>] = []
    private var timer: Task<Void, Never>?
    private let isMac: Bool
    private let clock: () -> TimeInterval
    public private(set) var isOpen = false

    init(
        isMac: Bool, timing: PebblePPoGATT.Timing = .init(), clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.isMac = isMac
        self.clock = clock
        engine = PebblePPoGATT(timing: timing)
    }

    /// The most bytes the link takes in one write.
    var writeLimit: Int {
        get { engine.writeLimit }
        set { engine.writeLimit = newValue }
    }

    // MARK: - The link

    /// Once the watch's packets are subscribed to. Throws when it does not answer.
    func open() async throws {
        if isOpen { return }
        let isFirst = openers.isEmpty
        try await withCheckedThrowingContinuation { opener in
            openers.append(opener)
            if isFirst { run(engine.start(at: clock())) }
        }
    }

    func close() { end(.lost, isTold: false) }

    /// Until the watch has everything that was sent, or a moment has passed.
    func settle(_ seconds: TimeInterval = 2) async {
        let end = clock() + seconds
        while isOpen, !engine.isIdle, clock() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    /// The link is gone.
    func disconnected() { end(.lost, isTold: true) }

    private func end(_ failure: Failure, isTold: Bool) {
        let wasUsed = isOpen || !openers.isEmpty
        engine.stop()
        timer?.cancel()
        timer = nil
        isOpen = false
        drop(failure)
        if isTold, wasUsed { onLost(failure) }
    }

    /// Whoever waits hears that nothing will come.
    private func drop(_ failure: Failure) {
        deframer.reset()
        let waiting = waiters, opening = openers
        (waiters, openers) = ([], [])
        waiting.forEach { $0.answer.resume(throwing: failure) }
        opening.forEach { $0.resume(throwing: failure) }
    }

    func receive(_ packet: Data) { run(engine.receive(packet, at: clock())) }

    private func run(_ events: [PebblePPoGATT.Event]) {
        for event in events {
            switch event {
            case .write(let packet): write(packet)
            case .received(let data): deframer.feed(data).forEach(take)
            case .opened:
                isOpen = true
                deframer.reset()
                let opening = openers
                openers = []
                opening.forEach { $0.resume() }
            case .closed(let isFinal):
                isOpen = false
                guard !isFinal else { return end(.lost, isTold: true) }
                // What was on its way is lost with it. A transfer cannot go on in a session that knows nothing of it.
                let waiting = waiters
                waiters = []
                deframer.reset()
                waiting.forEach { $0.answer.resume(throwing: Failure.lost) }
            case .crowded: return end(.crowded, isTold: true)
            }
        }
        schedule()
    }

    private func schedule() {
        timer?.cancel()
        timer = nil
        guard let deadline = engine.nextDeadline else { return }
        let wait = max(0.01, deadline - clock())
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.run(self.engine.tick(at: self.clock()))
        }
    }

    // MARK: - Messages

    func send(_ message: PebbleMessage) { run(engine.send(message.framed, at: clock())) }

    private func take(_ message: PebbleMessage) {
        // The watch asks who this is, and until it knows it holds back what it could do.
        if message.endpoint == PebbleMessage.Endpoint.phoneVersion, message.payload.first == 0 {
            return send(PebbleRequest.phoneVersion(isMac: isMac))
        }
        if let place = waiters.firstIndex(where: { $0.endpoint == message.endpoint && $0.matches(message.payload) }) {
            return waiters.remove(at: place).answer.resume(returning: message.payload)
        }
        onMessage(message)
    }

    /// Sends `message`, if any, and waits for the first answer on `endpoint` that fits.
    func ask(
        _ message: PebbleMessage?, on endpoint: UInt16, timeout: TimeInterval, matches: @escaping (Data) -> Bool = { _ in true }
    ) async throws -> Data {
        guard isOpen else { throw Failure.lost }
        try Task.checkCancellation()
        let id = UUID()
        let limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            if !Task.isCancelled { self?.giveUp(id, Failure.timeout) }
        }
        defer { limit.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { answer in
                waiters.append(Waiter(id: id, endpoint: endpoint, matches: matches, answer: answer))
                if let message { send(message) }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.giveUp(id, CancellationError()) }
        }
    }

    private func giveUp(_ id: UUID, _ error: Error) {
        guard let place = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: place).answer.resume(throwing: error)
    }

    // MARK: - What every connection does

    func watchVersion(timeout: TimeInterval = 10) async throws -> PebbleWatchVersion {
        let answer = try await ask(PebbleRequest.watchVersion, on: PebbleMessage.Endpoint.watchVersion, timeout: timeout) { $0.first == 1 }
        do { return try PebbleWatchVersion(answer) } catch { throw Failure.refused }
    }

    /// The watch does not say whether it took it: in its settings the time can be set by hand.
    func setTime(_ date: Date = Date(), in zone: TimeZone = .current) { send(PebbleRequest.setTime(date, in: zone)) }

    /// Sends a BlobDB v1 request (`Insert`, `InsertWithTimestamp`, `Delete`, or `Clear`) and awaits its status ack.
    func sendBlob(_ makeMessage: (UInt16) -> PebbleMessage, timeout: TimeInterval = 10) async throws -> PebbleBlobResponse.Status {
        let token = UInt16.random(in: 1...UInt16.max)
        let answer = try await ask(makeMessage(token), on: PebbleMessage.Endpoint.blobDB, timeout: timeout) { payload in
            var reader = AloByteReader(payload)
            return (try? reader.little(UInt16.self)) == token
        }
        guard let parsed = PebbleBlobResponse(answer) else { throw Failure.refused }
        return parsed.status
    }

    /// Sends a Pebble Protocol Ping (`0x07D1`) and returns round-trip latency in milliseconds.
    func ping(timeout: TimeInterval = 6) async throws -> Int {
        let cookie = UInt32.random(in: 1...UInt32.max)
        let start = clock()
        let payload = try await ask(PebbleRequest.ping(cookie: cookie), on: PebbleMessage.Endpoint.ping, timeout: timeout) { data in
            PebblePong(data)?.cookie == cookie
        }
        guard PebblePong(payload)?.cookie == cookie else { throw Failure.refused }
        return max(1, Int(((clock() - start) * 1000).rounded()))
    }

    /// Launches a watchface or app immediately on the watch via `AppRunState` (`0x0034`).
    func startApp(_ id: UUID) { send(PebbleRequest.start(app: id)) }

    /// Reorders apps/watchfaces on the watch launcher via `AppReorder` (`0xABCD`).
    func reorderApps(_ ids: [UUID]) { send(PebbleRequest.reorderApps(ids)) }
}

// MARK: - Sending files

/// One file after another to the watch.
@MainActor
struct PebbleTransfer {
    struct Timing: Sendable {
        /// The watch first makes room, a sector at a time.
        var begin: TimeInterval = 60
        var put: TimeInterval = 30
        /// It reads all of it back.
        var finish: TimeInterval = 60
    }

    let session: PebbleSession
    var timing = Timing()
    /// Throws when it must not go on. Asked before each part, and again before anything counts as sent.
    let mayGoOn: () throws -> Void
    /// How many bytes more are there.
    let onSent: (Int) -> Void

    private func ask(_ message: PebbleMessage, _ timeout: TimeInterval, token: UInt32? = nil) async throws -> UInt32 {
        let payload = try await session.ask(message, on: PebbleMessage.Endpoint.putBytes, timeout: timeout)
        guard let answer = PebblePutBytes.Answer(payload), answer.isYes, token == nil || answer.token == token else { throw PebbleSession.Failure.refused }
        return answer.token
    }

    /// Sends `data` from `offset` on, and has the watch check all of it. Installed is it with `install`, so that the
    /// halves of something can be sent first and then count together. When it breaks off the watch is told.
    ///
    /// - Returns: what the watch calls it.
    func put(_ data: Data, _ begin: PebbleMessage, from offset: Int = 0) async throws -> UInt32 {
        try mayGoOn()
        let token = try await ask(begin, timing.begin)
        do {
            var at = offset
            while at < data.count {
                try mayGoOn()
                let start = data.index(data.startIndex, offsetBy: at), count = min(PebblePutBytes.chunk, data.count - at)
                _ = try await ask(PebblePutBytes.put(Data(data[start..<data.index(start, offsetBy: count)]), token), timing.put, token: token)
                at += count
                onSent(count)
            }
            try mayGoOn()
            return try await ask(PebblePutBytes.commit(PebbleChecksum.of(data), token), timing.finish, token: token)
        } catch {
            if session.isOpen { session.send(PebblePutBytes.abort(token)) }
            throw error
        }
    }

    func install(_ token: UInt32) async throws {
        try mayGoOn()
        _ = try await ask(PebblePutBytes.install(token), timing.finish, token: token)
    }
}
