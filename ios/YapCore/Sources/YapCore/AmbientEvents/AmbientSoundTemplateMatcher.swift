import CryptoKit
import Foundation

// Sound by example: three recordings of a doorbell, and Yap knows it again. No model of its own:
// what CED-Tiny makes of the recording, and which notes are in it.

/// What is kept of 2.55 seconds of audio for comparing it. No sound can be made from it again.
public struct AmbientSoundFeatures: Equatable, Sendable {
    /// CED-Tiny's probability for each AudioSet label.
    public var classes: [String: Float]
    public var spectrum: [Float]

    public init(classes: [String: Float], spectrum: [Float]) {
        self.classes = classes
        self.spectrum = spectrum
    }

    public init(probabilities: [Float], labels: [String], samples16k: [Float]) {
        var classes: [String: Float] = [:]
        for (label, probability) in zip(labels, probabilities) where probability.isFinite && probability >= Self.floor {
            classes[label] = max(classes[label] ?? 0, min(1, probability))
        }
        self.init(classes: classes, spectrum: AmbientSoundSpectrum.fingerprint(samples16k))
    }

    /// Below this a probability says nothing.
    static let floor: Float = 0.005
}

/// The notes in a sound: how far each of 72 pitches stands out of what is around it.
public enum AmbientSoundSpectrum {
    public static let bands = 72
    private static let size = 1_024
    private static let hop = 512
    private static let sampleRate = 16_000.0
    private static let lowest = 220.0, highest = 7_000.0

    public static func fingerprint(_ samples: [Float]) -> [Float] {
        guard samples.count >= size, samples.allSatisfy(\.isFinite) else { return [] }
        let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size))) }
        var frames: [(energy: Float, bands: [Float])] = []
        var real = [Float](repeating: 0, count: size), imaginary = real
        for start in stride(from: 0, through: samples.count - size, by: hop) {
            for index in 0..<size {
                real[index] = samples[start + index] * window[index]
                imaginary[index] = 0
            }
            transform(&real, &imaginary)
            var levels = [Float](repeating: 0, count: bands), energy: Float = 0
            for band in 0..<bands {
                // The strongest bin and not the sum, or the wide bands on top would win.
                for bin in edges[band]..<max(edges[band] + 1, edges[band + 1]) {
                    levels[band] = max(levels[band], real[bin] * real[bin] + imaginary[bin] * imaginary[bin])
                }
                energy += levels[band]
            }
            frames.append((energy, levels))
        }
        // The louder third is the sound, the rest is the room.
        let loud = frames.sorted { $0.energy > $1.energy }.prefix(max(3, frames.count / 3))
        guard let peak = loud.first?.energy, peak > 1e-6 else { return [] }
        var mean = [Float](repeating: 0, count: bands)
        for frame in loud { for band in 0..<bands { mean[band] += frame.bands[band] / max(frame.energy, 1e-9) } }
        let decibels = mean.map { 10 * log10($0 / Float(loud.count) + 1e-6) }
        // A band stands out when it is above those next to it: noise of any colour does not.
        let raised = decibels.indices.map { band -> Float in
            let near = decibels[max(0, band - 6)...min(bands - 1, band + 6)].sorted()
            return max(0, decibels[band] - near[near.count / 2] - 3)
        }
        return AmbientEventMatcher.unit(raised) ?? []
    }

    /// The FFT bins the bands begin at.
    private static let edges: [Int] = (0...bands).map { band in
        let frequency = lowest * pow(highest / lowest, Double(band) / Double(bands))
        return min(size / 2 - 1, Int((frequency * Double(size) / sampleRate).rounded()))
    }

    private static let twiddles: [(cos: Float, sin: Float)] = (0..<(size / 2)).map {
        let angle = -2 * Double.pi * Double($0) / Double(size)
        return (Float(cos(angle)), Float(sin(angle)))
    }

    /// Radix 2, in place.
    private static func transform(_ real: inout [Float], _ imaginary: inout [Float]) {
        var reversed = 0
        for index in 1..<size {
            var bit = size >> 1
            while reversed & bit != 0 {
                reversed ^= bit
                bit >>= 1
            }
            reversed |= bit
            if index < reversed {
                real.swapAt(index, reversed)
                imaginary.swapAt(index, reversed)
            }
        }
        var length = 2
        while length <= size {
            let half = length / 2, step = size / length
            for start in stride(from: 0, to: size, by: length) {
                for offset in 0..<half {
                    let twiddle = twiddles[offset * step], a = start + offset, b = a + half
                    let r = real[b] * twiddle.cos - imaginary[b] * twiddle.sin
                    let i = real[b] * twiddle.sin + imaginary[b] * twiddle.cos
                    real[b] = real[a] - r
                    imaginary[b] = imaginary[a] - i
                    real[a] += r
                    imaginary[a] += i
                }
            }
            length *= 2
        }
    }
}

