import CSpeexDecoder
import Foundation

// What the watch hears, on its way to being sound: 20 ms of Speex a frame, a few frames a packet, and every packet
// sealed. Nothing of it is kept here, and nothing is written down.

/// Something the watch records: what its wearer says into it, or what is said around them while it listens in place of
/// this device.
public struct AloRecording: Equatable, Sendable {
    public enum Kind: UInt8, Sendable {
        /// The wearer began it, on the watch. There is no other way.
        case jot = 0
        /// Speech, while Ambient Listening is on and the watch may listen (`AloPhoneState.mayListen`).
        case ambient
    }

    public static let sampleRate = 16_000.0

    public let number: UInt16
    public let kind: Kind
    public let startedAt: Date
}

public enum AloAudioEvent: Equatable, Sendable {
    case began(AloRecording)
    /// What comes next of it: 16 kHz, mono, from -1 to 1. What was lost on the way is filled in, so that everything
    /// after it stays in its place.
    case heard(AloRecording, [Float])
    /// Unless it is kept, nothing of it may be left anywhere.
    case ended(AloRecording, isKept: Bool)
}

/// The watch began to record, or is done.
public struct AloRecordState: Equatable, Sendable {
    enum End: UInt8 {
        case byWearer = 1, asked, locked, ghost, sessionEnded, interrupted
        // Version 2.
        case struck, quiet, mayNoLonger

        /// With Ghost Mode the whole of it goes, and not only what would have come after.
        var isKept: Bool { self != .locked && self != .ghost && self != .struck }
    }

    let number: UInt16
    let isOn: Bool
    /// Nil for one this app does not know, and then what was recorded is not kept.
    let end: End?
    let kind: AloRecording.Kind?
    /// It is the one kind of sound that can be read here.
    let isPlayable: Bool
    let clock: Date

    init(_ data: Data) throws {
        var reader = AloByteReader(data)
        number = try reader.little()
        isOn = try reader.byte() == 1
        end = End(rawValue: try reader.byte())
        let codec = try reader.byte(), bitstream = try reader.byte()
        let rate = try reader.little(UInt16.self), samples = try reader.little(UInt16.self)
        isPlayable = number != 0 && codec == 1 && bitstream == 4 && Double(rate) == AloRecording.sampleRate && samples == AloSpeex.frameSamples
        clock = try reader.wallClock()
        try reader.skip(8)
        // From a session of version 1 there is only the first kind.
        kind = reader.left >= 2 ? AloRecording.Kind(rawValue: try reader.byte()) : .jot
    }
}

struct AloAudioPacket: Equatable {
    static let maxFrames = 8

    let recording: UInt16
    /// The number of the first frame in it. They are counted from the beginning of the recording.
    let first: UInt32
    let frames: [Data]

    /// Nil unless it is exactly what it says it is.
    init?(_ plain: Data) {
        var reader = AloByteReader(plain), frames: [Data] = []
        guard let recording = try? reader.little(UInt16.self), recording != 0, let first = try? reader.little(UInt32.self),
              let count = try? reader.byte(), (1...Self.maxFrames).contains(Int(count)) else { return nil }
        for _ in 0..<count {
            guard let length = try? reader.byte(), length > 0, let frame = try? reader.bytes(Int(length)) else { return nil }
            frames.append(frame)
        }
        guard reader.left == 0 else { return nil }
        (self.recording, self.first, self.frames) = (recording, first, frames)
    }
}

/// The decoder of one recording. Each frame leans on those before it.
final class AloSpeex {
    static let frameSamples = Int(ALO_SPEEX_FRAME_SAMPLES)

    private let decoder: OpaquePointer

    init?() {
        guard let decoder = alo_speex_decoder_create() else { return nil }
        self.decoder = decoder
    }

    deinit { alo_speex_decoder_destroy(decoder) }

    /// - Parameter frame: nil for one that was lost. What is no frame at all is silence.
    func decode(_ frame: Data?) -> [Float] {
        [Float](unsafeUninitializedCapacity: Self.frameSamples) { samples, count in
            guard let start = samples.baseAddress else { return }
            if let frame, !frame.isEmpty {
                frame.withUnsafeBytes { _ = alo_speex_decode(decoder, $0.bindMemory(to: UInt8.self).baseAddress, $0.count, start) }
            } else { _ = alo_speex_decode(decoder, nil, 0, start) }
            count = Self.frameSamples
        }
    }
}

/// Puts the packets of one recording together.
struct AloAudioStream {
    /// What the decoder makes up for a lost frame fades within a few. After that there is silence.
    static let maxMadeUp = 10
    /// A minute. A watch that is out of reach for that long has lost its session.
    static let maxGap = 3_000

    let recording: AloRecording
    private let speex: AloSpeex
    private var next = 0
    /// Number of frames missing before the most recently decoded packet (for live BLE audio drop telemetry).
    private(set) var lastDroppedFrames = 0
    /// Cumulative frames received and dropped across this recording stream.
    private(set) var totalFrames = 0
    private(set) var totalDroppedFrames = 0
    private(set) var totalPayloadBytes = 0

    init?(_ recording: AloRecording) {
        guard let speex = AloSpeex() else { return nil }
        (self.recording, self.speex) = (recording, speex)
    }

    var seconds: TimeInterval { Double(next * AloSpeex.frameSamples) / AloRecording.sampleRate }

    /// Nil for a packet that cannot belong here. Frames that were heard already are passed over.
    mutating func take(_ packet: AloAudioPacket) -> [Float]? {
        let gap = Int(packet.first) - next
        guard packet.recording == recording.number, gap <= Self.maxGap else { return nil }
        lastDroppedFrames = max(0, gap)
        totalDroppedFrames += lastDroppedFrames
        let keptFrames = packet.frames.dropFirst(max(0, -gap))
        totalFrames += keptFrames.count
        totalPayloadBytes += keptFrames.reduce(0) { $0 + $1.count }
        var samples: [Float] = []
        samples.reserveCapacity((max(0, gap) + packet.frames.count) * AloSpeex.frameSamples)
        if gap > 0 {
            for _ in 0..<min(gap, Self.maxMadeUp) { samples += speex.decode(nil) }
            samples += [Float](repeating: 0, count: max(0, gap - Self.maxMadeUp) * AloSpeex.frameSamples)
        }
        for frame in keptFrames { samples += speex.decode(frame) }
        next = max(next, Int(packet.first) + packet.frames.count)
        return samples
    }
}
