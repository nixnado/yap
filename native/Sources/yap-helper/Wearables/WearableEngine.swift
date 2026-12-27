import Foundation
import SystemConfiguration

/// Answers watches, and what iPhones ask about them. Knows nothing about sockets, like `PhoneSyncEngine`,
/// which hands it what is under `/v1/wearable`.
final class WearableEngine: @unchecked Sendable {
    /// What Settings shows.
    struct Snapshot: Equatable, Sendable {
        var devices: [WearableDevice] = []
        var isLockedByWatch = false
        var style = WearableFaceStyle.enso
        var code: String?
        var line: String?
        var expiresAt: Date?
    }

    /// Four seconds of audio, and what frames it. The phone sends one second at a time.
    static let maxAudioBytes = 132 * 1024
    private static let maxBodyBytes = 4 * 1024
    private static let alertSeconds: TimeInterval = 60
    private static let maxMarkAge: TimeInterval = 7 * 24 * 60 * 60
    static let strikeSeconds: TimeInterval = 60

    let store: WearableStore
    let recordings: WearableRecordings
    let window = PhoneSyncE2EE.ReplayWindow()
    /// Called (on any thread) when the pairing or the paired watches changed.
    var onChange: (() -> Void)?
    /// Where this Mac is reached, best first.
    var addresses: () -> [String] = { WearableEngine.currentAddresses() }
    var port: UInt16 = PhoneSyncProtocol.defaultPort

    private let host: WearableHost
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var setups: [WearableSetup] = []
    private var alert: (id: Int, isName: Bool, at: Date)?

    init(
        host: WearableHost, store: WearableStore, folder: URL, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        // Locked by a watch is locked for all of them, and whoever asks for the facts is told so.
        var host = host
        let facts = host.facts
        host.facts = {
            var facts = await facts()
            if store.isLocked { facts.isLocked = true }
            return facts
        }
        self.host = host
        self.store = store
        self.now = now
        recordings = WearableRecordings(folder: folder, host: host, store: store, now: now)
    }

    /// Tailscale first: it works from anywhere. The name is for when the router hands out another address.
    static func currentAddresses() -> [String] {
        let found = PhoneSyncNetwork.addresses()
        let name = (SCDynamicStoreCopyLocalHostName(nil) as String?).map { "\($0).local" }
        return ([found.tailscale, found.lan.first { !$0.hasPrefix("169.254.") }, name] as [String?]).compactMap { $0 }
    }

    // MARK: Pairing

    /// A new code and line, in place of any earlier one shown on this Mac. Nil while locked.
    @discardableResult
    func beginPairing() async -> String? {
        guard !(await host.facts()).isLocked else { return nil }
        return makeSetup(replacing: true)
    }

    func cancelPairing() {
        lock.withLock { setups = [] }
        onChange?()
    }

    private func makeSetup(replacing: Bool) -> String {
        let setup = WearableSetup(
            key: PhoneSyncCrypto.makeToken(), code: PhoneSyncCrypto.makePIN(), expiresAt: now().addingTimeInterval(WearableSetup.lifetime))
        lock.withLock {
            if replacing { setups = [] }
            setups = Array(live().suffix(3)) + [setup]
        }
        onChange?()
        return WearableSetup.line(hosts: addresses(), port: port, key: setup.key)
    }

    /// Under `lock`.
    private func live() -> [WearableSetup] { setups.filter { now() < $0.expiresAt && $0.guesses < WearableSetup.maxGuesses } }

    func snapshot() -> Snapshot {
        let setup = lock.withLock { live().last }
        return Snapshot(
            devices: store.devices, isLockedByWatch: store.isLocked, style: store.style, code: setup?.code,
            line: setup.map { WearableSetup.line(hosts: addresses(), port: port, key: $0.key) }, expiresAt: setup?.expiresAt)
    }

    func unpair(_ id: String) {
        try? store.unpair(id)
        onChange?()
    }

    /// Only ever for somebody at this Mac.
    func unlock() {
        store.unlock()
        onChange?()
    }

    func setStyle(_ style: WearableFaceStyle) {
        try? store.setStyle(style)
        onChange?()
    }

    /// Yap heard the user's name, or something in the room. Which of the two is all that is kept.
    func heard(isName: Bool) {
        lock.withLock { alert = (Int.random(in: 1...Int(Int32.max)), isName, now()) }
    }

    private struct PairRequest: Decodable {
        var code: String?
        var name: String?
        var app: WearableDevice.App?
    }

    private struct PairResponse: Encodable {
        var token: String
        var hosts: [String]
        var port: Int
    }

