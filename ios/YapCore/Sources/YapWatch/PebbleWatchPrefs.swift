import Foundation

// Official PebbleOS Watch Preferences (`BlobDBIdWatchPrefs = 12` & `BlobDBIdHealthParams = 7`).
// Matches PebbleOS 4+ / Core Devices `WatchPrefEntity` binary wire formats so every watch customization
// in the official Pebble app works natively from inside alo.

// MARK: - Schedules & Quick Launch

/// A daily time window in the watch's local time (e.g. 22:00 → 07:00).
public struct PebbleTimeSchedule: Codable, Equatable, Hashable, Sendable {
    public var fromHour: Int
    public var fromMinute: Int
    public var toHour: Int
    public var toMinute: Int

    public init(fromHour: Int, fromMinute: Int, toHour: Int, toMinute: Int) {
        self.fromHour = max(0, min(23, fromHour))
        self.fromMinute = max(0, min(59, fromMinute))
        self.toHour = max(0, min(23, toHour))
        self.toMinute = max(0, min(59, toMinute))
    }

    public var wireBytes: Data {
        Data([UInt8(fromHour), UInt8(fromMinute), UInt8(toHour), UInt8(toMinute)])
    }

    public var formattedRange: String {
        String(format: "%02d:%02d – %02d:%02d", fromHour, fromMinute, toHour, toMinute)
    }
}

/// Official PebbleOS system app & shortcut UUIDs that can be launched or bound to Quick Launch buttons.
public enum PebbleSystemApp: String, CaseIterable, Identifiable, Sendable {
    case quietTime
    case timelinePast
    case timelineFuture
    case backlight
    case motionBacklight
    case notifications
    case alarms
    case music
    case calendar
    case weather
    case settings
    case airplaneMode
    case touchToggle
    case clearNotifications

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .quietTime: return "Quiet Time"
        case .timelinePast: return "Timeline Past"
        case .timelineFuture: return "Timeline Future"
        case .backlight: return "Backlight"
        case .motionBacklight: return "Motion Backlight"
        case .notifications: return "Notifications"
        case .alarms: return "Alarms"
        case .music: return "Music"
        case .calendar: return "Calendar"
        case .weather: return "Weather"
        case .settings: return "Watch Settings"
        case .airplaneMode: return "Airplane Mode"
        case .touchToggle: return "Touch Toggle"
        case .clearNotifications: return "Clear Notifications"
        }
    }

    public var uuid: UUID {
        switch self {
        case .quietTime: return UUID(uuidString: "2220D805-CF9A-4E12-92B9-5CA778AFF6BB")!
        case .timelinePast: return UUID(uuidString: "DAAE3686-BFF6-4BA5-921B-262F847BB6E8")!
        case .timelineFuture: return UUID(uuidString: "79C76B48-6111-4E80-8DEB-3119EEBEF33E")!
        case .backlight: return UUID(uuidString: "D0F12E6C-97EB-2287-A2F5-115DFAA1D168")!
        case .motionBacklight: return UUID(uuidString: "D4F7BE63-97E6-4952-B265-DD4BCE11C155")!
        case .notifications: return UUID(uuidString: "B2CAE818-10F8-46DF-AD2B-98AD2254A3C1")!
        case .alarms: return UUID(uuidString: "67A32D95-EF69-46D4-A0B9-854CC62F97F9")!
        case .music: return UUID(uuidString: "1F03293D-47AF-4F28-B960-F2B02A6DD757")!
        case .calendar: return UUID(uuidString: "6C6C6FC2-1912-4D25-8396-3547D1DFAC5B")!
        case .weather: return UUID(uuidString: "61B22BC8-1E29-460D-A236-3FE409A439FF")!
        case .settings: return UUID(uuidString: "07E0D9CB-8957-4BF7-9D42-35BF47CAADFE")!
        case .airplaneMode: return UUID(uuidString: "88C28C12-7F81-42DB-AAA6-14CCEF6F27E5")!
        case .touchToggle: return UUID(uuidString: "5CC5A4E8-150D-4EC3-9AFC-965E3FDEC3C3")!
        case .clearNotifications: return UUID(uuidString: "D9C0D758-54BD-45B1-99AC-2A3A889350C9")!
        }
    }

    public static func displayName(for uuid: UUID?) -> String? {
        guard let uuid else { return nil }
        return allCases.first(where: { $0.uuid == uuid })?.displayName
    }
}

