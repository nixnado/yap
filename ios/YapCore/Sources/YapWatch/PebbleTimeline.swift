import CryptoKit
import Foundation

// PebbleOS Timeline Pins (`BlobDBIdPins = 1`, `TimelineItem` binary layout).
// Encodes Ambient Mode moments, meetings, voice notes, marks, and daily activity from both iPhone and Mac
// into native Pebble Timeline pins so the wearer can browse them directly in the watch's built-in Timeline app.

/// Where a Pebble Timeline pin originated so the watch and companion app can badge Phone vs. Mac moments clearly.
public enum PebbleTimelineSource: String, Codable, CaseIterable, Hashable, Sendable {
    case iphoneAmbient
    case macAmbient
    case meeting
    case voiceNote
    case mark
    case activity

    public var displayName: String {
        switch self {
        case .iphoneAmbient: return "iPhone Ambient"
        case .macAmbient: return "Mac Ambient"
        case .meeting: return "Meetings"
        case .voiceNote: return "Voice Notes"
        case .mark: return "Marked Moments"
        case .activity: return "Activity"
        }
    }

    public var shortLabel: String {
        switch self {
        case .iphoneAmbient: return "Ambient · iPhone"
        case .macAmbient: return "Ambient · Mac"
        case .meeting: return "Meeting"
        case .voiceNote: return "Voice Note"
        case .mark: return "Marked"
        case .activity: return "Activity"
        }
    }

    public var defaultIcon: PebbleTimelineIcon {
        switch self {
        case .iphoneAmbient, .macAmbient: return .audioCassette
        case .meeting: return .timelineCalendar
        case .voiceNote: return .radioShow
        case .mark: return .notificationFlag
        case .activity: return .activity
        }
    }

    public var defaultColor: UInt8 {
        switch self {
        case .iphoneAmbient: return PebbleColorByte.cobalt
        case .macAmbient: return PebbleColorByte.teal
        case .meeting: return PebbleColorByte.indigo
        case .voiceNote: return PebbleColorByte.amber
        case .mark: return PebbleColorByte.coral
        case .activity: return PebbleColorByte.slate
        }
    }
}

/// Official PebbleOS Timeline system icon resource IDs (the `0x8000_0000` flag is applied on the wire).
public enum PebbleTimelineIcon: UInt32, Codable, Equatable, Hashable, Sendable {
    case notificationGeneric = 1
    case notificationReminder = 3
    case notificationFlag = 4
    case audioCassette = 12
    case timelineCalendar = 21
    case radioShow = 39
    case scheduledEvent = 40
    case genericConfirmation = 55
    case location = 82
    case settings = 83
    case activity = 100

    public var wireValue: UInt32 { rawValue | 0x8000_0000 }
}

/// PebbleOS 8-bit ARGB2222 color helpers matching firmware `GColor8`.
public enum PebbleColorByte {
    public static func argb2222(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) -> UInt8 {
        let a = (UInt16(alpha) + 42) / 85
        let r = (UInt16(red) + 42) / 85
        let g = (UInt16(green) + 42) / 85
        let b = (UInt16(blue) + 42) / 85
        return UInt8((a << 6) | (r << 4) | (g << 2) | b)
    }

    public static func legibleTextColor(over background: UInt8) -> UInt8 {
        let r = UInt32((background >> 4) & 3)
        let g = UInt32((background >> 2) & 3)
        let b = UInt32(background & 3)
        let luminance = (2126 * r + 7152 * g + 722 * b) / 3
        return luminance >= 4510 ? black : white
    }

    public static let black: UInt8 = 0xC0
    public static let white: UInt8 = 0xFF
    public static let cobalt: UInt8 = argb2222(red: 0, green: 85, blue: 255)
    public static let teal: UInt8 = argb2222(red: 0, green: 170, blue: 170)
    public static let indigo: UInt8 = argb2222(red: 85, green: 85, blue: 255)
    public static let coral: UInt8 = argb2222(red: 255, green: 85, blue: 85)
    public static let amber: UInt8 = argb2222(red: 255, green: 170, blue: 0)
    public static let slate: UInt8 = argb2222(red: 85, green: 85, blue: 85)
}