    private func pair(_ request: PairRequest) async -> PhoneSyncHTTPResponse {
        guard !(await host.facts()).isLocked else { return Self.refused(.locked) }
        let name = PhoneSyncText.clean(request.name ?? "", limit: PhoneSyncLimits.deviceName)
        guard let token = try? store.pair(name: name.isEmpty ? "Pebble" : name, app: request.app ?? .alo, now: now()) else {
            return .error(500, "Could not save the pairing")
        }
        Log.info("wearable: paired")
        onChange?()
        return .json(200, PairResponse(token: token, hosts: addresses(), port: Int(port)))
    }

    /// In the clear, so only over Tailscale. The Pebble app has to know where this Mac is already.
    private func pairWithCode(_ request: PhoneSyncHTTPRequest, connection: PhoneSyncConnectionInfo) async -> PhoneSyncHTTPResponse {
        guard connection.isEncrypted else { return .error(403, "bad_code") }
        guard let body = try? JSONDecoder().decode(PairRequest.self, from: request.body), let code = body.code else {
            return .error(400, "Invalid JSON body")
        }
        let isRight = lock.withLock { () -> Bool in
            setups = live()
            guard let index = setups.firstIndex(where: { PhoneSyncCrypto.constantTimeEquals($0.code, code) }) else {
                for index in setups.indices { setups[index].guesses += 1 }
                return false
            }
            setups.remove(at: index)
            return true
        }
        guard isRight else { return .error(403, "bad_code") }
        return await pair(body)
    }

    // MARK: Sealed requests

    private enum Caller {
        case watch(WearableDevice)
        case setup(WearableSetup)
    }

    private struct Sealed {
        var caller: Caller
        var keys: PhoneSyncE2EE.Keys
        var header: PhoneSyncE2EE.Header
        var raw: Data
    }

    private func sealed(_ request: PhoneSyncHTTPRequest) -> Sealed? {
        guard let raw = PhoneSyncE2EE.Header.raw(inAuthorization: request.headers["authorization"]),
              let claimed = try? PhoneSyncE2EE.Header(parsing: raw)
        else { return nil }
        var match: (Caller, PhoneSyncE2EE.Keys)?
        if request.path == WearableRoute.pair {
            for setup in lock.withLock({ live() }) {
                let keys = PhoneSyncE2EE.Keys(token: setup.key)
                if PhoneSyncE2EE.constantTimeEquals(keys.id, claimed.keyID) { match = (.setup(setup), keys) }
            }
        } else {
            for device in store.devices {
                guard let keys = PhoneSyncE2EE.Keys(tokenHash: device.tokenHash) else { continue }
                if PhoneSyncE2EE.constantTimeEquals(keys.id, claimed.keyID) { match = (.watch(device), keys) }
            }
        }
        guard let (caller, keys) = match,
              let header = try? PhoneSyncE2EE.authenticate(raw, direction: .toMac, context: Self.context(request), keys: keys)
        else { return nil }
        return Sealed(caller: caller, keys: keys, header: header, raw: raw)
    }

    private static func context(_ request: PhoneSyncHTTPRequest) -> PhoneSyncE2EE.Context {
        PhoneSyncE2EE.Context(method: request.method, target: request.path + (request.query.map { "?" + $0 } ?? ""))
    }

    private static let unauthorized = PhoneSyncHTTPResponse.error(401, "unpaired")

    /// From the headers alone, before any of the body is read.
    func refusalBeforeBody(for head: PhoneSyncHTTPRequest, connection: PhoneSyncConnectionInfo? = nil) -> PhoneSyncHTTPResponse? {
        if head.path == WearableRoute.pairWithCode { return nil }
        guard let sealed = sealed(head), !window.contains(sealed.header) else { return Self.unauthorized }
        return nil
    }

    static func bodyLimit(for path: String) -> Int { path == WearableRoute.audioChunk ? maxAudioBytes : maxBodyBytes }

