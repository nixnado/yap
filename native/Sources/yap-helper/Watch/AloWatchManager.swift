import Combine
import Foundation

/// What the manager asks of the app it is in, and tells it. Every question is asked anew each time: nothing here is
/// remembered from one message to the next.
@MainActor
public struct AloWatchHost {
    /// Privacy Lock as it is saved. On also when that cannot be read.
    public var isLocked: () -> Bool = { true }
    /// Ghost Mode, on this device or of somebody nearby. The watch is not told of the second, which is nobody's to
    /// know, but nothing it says is taken in.
    public var isGhost: () -> Bool = { true }
    /// The switch on this device.
    public var isGhostOn: () -> Bool = { false }
    /// What the watch is told of this device.
    public var state: () -> AloPhoneState = { [] }

    /// The wearer locked the watch.
    public var lock: () -> Void = {}
    /// The wearer asks for Ghost Mode, or for its end.
    public var setGhost: (Bool) -> Void = { _ in }
    /// Keep that moment. False when it could not be, and then the watch keeps it.
    public var mark: (AloWatchEvent) -> Bool = { _ in false }
    /// Forget everything that was taken in from the first date to the second. Also under Privacy Lock.
    public var strike: (Date, Date) -> Bool = { _, _ in false }
    public var stopAnswer: () -> Void = {}
    public var pause: (AloPauseRequest) -> Void = { _ in }
    /// Never called while anything speaks against it.
    public var context: (Date, [AloContext]) -> Void = { _, _ in }
    /// Ambient Listening is on and this device hears nothing of the wearer, for no other reason than that they are not
    /// where it is, or that it has no microphone. Only then does the watch listen in its place, if the user let it.
    public var needsEars: () -> Bool = { false }
    /// There is a place for what the wearer says into the watch.
    public var takesJots: () -> Bool = { false }
    /// What the watch records. Everything but the end of it is never called while anything speaks against it.
    public var audio: (AloAudioEvent) -> Void = { _ in }
    /// The watch is there, or no longer.
    public var linked: (Bool) -> Void = { _ in }
    /// In dBm, now and then while Ambient Listening is on.
    public var strength: (Double) -> Void = { _ in }
    /// The key of the watch is another one, or gone: the user's other devices are to hear of it.
    public var keyChanged: () -> Void = {}

    public init() {}
}

/// The user's watch: finds it, pairs it, keeps a session with it, and puts `alo os` and watchfaces on it. On the main
/// thread. It has no Bluetooth in it (`AloWatchRadio`) and decides nothing about what is recorded (`AloWatchHost`).
@MainActor
public final class AloWatchManager: ObservableObject {
    public enum Role: Sendable {
        /// The watch is paired with this device, and its connection is this device's first.
        case phone
        /// A Mac or an iPad. It only sees the watch while the iPhone is away, and never pairs with a watch that has
        /// a phone: the watch remembers one device, and would forget the iPhone.
        case guest
    }

    public enum Link: Equatable, Sendable {
        /// No watch is known.
        case none
        case bluetoothOff
        case bluetoothDenied
        /// Known, and not here. Or it is with the iPhone.
        case away
        case connecting
        case connected
        /// It is here and does not know this user: it was reset, or paired with somebody else, or not paired yet.
        case notRecognized
        /// It speaks a newer protocol than this app.
        case needsAppUpdate
        /// It is here, and has no `alo os`.
        case noAloOS
    }

    public enum Pairing: Equatable, Sendable {
        case looking([AloWatchSighting])
        case connecting
        /// The same six digits are on the watch, and the wearer is to tap it.
        case code(String)
        case failed(Problem)

        public enum Problem: Equatable, Sendable {
            case declined, timeout, locked, alreadyPaired, mismatch, ownedElsewhere, failed
        }
    }

    public enum Update: Equatable, Sendable {
        case idle
        case checking
        case upToDate(AloOSVersion)
        case downloading(AloOSVersion)
        case sending(AloOSVersion, Double)
        /// All of it is there, and the watch starts it.
        case restarting(AloOSVersion)
        case done(AloOSVersion)
        case failed(UpdateProblem)

        public var isRunning: Bool {
            switch self {
            case .checking, .downloading, .sending, .restarting: return true
            case .idle, .upToDate, .done, .failed: return false
            }
        }
    }

    public enum UpdateProblem: Equatable, Sendable {
        case install(AloInstallFailure)
        case download(AloReleaseFeed.Failure)
        case ownedElsewhere
        /// It came back as it was.
        case notStarted
    }

    public enum AppWork: Equatable, Sendable {
        case adding(Double)
        case removing(UUID)
        case failed(AloInstallFailure)

        public var isRunning: Bool {
            switch self {
            case .adding, .removing: return true
            case .failed: return false
            }
        }
    }

    enum Problem: Error { case ownedElsewhere, unsupported }

    /// Last non-private action seen from the watch (e.g. "Voice note received", "Moment marked").
    public struct Activity: Equatable, Sendable {
        public let label: String
        public let at: Date
    }

    @Published public private(set) var link = Link.none
    @Published public private(set) var pairing: Pairing?
    /// Optional custom name chosen by the user for this watch. Nil while locked or unset.
    @Published public private(set) var name: String?
    @Published public private(set) var board: AloWatchBoard?
    /// Of `alo os`. Nil on a watch without it.
    @Published public private(set) var version: AloOSVersion?
    /// In percent, while it is connected.
    @Published public private(set) var battery: Int?
    @Published public private(set) var update = Update.idle
    @Published public private(set) var appWork: AppWork?
    @Published public private(set) var apps: [PebbleShelfItem] = []
    /// Privacy Lock. While it is on nothing of the watch is shown, and nothing is done but to lock it too.
    @Published public private(set) var isLocked = true
    /// The user lets this device use the watch's microphone for Ambient Listening. Asked for each watch and on each
    /// device, and off until then.
    @Published public private(set) var mayListen = false
    /// The watch says that it does, and shows a red dot for it.
    @Published public private(set) var isListening = false
    /// True while the user is actively streaming a voice note from the watch.
    @Published public private(set) var isRecordingVoiceNote = false
    /// Feature toggles persisted on this device (all default on except Ambient mic hand-off).
    @Published public private(set) var allowVoiceNotes = true
    @Published public private(set) var allowMarks = true
    @Published public private(set) var allowStrikes = true
    @Published public private(set) var showDayRing = true
    /// Last observable watch activity for the settings screen. Cleared when locked.
    @Published public private(set) var lastActivity: Activity?