/// Three recordings in one.
public struct AmbientSoundTemplate: Codable, Equatable, Identifiable, Sendable {
    /// Made from the rest: a template that was changed is another one, and no approved rule names it.
    public let id: String
    public let classes: [String: Float]
    public let spectrum: [Float]

    init(classes: [String: Float], spectrum: [Float]) {
        self.classes = classes
        self.spectrum = spectrum
        id = Self.id(classes, spectrum)
    }

    var isIntact: Bool { id == Self.id(classes, spectrum) }

    private static func id(_ classes: [String: Float], _ spectrum: [Float]) -> String {
        let named = classes.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.bitPattern)" }
        let text = (named + ["|"] + spectrum.map { String($0.bitPattern) }).joined(separator: "\n")
        return "snd-" + SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// Whether a recorded sound can be told from everything else, said before anybody relies on it.
public enum AmbientSoundReliability: Equatable, Sendable {
    case reliable
    case unreliable(reason: String)

    public var isReliable: Bool { self == .reliable }
    public var badge: String { isReliable ? "Reliable" : "Unreliable in noisy rooms" }
    public var reason: String? {
        if case .unreliable(let reason) = self { return reason }
        return nil
    }
}

public struct AmbientSoundEnrollment: Equatable, Sendable {
    public var template: AmbientSoundTemplate
    public var sound: AmbientEventRule.Sound
    public var reliability: AmbientSoundReliability
}

public enum AmbientSoundTemplateMatcher {
    public static let clipCount = 3
    public static let sampleRate = 16_000
    /// 2.55 s, what CED-Tiny takes in one go, and what a clip is cut to.
    public static let windowSamples = 40_800
    static let strictest = 0.92, loosest = 0.55
    /// How far the recordings have to be from everything else.
    static let neededMargin = 0.12

    public enum Problem: LocalizedError, Equatable {
        case wrongCount
        case tooQuiet(clip: Int)
        case noModel

        public var errorDescription: String? {
            switch self {
            case .wrongCount: return "Record it \(clipCount) times."
            case .tooQuiet(let clip): return "Recording \(clip) is too quiet. Go closer and try again."
            case .noModel: return "The sound model isn’t in this copy of Yap."
            }
        }
    }

    // MARK: Comparing

    /// 0…1. Both have to agree: the kind of sound, and its notes.
    static func similarity(_ heard: AmbientSoundFeatures, _ template: AmbientSoundTemplate) -> Double {
        let kind = cosine(weights(heard.classes), template.classes)
        guard !template.spectrum.isEmpty else { return kind }
        guard heard.spectrum.count == template.spectrum.count else { return 0 }
        let notes = max(0, AmbientEventMatcher.dot(heard.spectrum, template.spectrum))
        return max(0, kind * notes).squareRoot()
    }

    /// How well `heard` meets a rule, or nil when it does not.
    static func score(
        _ heard: AmbientSoundFeatures, rule: AmbientEventRule.Sound, templates: [String: AmbientSoundTemplate]
    ) -> Double? {
        let score: Double
        if let id = rule.templateID {
            guard let template = templates[id] else { return nil }
            score = similarity(heard, template)
        } else {
            // By name alone, "minCosine" is how sure CED-Tiny has to be.
            score = Double(rule.cedClassHints.compactMap { heard.classes[$0] }.max() ?? 0)
        }
        return score >= rule.minCosine ? score : nil
    }

    /// A probability of 0.3 and one of 0.6 are nearly the same finding, one of 0.01 is none.
    private static func weights(_ classes: [String: Float]) -> [String: Float] {
        // Speech over a chime does not make it another chime.
        classes.filter { !speech.contains($0.key) }.mapValues { max(0, log10($0 / AmbientSoundFeatures.floor)) }
    }

    private static let speech: Set<String> = [
        "Speech", "Male speech", "Female speech", "Child speech", "Conversation", "Narration", "Inside, small room", "Silence",
    ]

    private static let talk = [
        "Speech", "Male speech", "Female speech", "Child speech", "Conversation", "Narration", "Speech synthesizer", "Whispering",
    ]