    func respond(to request: PhoneSyncHTTPRequest, connection: PhoneSyncConnectionInfo) async -> PhoneSyncHTTPResponse {
        guard request.body.count <= Self.bodyLimit(for: request.path) else { return .error(413, "Too large") }
        if request.path == WearableRoute.pairWithCode {
            return request.method == "POST" ? await pairWithCode(request, connection: connection) : .error(405, "Method not allowed")
        }
        guard let sealed = sealed(request) else { return Self.unauthorized }
        var context = Self.context(request)
        guard let opened = try? PhoneSyncE2EE.open(
            PhoneSyncE2EE.Envelope(header: sealed.raw, body: request.body), direction: .toMac, context: context, keys: sealed.keys)
        else { return .error(400, "Invalid sealed request") }
        context.requestSalt = opened.header.salt
        switch window.admit(opened.header, now: PhoneSyncE2EE.milliseconds(now())) {
        case .accepted: break
        case .replayed: return .error(400, "Invalid sealed request")
        case .stale: return seal(PhoneSyncHTTPResponse(status: 200, body: Data()), kind: .resync, context, sealed.keys)
        }
        var inner = request
        inner.body = opened.frame.body
        let answer: PhoneSyncHTTPResponse
        switch sealed.caller {
        case .setup(let setup):
            // Good for one pairing, whatever becomes of it.
            let isMine = lock.withLock { () -> Bool in
                let count = setups.count
                setups.removeAll { $0.key == setup.key }
                return setups.count < count
            }
            guard isMine, let body = try? JSONDecoder().decode(PairRequest.self, from: inner.body) else { return Self.unauthorized }
            answer = await pair(body)
        case .watch(let device):
            store.seen(device.id, at: now())
            answer = await respond(to: inner, from: device)
        }
        return seal(answer, kind: .message, context, sealed.keys)
    }

    private func seal(
        _ answer: PhoneSyncHTTPResponse, kind: PhoneSyncE2EE.Kind, _ context: PhoneSyncE2EE.Context, _ keys: PhoneSyncE2EE.Keys
    ) -> PhoneSyncHTTPResponse {
        let header = PhoneSyncE2EE.Header(
            direction: .toPhone, kind: kind, keys: keys, instance: window.instance, sequence: 0, timestamp: PhoneSyncE2EE.milliseconds(now()))
        guard let sealed = try? PhoneSyncE2EE.seal(
            PhoneSyncE2EE.Frame(status: answer.status, body: answer.body), header: header, context: context, keys: keys)
        else { return .error(500, "Could not seal the answer") }
        return PhoneSyncHTTPResponse(status: 200, body: sealed.header + sealed.body, contentType: "application/octet-stream")
    }

    // MARK: A watch

    private struct Status: Encodable {
        struct Alert: Encodable {
            var id: Int
            var kind: String
        }

        var state: String
        var ghost: Bool?
        var meeting: WearableMeeting?
        var elapsed: Int?
        var marks: Int?
        var line: String?
        var alert: Alert?
        var hosts: [String]?
    }

    private struct ActionRequest: Decodable {
        var action: String
        /// Seconds since 1970, for a moment marked while this Mac was out of reach.
        var at: Double?
        /// How much of the last minute this Mac has heard of: the phone drops the rest of it itself.
        var seconds: Double?
    }

    private struct ActionResponse: Encodable {
        var ok: Bool
        var error: String?
    }

    private static func refused(_ reason: WearableRefusal) -> PhoneSyncHTTPResponse {
        .error(reason == .locked ? 423 : 409, reason.rawValue)
    }

    private func respond(to request: PhoneSyncHTTPRequest, from device: WearableDevice) async -> PhoneSyncHTTPResponse {
        let query = PhoneSyncRemote.query(request.query)
        // alo Ink asks for the day and for nothing else, whatever it says.
        guard device.app == .alo || request.path == WearableRoute.day else { return .error(403, "Forbidden") }
        do {
            switch (request.method, request.path) {
            case ("GET", WearableRoute.status):
                return .json(200, await status())
            case ("GET", WearableRoute.day):
                return .json(200, await day())
            case ("POST", WearableRoute.action):
                guard let body = try? JSONDecoder().decode(ActionRequest.self, from: request.body),
                      let action = WearableAction(rawValue: body.action)
                else { return .error(400, "Unknown action") }
                let reason = await act(action, at: body.at, seconds: body.seconds)
                if reason == .locked { return Self.refused(.locked) }
                return .json(200, ActionResponse(ok: reason == nil, error: reason?.rawValue))
            case ("POST", WearableRoute.audioStart):
                guard let kind = query["kind"].flatMap(WearableKind.init) else { return .error(400, "Unknown kind") }
                return .json(200, ["id": try await recordings.start(kind)])
            case ("POST", WearableRoute.audioChunk):
                guard let sequence = query["seq"].flatMap({ Int($0) }), sequence >= 0, let samples = WearableRecordings.samples(of: request.body)
                else { return .error(400, "Bad audio") }
                try await recordings.append(query["id"] ?? "", sequence: sequence, samples: samples)
            case ("POST", WearableRoute.audioFinish):
                return .json(200, ["text": try await recordings.finish(query["id"] ?? "")])
            case ("POST", WearableRoute.audioCancel):
                await recordings.cancel(query["id"] ?? "")
            default:
                return .error(404, "Not found")
            }
            return .json(200, [String: String]())
        } catch let reason as WearableRefusal {
            return Self.refused(reason)
        } catch {
            return .error(500, "failed")
        }
    }