/// A single Pebble Timeline pin representing an ambient moment, meeting, voice note, mark, or activity summary.
public struct PebbleTimelinePin: Codable, Equatable, Identifiable, Sendable {
    /// Deterministic UUID derived from `sourceKey`, so re-syncs update in place without duplicates.
    public let id: UUID
    public let sourceKey: String
    public let source: PebbleTimelineSource
    public let deviceLabel: String
    public let timestamp: Date
    public let durationMinutes: UInt16
    public let title: String
    public let subtitle: String
    public let body: String
    public let headings: [String]
    public let paragraphs: [String]
    public let icon: PebbleTimelineIcon
    public let accentColor: UInt8
    public let isCalendarLayout: Bool

    public init(
        sourceKey: String,
        source: PebbleTimelineSource,
        deviceLabel: String,
        timestamp: Date,
        durationMinutes: UInt16 = 0,
        title: String,
        subtitle: String? = nil,
        body: String = "",
        headings: [String] = [],
        paragraphs: [String] = [],
        icon: PebbleTimelineIcon? = nil,
        accentColor: UInt8? = nil,
        isCalendarLayout: Bool? = nil
    ) {
        self.id = Self.deterministicID(for: sourceKey)
        self.sourceKey = sourceKey
        self.source = source
        self.deviceLabel = deviceLabel
        self.timestamp = timestamp
        self.durationMinutes = durationMinutes
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let defaultSub = deviceLabel.isEmpty ? source.shortLabel : "\(source.displayName.replacingOccurrences(of: "iPhone ", with: "").replacingOccurrences(of: "Mac ", with: "")) · \(deviceLabel)"
        self.subtitle = (subtitle ?? defaultSub).trimmingCharacters(in: .whitespacesAndNewlines)
        self.body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        self.headings = headings
        self.paragraphs = paragraphs
        self.icon = icon ?? source.defaultIcon
        self.accentColor = accentColor ?? source.defaultColor
        self.isCalendarLayout = isCalendarLayout ?? (source == .meeting)
    }