    public var host: AloWatchHost

    private let radio: AloWatchRadio
    private let role: Role
    private let keys: AloWatchKeyStore
    private let feed: AloReleaseFeed
    private let shelf: PebbleShelf
    private let file: AloWatchCardFile
    private let policy: AloInstallPolicy
    let timing: Timing
    private let now: () -> Date

    struct Timing: Sendable {
        /// Before another app's packets are taken for its session.
        var listen: TimeInterval = 1.5
        var subscribe: TimeInterval = 60
        /// The watch lets nobody but the phone have it for half a minute after that has left.
        var guestWait: TimeInterval = 35
        var retry: TimeInterval = 3
        var strength: TimeInterval = 5
        var restart: TimeInterval = 180
        /// The longest that a wearer can talk into the watch in one go.
        var jot: TimeInterval = 600
        var packets = PebblePPoGATT.Timing()
        var transfer = PebbleTransfer.Timing()
    }

    private var card: AloWatchCard { didSet { if card != oldValue { file.save(card) } } }
    private var record: AloWatchRecord?
    private var power = AloRadioPower.unknown
    private var isPowered = false
    private var target: UUID?
    private var ports: Set<AloWatchPort> = []
    private var info: AloWatchInfo?
    private var ownership: PebbleLinkStatus?
    private var isControlOn = false
    private var pair: AloPairing?
    private var session: AloSession?
    private var isWatchGhost = false
    private var wasGhostOn = false
    private var isCharging = false
    private var toldState: AloPhoneState?
    /// What is being taken in of the watch's microphone.
    private var stream: AloAudioStream?
    private var day: AloEnsoDay?
    private var refusals = 0
    /// Watches that turned out to be somebody else's. All of them look the same until they are asked for a proof, and
    /// each has room for one connection, which is not this device's to take.
    private var strangers: Set<UUID> = []
    /// The system of this device had a link with the watch before this app did: it is not a stranger's.
    private var isLinkedHere = false
    private var retry: Task<Void, Never>?
    private var pulse: Task<Void, Never>?
    private var work: Task<Void, Never>?
    private var bondTries = 0
    private var protocolSession: PebbleSession?
    private var opening: Task<PebbleSession, Error>?
    private var hasHeardOthers = false
    private var waiters: [(port: AloWatchPort, answer: CheckedContinuation<Bool, Never>)] = []
    private var bundle: AloFirmwareBundle?
    private var expected: (version: AloOSVersion, giveUp: Task<Void, Never>)?

    init(
        radio: AloWatchRadio, role: Role, keys: AloWatchKeyStore, feed: AloReleaseFeed, folder: URL, policy: AloInstallPolicy = .standard,
        host: AloWatchHost? = nil, timing: Timing = Timing(), now: @escaping () -> Date = { Date() }
    ) {
        self.radio = radio
        self.role = role
        self.keys = keys
        self.feed = feed
        self.policy = policy
        self.host = host ?? AloWatchHost()
        self.timing = timing
        self.now = now
        shelf = PebbleShelf(folder: folder.appendingPathComponent("Apps", isDirectory: true))
        file = AloWatchCardFile(folder: folder)
        card = file.load()
        radio.onEvent = { [weak self] in self?.take($0) }
    }

    /// - Parameter folder: in the app's own container, where no extension can look.
    public convenience init(radio: AloWatchRadio, role: Role, folder: URL, isLockedOnDisk: @escaping @Sendable () -> Bool) {
        self.init(radio: radio, role: role, keys: AloWatchKeyStore(), feed: AloReleaseFeed(isLocked: isLockedOnDisk), folder: folder)
    }

    deinit {
        retry?.cancel()
        pulse?.cancel()
        work?.cancel()
    }

    /// Whether there is a watch to speak of. Bluetooth is not touched, nor asked for, before there is.
    public var hasWatch: Bool { record?.key != nil || card.id != nil }
    /// Custom name if set (and unlocked), otherwise the watch model name.
    public var displayName: String { name ?? board?.kind.name ?? "Pebble Watch" }
    public var isConnected: Bool { session?.isOpen == true }
    /// Whether this `alo os` knows how to.
    public var canListen: Bool { info?.canListen ?? version.map { $0 >= AloOSVersion(0, 2, 0) } ?? false }
    /// `alo os` goes on through the device the watch is paired with. A guest may only when the watch has none.
    public var canInstall: Bool { target != nil && (role == .phone || ownership?.mayPair == true) }

    // MARK: - Privacy Lock

    /// Read anew. Whatever is found out here holds for the screen as well.
    @discardableResult
    private func mayGoOn() -> Bool {
        let locked = host.isLocked()
        if locked != isLocked { lockChanged(to: locked) }
        return !locked
    }

    /// Privacy Lock was switched on this device, or Yap came to the front.
    public func refreshLock() { mayGoOn() }

    private func lockChanged(to locked: Bool) {
        isLocked = locked
        if locked {
            // Nothing that was begun goes on behind it, and the screen has nothing left to show.
            endRecording(isKept: false)
            stopListening()
            if pairing != nil { cancelPairing() }
            if update.isRunning, expected == nil { work?.cancel() }
            if appWork != nil { work?.cancel() }
            (name, board, version, battery, apps, mayListen) = (nil, nil, nil, nil, [], false)
            (isRecordingVoiceNote, lastActivity) = (false, nil)
            closeProtocol()
        } else {
            show()
            if record == nil { load() }
        }
        act(card.lock.switched(isLockedHere: locked, isConnected: isConnected))
        if !locked {
            send(.requestStatus)
            tellState(isNew: true)
            begin()
            if isConnected, role == .phone { keepProtocolOpen() }
        }
    }

    private func act(_ action: AloLockSync.Action?) {
        // A Mac's own lock comes and goes with its screen, many times a day, and says nothing about the wearer. It only
        // follows the watch, once for each time that locks.
        if role == .guest {
            guard action == .lockHere, card.followedLock != card.lock.number else { return }
            card.followedLock = card.lock.number
            host.lock()
            mayGoOn()
            return
        }
        switch action {
        case .lockWatch:
            send(.lock)
            // For the number of this lock, without which nobody can undo it.
            send(.requestStatus)
        case .unlockWatch(let number): send(.unlock(number))
        case .lockHere:
            host.lock()
            mayGoOn()
        case nil: break
        }
    }