    private func status() async -> Status {
        await recordings.sweep()
        var facts = await host.facts()
        var words: (line: String?, marks: Int) = (nil, 0)
        let isOpen = !facts.isLocked && facts.ambient != .paused && facts.ambient != .held && !facts.isGhost && facts.meeting != .paused
        if isOpen {
            words = await host.words()
            // Asked again, now that there is something to give away.
            facts = await host.facts()
        }
        guard !facts.isLocked else {
            await recordings.purge()
            return Status(state: "locked")
        }
        let stillOpen = isOpen && facts.ambient != .paused && facts.ambient != .held && !facts.isGhost && facts.meeting != .paused
        let marks = await recordings.isRecording ? await recordings.marks : words.marks
        var status = Status(
            state: facts.ambient.rawValue, ghost: facts.isGhost, meeting: facts.meeting, elapsed: Int(facts.elapsed), marks: marks,
            line: stillOpen ? PhoneSyncRemote.line(words.line, limit: 160) : nil, hosts: addresses())
        if stillOpen, let alert = lock.withLock({ alert }), now().timeIntervalSince(alert.at) < Self.alertSeconds {
            status.alert = .init(id: alert.id, kind: alert.isName ? "name" : "room")
        }
        return status
    }

    private func act(_ action: WearableAction, at: Double?, seconds: Double?) async -> WearableRefusal? {
        if action == .lock {
            // Written down first: whatever happens to the rest, it holds.
            do { try store.setLocked(true) } catch { return .declined }
            await recordings.purge()
            await host.mute()
            onChange?()
            return nil
        }
        let facts = await host.facts()
        guard !facts.isLocked else { return .locked }
        let now = now()
        switch action {
        case .mark:
            let date = at.map(Date.init(timeIntervalSince1970:)) ?? now
            guard now.timeIntervalSince(date) < Self.maxMarkAge, date.timeIntervalSince(now) < 60 else { return .nothingToMark }
            if await recordings.mark(date) { return nil }
            return await host.perform(.mark, min(date, now))
        case .strike:
            let isDone = await recordings.strike(min(Self.strikeSeconds, max(0, seconds ?? Self.strikeSeconds)))
            lock.withLock { alert = nil }
            let reason = await host.perform(.strike, now.addingTimeInterval(-Self.strikeSeconds))
            return isDone ? reason : .declined
        default:
            return await host.perform(action, now)
        }
    }

    // MARK: alo Ink

    private struct Day: Encodable {
        var style: Int
        /// Left out while locked, and the face shows the time alone.
        var beats: String?
        var hosts: [String]?
    }

    /// Privacy Mute counts as locked here. Ghost Mode does not show at all.
    private func day() async -> Day {
        let style = store.style.rawValue
        func isShut() async -> Bool {
            let facts = await host.facts()
            return facts.isLocked || facts.ambient == .paused
        }
        guard !(await isShut()) else { return Day(style: style) }
        let beats = WearableDay.beats(await host.today(), now: now())
        guard !(await isShut()) else { return Day(style: style) }
        return Day(style: style, beats: beats, hosts: addresses())
    }

    // MARK: A paired iPhone

    private struct PhoneList: Codable {
        struct Watch: Codable {
            var id: String
            var name: String
            var app: WearableDevice.App
        }

        var watches: [Watch]
        var style: Int
    }

    private struct PhoneChange: Decodable {
        var style: Int?
        var unpair: String?
    }

    /// `request` is one iPhone Sync opened: nobody else gets a setup line, which would be a way in.
    func respondToPhone(_ request: PhoneSyncHTTPRequest) async -> PhoneSyncHTTPResponse {
        guard !(await host.facts()).isLocked else { return Self.refused(.locked) }
        if request.path == WearableRoute.pairViaPhone {
            guard request.method == "POST" else { return .error(405, "Method not allowed", headers: ["Allow": "POST"]) }
            return .json(200, ["setup": makeSetup(replacing: false)])
        }
        if request.method == "POST" {
            guard let change = try? JSONDecoder().decode(PhoneChange.self, from: request.body) else { return .error(400, "Invalid JSON body") }
            if let style = change.style.flatMap(WearableFaceStyle.init(rawValue:)) { setStyle(style) }
            if let id = change.unpair { unpair(id) }
        } else if request.method != "GET" {
            return .error(405, "Method not allowed", headers: ["Allow": "GET, POST"])
        }
        return .json(200, PhoneList(
            watches: store.devices.map { .init(id: $0.id, name: $0.name, app: $0.app) }, style: store.style.rawValue))
    }
}
