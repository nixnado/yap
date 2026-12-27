import Foundation

// A Pebble beside this iPhone, paired with the user's Mac. The iPhone only makes the introduction: the watch
// talks to the Mac itself, through alo's script in the Pebble app.

/// One line that lets a watch pair with a Mac, once and within five minutes (`WearableSetup` in yap-helper).
public struct YapPebbleSetup: Equatable, Sendable, CustomStringConvertible {
    public static let linkHost = "pebble"

    let line: String

    public init?(_ line: String) {
        guard line.utf8.count <= 1024, line.wholeMatch(of: #/alo1:[A-Za-z0-9._,\-]+:[0-9]{1,5}:[0-9a-f]{64}/#) != nil else { return nil }
        self.line = line
    }

    /// Hands it to alo in the Pebble app. Nowhere else, whatever a link says: whoever has it can pair.
    public var url: URL? {
        line.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "pebblejs://close#\($0)") }
    }

    public var description: String { "YapPebbleSetup(redacted)" }

    /// `yap://pebble/pair`, from alo's settings.
    public static func isPairLink(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "yap" && url.host?.lowercased() == linkHost && url.path == "/pair"
    }
}

/// `GET /v1/wearables`.
public struct YapPebbles: Codable, Equatable, Sendable {
    public struct Watch: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var name: String
        /// `alo` or `face`.
        public var app: String

        public var isFace: Bool { app == "face" }
    }

    public var watches: [Watch]
    /// alo Ink's, as `YapPebbleInkStyle` numbers them.
    public var style: Int

    public init(watches: [Watch] = [], style: Int = 0) {
        self.watches = watches
        self.style = style
    }
}

public struct YapPebbleChange: Codable, Equatable, Sendable {
    public var style: Int?
    public var unpair: String?

    public init(style: Int? = nil, unpair: String? = nil) {
        self.style = style
        self.unpair = unpair
    }
}

/// How alo Ink paints the day.
public enum YapPebbleInkStyle: Int, CaseIterable, Identifiable, Sendable {
    case enso = 0
    case dryBrush = 1
    case night = 2

    public var id: Int { rawValue }
    public var displayName: String {
        switch self {
        case .enso: return "Ensō"
        case .dryBrush: return "Dry Brush"
        case .night: return "Night"
        }
    }
}