    private func show() {
        name = card.name
        board = info?.board ?? card.board
        version = info?.version ?? card.version
        apps = shelf.items
        mayListen = card.mayListen == true
        allowVoiceNotes = card.allowVoiceNotes ?? true
        allowMarks = card.allowMarks ?? true
        allowStrikes = card.allowStrikes ?? true
        showDayRing = card.showDayRing ?? true
    }

    /// Renames the watch on this device. Empty resets to the default model name.
    public func setName(_ raw: String) {
        guard mayGoOn(), hasWatch else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = cleaned.isEmpty ? nil : String(cleaned.prefix(40))
        guard card.name != next else { return }
        card.name = next
        name = next
    }

    public func setAllowVoiceNotes(_ next: Bool) {
        guard mayGoOn(), hasWatch else { return }
        (card.allowVoiceNotes, allowVoiceNotes) = (next, next)
        settle()
    }

    public func setAllowMarks(_ next: Bool) {
        guard mayGoOn(), hasWatch else { return }
        (card.allowMarks, allowMarks) = (next, next)
    }

    public func setAllowStrikes(_ next: Bool) {
        guard mayGoOn(), hasWatch else { return }
        (card.allowStrikes, allowStrikes) = (next, next)
    }

    public func setShowDayRing(_ next: Bool) {
        guard mayGoOn(), hasWatch else { return }
        (card.showDayRing, showDayRing) = (next, next)
        if next, let day { send(.enso(day)) }
    }

    /// Sends a short vibration pattern to the watch so the user can confirm the live link.
    public func buzzWatch() {
        guard mayGoOn(), isConnected else { return }
        send(.haptic([60, 80, 60]))
        lastActivity = Activity(label: "Watch buzzed", at: now())
    }

    /// Asks the connected watch for a fresh status reply so the user can verify the link is live.
    public func refreshWatchStatus() {
        guard mayGoOn(), isConnected else { return }
        send(.requestStatus)
        lastActivity = Activity(label: "Status check sent", at: now())
    }

    /// Stops an active voice-note recording running on the watch.
    public func stopVoiceNote() {
        guard mayGoOn(), isConnected, isRecordingVoiceNote else { return }
        send(.stopRecording)
    }

    // MARK: - Being there

    /// When the app starts, and when a key has come from another device. Without a watch it does nothing.
    public func start() {
        isLocked = host.isLocked()
        load()
        if !isLocked { show() }
        begin()
    }

    private func load() {
        // A Keychain that cannot be read is no reason to forget a watch: it is asked again.
        guard let found = try? keys.record() else { return }
        record = found
    }

    private func begin() {
        guard hasWatch else { return setLink(.none) }
        powerUp()
        guard power == .on else { return }
        look()
    }

    private func powerUp() {
        guard !isPowered else { return }
        isPowered = true
        radio.powerUp()
    }

    private func look() {
        guard power == .on, target == nil, pairing == nil, hasWatch else { return }
        // Without a key there is nothing a guest could say to the watch, unless it is the one that paired it.
        guard role == .phone || record?.key != nil || card.isPairedHere else { return }
        setLink(.away)
        // A watch that is not paired with this device through the system goes by another name every now and then.
        radio.look(known: role == .phone || card.isPairedHere ? card.id : nil, unpaired: false)
    }

    private func setLink(_ next: Link) { if link != next { link = next } }

