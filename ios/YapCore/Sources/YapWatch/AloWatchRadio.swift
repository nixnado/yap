import Foundation

// What the watch manager needs of Bluetooth, and nothing of how it is done. The app has one file that knows Core
// Bluetooth (`AloWatchBluetooth.swift`), and does what it is told here. That way every decision can be tested.

/// The characteristics that are used at all.
public enum AloWatchPort: String, CaseIterable, Sendable {
    case info, control, audio, enso
    case pebbleStatus
    case protocolFromWatch, protocolToWatch

    public var uuid: String {
        switch self {
        case .info: return AloWatchUUID.info
        case .control: return AloWatchUUID.control
        case .audio: return AloWatchUUID.audio
        case .enso: return AloWatchUUID.enso
        case .pebbleStatus: return AloWatchUUID.pebbleStatus
        case .protocolFromWatch: return AloWatchUUID.protocolFromWatch
        case .protocolToWatch: return AloWatchUUID.protocolToWatch
        }
    }

    public var service: String {
        switch self {
        case .info, .control, .audio, .enso: return AloWatchUUID.alo
        case .pebbleStatus: return AloWatchUUID.pebble
        case .protocolFromWatch, .protocolToWatch: return AloWatchUUID.protocolService
        }
    }

    /// Only over an encrypted link: the system asks to pair the moment one of these is used.
    var needsBond: Bool { self == .protocolFromWatch || self == .protocolToWatch }
}

public enum AloRadioPower: Equatable, Sendable {
    case unknown
    case on
    case off
    /// The user said no.
    case denied
    case unsupported
}

/// A watch that is near.
public struct AloWatchSighting: Equatable, Identifiable, Sendable {
    public let id: UUID
    /// What it calls itself. For the screen, and for nothing else.
    public let name: String
    /// Linked with this device already, through the system or another app.
    public let isLinked: Bool

    public init(id: UUID, name: String, isLinked: Bool) {
        self.id = id
        self.name = name
        self.isLinked = isLinked
    }
}

public enum AloRadioEvent: Equatable, Sendable {
    case power(AloRadioPower)
    case sighted(AloWatchSighting)
    /// Linked, and these were found on it.
    case connected(UUID, Set<AloWatchPort>)
    case disconnected(UUID)
    case subscribed(AloWatchPort, isOn: Bool)
    case value(AloWatchPort, Data)
    /// A write that was confirmed, or not: with the number of the error the watch gave, if it gave one.
    case written(AloWatchPort, error: UInt8?)
    /// It could not be read or subscribed to.
    case failed(AloWatchPort)
    case strength(Int)
}

@MainActor
public protocol AloWatchRadio: AnyObject {
    var onEvent: ((AloRadioEvent) -> Void)? { get set }
    /// Whether the user was asked for Bluetooth already.
    var wasAsked: Bool { get }
    /// The most bytes one write without response may have.
    var writeLimit: Int { get }

    /// Turns the radio on, which asks the user the first time.
    func powerUp()
    /// Looks for watches: those linked already, `known` even while it is out of reach, and those around.
    ///
    /// - Parameter unpaired: also one that no phone has yet.
    func look(known: UUID?, unpaired: Bool)
    func stopLooking()
    func connect(_ id: UUID)
    /// Lets go of this app's own claim. The system and other apps keep theirs.
    func disconnect()
    func read(_ port: AloWatchPort)
    func subscribe(_ port: AloWatchPort, _ isOn: Bool)
    /// In the order they were given. Those to the Pebble Protocol are not confirmed.
    func write(_ data: Data, to port: AloWatchPort)
    func readStrength()
}
