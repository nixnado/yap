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
    /// This process goes on running for as long as the longest wait between two tries. When it may be put to sleep
    /// instead, the system has to be asked for the watch before that, or nobody asks again.
    public var staysAwake: () -> Bool = { true }
    /// In dBm, now and then while Ambient Listening is on.
    public var strength: (Double) -> Void = { _ in }
    /// The key of the watch is another one, or gone: the user's other devices are to hear of it.
    public var keyChanged: () -> Void = {}
    /// Watch identity or live telemetry changed (name, OS version, battery, signal, etc.) and should sync to paired devices.
    public var snapshotChanged: () -> Void = {}
    /// Privacy-safe technical optimization event emitted by the watch manager (event name + numeric/enum fields; never transcripts or secrets).
    public var onLog: (String, [String: String]) -> Void = { _, _ in }

    public init() {}
}

/// Live & synced hardware/radio/audio resource telemetry for the user's Pebble Watch.
/// Cleared fail-closed whenever Privacy Lock is enabled or the watch is forgotten.
public struct AloWatchTelemetry: Equatable, Sendable {
    public var isCharging = false
    public var body: AloBody?
    public var rssi: Int?
    public var rssiUpdatedAt: Date?
    public var writeLimitBytes = 0
    public var protocolVersion: UInt8?
    public var firmwareTag: String?
    public var firmwareCommit: String?
    public var runningSlot: Int?
    public var connectedSince: Date?
    public var lastStatusAt: Date?
    public var packetsSent = 0
    public var packetsReceived = 0
    public var controlErrors = 0
    public var reconnectCount = 0
    public var audioFramesReceived = 0
    public var audioFramesDropped = 0
    public var audioBytesReceived = 0
    public var audioSessionsCompleted = 0
    public var installedAppsCount = 0
    public var installedAppsBytes = 0
    public var portsCount = 0
    /// True when the displayed telemetry came from a synced peer (e.g. iPhone → Mac while watch is on iPhone).
    public var isFromPeerSnapshot = false
    public var isConnectedOnPeer = false
    public var peerUpdatedAt: Date?

    public init() {}

    /// 0..4 signal strength bars from BLE RSSI in dBm.
    public var signalBars: Int {
        guard let rssi else { return 0 }
        if rssi >= -60 { return 4 }
        if rssi >= -72 { return 3 }
        if rssi >= -84 { return 2 }
        return 1
    }

    public var signalQualityLabel: String {
        guard let rssi else { return "—" }
        if rssi >= -60 { return "Excellent" }
        if rssi >= -72 { return "Good" }
        if rssi >= -84 { return "Fair" }
        return "Weak"
    }

    public var bodyLabel: String {
        if isCharging { return "On charger" }
        switch body {
        case .still: return "On wrist · Still"
        case .onFeet: return "On wrist · Standing"
        case .walking: return "On wrist · Walking"
        case .inTransit: return "In transit"
        case .asleep: return "Asleep"
        case .offWrist: return "Off wrist"
        case .onCharger: return "On charger"
        case .unknown, nil: return "—"
        }
    }

    public var slotLabel: String? {
        guard let runningSlot else { return nil }
        return runningSlot == 0 ? "Slot A" : "Slot B"
    }

    public var audioDropRatePercent: Double {
        let total = audioFramesReceived + audioFramesDropped
        guard total > 0 else { return 0 }
        return (Double(audioFramesDropped) / Double(total)) * 100.0
    }
}

/// One privacy-safe watch telemetry/lifecycle event captured for ongoing performance and battery optimization.
/// Never contains spoken transcripts, message text, or keys.
public struct AloWatchLogEntry: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let at: Date
    public let event: String
    public let fields: [String: String]

    public init(id: UUID = UUID(), at: Date, event: String, fields: [String: String] = [:]) {
        self.id = id
        self.at = at
        self.event = event
        self.fields = fields
    }

    public var formattedLine: String {
        let ts = Self.isoFormatter.string(from: at)
        let kv = fields.keys.sorted().compactMap { key -> String? in
            guard let val = fields[key], !val.isEmpty else { return nil }
            let clean = val.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
            return "\(key)=\(clean)"
        }.joined(separator: " ")
        return kv.isEmpty ? "\(ts) [watch] \(event)" : "\(ts) [watch] \(event) \(kv)"
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(identifier: "UTC")
        return f
    }()
}

/// Rotating JSONL log store for watch telemetry events inside the app's private watch folder.
private final class AloWatchLogFile: @unchecked Sendable {
    private let fileURL: URL
    private let rotatedURL: URL
    private let lock = NSLock()
    private static let maxBytes = 256 * 1024
    private static let maxLoaded = 300

    init(folder: URL) {
        self.fileURL = folder.appendingPathComponent("watch-telemetry.jsonl")
        self.rotatedURL = folder.appendingPathComponent("watch-telemetry.1.jsonl")
    }