/// One Quick Launch button slot on the Pebble watch.
public struct PebbleQuickLaunchBinding: Codable, Equatable, Hashable, Sendable {
    public var enabled: Bool
    public var uuid: UUID?

    public static let nullUUID = UUID(uuidString: "FFFFFFFF-FFFF-FFFF-FFFF-FFFFFFFFFFFF")!

    public init(enabled: Bool = false, uuid: UUID? = nil) {
        self.enabled = enabled
        self.uuid = uuid
    }

    /// 17-byte PebbleOS `QLMappable`: `[enabled: UInt8, uuid: 16 B]`.
    public var wireBytes: Data {
        Data([enabled ? 1 : 0]) + (uuid ?? Self.nullUUID).data
    }
}

public enum PebbleQuickLaunchSlot: String, CaseIterable, Identifiable, Sendable {
    case holdUp = "qlUp"
    case holdDown = "qlDown"
    case holdSelect = "qlSelect"
    case holdBack = "qlBack"
    case tapUp = "qlSingleClickUp"
    case tapDown = "qlSingleClickDown"
    case comboBackUp = "qlComboBackUp"
    case comboUpDown = "qlComboUpDown"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .holdUp: return "Hold Up"
        case .holdDown: return "Hold Down"
        case .holdSelect: return "Hold Select"
        case .holdBack: return "Hold Back"
        case .tapUp: return "Tap Up"
        case .tapDown: return "Tap Down"
        case .comboBackUp: return "Hold Back + Up"
        case .comboUpDown: return "Hold Up + Down"
        }
    }
}

// MARK: - Official PebbleOS Pref Enums

public enum PebbleBacklightPreset: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case maxBrightness = 0
    case standard = 1
    case batterySaver = 2
    case advanced = 3

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .maxBrightness: return "Max Brightness"
        case .standard: return "Standard"
        case .batterySaver: return "Battery Saver"
        case .advanced: return "Advanced"
        }
    }
}

public enum PebbleBacklightIntensity: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case low = 10
    case medium = 25
    case high = 50
    case blinding = 100

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .blinding: return "Blinding"
        }
    }
}

public enum PebbleBacklightTouchWake: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case doubleTap = 0
    case tap = 1
    case off = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .doubleTap: return "Double Tap"
        case .tap: return "Single Tap"
        case .off: return "Off"
        }
    }
}

public enum PebbleDarkMode: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case off = 0
    case on = 1
    case scheduled = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .off: return "Off"
        case .on: return "Always On"
        case .scheduled: return "Scheduled"
        }
    }
}

public enum PebbleTextSize: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case smaller = 0
    case `default` = 1
    case larger = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .smaller: return "Smaller"
        case .default: return "Default"
        case .larger: return "Larger"
        }
    }

    /// Pebble Time 2 (`emery`) and Pebble Round 2 (`gabbro`) offset content size codes by +1 in firmware.
    public func wireByte(for kind: AloWatchKind?) -> UInt8 {
        let offset: UInt8 = (kind == .time2 || kind == .round2) ? 1 : 0
        return rawValue &+ offset
    }
}

public enum PebbleNotificationTextSize: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case sameAsSystem = 4
    case smaller = 0
    case `default` = 1
    case larger = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .sameAsSystem: return "Same as System"
        case .smaller: return "Smaller"
        case .default: return "Default"
        case .larger: return "Larger"
        }
    }

    public func wireByte(for kind: AloWatchKind?) -> UInt8 {
        if self == .sameAsSystem { return rawValue }
        let offset: UInt8 = (kind == .time2 || kind == .round2) ? 1 : 0
        return rawValue &+ offset
    }
}

