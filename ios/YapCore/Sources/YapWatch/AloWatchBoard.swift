import Foundation

// The watches `alo os` runs on, and what each says of itself. A firmware built for another board, or for the
// slot the watch runs from, does not start: everything here that cannot be told apart is refused.

/// Which watch, as somebody would say it.
public enum AloWatchKind: String, Codable, CaseIterable, Sendable {
    case round2
    case time2

    public var name: String {
        switch self {
        case .round2: return "Pebble Round 2"
        case .time2: return "Pebble Time 2"
        }
    }

    /// The folders of a `.pbw` this watch takes, best first, with the newest SDK (5.x) that may still come out of
    /// each. Above that the maker left this watch out on purpose.
    var appFolders: [(folder: String, maxSDKMinor: UInt8?)] {
        switch self {
        case .round2: return [("gabbro/", nil), ("chalk/", 0x54)]
        case .time2: return [("emery/", nil), ("basalt/", 0x54), ("", 0x16)]
        }
    }
}

/// The exact board. The number is the one PebbleOS gives it (`FirmwareMetadataPlatform`).
public enum AloWatchBoard: UInt8, Codable, CaseIterable, Sendable {
    case obelixPVT = 18
    case getafixDVT = 20
    case getafixDVT2 = 21
    case obelixPVT2 = 22

    /// As in the manifest and the name of a firmware.
    var hardware: String {
        switch self {
        case .getafixDVT: return "getafix_dvt"
        case .getafixDVT2: return "getafix_dvt2"
        case .obelixPVT: return "obelix_pvt"
        case .obelixPVT2: return "obelix_pvt2"
        }
    }

    /// `getafix@dvt2`.
    public var name: String { hardware.replacingOccurrences(of: "_", with: "@") }

    public var kind: AloWatchKind {
        switch self {
        case .getafixDVT, .getafixDVT2: return .round2
        case .obelixPVT, .obelixPVT2: return .time2
        }
    }
}

/// Which boards may be written to at all.
public struct AloInstallPolicy: Equatable, Sendable {
    /// There is no released PebbleOS to go back to on `obelix@pvt2`, so nothing is installed on one until this is
    /// switched on here, in a release of the app.
    public var allowsPVT2: Bool

    public init(allowsPVT2: Bool = false) { self.allowsPVT2 = allowsPVT2 }

    public static let standard = AloInstallPolicy()

    func allows(_ board: AloWatchBoard) -> Bool { board != .obelixPVT2 || allowsPVT2 }
}

/// `0.2.0`.
public struct AloOSVersion: Codable, Comparable, Hashable, Sendable, CustomStringConvertible {
    public let major: UInt8
    public let minor: UInt8
    public let patch: UInt8

    public init(_ major: UInt8, _ minor: UInt8, _ patch: UInt8) {
        (self.major, self.minor, self.patch) = (major, minor, patch)
    }

    /// Out of a firmware's version tag, such as `v4.48.0-alo-os-0.1.0-dirty`. Nil for a PebbleOS without alo.
    public init?(tag: String) {
        guard let marker = tag.range(of: "alo-os-") else { return nil }
        let numbers = tag[marker.upperBound...].prefix { $0.isASCII && ($0.isNumber || $0 == ".") }.split(separator: ".")
        guard numbers.count == 3, let major = UInt8(numbers[0]), let minor = UInt8(numbers[1]), let patch = UInt8(numbers[2]) else { return nil }
        self.init(major, minor, patch)
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (a: AloOSVersion, b: AloOSVersion) -> Bool {
        (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch)
    }
}

/// Services and characteristics, as text: only the one file of the app that knows Bluetooth needs them otherwise.
public enum AloWatchUUID {
    public static let alo = "A1000001-414C-4F4F-5342-4C4500000000"
    public static let control = "A1000001-414C-4F4F-5342-4C4500000001"
    public static let audio = "A1000001-414C-4F4F-5342-4C4500000002"
    public static let enso = "A1000001-414C-4F4F-5342-4C4500000003"
    public static let info = "A1000001-414C-4F4F-5342-4C4500000004"

    /// What an unpaired Pebble advertises, and what says whether it has a phone.
    public static let pebble = "FED9"
    public static let pebbleStatus = "00000001-328E-0FBB-C642-1AA6699BDADA"
    public static let pebblePairing = "00000002-328E-0FBB-C642-1AA6699BDADA"

    /// PPoGATT with the watch as the server.
    public static let protocolService = "40000000-328E-0FBB-C642-1AA6699BDADA"
    public static let protocolFromWatch = "40000001-328E-0FBB-C642-1AA6699BDADA"
    public static let protocolToWatch = "40000003-328E-0FBB-C642-1AA6699BDADA"
}

/// Whose watch it is, as the Pebble service tells anybody who reads it.
public struct PebbleLinkStatus: Equatable, Sendable {
    /// This device is the one the watch is paired with.
    public let isOurs: Bool
    public let isEncrypted: Bool
    /// The watch is paired with some device.
    public let hasOwner: Bool

    init?(_ data: Data) {
        guard let flags = data.first else { return nil }
        isOurs = flags & 0x02 != 0
        isEncrypted = flags & 0x04 != 0
        hasOwner = flags & 0x08 != 0
    }

    /// Nobody else's. The watch remembers one device, and pairing a second one would cut off the first.
    var mayPair: Bool { isOurs || !hasOwner }
}