    private static func cosine(_ a: [String: Float], _ b: [String: Float]) -> Double {
        var dot: Float = 0, aa: Float = 0, bb: Float = 0
        for (key, value) in a {
            aa += value * value
            if let other = b[key] { dot += value * other }
        }
        for value in b.values { bb += value * value }
        guard aa > 0, bb > 0 else { return 0 }
        return Double(dot / (aa.squareRoot() * bb.squareRoot()))
    }

    // MARK: Recording One

    /// The part of a recording the sound is in.
    public static func trimmed(_ samples: [Float]) -> [Float] {
        guard samples.count > windowSamples else { return samples }
        let step = 800
        var sums: [Float] = [0]
        for start in stride(from: 0, to: samples.count - step + 1, by: step) {
            sums.append(sums[sums.count - 1] + samples[start..<(start + step)].reduce(0) { $0 + $1 * $1 })
        }
        let length = windowSamples / step
        let best = (0..<max(1, sums.count - length)).max { sums[$0 + length] - sums[$0] < sums[$1 + length] - sums[$1] } ?? 0
        return Array(samples[(best * step)..<min(samples.count, best * step + windowSamples)])
    }

    public static func isAudible(_ samples: [Float]) -> Bool {
        samples.count >= sampleRate / 4 && samples.contains { abs($0) >= 0.02 }
    }

    /// Makes one template of three clips and says honestly whether it will do.
    ///
    /// It is held against what is always around: hiss, hum and rumble, and `room`, whatever was
    /// recorded there besides. Each clip is also heard once more with noise over it, since a sound
    /// that is lost in a little noise will not be found in a kitchen.
    ///
    /// - Parameter listen: CED-Tiny and the spectrum for a clip. Nil when the model is not there.
    public static func enroll(
        clips: [[Float]], room: [[Float]] = [], listen: ([Float]) -> AmbientSoundFeatures?
    ) throws -> AmbientSoundEnrollment {
        guard clips.count == clipCount else { throw Problem.wrongCount }
        let clips = clips.map(trimmed)
        for (index, clip) in clips.enumerated() where !isAudible(clip) { throw Problem.tooQuiet(clip: index + 1) }
        let heard = try clips.map { clip in
            guard let features = listen(clip) else { throw Problem.noModel }
            return features
        }
        let background = (noises.map(\.samples) + room.map(trimmed)).compactMap(listen)
        let noisy = clips.enumerated().compactMap { listen(mixed($0.element, with: noises[$0.offset % noises.count].samples, decibels: 10)) }
        return enrollment(clips: heard, noisy: noisy, background: background)
    }