public enum PebbleAccentColor: String, Codable, CaseIterable, Identifiable, Sendable {
    case vividCerulean
    case babyBlueEyes
    case cyan
    case green
    case yellow
    case chromeYellow
    case sunsetOrange
    case lavenderIndigo
    case shockingPink
    case brilliantRose

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vividCerulean: return "Vivid Cerulean"
        case .babyBlueEyes: return "Sky Blue"
        case .cyan: return "Cyan"
        case .green: return "Green"
        case .yellow: return "Yellow"
        case .chromeYellow: return "Amber"
        case .sunsetOrange: return "Sunset Orange"
        case .lavenderIndigo: return "Lavender Indigo"
        case .shockingPink: return "Shocking Pink"
        case .brilliantRose: return "Brilliant Rose"
        }
    }

    public var wireByte: UInt8 {
        switch self {
        case .vividCerulean: return PebbleColorByte.argb2222(red: 0, green: 170, blue: 255)
        case .babyBlueEyes: return PebbleColorByte.argb2222(red: 170, green: 170, blue: 255)
        case .cyan: return PebbleColorByte.argb2222(red: 0, green: 255, blue: 255)
        case .green: return PebbleColorByte.argb2222(red: 0, green: 255, blue: 0)
        case .yellow: return PebbleColorByte.argb2222(red: 255, green: 255, blue: 0)
        case .chromeYellow: return PebbleColorByte.argb2222(red: 255, green: 170, blue: 0)
        case .sunsetOrange: return PebbleColorByte.argb2222(red: 255, green: 85, blue: 85)
        case .lavenderIndigo: return PebbleColorByte.argb2222(red: 170, green: 85, blue: 255)
        case .shockingPink: return PebbleColorByte.argb2222(red: 255, green: 0, blue: 255)
        case .brilliantRose: return PebbleColorByte.argb2222(red: 255, green: 85, blue: 170)
        }
    }
}

public enum PebbleVibeIntensity: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case low = 0
    case medium = 1
    case high = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        }
    }
}

public enum PebbleVibePattern: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case disabled = 1
    case standardShortLow = 2
    case standardShortHigh = 4
    case pulse = 8
    case nudgeNudge = 9
    case jackhammer = 10
    case reveille = 11
    case mario = 12
    case gentle = 14
    case doublePulse = 15
    case pebbleMorse = 16
    case heartbeat = 17
    case doubleTap = 18
    case wave = 19
    case imperial = 20

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .disabled: return "Disabled"
        case .standardShortLow: return "Standard (Low)"
        case .standardShortHigh: return "Standard (High)"
        case .pulse: return "Pulse"
        case .nudgeNudge: return "Nudge Nudge"
        case .jackhammer: return "Jackhammer"
        case .reveille: return "Reveille"
        case .mario: return "Mario"
        case .gentle: return "Gentle"
        case .doublePulse: return "Double Pulse"
        case .pebbleMorse: return "Pebble Morse"
        case .heartbeat: return "Heartbeat"
        case .doubleTap: return "Double Tap"
        case .wave: return "Wave"
        case .imperial: return "Imperial"
        }
    }
}

public enum PebbleMenuScrollVibe: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case noVibe = 0
    case vibeOnWrapAround = 1
    case vibeOnLocked = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .noVibe: return "Off"
        case .vibeOnWrapAround: return "On Wrap Around"
        case .vibeOnLocked: return "At List Ends"
        }
    }
}

public enum PebbleQuietInterruptions: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case allOff = 0
    case phoneCalls = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .allOff: return "None"
        case .phoneCalls: return "Phone Calls Only"
        }
    }
}

public enum PebbleNotificationGrouping: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case never = 0
    case oneDay = 1
    case oneWeek = 2
    case all = 3

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .never: return "Never"
        case .oneDay: return "1 Day"
        case .oneWeek: return "1 Week"
        case .all: return "Always"
        }
    }
}

public enum PebbleNotificationStatusBar: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case `default` = 0
    case bold = 1
    case bigBold = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .default: return "Default"
        case .bold: return "Bold"
        case .bigBold: return "Big & Bold"
        }
    }
}

public enum PebbleTemperatureUnits: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case automatic = 0
    case celsius = 1
    case fahrenheit = 2

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .celsius: return "°C"
        case .fahrenheit: return "°F"
        }
    }
}

public enum PebbleWindUnits: UInt8, Codable, CaseIterable, Identifiable, Sendable {
    case automatic = 0
    case kmh = 1
    case mph = 2
    case metersPerSecond = 3
    case knots = 4