    private func later(_ seconds: TimeInterval, _ work: @escaping @MainActor () -> Void) {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, self != nil else { return }
            work()
        }
    }

    // MARK: - What the radio says

    private func take(_ event: AloRadioEvent) {
        // First of all, for every one of them. What is still done under the lock says so where it is done.
        mayGoOn()
        switch event {
        case .power(let next): powerChanged(next)
        case .sighted(let sighting): sighted(sighting)
        case .connected(let id, let ports): connected(id, ports)
        case .disconnected(let id): if id == target { disconnected() }
        case .subscribed(let port, let isOn): subscribed(port, isOn)
        case .value(let port, let data): received(port, data)
        case .written(let port, let error): if port == .control { written(error) }
        case .failed(let port): answered(port, false)
        case .strength(let value): if isConnected, !isLocked, host.state().contains(.ambient) { host.strength(Double(value)) }
        }
    }

    private func powerChanged(_ next: AloRadioPower) {
        power = next
        switch next {
        case .on:
            if case .looking = pairing { radio.look(known: nil, unpaired: true) } else { look() }
        case .off: setLink(.bluetoothOff)
        case .denied, .unsupported: setLink(.bluetoothDenied)
        case .unknown: break
        }
        guard next != .on else { return }
        if target != nil { disconnected() }
        if next != .unknown {
            setLink(next == .off ? .bluetoothOff : .bluetoothDenied)
            if pairing != nil { pairing = .failed(.failed) }
        }
    }

    private func sighted(_ sighting: AloWatchSighting) {
        if case .looking(let known) = pairing {
            guard !isLocked else { return }
            pairing = .looking(known.filter { $0.id != sighting.id } + [sighting])
        } else if target == nil, pairing == nil, !strangers.contains(sighting.id),
                  sighting.id == card.id || record?.key != nil && (card.id == nil || role == .guest) {
            // Whether it is this user's is found out by asking it for a proof.
            isLinkedHere = sighting.isLinked && role == .phone
            connect(sighting.id)
        }
    }

    private func connect(_ id: UUID) {
        radio.stopLooking()
        target = id
        // One that is known may be connected to for hours before it comes near.
        setLink(pairing == nil ? .away : .connecting)
        radio.connect(id)
    }

    private func connected(_ id: UUID, _ found: Set<AloWatchPort>) {
        guard id == target else { return }
        (ports, info, ownership, isControlOn, refusals, bondTries) = (found, nil, nil, false, 0, 0)
        setLink(.connecting)
        if found.contains(.pebbleStatus), role == .phone || pairing != nil || card.isPairedHere { radio.read(.pebbleStatus) }
        guard found.contains(.info), found.contains(.control) else {
            // PebbleOS as it came. There is a watch, and `alo os` can be put on it.
            setLink(.noAloOS)
            if role == .guest, pairing == nil, !card.isPairedHere { return leave(for: timing.guestWait) }
            if pairing != nil { finishPairing(id) }
            settleUpdate()
            keepProtocolOpen()
            return
        }
        radio.read(.info)
    }

    private func disconnected() {
        let wasOpen = isConnected
        // The watch sends nothing of it again: what came is all there is.
        endRecording(isKept: true)
        isListening = false
        (target, ports, info, ownership, isControlOn, session, battery) = (nil, [], nil, nil, false, nil, nil)
        (toldState, isWatchGhost, isCharging) = (nil, false, false)
        opening?.cancel()
        opening = nil
        pulse?.cancel()
        pulse = nil
        protocolSession?.disconnected()
        protocolSession = nil
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.answer.resume(returning: false) }
        if wasOpen { host.linked(false) }
        if pairing != nil, pair != nil || pairing == .connecting {
            pair = nil
            pairing = .failed(.failed)
        }
        guard power == .on else { return }
        setLink(hasWatch ? .away : .none)
        // At once on the iPhone. A guest gives it the time to come back first.
        later(role == .guest ? timing.guestWait : 0) { [weak self] in self?.look() }
    }

    private func leave(for seconds: TimeInterval) {
        radio.disconnect()
        disconnected()
        later(seconds) { [weak self] in self?.look() }
    }

    /// What the watch says of itself, once it is known to be this user's.
    private func remember() {
        if let info { (card.board, card.version) = (info.board, info.version) }
        if !isLocked { show() }
    }

    private func subscribed(_ port: AloWatchPort, _ isOn: Bool) {
        // That it is off is what was asked for a moment ago, and no answer to whoever turns it on again now.
        if isOn { answered(port, true) }
        guard port == .control, isOn, !isControlOn else { return }
        isControlOn = true
        talk()
    }

    private func answered(_ port: AloWatchPort, _ isGood: Bool) {
        let waiting = waiters.filter { $0.port == port }
        waiters.removeAll { $0.port == port }
        waiting.forEach { $0.answer.resume(returning: isGood) }
    }

    /// Has `ask` ask the radio for something of `port`, and waits for it.
    private func wait(for port: AloWatchPort, _ ask: () -> Void) async -> Bool {
        let limit = Task { [weak self, timing] in
            try? await Task.sleep(for: .seconds(timing.subscribe))
            if !Task.isCancelled { self?.answered(port, false) }
        }
        defer { limit.cancel() }
        return await withCheckedContinuation { answer in
            waiters.append((port, answer))
            ask()
        }
    }

    private func received(_ port: AloWatchPort, _ data: Data) {
        switch port {
        case .info:
            guard let found = AloWatchInfo(data) else { return setLink(.noAloOS) }
            info = found
            if target == card.id { remember() }
            guard found.protocolVersion <= AloSession.newest, found.protocolVersion > 0 else { return setLink(.needsAppUpdate) }
            settleUpdate()
            if isControlOn { return talk() }
            // First, so that it is on when there is a session.
            if ports.contains(.audio) { radio.subscribe(.audio, true) }
            radio.subscribe(.control, true)
        case .pebbleStatus:
            ownership = PebbleLinkStatus(data)
            answered(port, ownership != nil)
        case .control: heard(data)
        case .audio: heard(audio: data)
        case .protocolFromWatch:
            guard let protocolSession, !isLocked else {
                hasHeardOthers = true
                return
            }
            protocolSession.receive(data)
        case .enso, .protocolToWatch: break
        }
    }

    private func written(_ error: UInt8?) {
        guard let error else { return }
        if pair != nil, error == 0x05 || error == 0x0F {
            // The system is asking the user to pair the two, on this screen and on the watch. Again after that.
            pair = nil
            bondTries += 1
            guard bondTries < 12 else { return failPairing(.ownedElsewhere) }
            return later(timing.retry) { [weak self] in self?.talk() }
        }
        refusals += 1
        guard refusals < 5 else { return leave(for: timing.guestWait) }
        switch error {
        // The watch started again, or another of the user's devices took over. Several frames may hear so at once,
        // and one new session is enough.
        case 0x80: if session?.isOpen == true { talk() }
        // The exchange about how long a frame may be is not over yet.
        case 0x11: later(timing.retry) { [weak self] in self?.talk() }
        default: break
        }
    }

    // MARK: - Talking

    /// Begins what there is to say: pairing, if that is what somebody is doing, or a session.
    private func talk() {
        guard isControlOn, let info, pair == nil else { return }
        // The watch has just got its `alo os` from here: what comes next is to pair it, and nobody has to ask for that.
        if case .done = update, record?.key == nil, pairing == nil, !info.isPaired, !isLocked { pairing = .connecting }
        if pairing != nil {
            if case .failed = pairing { return }
            guard !isLocked else { return failPairing(.locked) }
            guard !info.isPaired else { return failPairing(.alreadyPaired) }
            guard let ownership else {
                // Not before it is known whose watch it is.
                Task { [weak self] in
                    guard let self else { return }
                    let isKnown = await self.wait(for: .pebbleStatus) { self.radio.read(.pebbleStatus) }
                    if isKnown { self.talk() } else { self.failPairing(.failed) }
                }
                return
            }
            guard ownership.mayPair else { return failPairing(.ownedElsewhere) }
            var next = AloPairing()
            let steps = next.start()
            pair = next
            return run(steps)
        }
        guard let key = record?.key else { return setLink(.notRecognized) }
        open(key, version: max(min(AloSession.newest, info.newestVersion), card.spoken))
    }

    private func open(_ key: AloWatchKey, version: UInt8) {
        // A new session has nothing of the one before it.
        endRecording(isKept: true)
        isListening = false
        var next = AloSession(key: key, version: version)
        let steps = next.start()
        session = next
        run(steps)
    }

    private func heard(_ frame: Data) {
        if pair != nil, let (version, op, payload) = AloClearFrame.read(frame), op.rawValue <= AloOp.pairAbort.rawValue {
            guard version == 1, !isLocked else { return failPairing(.locked) }
            let steps = pair?.receive(op, payload) ?? []
            return run(steps)
        }
        let steps = session?.receive(frame) ?? []
        run(steps)
    }

    private func run(_ steps: [AloPairing.Step]) {
        for step in steps {
            switch step {
            case .write(let frame): radio.write(frame, to: .control)
            case .code(let code): pairing = .code(code)
            case .paired(let key): paired(key)
            case .failed(let reason):
                pair = nil
                switch reason {
                case .declined, .busy: failPairing(.declined)
                case .timeout: failPairing(.timeout)
                case .locked: failPairing(.locked)
                case .alreadyPaired: failPairing(.alreadyPaired)
                case .mismatch: failPairing(.mismatch)
                case .version, .failed: failPairing(.failed)
                }
            }
        }
    }

    private func run(_ steps: [AloSession.Step]) {
        for step in steps {
            switch step {
            case .write(let frame): radio.write(frame, to: .control)
            case .opened(let status): opened(status)
            case .message(let message): take(message)
            case .failed(let reason):
                session = nil
                switch reason {
                // Said in the clear, so anybody near could have. The key stays: only somebody who pairs again
                // replaces it.
                case .notPaired, .wrongProof:
                    if let target, !isLinkedHere, target != card.id || role == .guest && !card.isPairedHere {
                        strangers.insert(target)
                        leave(for: timing.retry)
                    } else { setLink(.notRecognized) }
                case .wait: leave(for: timing.guestWait)
                case .version: setLink(.needsAppUpdate)
                }
            }
        }
    }

    private func opened(_ status: AloWatchStatus) {
        refusals = 0
        if status.speaksNewer, let session, session.version < AloSession.newest, let key = record?.key {
            // Sealed, so this is true, and what the watch says to anybody was not. Nothing is said in this one.
            self.session = nil
            card.spoken = session.version + 1
            return open(key, version: card.spoken)
        }
        card.id = target
        remember()
        card.spoken = max(card.spoken, session?.version ?? 1)
        setLink(.connected)
        host.linked(true)
        toldState = nil
        take(status)
        // It began while nobody here could hear it. A recording says so itself in every other case.
        if status.isRecording { send(.stopRecording) }
        tellState(isNew: true)
        if let day { send(.enso(day)) }
        if role == .phone { keepProtocolOpen() }
        startPulse()
    }

    private func take(_ status: AloWatchStatus) {
        if !isLocked { battery = status.battery }
        isCharging = status.isCharging
        isWatchGhost = status.isGhost
        act(card.lock.status(isLocked: status.isLocked, number: status.lockNumber, isLockedHere: isLocked))
        matchGhost()
        if let body = status.body, body != .unknown, mayTakeIn { host.context(now(), [.body(status.isCharging ? .onCharger : body)]) }
        let isListening = !isLocked && status.isListening
        if isListening != self.isListening { self.isListening = isListening }
        if toldState != nil { settle() }
    }

    /// Whether anything about the wearer may be taken in now. Every word of it is asked again each time. What comes
    /// while it may not is gone.
    private var mayTakeIn: Bool { !host.isLocked() && !host.isGhost() && !isWatchGhost && host.state().contains(.ambient) }

    private func take(_ message: AloMessage) {
        switch message {
        case .status(let status): take(status)
        case .locked(let number): act(card.lock.watchLocked(number, isLockedHere: isLocked))
        case .ghostMode(let isOn, _):
            isWatchGhost = isWatchGhost || isOn
            // Asking for less to be recorded is always granted, and for more only with the lock off.
            guard isOn || !isLocked else { return }
            host.setGhost(isOn)
            matchGhost()
            settle()
        case .event(let event): take(event)
        case .recording(let state): recording(state)
        case .unpaired: forgetKey()
        case .pause(let request): if !isLocked { host.pause(request) }
        case .context(let date, let all):
            guard mayTakeIn else { return }
            // By its own clock, unless that is plainly wrong.
            let now = now()
            host.context(abs(now.timeIntervalSince(date)) < 300 ? date : now, all)
        case .result(let op, let result):
            if op == AloOp.unlock.rawValue {
                if result == .done {
                    card.lock.unlocked()
                    tellState(isNew: true)
                } else if result == .staleLock {
                    // A new lock crossed it. What the watch says next is what counts.
                    send(.requestStatus)
                }
            } else if op == AloOp.lock.rawValue, result != .done { send(.lock) }
        }
    }

    private func take(_ event: AloWatchEvent) {
        // Only the iPhone says that something is done: a mark is for its journal, and a strike for all of them. A Mac
        // forgets what it has of that minute, and leaves the word for the iPhone.
        if role == .guest {
            guard case .strike(let seconds) = event.kind, !card.handled.contains(event.number),
                  host.strike(event.date.addingTimeInterval(-seconds), event.date) else { return }
            return card.handle(event.number)
        }
        guard !card.handled.contains(event.number) else { return send(.acknowledge(event.number)) }
        let isDone: Bool
        switch event.kind {
        // Forgetting is what the lock is for, too.
        case .strike(let seconds):
            guard card.allowStrikes ?? true else { return }
            isDone = host.strike(event.date.addingTimeInterval(-seconds), event.date)
            if isDone, !isLocked { lastActivity = Activity(label: "Last minute struck", at: now()) }
        case .mark:
            guard card.allowMarks ?? true else { return }
            isDone = !host.isLocked() && host.mark(event)
            if isDone, !isLocked { lastActivity = Activity(label: "Moment marked", at: now()) }
        case .stopAnswer:
            host.stopAnswer()
            isDone = true
        }
        // First the work, then the word that it is done. One that could not be is kept by the watch.
        guard isDone else { return }
        card.handle(event.number)
        send(.acknowledge(event.number))
    }

    /// The switch is the same on both. Either one turns it on, and this device turns it off.
    private func matchGhost() {
        guard isConnected else { return }
        let isOn = host.isGhostOn()
        defer { wasGhostOn = isOn }
        if isOn, !isWatchGhost {
            isWatchGhost = true
            send(.ghostMode(true, lock: card.lock.number))
        } else if !isOn, wasGhostOn, isWatchGhost {
            isWatchGhost = false
            send(.ghostMode(false, lock: card.lock.number))
        }
    }

    private func send(_ command: AloCommand) {
        guard let frame = session?.seal(command) else { return }
        radio.write(frame, to: command.channel == .enso ? .enso : .control)
    }

    // MARK: - What the watch is told

    /// Something of `AloWatchHost.state`, or Ghost Mode, has changed.
    public func stateChanged() {
        guard mayGoOn() else { return }
        matchGhost()
        settle()
        startPulse()
    }

    /// The watch hears of what has changed, and what may not go on any longer ends.
    private func settle() {
        tellState(isNew: false)
        if let stream, !mayTake(stream.recording.kind) { breakOff() }
    }

    private func tellState(isNew: Bool) {
        let state = state
        guard isConnected, !isLocked, isNew || state != toldState else { return }
        toldState = state
        send(.phoneState(state))
        if isNew, card.showDayRing ?? true, let day { send(.enso(day)) }
    }

    /// The ring of today, or nil for none. Sent again now and then: the watch lets go of an old one.
    public func setDay(_ next: AloEnsoDay?) {
        guard mayGoOn() else { return }
        day = next
        if card.showDayRing ?? true, let next { send(.enso(next)) }
    }

    /// The strength of the link is only asked for while Ambient Listening depends on it.
    private func startPulse() {
        pulse?.cancel()
        pulse = nil
        guard isConnected, host.state().contains(.ambient) else { return }
        pulse = Task { [weak self, timing] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(timing.strength))
                guard !Task.isCancelled, let self else { return }
                if !self.host.isLocked() { self.radio.readStrength() }
            }
        }
    }

    // MARK: - Its microphone

    /// What the watch is told. That it may listen is only in there while every single thing it takes is so, and each of
    /// them is asked for anew.
    private var state: AloPhoneState {
        let state = host.state().subtracting(.mayListen)
        guard card.mayListen == true, info?.canListen == true, (session?.version ?? 1) >= 2, mayTakeIn, host.needsEars() else { return state }
        // Ambient Listening goes on, on the wrist.
        return state.subtracting(.paused).union(.mayListen)
    }

    public func setMayListen(_ next: Bool) {
        guard mayGoOn(), hasWatch else { return }
        (card.mayListen, mayListen) = (next, next)
        settle()
    }

    /// At once, and not only when the watch hears of the lock: one that is with a Mac never does.
    private func stopListening() {
        isListening = false
        guard toldState?.contains(.mayListen) == true else { return }
        toldState = []
        send(.phoneState([]))
    }

    /// What the wearer says into the watch is theirs, and needs no Ambient Listening. What the watch hears by itself
    /// needs all of it.
    private func mayTake(_ kind: AloRecording.Kind) -> Bool {
        mayKeep && (kind == .jot ? (host.takesJots() && (card.allowVoiceNotes ?? true)) : state.contains(.mayListen))
    }

    private var mayKeep: Bool { !host.isLocked() && !host.isGhost() && !isWatchGhost }

    private func recording(_ new: AloRecordState) {
        guard new.isOn else {
            guard new.number == stream?.recording.number else { return }
            return endRecording(isKept: new.end?.isKept ?? false)
        }
        // The end of the one before was lost.
        endRecording(isKept: true)
        guard new.isPlayable, let kind = new.kind, mayTake(kind) else {
            // The red bar goes. The red dot goes by itself, once the watch is told that it may not listen.
            if new.kind != .ambient { send(.stopRecording) }
            return settle()
        }
        let now = now(), recording = AloRecording(number: new.number, kind: kind, startedAt: abs(now.timeIntervalSince(new.clock)) < 300 ? new.clock : now)
        guard let next = AloAudioStream(recording) else { return send(.stopRecording) }
        stream = next
        if kind == .jot {
            isRecordingVoiceNote = true
            if !isLocked { lastActivity = Activity(label: "Streaming voice note", at: now) }
        }
        host.audio(.began(recording))
    }

    private func heard(audio frame: Data) {
        // It counts as heard even when nobody wants it.
        guard let plain = session?.receive(audio: frame), let packet = AloAudioPacket(plain), var stream else { return }
        guard mayTake(stream.recording.kind) else { return breakOff() }
        guard let samples = stream.take(packet) else { return }
        self.stream = stream
        host.audio(.heard(stream.recording, samples))
        if stream.recording.kind == .jot, stream.seconds >= timing.jot { breakOff() }
    }

    /// Two ticks: what the watch says itself when nothing was kept.
    public func tellNothingWasKept() {
        guard mayGoOn() else { return }
        send(.haptic([20, 90, 20]))
    }

    /// It may not go on. What came before that may stay, unless this is Privacy Lock or Ghost Mode.
    private func breakOff() {
        if stream?.recording.kind == .jot { send(.stopRecording) }
        endRecording(isKept: true)
    }

    private func endRecording(isKept: Bool) {
        guard let ended = stream?.recording else { return }
        stream = nil
        if ended.kind == .jot {
            isRecordingVoiceNote = false
            if !isLocked {
                lastActivity = Activity(label: isKept && mayKeep ? "Voice note received" : "Voice note discarded", at: now())
            }
        }
        host.audio(.ended(ended, isKept: isKept && mayKeep))
    }

    // MARK: - Pairing

    /// Looks for a watch to pair. The first time, this is when the system asks for Bluetooth.
    public func beginPairing() {
        guard mayGoOn(), !update.isRunning else { return }
        retry?.cancel()
        if target != nil, isControlOn, link == .notRecognized {
            // It is right here.
            pairing = .connecting
            return talk()
        }
        if target != nil {
            radio.disconnect()
            disconnected()
            retry?.cancel()
        }
        pairing = .looking([])
        powerUp()
        if power == .on { radio.look(known: nil, unpaired: true) }
    }

    public func pair(with sighting: AloWatchSighting) {
        guard mayGoOn(), case .looking = pairing else { return }
        pairing = .connecting
        // One that no other app has a link with was not paired by another app either.
        card.isPairedHere = !sighting.isLinked
        connect(sighting.id)
    }

    public func cancelPairing() {
        guard pairing != nil else { return }
        let steps = pair?.cancel() ?? []
        for case .write(let frame) in steps { radio.write(frame, to: .control) }
        pair = nil
        pairing = nil
        radio.stopLooking()
        guard target != nil else { return look() }
        if link != .connected, link != .noAloOS { leave(for: timing.retry) }
    }

    private func failPairing(_ problem: Pairing.Problem) {
        guard pairing != nil else { return }
        pair = nil
        pairing = .failed(problem)
    }

    private func paired(_ key: AloWatchKey) {
        pair = nil
        let next = AloWatchRecord(key: key, changedAt: now())
        // The watch is told only that it is paired. If the key cannot be kept, pairing has to be done again.
        guard (try? keys.keep(next)) != nil else { return failPairing(.failed) }
        record = next
        (card.lock, card.handled, card.spoken, card.mayListen, mayListen) = (AloLockSync(), [], 1, nil, false)
        if let target { finishPairing(target) }
        host.keyChanged()
        talk()
    }

    private func finishPairing(_ id: UUID) {
        card.id = id
        remember()
        strangers = []
        pairing = nil
    }

    /// Lets go of the watch, on this device and on the others.
    public func forget() {
        guard mayGoOn(), !update.isRunning else { return }
        send(.unpair)
        forgetKey()
        letGo()
    }

    private func forgetKey() {
        guard record?.key != nil else { return }
        let next = AloWatchRecord(key: nil, changedAt: now())
        _ = try? keys.keep(next)
        record = next
        endRecording(isKept: true)
        isListening = false
        session = nil
        host.linked(false)
        setLink(target == nil ? .none : .notRecognized)
        host.keyChanged()
    }

    /// The iPhone is looking for the watch, and a Mac has it.
    public func giveUpWatch() {
        guard role == .guest, target != nil, !update.isRunning, appWork == nil else { return }
        leave(for: timing.guestWait * 2)
    }

    /// Another of the user's devices has said what it knows of the watch.
    public func keyArrived() {
        let before = record?.key
        load()
        guard let record, record.key != before else { return }
        guard record.key != nil else {
            // Forgotten there. This device may be the one that can tell the watch.
            if !isLocked { send(.unpair) }
            return letGo()
        }
        (card.lock, card.spoken, strangers) = (AloLockSync(), 1, [])
        if target != nil {
            radio.disconnect()
            disconnected()
        }
        begin()
    }

    /// Nothing is left here of a watch that was forgotten.
    private func letGo() {
        shelf.removeAll()
        card = AloWatchCard()
        (name, board, version, apps, mayListen) = (nil, nil, nil, [], false)
        (allowVoiceNotes, allowMarks, allowStrikes, showDayRing) = (true, true, true, true)
        (isRecordingVoiceNote, lastActivity) = (false, nil)
        setLink(.none)
        // After the watch has heard it.
        later(timing.retry) { [weak self] in
            guard let self, self.target != nil else { return }
            self.radio.disconnect()
            self.disconnected()
        }
    }

    // MARK: - The Pebble Protocol

    /// Opens it for as long as something needs it. Throws rather than get between another app and the watch.
    private func openProtocol() async throws -> PebbleSession {
        guard mayGoOn() else { throw AloInstallFailure.locked }
        if let protocolSession, protocolSession.isOpen { return protocolSession }
        let task = opening ?? Task { [weak self] in
            guard let self else { throw CancellationError() }
            defer { self.opening = nil }
            do { return try await self.openAnew() } catch {
                self.closeProtocol()
                // Another app looks after this watch.
                if AloInstallFailure(error) == .crowded { self.card.isPairedHere = false }
                throw error
            }
        }
        opening = task
        let session = try await task.value
        try Task.checkCancellation()
        return session
    }

    private func openAnew() async throws -> PebbleSession {
        guard target != nil else { throw AloInstallFailure.lost }
        guard ports.contains(.protocolFromWatch), ports.contains(.protocolToWatch) else { throw Problem.unsupported }
        // Subscribing has the system pair the two. With a watch that has a phone, that would take it from the phone.
        if ownership == nil, ports.contains(.pebbleStatus) { _ = await wait(for: .pebbleStatus) { radio.read(.pebbleStatus) } }
        guard let ownership, ownership.mayPair else { throw Problem.ownedElsewhere }
        hasHeardOthers = false
        guard await wait(for: .protocolFromWatch, { radio.subscribe(.protocolFromWatch, true) }) else { throw AloInstallFailure.lost }
        try await Task.sleep(for: .seconds(timing.listen))
        guard mayGoOn() else { throw AloInstallFailure.locked }
        guard !hasHeardOthers else { throw AloInstallFailure.crowded }
        #if os(macOS)
        let next = PebbleSession(isMac: true, timing: timing.packets)
        #else
        let next = PebbleSession(isMac: false, timing: timing.packets)
        #endif
        next.writeLimit = radio.writeLimit
        next.write = { [weak self] in self?.radio.write($0, to: .protocolToWatch) }
        next.onMessage = { [weak self] in self?.asked($0) }
        next.onLost = { [weak self] failure in
            guard let self else { return }
            if failure == .crowded { self.card.isPairedHere = false }
            self.closeProtocol()
        }
        protocolSession = next
        try await next.open()
        next.setTime(now())
        return next
    }

    private func closeProtocol() {
        opening?.cancel()
        opening = nil
        protocolSession?.close()
        protocolSession = nil
        if target != nil, ports.contains(.protocolFromWatch) { radio.subscribe(.protocolFromWatch, false) }
    }

    /// On a watch that this app paired, nobody else sets the time or has its watchfaces.
    private func keepProtocolOpen() {
        guard card.isPairedHere, !isLocked, protocolSession == nil, opening == nil else { return }
        Task { [weak self] in _ = try? await self?.openProtocol() }
    }

    /// Leaves the Pebble Protocol to whoever else wants it, once the watch has heard the last word.
    private func finishProtocol() async {
        guard !card.isPairedHere, let session = protocolSession else { return }
        // On its own: whoever stopped the work did not mean this.
        await Task { await session.settle() }.value
        if session === protocolSession { closeProtocol() }
    }

    /// The clock or the time zone of this device changed.
    public func timeChanged() {
        guard mayGoOn(), let protocolSession, protocolSession.isOpen else { return }
        protocolSession.setTime(now())
    }

    /// The watch has the name of an app and wants its files again.
    private func asked(_ message: PebbleMessage) {
        guard let fetch = PebbleAppFetch(message), let protocolSession else { return }
        guard mayGoOn(), work == nil, let kind = (info?.board ?? card.board)?.kind, let data = shelf.data(fetch.id),
              let bundle = try? PebbleAppBundle(data, for: kind)
        else { return protocolSession.send(PebbleRequest.fetch(work == nil ? .unknownApp : .busy)) }
        run { manager in
            try await manager.installer(protocolSession).send(bundle, as: fetch.number) { _ in }
        }
    }

    private func installer(_ session: PebbleSession) -> PebbleAppInstaller {
        PebbleAppInstaller(session: session, timing: timing.transfer, isLocked: { [weak self] in self?.host.isLocked() ?? true })
    }

    /// One thing at a time. `done` is told when the next may begin, with what went wrong if anything did.
    private func run(
        _ job: @escaping @MainActor (AloWatchManager) async throws -> Void, done: @escaping @MainActor (AloWatchManager, Error?) -> Void = { _, _ in }
    ) {
        guard work == nil else { return }
        work = Task { [weak self] in
            guard let self else { return }
            var problem: Error?
            do { try await job(self) } catch { problem = error }
            await self.finishProtocol()
            self.work = nil
            done(self, problem)
        }
    }

    // MARK: - alo os

    /// Gets the latest `alo os` for this very board, if the watch does not have it yet, and puts it on.
    public func installOS() {
        guard mayGoOn(), work == nil, target != nil, pairing == nil else { return }
        update = .checking
        run { manager in
            try await manager.install()
        } done: { manager, error in
            guard let error else { return }
            switch error {
            case let error as AloReleaseFeed.Failure: manager.update = .failed(error == .locked ? .install(.locked) : .download(error))
            case Problem.ownedElsewhere: manager.update = .failed(.ownedElsewhere)
            case Problem.unsupported: manager.update = .failed(.install(.unknownWatch))
            default:
                let failure = AloInstallFailure(error)
                // Whoever stopped it knows that they did.
                manager.update = failure == .cancelled ? (manager.isLocked ? .failed(.install(.locked)) : .idle) : .failed(.install(failure))
            }
        }
    }

    private func install() async throws {
        // The watch runs from the half that is not written to, but it has to last until it has started again.
        if let battery, battery < Self.leastBattery, !isCharging { throw AloInstallFailure.lowBattery }
        // What the watch says of itself without being asked for a proof is enough to see whether there is anything
        // to do. It is not enough to write to it.
        var newer: AloRelease?
        if let board = info?.board, let version = info?.version {
            guard policy.allows(board) else { throw AloInstallFailure.notYet(board) }
            let latest = try await feed.latest(for: board)
            guard latest.version > version else {
                update = .upToDate(version)
                return
            }
            newer = latest
        }
        let (board, _) = try AloFirmwareInstaller.target(try await openProtocol().watchVersion(), info: info, policy: policy)
        // The one that was found to be newer, and not whatever the list says when it is read again: an older one is as
        // well signed.
        let release: AloRelease
        if let newer { release = newer } else { release = try await feed.latest(for: board) }
        guard release.board == board else { throw AloInstallFailure.wrongBoard }
        update = .downloading(release.version)
        let bundle: AloFirmwareBundle
        if let kept = self.bundle, kept.board == board, kept.version == release.version { bundle = kept } else {
            bundle = try await feed.bundle(release)
            // Until it is on the watch, so that going on after a break needs no second download.
            self.bundle = bundle
        }
        update = .sending(bundle.version, 0)
        for attempt in 0... {
            guard mayGoOn() else { throw AloInstallFailure.locked }
            do {
                let installer = AloFirmwareInstaller(
                    session: try await openProtocol(), policy: policy, timing: timing.transfer, isLocked: { [weak self] in self?.host.isLocked() ?? true })
                try await installer.install(bundle, info: info) { [weak self] in self?.update = .sending(bundle.version, $0) }
                break
            } catch {
                guard AloInstallFailure(error) == .lost, attempt < 3 else { throw error }
                // It was carried away for a moment. The watch keeps what it has, and it goes on from there.
                try await waitForWatch()
            }
        }
        self.bundle = nil
        update = .restarting(bundle.version)
        let giveUp = Task { [weak self, timing] in
            try? await Task.sleep(for: .seconds(timing.restart))
            guard !Task.isCancelled, let self, self.expected != nil else { return }
            self.expected = nil
            self.update = .failed(.notStarted)
        }
        expected = (bundle.version, giveUp)
    }

    static let leastBattery = 50

    private func waitForWatch() async throws {
        let end = now().addingTimeInterval(timing.restart)
        while target == nil || ports.isEmpty {
            guard now() < end else { throw AloInstallFailure.lost }
            try await Task.sleep(for: .seconds(min(1, timing.retry)))
        }
    }

    public func cancelUpdate() {
        guard update.isRunning, expected == nil else { return }
        work?.cancel()
    }

    /// The watch is back. What it runs now is what counts, not what was sent.
    private func settleUpdate() {
        guard let expected else { return }
        expected.giveUp.cancel()
        self.expected = nil
        update = info?.version == expected.version ? .done(expected.version) : .failed(.notStarted)
    }

    // MARK: - Watchfaces

    /// - Parameter data: a `.pbw` file.
    public func add(app data: Data) {
        guard mayGoOn(), work == nil, target != nil else { return }
        appWork = .adding(0)
        run { manager in
            let session = try await manager.openProtocol()
            var kind = (manager.info?.board ?? manager.card.board)?.kind
            if kind == nil { kind = try await session.watchVersion().board?.kind }
            guard let kind else { throw AloInstallFailure.unknownWatch }
            let bundle = try PebbleAppBundle(data, for: kind)
            try await manager.installer(session).install(bundle) { [weak manager] in manager?.appWork = .adding($0) }
            try manager.shelf.add(bundle.header, file: data)
        } done: { $0.finishApps($1) }
    }

    public func remove(app id: UUID) {
        guard mayGoOn(), work == nil, target != nil else { return }
        appWork = .removing(id)
        run { manager in
            let session = try await manager.openProtocol()
            try await manager.installer(session).remove(id)
            manager.shelf.remove(id)
        } done: { $0.finishApps($1) }
    }

    private func finishApps(_ error: Error?) {
        apps = isLocked ? [] : shelf.items
        switch error {
        case nil: appWork = nil
        case Problem.ownedElsewhere?, Problem.unsupported?: appWork = .failed(.unknownWatch)
        case let error?:
            let failure = AloInstallFailure(error)
            appWork = failure == .cancelled || isLocked ? nil : .failed(failure)
        }
    }

    public func dismissProblem() {
        if case .failed = appWork { appWork = nil }
        if case .failed = update { update = .idle }
        if case .failed = pairing { cancelPairing() }
    }

    // MARK: - The key, for the user's other devices

    public var keyStore: AloWatchKeyStore { keys }
}
