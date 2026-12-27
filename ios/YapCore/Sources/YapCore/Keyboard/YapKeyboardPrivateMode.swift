import Foundation

// Private Mode: the user has the keyboard remember nothing for a while. What is typed teaches it
// nothing, and what is dictated goes in the field and nowhere else.

// MARK: - What Comes First

/// What the keyboard may do with what is typed right now. One of them, the strictest that holds.
public enum YapKeyboardPrivacyState: String, CaseIterable, Sendable {
    /// Privacy Lock is on, or nobody knows yet whether it is.
    case privacyLocked
    /// A password, a code, a card or a user name goes in this field.
    case sensitiveField
    case privateMode
    case normal

    public static func resolve(
        isPrivacyLocked: Bool, isSensitiveField: Bool, isPrivateMode: Bool
    ) -> YapKeyboardPrivacyState {
        if isPrivacyLocked { return .privacyLocked }
        if isSensitiveField { return .sensitiveField }
        return isPrivateMode ? .privateMode : .normal
    }

    /// Whether anything typed or said may be remembered.
    public var allowsLearning: Bool { self == .normal }
    /// The key shows a lock and does nothing: there is something stricter than Private Mode.
    public var isKeyLocked: Bool { self == .privacyLocked || self == .sensitiveField }
}

// MARK: - On or Off

/// Whether Private Mode is on, as the keyboard and Yap have it between them.
///
/// It is kept in the App Group and in the keyboard's own defaults. Without Full Access only the
/// second can be written, and Private Mode works all the same. The copy that was saved last counts.
///
/// **Fails closed.** A copy that is there and makes no sense counts as on: nothing is remembered on
/// a guess. Turning it off writes both copies anew.
///
/// It goes off by itself when the keyboard comes back `timeout` after it was last put away. Nothing
/// happens to it when the keyboard is put away, and a keyboard that was ended without having been
/// put away finds it as it was.
public struct YapKeyboardPrivateModeStore: @unchecked Sendable {
    /// How long the keyboard has to have been away for Private Mode to be over.
    public static let timeout: TimeInterval = 600
    public static let key = "yap.shared.keyboardPrivateMode.v1"

    public struct State: Codable, Equatable, Sendable {
        public var isEnabled: Bool
        /// When the keyboard was last put away with it on. Seconds since 1970. `nil` while the
        /// keyboard is up.
        public var lastDismissedAt: TimeInterval?
        /// Which of two copies is the newer.
        var savedAt: TimeInterval

        init(isEnabled: Bool = false, lastDismissedAt: TimeInterval? = nil, savedAt: TimeInterval = 0) {
            self.isEnabled = isEnabled
            self.lastDismissedAt = lastDismissedAt
            self.savedAt = savedAt
        }

        /// Nobody can say.
        static let unreadable = State(isEnabled: true)

        var isSound: Bool { savedAt.isFinite && lastDismissedAt?.isFinite != false }
    }

    private enum Reading {
        case none, unreadable, state(State)
    }

    private let shared: UserDefaults?
    private let local: UserDefaults
    private let localKey: String

    /// - Parameters:
    ///   - shared: the App Group's. `nil` where there is none.
    ///   - scope: tells keyboards on different stores apart in `local`.
    public init(shared: UserDefaults?, local: UserDefaults = .standard, scope: String = "") {
        self.shared = shared
        self.local = local
        localKey = scope.isEmpty ? Self.key : Self.key + "." + scope
    }

    /// Of the keyboard on `store`, and of nobody else's.
    public init(store: YapSharedStore, local: UserDefaults = .standard) {
        self.init(
            shared: store.isUsingAppGroupContainer ? UserDefaults(suiteName: store.appGroupID) : nil,
            local: local, scope: store.containerURL.lastPathComponent
        )
    }

    public var isEnabled: Bool { load().isEnabled }

    /// Whether it is on for whoever asks without a keyboard, which is Yap: not when it would go off as
    /// the keyboard next appears. What Yap hears hours later is not to be lost for it.
    public func isInEffect(now: Date = Date()) -> Bool { Self.isInEffect(load(), now: now) }

    private static func isInEffect(_ state: State, now: Date) -> Bool {
        guard state.isEnabled, let dismissedAt = state.lastDismissedAt else { return state.isEnabled }
        // A clock that was set back says nothing of how long it was: it stays on.
        return now.timeIntervalSince1970 - dismissedAt < timeout
    }

    public func load() -> State {
        var newest: State?
        for reading in [Self.read(shared, Self.key), Self.read(local, localKey)] {
            switch reading {
            case .none: continue
            case .unreadable: return .unreadable
            case .state(let state): if newest.map({ state.savedAt > $0.savedAt }) ?? true { newest = state }
            }
        }
        return newest ?? State()
    }