    public var id: UInt8 { rawValue }
    public var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .kmh: return "km/h"
        case .mph: return "mph"
        case .metersPerSecond: return "m/s"
        case .knots: return "knots"
        }
    }
}

// MARK: - Complete Pebble Watch Preferences Model

/// All official Pebble app watch preferences, persisted privately per watch and synced over PebbleOS BlobDB.
public struct PebbleWatchPrefs: Codable, Equatable, Sendable {
    // Display & Backlight
    public var backlightEnabled: Bool = true
    public var backlightMotion: Bool = true
    public var ambientLightSensor: Bool = true
    public var backlightPreset: PebbleBacklightPreset = .standard
    public var backlightIntensity: PebbleBacklightIntensity = .medium
    public var backlightTimeoutMs: UInt32 = 3_000
    public var backlightTouchWake: PebbleBacklightTouchWake = .doubleTap
    public var darkMode: PebbleDarkMode = .off
    public var darkModeSchedule: PebbleTimeSchedule = .init(fromHour: 19, fromMinute: 0, toHour: 7, toMinute: 0)
    public var systemTextSize: PebbleTextSize = .default
    public var notificationTextSize: PebbleNotificationTextSize = .sameAsSystem
    public var accentColor: PebbleAccentColor = .vividCerulean
    public var leftHandedMode: Bool = false
    public var standbyMode: Bool = true
    public var menuScrollWrapAround: Bool = false
    public var touchEnabled: Bool = true
    public var touchNavigationMenu: Bool = true
    public var timelineQuickViewEnabled: Bool = true
    public var timelineQuickViewMinsBefore: UInt16 = 10

    // Quiet Time
    public var quietTimeManual: Bool = false
    public var quietTimeCalendarAware: Bool = false
    public var quietTimeWeekdayEnabled: Bool = false
    public var quietTimeWeekdaySchedule: PebbleTimeSchedule = .init(fromHour: 22, fromMinute: 0, toHour: 7, toMinute: 0)
    public var quietTimeWeekendEnabled: Bool = false
    public var quietTimeWeekendSchedule: PebbleTimeSchedule = .init(fromHour: 23, fromMinute: 0, toHour: 9, toMinute: 0)
    public var quietTimeInterruptions: PebbleQuietInterruptions = .allOff
    public var quietTimeShowNotifications: Bool = true
    public var quietTimeMotionBacklight: Bool = true
    public var quietTimeNotificationBacklight: Bool = true
    public var quietTimeAutoDismiss: Bool = false

    // Vibration & Sound
    public var vibeIntensity: PebbleVibeIntensity = .high
    public var vibeNotifications: PebbleVibePattern = .nudgeNudge
    public var vibeCalls: PebbleVibePattern = .pulse
    public var vibeAlarms: PebbleVibePattern = .reveille
    public var vibeHourly: PebbleVibePattern = .disabled
    public var vibeOnDisconnect: PebbleVibePattern = .disabled
    public var menuScrollVibe: PebbleMenuScrollVibe = .noVibe
    public var speakerMuted: Bool = false
    public var quietTimeMuteSpeaker: Bool = false

    // Notifications & Media
    public var notifBacklight: Bool = true
    public var notifVibeDelay: Bool = true
    public var respectPhoneSilence: Bool = false
    public var notifDismissalSync: Bool = false
    public var notifTimeoutMs: UInt32 = 180_000
    public var notifGrouping: PebbleNotificationGrouping = .never
    public var notifStatusBar: PebbleNotificationStatusBar = .default
    public var musicShowVolumeControls: Bool = true
    public var musicShowProgressBar: Bool = true
    public var musicShowAlbumArt: Bool = false

    // Quick Launch Buttons
    public var qlUp: PebbleQuickLaunchBinding = .init(enabled: false, uuid: nil)
    public var qlDown: PebbleQuickLaunchBinding = .init(enabled: false, uuid: nil)
    public var qlSelect: PebbleQuickLaunchBinding = .init(enabled: false, uuid: nil)
    public var qlBack: PebbleQuickLaunchBinding = .init(enabled: true, uuid: PebbleSystemApp.quietTime.uuid)
    public var qlSingleClickUp: PebbleQuickLaunchBinding = .init(enabled: true, uuid: PebbleSystemApp.timelinePast.uuid)
    public var qlSingleClickDown: PebbleQuickLaunchBinding = .init(enabled: true, uuid: PebbleSystemApp.timelineFuture.uuid)
    public var qlComboBackUp: PebbleQuickLaunchBinding = .init(enabled: false, uuid: nil)
    public var qlComboUpDown: PebbleQuickLaunchBinding = .init(enabled: false, uuid: nil)