    /// Stable UUID from SHA-256 so the same Phone/Mac moment maps to the exact same Pebble BlobDB key.
    public static func deterministicID(for key: String) -> UUID {
        var bytes = [UInt8](SHA256.hash(data: Data(("alo.pebble.timeline.v1:" + key).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    /// Returns a privacy-reduced copy keeping only title, source subtitle, and timing (no transcript/highlight text).
    public func redactingBody() -> PebbleTimelinePin {
        PebbleTimelinePin(
            sourceKey: sourceKey,
            source: source,
            deviceLabel: deviceLabel,
            timestamp: timestamp,
            durationMinutes: durationMinutes,
            title: title,
            subtitle: subtitle,
            body: "",
            headings: [],
            paragraphs: [],
            icon: icon,
            accentColor: accentColor,
            isCalendarLayout: isCalendarLayout
        )
    }

    /// Stable content digest of the binary wire payload for delta syncing.
    public var contentDigest: String {
        SHA256.hash(data: encodeBinary()).map { String(format: "%02x", $0) }.joined()
    }

    // PebbleOS System App UUIDs used as Timeline pin parent IDs.
    private static let systemParentUUID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
    private static let calendarParentUUID = UUID(uuidString: "6C6C6FC2-1912-4D25-8396-3547D1DFAC5B")!

    /// Encodes this pin into the exact PebbleOS BlobDB `TimelineItem` binary layout.
    public func encodeBinary() -> Data {
        var attrBytes = Data()
        var attrCount: UInt8 = 0

        func addAttr(_ id: UInt8, _ content: Data) {
            guard !content.isEmpty else { return }
            attrBytes.append(id)
            attrBytes.little(UInt16(clamping: content.count))
            attrBytes.append(content)
            attrCount &+= 1
        }

        func addText(_ id: UInt8, _ text: String, maxBytes: Int) {
            let trimmed = Self.utf8Trimmed(text, maxBytes: maxBytes)
            guard !trimmed.isEmpty else { return }
            addAttr(id, trimmed)
        }

        func addUInt32(_ id: UInt8, _ value: UInt32) {
            var d = Data()
            d.little(value)
            addAttr(id, d)
        }

        func addUInt8(_ id: UInt8, _ value: UInt8) {
            addAttr(id, Data([value]))
        }

        let safeTitle = title.isEmpty ? source.shortLabel : title
        addText(0x01, safeTitle, maxBytes: 64)                                      // Title
        addText(0x02, subtitle, maxBytes: 64)                                       // Subtitle
        if !body.isEmpty {
            addText(0x03, body, maxBytes: 512)                                      // Body
        }
        addUInt32(0x04, icon.wireValue)                                             // TinyIcon
        addUInt32(0x05, icon.wireValue)                                             // SmallIcon
        addUInt32(0x06, icon.wireValue)                                             // LargeIcon

        let cleanHeadings = headings.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let cleanParagraphs = paragraphs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !cleanHeadings.isEmpty, cleanHeadings.count == cleanParagraphs.count {
            addText(0x19, cleanHeadings.joined(separator: "\u{0000}"), maxBytes: 128)   // Headings
            addText(0x1A, cleanParagraphs.joined(separator: "\u{0000}"), maxBytes: 900) // Paragraphs
        }

        addUInt8(0x1B, PebbleColorByte.legibleTextColor(over: accentColor))         // ForegroundColor
        addUInt8(0x1C, accentColor)                                                 // BackgroundColor
        addUInt8(0x1D, PebbleColorByte.legibleTextColor(over: accentColor))         // SecondaryColor
        addText(0x1E, "alo", maxBytes: 40)                                          // AppName

        // Provide a standard Remove action so the wearer can clear individual pins on the wrist.
        var actionBytes = Data()
        let removeTitle = Self.utf8Trimmed("Remove", maxBytes: 64)
        actionBytes.append(0x00) // actionID
        actionBytes.append(0x09) // TimelineActionType.Remove
        actionBytes.append(0x01) // attributeCount
        actionBytes.append(0x01) // Attribute.Title
        actionBytes.little(UInt16(clamping: removeTitle.count))
        actionBytes.append(removeTitle)
        let actionCount: UInt8 = 1

        let payloadLength = UInt16(clamping: attrBytes.count + actionBytes.count)

        var out = Data()
        out.append(id.data)                                                         // itemId (16 B)
        out.append((isCalendarLayout ? Self.calendarParentUUID : Self.systemParentUUID).data) // parentId (16 B)
        out.little(UInt32(clamping: Int64(timestamp.timeIntervalSince1970)))        // timestampSecs (4 B LE)
        out.little(durationMinutes)                                                 // duration mins (2 B LE)
        out.append(0x02)                                                            // TimelineItemType.Pin
        out.little(UInt16(0x0001))                                                  // flags: IS_VISIBLE
        out.append(isCalendarLayout ? 0x02 : 0x01)                                  // layout: CalendarPin / GenericPin
        out.little(payloadLength)                                                   // dataLength (2 B LE)
        out.append(attrCount)                                                       // attrCount (1 B)
        out.append(actionCount)                                                     // actionCount (1 B)
        out.append(attrBytes)
        out.append(actionBytes)
        return out
    }

    /// Truncates UTF-8 safely on character boundaries so PebbleOS never receives invalid multi-byte sequences.
    static func utf8Trimmed(_ text: String, maxBytes: Int) -> Data {
        guard maxBytes > 0 else { return Data() }
        let raw = Data(text.utf8)
        if raw.count <= maxBytes { return raw }
        var kept = text
        while kept.utf8.count > maxBytes && !kept.isEmpty {
            kept.removeLast()
        }
        return Data(kept.utf8)
    }
}

/// User preferences for what alo pushes onto the watch's native Pebble Timeline app.
public struct PebbleTimelineSettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool = true
    public var includePhoneAmbient: Bool = true
    public var includeMacAmbient: Bool = true
    public var includeMeetings: Bool = true
    public var includeVoiceNotes: Bool = true
    public var includeMarks: Bool = true
    public var includeActivitySummaries: Bool = true
    /// When true, omits highlight/transcript snippets and only shows titles, sources, and timestamps on the wrist.
    public var titlesOnly: Bool = false
    /// Rolling lookback window in hours (24, 48, or 120).
    public var windowHours: Int = 48
    /// Maximum pins kept on the watch at once to stay gentle on watch flash and BLE battery.
    public var maxPins: Int = 40

    public init() {}

    public func allows(_ source: PebbleTimelineSource) -> Bool {
        guard isEnabled else { return false }
        switch source {
        case .iphoneAmbient: return includePhoneAmbient
        case .macAmbient: return includeMacAmbient
        case .meeting: return includeMeetings
        case .voiceNote: return includeVoiceNotes
        case .mark: return includeMarks
        case .activity: return includeActivitySummaries
        }
    }

    /// Filters, redacts (if `titlesOnly`), deduplicates by `id`, sorts newest-first, and caps to `maxPins`.
    public func selectPins(from candidates: [PebbleTimelinePin], now: Date = Date()) -> [PebbleTimelinePin] {
        guard isEnabled else { return [] }
        let cutoff = now.addingTimeInterval(-Double(max(1, windowHours)) * 3600)
        let futureLimit = now.addingTimeInterval(48 * 3600)
        var byID: [UUID: PebbleTimelinePin] = [:]
        for pin in candidates {
            guard allows(pin.source) else { continue }
            guard pin.timestamp >= cutoff, pin.timestamp <= futureLimit else { continue }
            let adjusted = titlesOnly ? pin.redactingBody() : pin
            if let existing = byID[adjusted.id] {
                // Prefer whichever copy carries richer summary/body details.
                if adjusted.body.count > existing.body.count || adjusted.headings.count > existing.headings.count {
                    byID[adjusted.id] = adjusted
                }
            } else {
                byID[adjusted.id] = adjusted
            }
        }
        return byID.values
            .sorted { $0.timestamp > $1.timestamp }
            .prefix(max(1, min(60, maxPins)))
            .map { $0 }
    }
}

/// Observable sync status of Pebble Timeline pins on the watch.
public struct PebbleTimelineSyncStatus: Equatable, Sendable {
    public var isSyncing = false
    public var syncedCount = 0
    public var lastSyncedAt: Date?
    public var lastProblem: String?

    public init(isSyncing: Bool = false, syncedCount: Int = 0, lastSyncedAt: Date? = nil, lastProblem: String? = nil) {
        self.isSyncing = isSyncing
        self.syncedCount = syncedCount
        self.lastSyncedAt = lastSyncedAt
        self.lastProblem = lastProblem
    }
}

/// Computes the minimal BlobDB pin delta (inserts/updates and removals) between what is currently on the watch
/// and what should be on the watch.
public struct PebbleTimelineDelta: Equatable, Sendable {
    public let upserts: [PebbleTimelinePin]
    public let removals: [UUID]

    public var isEmpty: Bool { upserts.isEmpty && removals.isEmpty }

    public static func compute(desired: [PebbleTimelinePin], syncedDigests: [UUID: String]) -> PebbleTimelineDelta {
        let desiredIDs = Set(desired.map(\.id))
        let removals = syncedDigests.keys.filter { !desiredIDs.contains($0) }.sorted { $0.uuidString < $1.uuidString }
        let upserts = desired.filter { pin in syncedDigests[pin.id] != pin.contentDigest }
        return PebbleTimelineDelta(upserts: upserts, removals: removals)
    }
}
