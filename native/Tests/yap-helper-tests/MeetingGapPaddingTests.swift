import XCTest
@testable import yap_helper

/// Sound that was missed is written as silence, and that silence can go over the end of a one-minute chunk.
final class MeetingGapPaddingTests: XCTestCase {
    private let minute = Int(MeetingRecorder.chunkTargetFrames)
    private var folder: URL!
    private var mic: URL { folder.appendingPathComponent("mic", isDirectory: true) }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("gap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: mic, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func writer(with frames: Int) throws -> MeetingRecorder.ChannelWriter {
        let writer = MeetingRecorder.ChannelWriter(channel: .mic, directory: mic)
        try writer.appendPreRoll(samples16k: [Float](repeating: 0.5, count: frames), sessionDir: folder)
        return writer
    }

    private func talk(_ writer: MeetingRecorder.ChannelWriter, frames: Int) throws {
        try writer.append(
            samples16k: [Float](repeating: 0.5, count: frames), firstHostTime: 0, anchorSessionSeconds: 0, sessionDir: folder)
    }

    /// The frames of every chunk on disk, in order.
    private func chunks() throws -> [[Float]] {
        try FileManager.default.contentsOfDirectory(atPath: mic.path).sorted()
            .map { try PCM16WAVFile.readFloats(from: mic.appendingPathComponent($0)) }
    }

    /// This once made a file for every sample after the end of the chunk, millions of them in an hour,
    /// and none of that silence was in any of them.
    func testAGapOverTheEndOfAChunkGoesOnInTheNextOne() throws {
        let recorder = try writer(with: minute - 100)
        try recorder.appendSilenceGap(frames: 300, sessionSeconds: 60, sessionDir: folder)
        try talk(recorder, frames: 50)
        recorder.flushAndClose(sessionDir: folder, sessionSeconds: 60)

        let written = try chunks()
        // Before anything longer is tried: with a file for every sample, a gap of minutes would fill the disk.
        guard written.count == 2 else { return XCTFail("\(written.count) files for two chunks") }
        XCTAssertEqual(written.map(\.count), [minute, 250])
        XCTAssertTrue(written[0].suffix(100).allSatisfy { $0 == 0 })
        XCTAssertTrue(written[1].prefix(200).allSatisfy { $0 == 0 })
        XCTAssertTrue(written[1].suffix(50).allSatisfy { $0 > 0.4 }, "what is said next comes right after the silence")
        XCTAssertEqual(recorder.totalSamplesWritten, Int64(minute + 250))

        let manifest = MeetingStore.readManifest(in: folder)
        let closed = manifest.compactMap { event -> MeetingChunkRecord? in
            if case .chunkClosed(let record) = event { return record }
            return nil
        }
        XCTAssertEqual(closed.map(\.startSampleIndex), [0, Int64(minute)])
        XCTAssertEqual(closed.map(\.frameCount), [Int64(minute), 250])
        XCTAssertEqual(manifest.filter { if case .gap = $0 { return true } else { return false } }.count, 1)

        try FileManager.default.removeItem(at: mic)
        let long = try writer(with: minute - 100)
        try long.appendSilenceGap(frames: 2 * minute + 300, sessionSeconds: 60, sessionDir: folder)
        long.flushAndClose(sessionDir: folder, sessionSeconds: 180)
        XCTAssertEqual(try chunks().map(\.count), [minute, minute, minute, 200])
    }

    func testAGapThatEndsWithTheChunkLeavesNoEmptyOne() throws {
        let recorder = try writer(with: minute - 100)
        try recorder.appendSilenceGap(frames: 100, sessionSeconds: 60, sessionDir: folder)
        recorder.flushAndClose(sessionDir: folder, sessionSeconds: 60)
        XCTAssertEqual(try chunks().map(\.count), [minute])
    }

    func testAGapWithinAChunkStaysInIt() throws {
        let recorder = try writer(with: 1_000)
        try recorder.appendSilenceGap(frames: 300, sessionSeconds: 0, sessionDir: folder)
        try talk(recorder, frames: 50)
        recorder.flushAndClose(sessionDir: folder, sessionSeconds: 0)
        XCTAssertEqual(try chunks().map(\.count), [1_350])
    }
}