    // Clock & Units
    public var clock24h: Bool = false
    public var imperialUnits: Bool = false
    public var temperatureUnits: PebbleTemperatureUnits = .automatic
    public var windUnits: PebbleWindUnits = .automatic

    public init() {}

    public func binding(for slot: PebbleQuickLaunchSlot) -> PebbleQuickLaunchBinding {
        switch slot {
        case .holdUp: return qlUp
        case .holdDown: return qlDown
        case .holdSelect: return qlSelect
        case .holdBack: return qlBack
        case .tapUp: return qlSingleClickUp
        case .tapDown: return qlSingleClickDown
        case .comboBackUp: return qlComboBackUp
        case .comboUpDown: return qlComboUpDown
        }
    }

    public mutating func setBinding(_ binding: PebbleQuickLaunchBinding, for slot: PebbleQuickLaunchSlot) {
        switch slot {
        case .holdUp: qlUp = binding
        case .holdDown: qlDown = binding
        case .holdSelect: qlSelect = binding
        case .holdBack: qlBack = binding
        case .tapUp: qlSingleClickUp = binding
        case .tapDown: qlSingleClickDown = binding
        case .comboBackUp: qlComboBackUp = binding
        case .comboUpDown: qlComboUpDown = binding
        }
    }

    /// One encoded PebbleOS BlobDB WatchPref record (key + value).
    public struct WireRecord: Equatable, Sendable {
        public let isHealthParams: Bool
        public let key: Data
        public let value: Data
        public let name: String
    }