    func append(_ entry: AloWatchLogEntry) {
        lock.withLock {
            guard var data = try? JSONEncoder().encode(entry) else { return }
            data.append(0x0A)
            let fm = FileManager.default
            try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: fileURL.path) {
                if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size >= Self.maxBytes / 2 {
                    try? fm.removeItem(at: rotatedURL)
                    try? fm.moveItem(at: fileURL, to: rotatedURL)
                }
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                #if os(iOS)
                try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                #else
                try? data.write(to: fileURL, options: [.atomic])
                #endif
            }
        }
    }

    func loadRecent(limit: Int = maxLoaded) -> [AloWatchLogEntry] {
        lock.withLock {
            var all: [AloWatchLogEntry] = []
            for url in [rotatedURL, fileURL] {
                guard let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                for line in text.split(separator: "\n") {
                    guard let data = line.data(using: .utf8),
                          let entry = try? JSONDecoder().decode(AloWatchLogEntry.self, from: data) else { continue }
                    all.append(entry)
                }
            }
            return Array(all.suffix(limit))
        }
    }

    func clear() {
        lock.withLock {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: rotatedURL)
        }
    }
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
    /// Live and synced hardware, BLE, power, audio, and flash telemetry. Cleared fail-closed under Privacy Lock.
    @Published public private(set) var telemetry = AloWatchTelemetry()
    /// Recent privacy-safe watch diagnostic events for tuning battery, BLE, and audio reliability. Cleared when locked.
    @Published public private(set) var recentLogs: [AloWatchLogEntry] = []
    /// Official PebbleOS watch settings (display, backlight, quiet time, vibration, notifications, quick launch, units).
    /// Reset to defaults in memory while Privacy Lock is active.
    @Published public private(set) var watchPrefs = PebbleWatchPrefs()
    /// True while watch preferences are being pushed over BlobDB.
    @Published public private(set) var isSyncingPrefs = false
    /// Non-empty when a watch preference sync failed and wants a retry.
    @Published public private(set) var lastPrefsSyncProblem: String?
    /// Pebble Timeline pin preferences (iPhone Ambient, Mac Ambient, Meetings, Marks, Activity).
    @Published public private(set) var timelineSettings = PebbleTimelineSettings()
    /// Live preview of the Pebble Timeline pins selected for the watch (empty while locked).
    @Published public private(set) var timelinePins: [PebbleTimelinePin] = []
    /// Sync progress & last-synced metadata for the watch's Pebble Timeline.
    @Published public private(set) var timelineStatus = PebbleTimelineSyncStatus()
    /// Last watchface UUID launched from alo.
    @Published public private(set) var activeWatchfaceID: UUID?
    /// Latest Pebble Protocol Ping round-trip latency in milliseconds (cleared when disconnected or locked).
    @Published public private(set) var lastPingLatencyMs: Int?
    /// Callback invoked when timeline settings change so the host app can rebuild candidate Phone + Mac pins.
    public var onTimelineSettingsChanged: (() -> Void)?

    public var host: AloWatchHost

    private let radio: AloWatchRadio
    private let role: Role
    private let keys: AloWatchKeyStore
    private let feed: AloReleaseFeed
    private let shelf: PebbleShelf
    private let file: AloWatchCardFile
    private let logFile: AloWatchLogFile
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
        /// Between two readings of the signal while something hangs on it.
        var strength: TimeInterval = 5
        /// And while Ambient Listening is on, the watch does not listen, and it has been near for a while.
        var idleStrength: TimeInterval = 60
        /// Between two questions for the status while its page is open. The radio of the watch answers each of them.
        var status: TimeInterval = 30
        /// Before the next try, after the first, second, ... time in a row that the link broke before there was a session.
        var backoff: [TimeInterval] = [1, 3, 8, 15, 30]
        /// The longest of these waits when this process may be put to sleep meanwhile.
        var asleepBackoff: TimeInterval = 3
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
    private var isWipingPinsOnLock = false
    private var opening: Task<PebbleSession, Error>?
    private var hasHeardOthers = false
    private var waiters: [(port: AloWatchPort, answer: CheckedContinuation<Bool, Never>)] = []
    private var bundle: AloFirmwareBundle?
    private var expected: (version: AloOSVersion, giveUp: Task<Void, Never>)?
    private var isInspectingTelemetry = false
    /// Between two readings of the signal, while `pulse` runs.
    private var pace: TimeInterval?
    private var statusAskedAt: Date?
    /// Readings in a row that leave no doubt that the watch is near.
    private var nearReadings = 0
    /// Links in a row that broke before there was a session.
    private var misses = 0
    /// How long the next try is put off right now.
    private var putOff: TimeInterval = 0
    private var lastLoggedRSSI: (value: Int, quality: String, at: Date)?
    private var lastLoggedStatus: (fields: [String: String], at: Date)?
    private var syncedSnapshotDebounce: Task<Void, Never>?
    private var pendingPrefRecords: [PebbleWatchPrefs.WireRecord] = []
    private var lastCandidatePins: [PebbleTimelinePin] = []
    private var needsTimelineSync = false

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
        logFile = AloWatchLogFile(folder: folder)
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
        syncedSnapshotDebounce?.cancel()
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
        recordWatchLog("lock.changed", ["locked": locked ? "true" : "false"])
        if locked {
            // Nothing that was begun goes on behind it, and the screen has nothing left to show.
            isInspectingTelemetry = false
            syncedSnapshotDebounce?.cancel()
            syncedSnapshotDebounce = nil
            endRecording(isKept: false)
            stopListening()
            if pairing != nil { cancelPairing() }
            if update.isRunning, expected == nil { work?.cancel() }
            if appWork != nil { work?.cancel() }
            (name, board, version, battery, apps, mayListen) = (nil, nil, nil, nil, [], false)
            (isRecordingVoiceNote, lastActivity) = (false, nil)
            telemetry = AloWatchTelemetry()
            recentLogs = []
            // Fail-closed: hide all watch preferences and wipe alo Timeline pins from memory and watch.
            watchPrefs = PebbleWatchPrefs()
            isSyncingPrefs = false
            lastPrefsSyncProblem = nil
            timelinePins = []
            lastCandidatePins = []
            timelineStatus = PebbleTimelineSyncStatus()
            activeWatchfaceID = nil
            lastPingLatencyMs = nil
            pendingPrefRecords = []
            needsTimelineSync = false
            let closingAfterWipe = wipeTimelinePinsOnLockIfPossible()
            stopPulse()
            if !closingAfterWipe { closeProtocol() }
        } else {
            if record == nil { load() }
            show()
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
        let peer = record?.snapshot
        name = card.name ?? peer?.name
        board = info?.board ?? card.board ?? peer?.board
        version = info?.version ?? card.version ?? peer?.version
        apps = shelf.items
        mayListen = card.mayListen == true
        allowVoiceNotes = card.allowVoiceNotes ?? true
        allowMarks = card.allowMarks ?? true
        allowStrikes = card.allowStrikes ?? true
        showDayRing = card.showDayRing ?? true
        watchPrefs = card.watchPrefs ?? PebbleWatchPrefs()
        timelineSettings = card.timelineSettings ?? PebbleTimelineSettings()
        activeWatchfaceID = card.activeWatchfaceID
        timelineStatus.syncedCount = card.syncedPinDigests?.count ?? 0
        if !isConnected, let peer {
            applyPeerSnapshot(peer)
        } else {
            telemetry.installedAppsCount = apps.count
            telemetry.installedAppsBytes = shelf.totalBytes
            telemetry.writeLimitBytes = radio.writeLimit
            if let info {
                telemetry.protocolVersion = session?.version ?? info.protocolVersion
                telemetry.firmwareTag = info.tag
            }
        }
        recentLogs = logFile.loadRecent()
    }

    /// Applies synced watch identity & resource telemetry received from the user's other device (e.g. iPhone → Mac)
    /// whenever this device does not currently hold a direct BLE connection to the watch.
    private func applyPeerSnapshot(_ peer: AloWatchSyncedSnapshot) {
        guard !isLocked else { return }
        if card.name == nil, let peerName = peer.name { name = peerName }
        if let peerBoard = peer.board {
            board = peerBoard
            if card.board == nil { card.board = peerBoard }
        }
        if let peerVersion = peer.version {
            version = peerVersion
            if card.version == nil { card.version = peerVersion }
        }
        if !isConnected {
            battery = peer.battery
            var next = AloWatchTelemetry()
            next.isCharging = peer.isCharging ?? false
            next.body = peer.bodyRaw.flatMap(AloBody.init(rawValue:))
            next.rssi = peer.rssi
            next.rssiUpdatedAt = peer.updatedAt
            next.writeLimitBytes = peer.writeLimitBytes ?? 0
            next.protocolVersion = peer.protocolVersion
            next.firmwareTag = peer.firmwareTag
            next.firmwareCommit = peer.firmwareCommit
            next.runningSlot = peer.runningSlot
            next.lastStatusAt = peer.updatedAt
            next.packetsSent = peer.packetsSent ?? 0
            next.packetsReceived = peer.packetsReceived ?? 0
            next.audioFramesReceived = peer.audioFramesReceived ?? 0
            next.audioFramesDropped = peer.audioFramesDropped ?? 0
            next.audioBytesReceived = peer.audioBytesReceived ?? 0
            next.installedAppsCount = peer.installedAppsCount ?? apps.count
            next.installedAppsBytes = peer.installedAppsBytes ?? shelf.totalBytes
            next.isFromPeerSnapshot = true
            next.isConnectedOnPeer = peer.isConnectedOnPeer ?? false
            next.peerUpdatedAt = peer.updatedAt
            telemetry = next
        }
    }

    /// Saves the watch's current non-private identity & telemetry into `AloWatchRecord` so paired devices
    /// (e.g. alo desktop on Mac) see the exact same watch name, model, OS version, battery, and resource stats.
    private func scheduleSyncedSnapshot(immediate: Bool = false) {
        guard !isLocked, let current = record, current.key != nil else { return }
        // Only publish snapshots from a device that holds direct watch info (the phone or a currently connected guest).
        guard role == .phone || isConnected else { return }
        let write = { [weak self] in
            guard let self, !self.isLocked, var current = self.record, current.key != nil else { return }
            let snap = AloWatchSyncedSnapshot(
                name: self.card.name,
                board: self.info?.board ?? self.card.board,
                version: self.info?.version ?? self.card.version,
                battery: self.battery,
                isCharging: self.telemetry.isCharging,
                bodyRaw: self.telemetry.body?.rawValue,
                rssi: self.telemetry.rssi,
                writeLimitBytes: self.telemetry.writeLimitBytes > 0 ? self.telemetry.writeLimitBytes : self.radio.writeLimit,
                protocolVersion: self.telemetry.protocolVersion ?? self.session?.version ?? self.info?.protocolVersion,
                firmwareTag: self.telemetry.firmwareTag ?? self.info?.tag,
                firmwareCommit: self.telemetry.firmwareCommit,
                runningSlot: self.telemetry.runningSlot,
                installedAppsCount: self.apps.count,
                installedAppsBytes: self.shelf.totalBytes,
                isConnectedOnPeer: self.isConnected,
                packetsSent: self.telemetry.packetsSent,
                packetsReceived: self.telemetry.packetsReceived,
                audioFramesReceived: self.telemetry.audioFramesReceived,
                audioFramesDropped: self.telemetry.audioFramesDropped,
                audioBytesReceived: self.telemetry.audioBytesReceived,
                updatedAt: self.now()
            )
            current.snapshot = snap
            if let saved = try? self.keys.keep(current) {
                self.record = saved
                self.host.snapshotChanged()
            }
        }
        syncedSnapshotDebounce?.cancel()
        if immediate {
            syncedSnapshotDebounce = nil
            write()
        } else {
            syncedSnapshotDebounce = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled, self != nil else { return }
                write()
            }
        }
    }

    /// Records a privacy-safe watch diagnostic event to memory, local rotating JSONL log, and the host's diagnostic log.
    private func recordWatchLog(_ event: String, _ fields: [String: String] = [:]) {
        let entry = AloWatchLogEntry(at: now(), event: event, fields: fields)
        logFile.append(entry)
        if !isLocked {
            recentLogs.append(entry)
            if recentLogs.count > 300 {
                recentLogs.removeFirst(recentLogs.count - 300)
            }
        }
        host.onLog(event, fields)
    }

    /// Enables/disables live RSSI & status polling while the user is inspecting the Watch telemetry screen.
    public func setInspectingTelemetry(_ active: Bool) {
        let wanted = active && !isLocked
        guard wanted != isInspectingTelemetry else { return }
        isInspectingTelemetry = wanted
        if wanted, isConnected {
            radio.readStrength()
            askStatus()
        } else if wanted, putOff > 0 {
            // Somebody looks: not in half a minute, but now.
            misses = 0
            retry?.cancel()
            look()
        }
        startPulse()
    }

    private func askStatus() {
        statusAskedAt = now()
        send(.requestStatus)
    }

    /// Returns a shareable plain-text dump of the watch's diagnostic & resource optimization log. Empty while locked.
    public func exportLogsText() -> String {
        guard mayGoOn() else { return "" }
        let entries = logFile.loadRecent(limit: 500)
        var header: [String] = [
            "# alo Pebble Watch Telemetry & Optimization Log",
            "# Device: \(displayName) (\(board?.kind.name ?? "Unknown") · \(board?.name ?? "unknown"))",
            "# OS: \(version.map { "pebbalo os \($0.description)" } ?? "PebbleOS")",
            "# Link: \(link)",
        ]
        if let battery { header.append("# Battery: \(battery)%\(telemetry.isCharging ? " (charging)" : "")") }
        if let rssi = telemetry.rssi { header.append("# RSSI: \(rssi) dBm (\(telemetry.signalQualityLabel)) · MTU: \(telemetry.writeLimitBytes) B") }
        header.append("# Packets TX/RX: \(telemetry.packetsSent)/\(telemetry.packetsReceived) · Audio frames/drops/bytes: \(telemetry.audioFramesReceived)/\(telemetry.audioFramesDropped)/\(telemetry.audioBytesReceived)")
        header.append("# Entries: \(entries.count)")
        header.append("")
        return (header + entries.map(\.formattedLine)).joined(separator: "\n")
    }

    /// Clears the local watch optimization log file (only while unlocked).
    public func clearLogs() {
        guard mayGoOn() else { return }
        logFile.clear()
        recentLogs = []
    }

    /// Renames the watch on this device. Empty resets to the default model name.
    public func setName(_ raw: String) {
        guard mayGoOn(), hasWatch else { return }
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = cleaned.isEmpty ? nil : String(cleaned.prefix(40))
        guard card.name != next else { return }
        card.name = next
        name = next
        scheduleSyncedSnapshot(immediate: true)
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
        recordWatchLog("watch.buzz")
    }

    /// Asks the connected watch for a fresh status reply so the user can verify the link is live.
    public func refreshWatchStatus() {
        guard mayGoOn(), isConnected else { return }
        radio.readStrength()
        send(.requestStatus)
        lastActivity = Activity(label: "Status check sent", at: now())
        recordWatchLog("watch.status_check")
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
        putOff = 0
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
        case .disconnected(let id): if id == target { disconnected(isLost: true) }
        case .subscribed(let port, let isOn): subscribed(port, isOn)
        case .value(let port, let data): received(port, data)
        case .written(let port, let error): if port == .control { written(error) }
        case .failed(let port): answered(port, false)
        case .strength(let value):
            if isConnected, !isLocked {
                telemetry.rssi = value
                telemetry.rssiUpdatedAt = now()
                nearReadings = value >= Self.near ? nearReadings + 1 : 0
                if noteStrength(value) { scheduleSyncedSnapshot() }
                if host.state().contains(.ambient) { host.strength(Double(value)) }
                startPulse()
            }
        }
    }

    /// Keeps a reading of the signal in the log, and says so, if it tells anything that the last one did not: the log
    /// has room for a few hundred entries, and is to reach back for days.
    private func noteStrength(_ value: Int) -> Bool {
        let stamp = now(), quality = telemetry.signalQualityLabel.lowercased()
        if let last = lastLoggedRSSI, last.quality == quality, abs(last.value - value) < 10, stamp.timeIntervalSince(last.at) < 300 { return false }
        lastLoggedRSSI = (value, quality, stamp)
        recordWatchLog("rssi.sample", ["dbm": "\(value)", "quality": quality, "mtu": "\(telemetry.writeLimitBytes)"])
        return true
    }

    /// The same for what the watch says of itself. The signal alone is no news.
    private func noteStatus(_ status: AloWatchStatus) -> Bool {
        let stamp = now()
        // The watch keeps the body to itself unless Ambient Listening is on, and in Ghost Mode: that is no sensor that fails.
        let isWithheld = status.body == .unknown
            && (status.isGhost || toldState?.contains(.ambient) != true || toldState?.contains(.paused) == true)
        var fields = [
            "battery": "\(status.battery)",
            "charging": status.isCharging ? "true" : "false",
            "body": isWithheld ? "withheld" : status.body.map { "\($0)" } ?? "unknown",
            "listening": status.isListening ? "true" : "false",
            "recording": status.isRecording ? "true" : "false",
        ]
        if let last = lastLoggedStatus, last.fields == fields, stamp.timeIntervalSince(last.at) < 600 { return false }
        lastLoggedStatus = (fields, stamp)
        fields["rssi"] = telemetry.rssi.map(String.init) ?? "none"
        recordWatchLog("status.sample", fields)
        return true
    }

    private func powerChanged(_ next: AloRadioPower) {
        let changed = power != next
        power = next
        if changed {
            recordWatchLog("ble.power", ["state": "\(next)"])
        }
        switch next {
        case .on:
            misses = 0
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
        if !isLocked {
            telemetry.portsCount = found.count
            telemetry.writeLimitBytes = radio.writeLimit
            telemetry.isFromPeerSnapshot = false
        }
        recordWatchLog("ble.connected", ["ports": "\(found.count)", "mtu": "\(radio.writeLimit)"])
        setLink(.connecting)
        if found.contains(.pebbleStatus), role == .phone || pairing != nil || card.isPairedHere { radio.read(.pebbleStatus) }
        guard found.contains(.info), found.contains(.control) else {
            // PebbleOS as it came. There is a watch, and `alo os` can be put on it.
            setLink(.noAloOS)
            misses = 0
            if role == .guest, pairing == nil, !card.isPairedHere { return leave(for: timing.guestWait) }
            if pairing != nil { finishPairing(id) }
            settleUpdate()
            keepProtocolOpen()
            return
        }
        radio.read(.info)
    }

    /// - Parameter isLost: the link broke by itself, and was not let go of here.
    private func disconnected(isLost: Bool = false) {
        let wasOpen = isConnected
        let wait = isLost && !wasOpen ? nextWait() : 0
        let uptimeSec = telemetry.connectedSince.map { Int(max(0, now().timeIntervalSince($0))) }
        recordWatchLog("ble.disconnected", [
            "wasOpen": wasOpen ? "true" : "false",
            "uptimeSec": uptimeSec.map(String.init) ?? "0",
            "tx": "\(telemetry.packetsSent)",
            "rx": "\(telemetry.packetsReceived)",
            "audioFrames": "\(telemetry.audioFramesReceived)",
            "audioDrops": "\(telemetry.audioFramesDropped)",
            "audioBytes": "\(telemetry.audioBytesReceived)",
            "errors": "\(telemetry.controlErrors)",
            "retrySec": String(format: "%g", wait),
        ])
        // The watch sends nothing of it again: what came is all there is.
        endRecording(isKept: true)
        isListening = false
        (target, ports, info, ownership, isControlOn, session, battery) = (nil, [], nil, nil, false, nil, nil)
        (toldState, isWatchGhost, isCharging) = (nil, false, false)
        if !isLocked {
            telemetry.isCharging = false
            telemetry.body = nil
            telemetry.rssi = nil
            telemetry.rssiUpdatedAt = nil
            telemetry.connectedSince = nil
            telemetry.portsCount = 0
            telemetry.isConnectedOnPeer = false
            if wasOpen { telemetry.reconnectCount += 1 }
        }
        opening?.cancel()
        opening = nil
        stopPulse()
        nearReadings = 0
        protocolSession?.disconnected()
        protocolSession = nil
        let waiting = waiters
        waiters = []
        waiting.forEach { $0.answer.resume(returning: false) }
        if wasOpen {
            host.linked(false)
            scheduleSyncedSnapshot(immediate: true)
        }
        if pairing != nil, pair != nil || pairing == .connecting {
            pair = nil
            pairing = .failed(.failed)
        }
        guard power == .on else { return }
        setLink(hasWatch ? .away : .none)
        // At once on the iPhone, unless the link breaks again and again: at the edge of its reach each try costs the
        // watch as much as minutes of being linked. A guest gives the iPhone the time to come back first.
        putOff = role == .phone ? wait : 0
        later(role == .guest ? max(timing.guestWait, wait) : wait) { [weak self] in self?.look() }
    }

    /// This process may be put to sleep from now on, and a long wait would not end before somebody wakes it up. The
    /// system goes on trying by itself once it was asked.
    public func sleepMayCome() {
        guard putOff > timing.asleepBackoff, !host.staysAwake() else { return }
        retry?.cancel()
        look()
    }

    private func nextWait() -> TimeInterval {
        let wait = timing.backoff.isEmpty ? 0 : timing.backoff[min(misses, timing.backoff.count - 1)]
        misses += 1
        return host.staysAwake() ? wait : min(wait, timing.asleepBackoff)
    }

    private func leave(for seconds: TimeInterval) {
        misses = 0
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
            guard let protocolSession, (!isLocked || isWipingPinsOnLock) else {
                hasHeardOthers = true
                return
            }
            protocolSession.receive(data)
        case .enso, .protocolToWatch: break
        }
    }

    private func written(_ error: UInt8?) {
        guard let error else { return }
        if !isLocked { telemetry.controlErrors += 1 }
        recordWatchLog("ble.write_error", ["code": String(format: "0x%02X", error), "refusals": "\(refusals + 1)"])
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
        if !isLocked { telemetry.packetsReceived += 1 }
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
        (refusals, misses) = (0, 0)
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
        if !isLocked {
            telemetry.connectedSince = now()
            telemetry.writeLimitBytes = radio.writeLimit
            telemetry.protocolVersion = session?.version ?? info?.protocolVersion
            telemetry.firmwareTag = info?.tag
            telemetry.installedAppsCount = apps.count
            telemetry.installedAppsBytes = shelf.totalBytes
            telemetry.isFromPeerSnapshot = false
            telemetry.isConnectedOnPeer = false
        }
        recordWatchLog("session.opened", [
            "proto": "\(session?.version ?? info?.protocolVersion ?? 1)",
            "board": info?.board?.name ?? card.board?.name ?? "unknown",
            "fw": info?.version.description ?? "pebbleos",
            "battery": "\(status.battery)",
            "charging": status.isCharging ? "true" : "false",
            "mtu": "\(radio.writeLimit)",
        ])
        host.linked(true)
        toldState = nil
        take(status)
        if !isLocked { radio.readStrength() }
        scheduleSyncedSnapshot()
        // It began while nobody here could hear it. A recording says so itself in every other case.
        if status.isRecording { send(.stopRecording) }
        tellState(isNew: true)
        if let day { send(.enso(day)) }
        if role == .phone { keepProtocolOpen() }
        startPulse()
    }

    private func take(_ status: AloWatchStatus) {
        if !isLocked {
            battery = status.battery
            telemetry.isCharging = status.isCharging
            telemetry.body = status.body
            telemetry.lastStatusAt = now()
            telemetry.writeLimitBytes = radio.writeLimit
            if noteStatus(status) { scheduleSyncedSnapshot() }
        }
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
        if !isLocked { telemetry.packetsSent += 1 }
        radio.write(frame, to: command.channel == .enso ? .enso : .control)
    }

    // MARK: - What the watch is told

    /// Something of `AloWatchHost.state`, or Ghost Mode, has changed.
    public func stateChanged() {
        sleepMayCome()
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

    /// From here on the watch is in this room. `YapWristPresence` says the same.
    static let near = -78
    /// So many readings in a row. As many as its smoothed value takes to follow.
    static let steady = 8

    /// How often the signal is read, or nil for never. Often while the page of the watch is open, while the watch may
    /// be the one to listen, and while there is any doubt that its wearer is near: that is what Ambient Listening
    /// stops for. A watch that is plainly here is looked after now and then.
    private var wantedPace: TimeInterval? {
        guard isConnected, !isLocked else { return nil }
        if isInspectingTelemetry { return timing.strength }
        guard host.state().contains(.ambient) else { return nil }
        let isArmed = card.mayListen == true && info?.canListen == true
        return isArmed || nearReadings < Self.steady ? timing.strength : timing.idleStrength
    }

    /// Goes on as it is when nothing changed, or whoever calls this often would keep the slow one from ever coming.
    private func startPulse() {
        let next = wantedPace
        if pulse != nil, next == pace { return }
        stopPulse()
        guard let next else { return }
        pace = next
        pulse = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(next))
                guard !Task.isCancelled, let self else { return }
                guard !self.host.isLocked() else { continue }
                if self.isInspectingTelemetry, self.statusAskedAt.map({ self.now().timeIntervalSince($0) >= self.timing.status }) ?? true { self.askStatus() }
                self.radio.readStrength()
            }
        }
    }

    private func stopPulse() {
        pulse?.cancel()
        (pulse, pace) = (nil, nil)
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
        startPulse()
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
        recordWatchLog("audio.begin", [
            "kind": kind == .jot ? "jot" : "ambient",
            "mtu": "\(radio.writeLimit)",
            "rssi": telemetry.rssi.map(String.init) ?? "none",
            "battery": battery.map(String.init) ?? "none",
        ])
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
        let framesBefore = stream.totalFrames
        let dropsBefore = stream.totalDroppedFrames
        let bytesBefore = stream.totalPayloadBytes
        guard let samples = stream.take(packet) else { return }
        self.stream = stream
        if !isLocked {
            telemetry.audioFramesReceived += max(0, stream.totalFrames - framesBefore)
            telemetry.audioFramesDropped += max(0, stream.totalDroppedFrames - dropsBefore)
            telemetry.audioBytesReceived += max(0, stream.totalPayloadBytes - bytesBefore)
        }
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
        guard let endedStream = stream else { return }
        let ended = endedStream.recording
        stream = nil
        let total = endedStream.totalFrames + endedStream.totalDroppedFrames
        let dropPct = total > 0 ? String(format: "%.1f", (Double(endedStream.totalDroppedFrames) / Double(total)) * 100.0) : "0.0"
        let avgFrameBytes = endedStream.totalFrames > 0 ? endedStream.totalPayloadBytes / endedStream.totalFrames : 0
        if !isLocked { telemetry.audioSessionsCompleted += 1 }
        recordWatchLog("audio.end", [
            "kind": ended.kind == .jot ? "jot" : "ambient",
            "kept": (isKept && mayKeep) ? "true" : "false",
            "durationSec": String(format: "%.1f", endedStream.seconds),
            "frames": "\(endedStream.totalFrames)",
            "drops": "\(endedStream.totalDroppedFrames)",
            "dropPct": dropPct,
            "bytes": "\(endedStream.totalPayloadBytes)",
            "avgFrameB": "\(avgFrameBytes)",
            "rssi": telemetry.rssi.map(String.init) ?? "none",
            "battery": battery.map(String.init) ?? "none",
        ])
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
        misses = 0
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
        let beforeSnapshot = record?.snapshot
        load()
        guard let record else { return }
        if record.key == before {
            // Same watch key, but fresher watch identity / telemetry arrived from the user's other device.
            if let snap = record.snapshot, snap != beforeSnapshot {
                if !isLocked { applyPeerSnapshot(snap) }
                recordWatchLog("snapshot.synced", [
                    "board": snap.board?.name ?? "unknown",
                    "fw": snap.version?.description ?? "pebbleos",
                    "battery": snap.battery.map(String.init) ?? "none",
                    "rssi": snap.rssi.map(String.init) ?? "none",
                ])
            }
            return
        }
        guard record.key != nil else {
            // Forgotten there. This device may be the one that can tell the watch.
            if !isLocked { send(.unpair) }
            return letGo()
        }
        (card.lock, card.spoken, strangers) = (AloLockSync(), 1, [])
        if !isLocked, let snap = record.snapshot {
            applyPeerSnapshot(snap)
        }
        if target != nil {
            radio.disconnect()
            disconnected()
        }
        begin()
    }

    /// Nothing is left here of a watch that was forgotten.
    private func letGo() {
        shelf.removeAll()
        logFile.clear()
        card = AloWatchCard()
        (name, board, version, apps, mayListen) = (nil, nil, nil, [], false)
        (allowVoiceNotes, allowMarks, allowStrikes, showDayRing) = (true, true, true, true)
        (isRecordingVoiceNote, lastActivity) = (false, nil)
        watchPrefs = PebbleWatchPrefs()
        isSyncingPrefs = false
        lastPrefsSyncProblem = nil
        timelineSettings = PebbleTimelineSettings()
        timelinePins = []
        lastCandidatePins = []
        timelineStatus = PebbleTimelineSyncStatus()
        activeWatchfaceID = nil
        lastPingLatencyMs = nil
        pendingPrefRecords = []
        needsTimelineSync = false
        telemetry = AloWatchTelemetry()
        recentLogs = []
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

    private func openAnew(forLockWipe: Bool = false) async throws -> PebbleSession {
        guard target != nil else { throw AloInstallFailure.lost }
        guard ports.contains(.protocolFromWatch), ports.contains(.protocolToWatch) else { throw Problem.unsupported }
        // Subscribing has the system pair the two. With a watch that has a phone, that would take it from the phone.
        if ownership == nil, ports.contains(.pebbleStatus) { _ = await wait(for: .pebbleStatus) { radio.read(.pebbleStatus) } }
        guard let ownership, ownership.mayPair else { throw Problem.ownedElsewhere }
        hasHeardOthers = false
        guard await wait(for: .protocolFromWatch, { radio.subscribe(.protocolFromWatch, true) }) else { throw AloInstallFailure.lost }
        try await Task.sleep(for: .seconds(timing.listen))
        if !forLockWipe { guard mayGoOn() else { throw AloInstallFailure.locked } }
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
        if !forLockWipe { next.setTime(now()) }
        return next
    }

    private func closeProtocol() {
        isWipingPinsOnLock = false
        opening?.cancel()
        opening = nil
        protocolSession?.close()
        protocolSession = nil
        if target != nil, ports.contains(.protocolFromWatch) { radio.subscribe(.protocolFromWatch, false) }
    }

    /// On a watch that this app paired, nobody else sets the time or has its watchfaces.
    private func keepProtocolOpen() {
        guard card.isPairedHere, !isLocked, protocolSession == nil, opening == nil else { return }
        Task { [weak self] in
            guard let self, let proto = try? await self.openProtocol() else { return }
            if !self.isLocked, self.telemetry.runningSlot == nil, let watchVer = try? await proto.watchVersion(), !self.isLocked {
                self.telemetry.firmwareTag = watchVer.running.tag
                self.telemetry.firmwareCommit = watchVer.running.commit
                self.telemetry.runningSlot = watchVer.running.slot
                self.recordWatchLog("protocol.version", [
                    "slot": watchVer.running.slot.map { $0 == 0 ? "A" : "B" } ?? "unknown",
                    "fwTag": watchVer.running.tag,
                    "commit": watchVer.running.commit,
                ])
                self.scheduleSyncedSnapshot()
            }
            if !self.isLocked, self.work == nil {
                if self.card.pendingPrefsSync == true || !self.pendingPrefRecords.isEmpty {
                    self.flushPendingWatchPrefs()
                } else if self.needsTimelineSync {
                    self.syncTimelineNow()
                }
            }
        }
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
        let watchVer = try await openProtocol().watchVersion()
        if !isLocked {
            telemetry.firmwareTag = watchVer.running.tag
            telemetry.firmwareCommit = watchVer.running.commit
            telemetry.runningSlot = watchVer.running.slot
        }
        let (board, _) = try AloFirmwareInstaller.target(watchVer, info: info, policy: policy)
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
        if !isLocked {
            telemetry.installedAppsCount = apps.count
            telemetry.installedAppsBytes = shelf.totalBytes
            scheduleSyncedSnapshot()
        }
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
        lastPrefsSyncProblem = nil
        timelineStatus.lastProblem = nil
    }

    // MARK: - Watchface & App Control

    /// Launches a watchface or watchapp immediately on the watch via Pebble Protocol `AppRunState` (`0x0034`).
    public func launchApp(_ id: UUID) {
        guard mayGoOn(), work == nil, target != nil else { return }
        let isFace = shelf.items.first(where: { $0.id == id })?.isWatchface == true
        run { manager in
            let session = try await manager.openProtocol()
            session.startApp(id)
            if isFace {
                manager.card.activeWatchfaceID = id
                manager.activeWatchfaceID = id
            }
            manager.lastActivity = Activity(label: isFace ? "Watchface switched" : "App launched", at: manager.now())
            manager.recordWatchLog("app.launch", ["isFace": isFace ? "true" : "false"])
        }
    }

    /// Reorders watchfaces and apps on the watch launcher via Pebble Protocol `AppReorder` (`0xABCD`).
    public func reorderApps(_ ids: [UUID]) {
        guard mayGoOn() else { return }
        shelf.reorder(ids)
        apps = shelf.items
        guard work == nil, target != nil else { return }
        let orderedIDs = apps.map(\.id)
        run { manager in
            let session = try await manager.openProtocol()
            session.reorderApps(orderedIDs)
            manager.recordWatchLog("app.reorder", ["count": "\(orderedIDs.count)"])
        }
    }

    /// Sends a Pebble Protocol Ping (`0x07D1`) to measure live link latency, falling back to a status check when needed.
    public func pingWatch() {
        guard mayGoOn(), target != nil else { return }
        guard work == nil else {
            refreshWatchStatus()
            return
        }
        run { manager in
            let session = try await manager.openProtocol()
            let ms = try await session.ping()
            guard !manager.isLocked else { return }
            manager.lastPingLatencyMs = ms
            manager.lastActivity = Activity(label: "Watch ping · \(ms) ms", at: manager.now())
            manager.recordWatchLog("watch.ping", ["ms": "\(ms)"])
        } done: { manager, error in
            if error != nil, !manager.isLocked, manager.isConnected {
                manager.refreshWatchStatus()
            }
        }
    }

    /// Explicitly syncs the watch's UTC clock and current time zone over Pebble Protocol (`0x000B`).
    public func syncClockNow() {
        guard mayGoOn(), target != nil else { return }
        if let protocolSession, protocolSession.isOpen {
            protocolSession.setTime(now())
            lastActivity = Activity(label: "Clock synced", at: now())
            recordWatchLog("watch.time_sync")
            return
        }
        guard work == nil else { return }
        run { manager in
            let session = try await manager.openProtocol()
            session.setTime(manager.now())
            manager.lastActivity = Activity(label: "Clock synced", at: manager.now())
            manager.recordWatchLog("watch.time_sync")
        }
    }

    // MARK: - Official Pebble Watch Preferences (BlobDB WatchPrefs & HealthParams)

    /// Updates one or more Pebble watch settings, persists them privately, and pushes changed keys over BlobDB.
    public func updateWatchPrefs(_ mutate: (inout PebbleWatchPrefs) -> Void) {
        guard mayGoOn() else { return }
        let previous = card.watchPrefs ?? PebbleWatchPrefs()
        var next = previous
        mutate(&next)
        guard next != previous else { return }
        card.watchPrefs = next
        watchPrefs = next
        let changed = next.changedWireRecords(from: previous, for: (info?.board ?? card.board)?.kind)
        guard !changed.isEmpty else { return }
        card.pendingPrefsSync = true
        lastPrefsSyncProblem = nil
        var byName = Dictionary(uniqueKeysWithValues: pendingPrefRecords.map { ($0.name, $0) })
        for record in changed { byName[record.name] = record }
        pendingPrefRecords = Array(byName.values)
        flushPendingWatchPrefs()
    }

    /// Pushes every Pebble watch setting to the watch over BlobDB (`WatchPrefs` db 12 & `HealthParams` db 7).
    public func syncAllWatchPrefs() {
        guard mayGoOn() else { return }
        let current = card.watchPrefs ?? PebbleWatchPrefs()
        pendingPrefRecords = current.wireRecords(for: (info?.board ?? card.board)?.kind)
        card.pendingPrefsSync = true
        lastPrefsSyncProblem = nil
        flushPendingWatchPrefs()
    }

    /// Resets Pebble watch preferences back to PebbleOS defaults and syncs them to the watch.
    public func resetWatchPrefsToDefaults() {
        guard mayGoOn() else { return }
        let defaults = PebbleWatchPrefs()
        card.watchPrefs = defaults
        watchPrefs = defaults
        pendingPrefRecords = defaults.wireRecords(for: (info?.board ?? card.board)?.kind)
        card.pendingPrefsSync = true
        lastPrefsSyncProblem = nil
        flushPendingWatchPrefs()
    }

    private func flushPendingWatchPrefs() {
        guard mayGoOn(), work == nil, target != nil else { return }
        let current = card.watchPrefs ?? PebbleWatchPrefs()
        let records = pendingPrefRecords.isEmpty
            ? current.wireRecords(for: (info?.board ?? card.board)?.kind)
            : pendingPrefRecords
        guard !records.isEmpty else {
            card.pendingPrefsSync = false
            return
        }
        isSyncingPrefs = true
        lastPrefsSyncProblem = nil
        let stamp = now()
        run { manager in
            let session = try await manager.openProtocol()
            var sent = 0
            for record in records {
                guard manager.mayGoOn() else { throw AloInstallFailure.locked }
                let status = try await session.sendBlob { token in
                    if record.isHealthParams {
                        return PebbleRequest.blobInsert(database: .healthParams, key: record.key, value: record.value, token: token)
                    } else {
                        return PebbleRequest.blobInsertWithTimestamp(
                            database: .watchPrefs, key: record.key, value: record.value, timestamp: stamp, token: token
                        )
                    }
                }
                if status == .success || status == .notSupported || status == .invalidDatabaseID {
                    sent += 1
                }
            }
            guard !manager.isLocked else { return }
            manager.pendingPrefRecords = []
            manager.card.pendingPrefsSync = false
            manager.lastActivity = Activity(label: "Watch settings synced", at: manager.now())
            manager.recordWatchLog("prefs.synced", ["count": "\(sent)"])
        } done: { manager, error in
            manager.isSyncingPrefs = false
            if let error, !manager.isLocked {
                let failure = AloInstallFailure(error)
                if failure != .cancelled {
                    manager.lastPrefsSyncProblem = Self.shortSyncProblem(for: failure)
                }
            } else if !manager.isLocked, manager.needsTimelineSync {
                manager.syncTimelineNow()
            }
        }
    }

    // MARK: - Pebble Timeline (Phone + Mac Ambient & Activity Pins)

    /// Updates Pebble Timeline sync settings (sources, titles-only privacy mode, lookback window) and re-syncs.
    public func updateTimelineSettings(_ mutate: (inout PebbleTimelineSettings) -> Void) {
        guard mayGoOn() else { return }
        var next = card.timelineSettings ?? PebbleTimelineSettings()
        mutate(&next)
        guard next != (card.timelineSettings ?? PebbleTimelineSettings()) else { return }
        card.timelineSettings = next
        timelineSettings = next
        onTimelineSettingsChanged?()
        applyTimelineCandidates(lastCandidatePins, syncImmediately: true)
    }

    /// Receives combined Phone + Mac Ambient/Meeting/Activity timeline pin candidates from the host app.
    /// Never pushes anything while Privacy Lock or Ghost Mode is active.
    public func setTimelinePins(_ candidates: [PebbleTimelinePin], syncNow: Bool = true) {
        guard mayGoOn() else { return }
        guard !host.isGhost(), !isWatchGhost else {
            timelinePins = []
            return
        }
        lastCandidatePins = candidates
        applyTimelineCandidates(candidates, syncImmediately: syncNow)
    }

    private func applyTimelineCandidates(_ candidates: [PebbleTimelinePin], syncImmediately: Bool) {
        guard !isLocked, !host.isGhost(), !isWatchGhost else {
            timelinePins = []
            return
        }
        let settings = card.timelineSettings ?? PebbleTimelineSettings()
        let selected = settings.selectPins(from: candidates, now: now())
        timelinePins = selected
        let delta = PebbleTimelineDelta.compute(desired: selected, syncedDigests: card.syncedPinDigests ?? [:])
        guard !delta.isEmpty else {
            needsTimelineSync = false
            timelineStatus.syncedCount = card.syncedPinDigests?.count ?? 0
            return
        }
        needsTimelineSync = true
        if syncImmediately, target != nil, work == nil, (card.isPairedHere || protocolSession?.isOpen == true) {
            syncTimelineNow()
        }
    }

    /// Pushes the delta of alo Ambient/Activity Timeline pins to the watch's native Pebble Timeline (`BlobDBIdPins = 1`).
    public func syncTimelineNow() {
        guard mayGoOn() else { return }
        guard !host.isGhost(), !isWatchGhost else { return }
        let settings = card.timelineSettings ?? PebbleTimelineSettings()
        let desired = settings.selectPins(from: lastCandidatePins, now: now())
        timelinePins = desired
        guard work == nil, target != nil else {
            needsTimelineSync = true
            return
        }
        let currentDigests = card.syncedPinDigests ?? [:]
        let delta = PebbleTimelineDelta.compute(desired: desired, syncedDigests: currentDigests)
        if delta.isEmpty {
            needsTimelineSync = false
            timelineStatus.syncedCount = currentDigests.count
            timelineStatus.lastSyncedAt = now()
            timelineStatus.lastProblem = nil
            return
        }
        timelineStatus.isSyncing = true
        timelineStatus.lastProblem = nil
        // Whoever has other pins while this goes on sets it again.
        needsTimelineSync = false
        run { manager in
            let session = try await manager.openProtocol()
            var nextDigests = manager.card.syncedPinDigests ?? [:]
            var deletedCount = 0
            var upsertedCount = 0

            for id in delta.removals {
                guard manager.mayGoOn(), !manager.host.isGhost(), !manager.isWatchGhost else {
                    throw AloInstallFailure.locked
                }
                let status = try await session.sendBlob { token in
                    PebbleRequest.blobDelete(database: .pin, key: id.data, token: token)
                }
                if status == .success || status == .keyDoesNotExist {
                    nextDigests.removeValue(forKey: id)
                    deletedCount += 1
                }
            }

            for pin in delta.upserts {
                guard manager.mayGoOn(), !manager.host.isGhost(), !manager.isWatchGhost else {
                    throw AloInstallFailure.locked
                }
                let binary = pin.encodeBinary()
                guard binary.count <= PebbleMessage.maxPayload - 32 else { continue }
                let status = try await session.sendBlob { token in
                    PebbleRequest.blobInsert(database: .pin, key: pin.id.data, value: binary, token: token)
                }
                if status == .success {
                    nextDigests[pin.id] = pin.contentDigest
                    upsertedCount += 1
                } else if status == .databaseFull {
                    break
                }
            }

            guard !manager.isLocked else { return }
            manager.card.syncedPinDigests = nextDigests
            manager.timelineStatus = PebbleTimelineSyncStatus(
                isSyncing: false,
                syncedCount: nextDigests.count,
                lastSyncedAt: manager.now(),
                lastProblem: nil
            )
            manager.lastActivity = Activity(label: "Timeline synced · \(nextDigests.count) pins", at: manager.now())
            manager.recordWatchLog("timeline.synced", [
                "upserts": "\(upsertedCount)",
                "deletes": "\(deletedCount)",
                "total": "\(nextDigests.count)",
            ])
        } done: { manager, error in
            manager.timelineStatus.isSyncing = false
            guard !manager.isLocked else { return }
            if let error {
                manager.needsTimelineSync = true
                let failure = AloInstallFailure(error)
                if failure != .cancelled {
                    manager.timelineStatus.lastProblem = Self.shortSyncProblem(for: failure)
                }
            } else if manager.needsTimelineSync {
                manager.syncTimelineNow()
            }
        }
    }

    /// Sends a harmless sample pin at the current time so the user can immediately verify Pebble Timeline on wrist.
    public func sendTestTimelinePin() {
        guard mayGoOn(), work == nil, target != nil else { return }
        let stamp = now()
        let testPin = PebbleTimelinePin(
            sourceKey: "alo-test-pin",
            source: .activity,
            deviceLabel: role == .phone ? "iPhone" : "Mac",
            timestamp: stamp,
            durationMinutes: 5,
            title: "alo Timeline Ready",
            subtitle: "Ambient · Phone & Mac",
            body: "Your Ambient Mode moments, meetings, and highlights appear here in Pebble Timeline.",
            headings: ["Privacy"],
            paragraphs: ["Pins stay local over Bluetooth and clear automatically when Privacy Lock turns on."],
            icon: .genericConfirmation,
            accentColor: PebbleColorByte.cobalt,
            isCalendarLayout: false
        )
        timelineStatus.isSyncing = true
        timelineStatus.lastProblem = nil
        run { manager in
            let session = try await manager.openProtocol()
            let status = try await session.sendBlob { token in
                PebbleRequest.blobInsert(database: .pin, key: testPin.id.data, value: testPin.encodeBinary(), token: token)
            }
            guard status == .success else { throw PebbleSession.Failure.refused }
            var digests = manager.card.syncedPinDigests ?? [:]
            digests[testPin.id] = testPin.contentDigest
            manager.card.syncedPinDigests = digests
            manager.timelineStatus = PebbleTimelineSyncStatus(
                isSyncing: false,
                syncedCount: digests.count,
                lastSyncedAt: manager.now(),
                lastProblem: nil
            )
            manager.lastActivity = Activity(label: "Test pin sent to Timeline", at: manager.now())
            manager.recordWatchLog("timeline.test_pin")
        } done: { manager, error in
            manager.timelineStatus.isSyncing = false
            if let error, !manager.isLocked {
                let failure = AloInstallFailure(error)
                if failure != .cancelled {
                    manager.timelineStatus.lastProblem = Self.shortSyncProblem(for: failure)
                }
            }
        }
    }

    /// Removes every alo-managed Timeline pin from the watch (preserving non-alo pins like native calendar events).
    public func clearWatchTimeline() {
        guard mayGoOn() else { return }
        let trackedIDs = Array((card.syncedPinDigests ?? [:]).keys)
        guard !trackedIDs.isEmpty else {
            timelineStatus.syncedCount = 0
            return
        }
        guard work == nil, target != nil else {
            card.syncedPinDigests = [:]
            timelineStatus.syncedCount = 0
            return
        }
        timelineStatus.isSyncing = true
        timelineStatus.lastProblem = nil
        run { manager in
            let session = try await manager.openProtocol()
            var remaining = manager.card.syncedPinDigests ?? [:]
            var removed = 0
            for id in trackedIDs {
                guard manager.mayGoOn() else { throw AloInstallFailure.locked }
                let status = try await session.sendBlob { token in
                    PebbleRequest.blobDelete(database: .pin, key: id.data, token: token)
                }
                if status == .success || status == .keyDoesNotExist {
                    remaining.removeValue(forKey: id)
                    removed += 1
                }
            }
            manager.card.syncedPinDigests = remaining
            manager.timelineStatus = PebbleTimelineSyncStatus(
                isSyncing: false,
                syncedCount: remaining.count,
                lastSyncedAt: manager.now(),
                lastProblem: nil
            )
            manager.lastActivity = Activity(label: "Cleared \(removed) Timeline pins", at: manager.now())
            manager.recordWatchLog("timeline.cleared", ["count": "\(removed)"])
        } done: { manager, error in
            manager.timelineStatus.isSyncing = false
            if let error, !manager.isLocked {
                let failure = AloInstallFailure(error)
                if failure != .cancelled {
                    manager.timelineStatus.lastProblem = Self.shortSyncProblem(for: failure)
                }
            }
        }
    }

    /// Fail-closed removal of alo Timeline pins when Privacy Lock turns on.
    /// Reuses an open PPoGATT session or briefly opens one solely to delete tracked alo pins, then closes immediately.
    /// Returns `true` if an async wipe+close task owns closing the protocol.
    private func wipeTimelinePinsOnLockIfPossible() -> Bool {
        guard let ids = card.syncedPinDigests.map({ Array($0.keys) }), !ids.isEmpty else { return false }
        if let session = protocolSession, session.isOpen {
            isWipingPinsOnLock = true
            var token: UInt16 = 1
            for id in ids {
                session.send(PebbleRequest.blobDelete(database: .pin, key: id.data, token: token))
                token = token == UInt16.max ? 1 : token + 1
            }
            card.syncedPinDigests = [:]
            recordWatchLog("timeline.lock_wipe", ["count": "\(ids.count)"])
            Task { @MainActor [weak self] in
                await session.settle()
                guard let self else { return }
                self.isWipingPinsOnLock = false
                if self.isLocked, self.protocolSession === session { self.closeProtocol() }
            }
            return true
        }
        guard target != nil, ports.contains(.protocolFromWatch), role == .phone || card.isPairedHere else { return false }
        isWipingPinsOnLock = true
        Task { @MainActor [weak self] in
            guard let self, self.isLocked else { return }
            defer {
                self.isWipingPinsOnLock = false
                if self.isLocked { self.closeProtocol() }
            }
            do {
                let session = try await self.openAnew(forLockWipe: true)
                var token: UInt16 = 1
                for id in ids {
                    session.send(PebbleRequest.blobDelete(database: .pin, key: id.data, token: token))
                    token = token == UInt16.max ? 1 : token + 1
                }
                self.card.syncedPinDigests = [:]
                self.recordWatchLog("timeline.lock_wipe", ["count": "\(ids.count)"])
                await session.settle()
            } catch {
                // Best-effort if watch moved out of range while locking.
            }
        }
        return true
    }

    private static func shortSyncProblem(for failure: AloInstallFailure) -> String {
        switch failure {
        case .crowded: return "Close the Pebble app so Bluetooth is free."
        case .lost: return "Watch went out of range. Bring it nearby and try again."
        case .locked: return "Privacy Lock is on."
        case .refused: return "Watch didn’t accept the update."
        default: return "Couldn’t sync right now. Try again when nearby."
        }
    }

    // MARK: - The key, for the user's other devices

    public var keyStore: AloWatchKeyStore { keys }
}
