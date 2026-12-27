import Foundation
import YapCore

/// Cuts what the user's watch hears into utterances, as the iPhone's own microphone has it done (`YapAmbientCaptureCore`),
/// while the watch listens in place of this iPhone. In memory only, and never more than the one being said.
///
/// The sound comes in bursts, seconds after it was said. So the time is not when it arrives, but how far it is into a
/// recording whose beginning is known.
public struct YapWatchEar: Sendable {
    private var segmenter: YapUtteranceSegmenter
    private var startedAt: Date

    public init(startedAt: Date, config: YapUtteranceSegmenterConfig = YapUtteranceSegmenterConfig()) {
        self.startedAt = startedAt
        segmenter = YapUtteranceSegmenter(config: config)
    }

    /// - Parameter samples: 16 kHz, what comes next.
    public mutating func append(_ samples: [Float]) -> [(utterance: YapUtterance, startedAt: Date)] { segmenter.append(samples).map(placed) }

    /// What is being said is all there will be.
    public mutating func finish() -> (utterance: YapUtterance, startedAt: Date)? { segmenter.finish().map(placed) }

    /// What is being said is not to be kept. What comes after it stays in its place.
    public mutating func drop() {
        startedAt += segmenter.nextSampleTime
        segmenter.reset()
    }

    private func placed(_ utterance: YapUtterance) -> (utterance: YapUtterance, startedAt: Date) {
        (utterance, startedAt.addingTimeInterval(utterance.startOffset))
    }
}