    /// Encodes all preferences into PebbleOS BlobDB `WatchPrefs` (db 12, NUL-terminated keys) and
    /// `HealthParams` (db 7, fixed-length key for `unitsDistance`) wire records.
    public func wireRecords(for kind: AloWatchKind?) -> [WireRecord] {
        var out: [WireRecord] = []

        func keyNull(_ name: String) -> Data { Data(name.utf8) + Data([0]) }
        func addBool(_ name: String, _ value: Bool) {
            out.append(.init(isHealthParams: false, key: keyNull(name), value: Data([value ? 1 : 0]), name: name))
        }
        func addUInt8(_ name: String, _ value: UInt8) {
            out.append(.init(isHealthParams: false, key: keyNull(name), value: Data([value]), name: name))
        }
        func addUInt16(_ name: String, _ value: UInt16) {
            var d = Data(); d.little(value)
            out.append(.init(isHealthParams: false, key: keyNull(name), value: d, name: name))
        }
        func addUInt32(_ name: String, _ value: UInt32) {
            var d = Data(); d.little(value)
            out.append(.init(isHealthParams: false, key: keyNull(name), value: d, name: name))
        }
        func addRaw(_ name: String, _ data: Data) {
            out.append(.init(isHealthParams: false, key: keyNull(name), value: data, name: name))
        }

        // Display & Backlight
        addBool("lightEnabled", backlightEnabled)
        addBool("lightMotion", backlightMotion)
        addBool("lightAmbientSensorEnabled", ambientLightSensor)
        addUInt8("lightPreset", backlightPreset.rawValue)
        addUInt8("lightIntensity", backlightIntensity.rawValue)
        addUInt32("lightTimeoutMs", backlightTimeoutMs)
        addUInt8("lightTouch", backlightTouchWake.rawValue)
        addUInt8("darkMode", darkMode.rawValue)
        addRaw("darkModeSchedule", darkModeSchedule.wireBytes)
        addUInt8("systemTextSize", systemTextSize.wireByte(for: kind))
        addUInt8("notifTextSize", notificationTextSize.wireByte(for: kind))
        addUInt8("themeHighlightColor", accentColor.wireByte)
        addBool("displayOrientationLeftHanded", leftHandedMode)
        addBool("stationaryMode", standbyMode)
        addBool("menuScrollWrapAround", menuScrollWrapAround)
        addBool("touchEnabled", touchEnabled)
        addBool("touchNavMenuEnabled", touchNavigationMenu)
        addBool("timelineQuickViewEnabled", timelineQuickViewEnabled)
        addUInt16("timelineQuickViewBeforeTimeMin", timelineQuickViewMinsBefore)

        // Quiet Time
        addBool("dndManuallyEnabled", quietTimeManual)
        addBool("dndSmartEnabled", quietTimeCalendarAware)
        addBool("dndWeekdayScheduleEnabled", quietTimeWeekdayEnabled)
        addRaw("dndWeekdaySchedule", quietTimeWeekdaySchedule.wireBytes)
        addBool("dndWeekendScheduleEnabled", quietTimeWeekendEnabled)
        addRaw("dndWeekendSchedule", quietTimeWeekendSchedule.wireBytes)
        addUInt8("dndInterruptionsMask", quietTimeInterruptions.rawValue)
        addUInt8("dndShowNotifications", quietTimeShowNotifications ? 1 : 0)
        addBool("dndMotionBacklight", quietTimeMotionBacklight)
        addBool("dndNotificationBacklight", quietTimeNotificationBacklight)
        addBool("dndAutoDismiss", quietTimeAutoDismiss)

        // Vibration & Sound
        addUInt8("vibeIntensity", vibeIntensity.rawValue)
        addUInt8("vibeScoreNotifications", vibeNotifications.rawValue)
        addUInt8("vibeScoreIncomingCalls", vibeCalls.rawValue)
        addUInt8("vibeScoreAlarms", vibeAlarms.rawValue)
        addUInt8("vibeScoreHourly", vibeHourly.rawValue)
        addUInt8("vibeScoreOnDisconnect", vibeOnDisconnect.rawValue)
        addUInt8("menuScrollVibeBehavior", menuScrollVibe.rawValue)
        addBool("speakerMuted", speakerMuted)
        addBool("dndMuteSpeaker", quietTimeMuteSpeaker)

        // Notifications & Media
        addBool("notifBacklight", notifBacklight)
        addBool("notifVibeDelay", notifVibeDelay)
        addBool("notifRespectPhoneSilence", respectPhoneSilence)
        addBool("notifDismissalSync", notifDismissalSync)
        addUInt32("notifWindowTimeout", notifTimeoutMs)
        addUInt8("notifGroupingRange", notifGrouping.rawValue)
        addUInt8("notifStatusBarStyle", notifStatusBar.rawValue)
        addBool("musicShowVolumeControls", musicShowVolumeControls)
        addBool("musicShowProgressBar", musicShowProgressBar)
        addBool("musicShowAlbumArt", musicShowAlbumArt)

        // Quick Launch
        addRaw("qlUp", qlUp.wireBytes)
        addRaw("qlDown", qlDown.wireBytes)
        addRaw("qlSelect", qlSelect.wireBytes)
        addRaw("qlBack", qlBack.wireBytes)
        addRaw("qlSingleClickUp", qlSingleClickUp.wireBytes)
        addRaw("qlSingleClickDown", qlSingleClickDown.wireBytes)
        addRaw("qlComboBackUp", qlComboBackUp.wireBytes)
        addRaw("qlComboUpDown", qlComboUpDown.wireBytes)

        // Clock & Units
        addBool("clock24h", clock24h)
        addUInt8("unitsTemperature", temperatureUnits.rawValue)
        addUInt8("unitsWind", windUnits.rawValue)

        // Legacy HealthParams db 7 for distance units (`unitsDistance`, fixed non-null key, 1 byte: 0=metric, 1=imperial).
        out.append(.init(
            isHealthParams: true,
            key: Data("unitsDistance".utf8),
            value: Data([imperialUnits ? 1 : 0]),
            name: "unitsDistance"
        ))

        return out
    }

    /// Returns only records whose encoded wire bytes differ from `previous`.
    public func changedWireRecords(from previous: PebbleWatchPrefs, for kind: AloWatchKind?) -> [WireRecord] {
        let oldByName = Dictionary(uniqueKeysWithValues: previous.wireRecords(for: kind).map { ($0.name, $0.value) })
        return wireRecords(for: kind).filter { oldByName[$0.name] != $0.value }
    }
}