    /// The same, once everything was listened to.
    static func enrollment(
        clips: [AmbientSoundFeatures], noisy: [AmbientSoundFeatures], background: [AmbientSoundFeatures]
    ) -> AmbientSoundEnrollment {
        func template(_ features: [AmbientSoundFeatures]) -> AmbientSoundTemplate {
            var classes: [String: Float] = [:]
            for one in features { for (label, weight) in weights(one.classes) { classes[label, default: 0] += weight / Float(features.count) } }
            // The strongest are what it is; the long tail is what else was in the room.
            let kept = classes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(24)
            let spectra = features.map(\.spectrum).filter { !$0.isEmpty }
            var sum = [Float](repeating: 0, count: spectra.first?.count ?? 0)
            for spectrum in spectra where spectrum.count == sum.count { for index in sum.indices { sum[index] += spectrum[index] } }
            return AmbientSoundTemplate(
                classes: Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) }), spectrum: AmbientEventMatcher.unit(sum) ?? [])
        }
        let whole = template(clips)
        // Each against the two others, or it would be compared with itself.
        let alike = clips.indices.map { left in
            similarity(clips[left], template(clips.enumerated().filter { $0.offset != left }.map(\.element)))
        }.min() ?? 0
        let inNoise = noisy.map { similarity($0, whole) }.sorted()
        let typicalInNoise = inNoise.isEmpty ? 0 : inNoise[inNoise.count / 2]
        let nearest = background.map { similarity($0, whole) }.max() ?? 0
        let worst = min(alike, typicalInNoise)
        // Between the worst of the sound and the best of everything else, and nearer to the sound:
        // other chimes are not among the noises it was held against. Measured on 142 ringtones and
        // system sounds in simulated rooms.
        let threshold = min(strictest, max(loosest, (worst + nearest) / 2, worst - 0.18))
        let margin = worst - max(nearest, loosest)

        let hints = whole.classes.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.map(\.key)
        let talking = clips.map { clip in talk.compactMap { clip.classes[$0] }.max() ?? 0 }.max() ?? 0
        let reason: String?
        if talking >= 0.35 {
            reason = "Somebody is talking in it. Record only the sound."
        } else if whole.spectrum.isEmpty || hints.isEmpty {
            reason = "Yap hears nothing in it that sets it apart. Chimes, bells and buzzers work best."
        } else if alike < loosest {
            reason = "The three recordings sound different. Record the same sound each time, without talking."
        } else if hints.prefix(3).contains(where: natural.contains) {
            reason = "Sounds like this one are different every time. Chimes, bells and buzzers work best."
        } else if typicalInNoise < loosest || margin < neededMargin {
            reason = "It is hard to tell from the noise of a room. Expect misses and false alarms."
        } else {
            reason = nil
        }
        let score = min(1, max(0, margin / (1 - loosest)))
        return AmbientSoundEnrollment(
            template: whole,
            sound: .init(
                templateID: whole.id, cedClassHints: Array(hints.prefix(3)), spectralFingerprint: whole.spectrum, minCosine: threshold,
                reliabilityScore: reason == nil ? max(0.5, score) : min(0.49, score)),
            reliability: reason.map { .unreliable(reason: $0) } ?? .reliable)
    }

    /// Never the same twice, however well they are recorded.
    private static let natural: Set<String> = [
        "Speech", "Male speech", "Female speech", "Child speech", "Conversation", "Laughter", "Baby laughter", "Giggle", "Chuckle",
        "Crying", "Baby cry", "Whimper", "Cough", "Sneeze", "Throat clearing", "Sigh", "Gasp", "Breathing", "Snoring", "Dog", "Bark",
        "Cat", "Meow", "Knock", "Tap", "Walk", "Run", "Shuffle", "Door", "Slam", "Water", "Pour", "Rain", "Wind", "Typing", "Clapping",
        "Applause", "Rustle", "Glass", "Shatter", "Dishes", "Cutlery", "Domestic animals", "Animal",
    ]

    // MARK: The Room

    /// Hiss, a fan and mains hum, the same every time.
    public static let noises: [(name: String, samples: [Float])] = {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        func random() -> Float {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return Float(state >> 40) / Float(1 << 23) - 1
        }
        let hiss = (0..<windowSamples).map { _ in random() * 0.05 }
        var low: Float = 0
        let fan = (0..<windowSamples).map { _ -> Float in
            low += (random() - low) * 0.06
            return low * 0.35
        }
        let hum = (0..<windowSamples).map { index -> Float in
            let time = Float(index) / Float(sampleRate)
            return 0.04 * sin(2 * .pi * 50 * time) + 0.02 * sin(2 * .pi * 150 * time) + random() * 0.006
        }
        return [("hiss", hiss), ("fan", fan), ("hum", hum)]
    }()

    /// `clip` with `noise` that much quieter over it.
    static func mixed(_ clip: [Float], with noise: [Float], decibels: Float) -> [Float] {
        func power(_ samples: [Float]) -> Float { samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count)) }
        let gain = (power(clip) / max(power(noise), 1e-9) / pow(10, decibels / 10)).squareRoot()
        return clip.indices.map { max(-1, min(1, clip[$0] + noise[$0 % noise.count] * gain)) }
    }
}

/// Counts in how many windows on end a sound was heard. One is enough for a sound that is reliable;
/// for another it has to be there twice, which a clatter seldom is.
public struct AmbientSoundStreak: Sendable {
    private var last: [String: (count: Int, at: Date)] = [:]
    /// Windows overlap by half: 1.3 s on, with some slack.
    private static let gap: TimeInterval = 2.6

    public init() {}

    public static func windowsNeeded(for sound: AmbientEventRule.Sound) -> Int {
        sound.templateID == nil || sound.reliabilityScore >= 0.5 ? 1 : 2
    }

    /// Whether `rule`, which matched the window from `date`, has now been heard often enough.
    public mutating func heard(_ rule: AmbientEventRule, at date: Date) -> Bool {
        guard let sound = rule.sound else { return true }
        let needed = Self.windowsNeeded(for: sound)
        guard needed > 1 else { return true }
        var count = 1
        if let before = last[rule.id], date > before.at, date.timeIntervalSince(before.at) <= Self.gap { count = before.count + 1 }
        last[rule.id] = (count, date)
        guard count >= needed else { return false }
        last[rule.id] = nil
        return true
    }
}