    private static func read(_ defaults: UserDefaults?, _ key: String) -> Reading {
        guard let value = defaults?.object(forKey: key) else { return .none }
        guard let data = value as? Data, let state = try? JSONDecoder().decode(State.self, from: data), state.isSound
        else { return .unreadable }
        return .state(state)
    }

    /// The user tapped the key.
    public func setEnabled(_ isEnabled: Bool, now: Date = Date()) {
        save(State(isEnabled: isEnabled), at: now)
    }

    /// The keyboard is up again. Returns whether Private Mode is on, once it has gone off by itself
    /// where it was to.
    @discardableResult
    public func keyboardAppeared(now: Date = Date()) -> Bool {
        var state = load()
        guard state.isEnabled else { return false }
        guard state.lastDismissedAt != nil else { return true }
        state.isEnabled = Self.isInEffect(state, now: now)
        // Of a keyboard that is ended while it is up nobody hears that it went away. What is left
        // here must not be from the time before.
        state.lastDismissedAt = nil
        save(state, at: now)
        return state.isEnabled
    }

    /// The keyboard is going away.
    public func keyboardDismissed(now: Date = Date()) {
        var state = load()
        guard state.isEnabled else { return }
        state.lastDismissedAt = now.timeIntervalSince1970
        save(state, at: now)
    }

    private func save(_ state: State, at now: Date) {
        var state = state
        // Newer than what is there, whatever became of the clock.
        let known = [Self.read(shared, Self.key), Self.read(local, localKey)].compactMap { reading -> TimeInterval? in
            if case .state(let state) = reading { return state.savedAt }
            return nil
        }
        state.savedAt = max(now.timeIntervalSince1970, (known.max() ?? 0) + 0.001)
        guard let data = try? JSONEncoder().encode(state) else { return }
        shared?.set(data, forKey: Self.key)
        local.set(data, forKey: localKey)
    }
}

// MARK: - Dictations Taken in Private Mode

public extension YapSharedStore {
    /// Whether nothing may be kept of a dictation the keyboard asked for: it said so as it began or
    /// ended, or in the request it is waiting with, or Private Mode is on now. No telling counts as on.
    func isPrivateKeyboardDictation(requestId: UUID?, isMarked: Bool) -> Bool {
        if isMarked { return true }
        guard let requestId else { return false }
        if let request = loadPendingKeyboardRequest(), request.id == requestId, request.isPrivateMode == true { return true }
        return YapKeyboardPrivateModeStore(store: self).isInEffect()
    }
}

// MARK: - How It Looks

public extension YapKeyboardTheme {
    /// What the keyboard wears while Private Mode is on, whatever theme it has otherwise: obsidian,
    /// charcoal caps and one violet. It is no theme to choose, and is in no list of them.
    static let privateMode: YapKeyboardThemeVariant = {
        func cap(_ fill: UInt32, _ legend: UInt32, pressed: UInt32) -> YapKeycapFinish {
            YapKeycapFinish(
                fill: YapThemeColor(fill), pressedFill: YapThemeColor(pressed), legend: YapThemeColor(legend)
            )
        }
        let violet = cap(0x6A55E0, 0xFFFFFF, pressed: 0x806DF0)
        var variant = YapKeyboardTheme.variant(.graphiteBrass, isDark: true)
        variant.surface = .hairline
        variant.tray = YapThemeColor(0x0D0C13)
        variant.trayInk = YapThemeColor(0xECEAF6)
        variant.alpha = cap(0x2A2833, 0xF3F1FA, pressed: 0x474357)
        variant.modifier = cap(0x1C1A24, 0xCFC9E8, pressed: 0x393546)
        variant.delete = variant.modifier
        // Space says "Private": a shade of the accent, and nothing else on the deck is.
        variant.space = cap(0x2C2650, 0xD9D2FF, pressed: 0x443B78)
        variant.action = violet
        variant.activeModifier = cap(0xDCD6FF, 0x1C1A24, pressed: 0xDCD6FF)
        variant.accentsPlainReturn = false
        variant.stroke = YapThemeColor(0x8E80E8, alpha: 0.22)
        variant.accent = violet.fill
        variant.legendDesign = .system
        variant.usesMediumLegends = false
        variant.printsCapitals = false
        variant.hidesLetterLegends = false
        variant.hidesKeycaps = false
        variant.homingKeys = []
        variant.functionLegendOpacity = 1
        variant.increasedContrastDepth = 0.5
        variant.showsTopRowNumerals = false
        variant.showsShiftLamp = false
        variant.keyFinishes = [:]
        variant.plate = nil
        return variant
    }()
}
