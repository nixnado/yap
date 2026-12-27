import CoreGraphics
import Darwin
import Foundation
import ImageIO
import XCTest

@testable import YapMLXCore

private func png(width: Int, height: Int, orientation: Int = 1, type: String = "public.png") -> Data {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil)!
    CGImageDestinationAddImage(
        destination, context.makeImage()!, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    CGImageDestinationFinalize(destination)
    return data as Data
}

/// 16-bit PCM WAV of `channels`, each a function of time.
private func wav(seconds: Double, rate: Int = 16_000, channels: [(Double) -> Double]) -> Data {
    let frames = Int(seconds * Double(rate))
    let bytes = frames * channels.count * 2
    var data = Data()
    func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    data.append(Data("RIFF".utf8))
    append(UInt32(36 + bytes))
    data.append(Data("WAVEfmt ".utf8))
    append(UInt32(16))
    append(UInt16(1))
    append(UInt16(channels.count))
    append(UInt32(rate))
    append(UInt32(rate * channels.count * 2))
    append(UInt16(channels.count * 2))
    append(UInt16(16))
    data.append(Data("data".utf8))
    append(UInt32(bytes))
    for i in 0..<frames {
        for channel in channels { append(Int16(channel(Double(i) / Double(rate)) * 32767)) }
    }
    return data
}

private func body(_ content: [[String: Any]], role: String = "user", extra: [String: Any] = [:]) -> Data {
    let object: [String: Any] = ["messages": [["role": role, "content": content]]]
    return try! JSONSerialization.data(withJSONObject: object.merging(extra) { $1 })
}

private func image(_ url: String) -> [String: Any] { ["type": "image_url", "image_url": ["url": url]] }
private func text(_ s: String) -> [String: Any] { ["type": "text", "text": s] }
private let onePixel = "data:image/png;base64," + png(width: 1, height: 1).base64EncodedString()

private func assertRefused(
    _ data: Data, _ matches: (MediaError) -> Bool, file: StaticString = #filePath, line: UInt = #line
) {
    XCTAssertThrowsError(try ChatCompletionRequest.decode(data), file: file, line: line) { error in
        guard let error = error as? MediaError, matches(error) else {
            return XCTFail("unexpected \(error)", file: file, line: line)
        }
    }
}

private func isMalformed(_ e: MediaError) -> Bool { if case .malformed = e { return true } else { return false } }
private func isForbidden(_ e: MediaError) -> Bool { if case .forbidden = e { return true } else { return false } }
private func isTooLarge(_ e: MediaError) -> Bool { if case .tooLarge = e { return true } else { return false } }
private func isUnsupported(_ e: MediaError) -> Bool { if case .unsupported = e { return true } else { return false } }

final class MediaRequestTests: XCTestCase {
    func testKeepsPartsInOrder() throws {
        let clip = Data([1, 2, 3])
        let r = try ChatCompletionRequest.decode(
            body([
                text("Before"), image(onePixel),
                ["type": "input_audio", "input_audio": ["data": clip.base64EncodedString(), "format": "wav"]],
                image("file:///tmp/a%20b.png"), text("After"),
            ]))
        XCTAssertTrue(r.hasMedia)
        XCTAssertEqual(r.messages[0].content, "Before\nAfter")
        XCTAssertEqual(
            r.messages[0].parts,
            [
                .text("Before"), .image(.data(png(width: 1, height: 1))), .audio(.data(clip)),
                .image(.file("/tmp/a b.png")), .text("After"),
            ])
    }

    func testTextOnlyRequestsAreUnchanged() throws {
        let parts = try ChatCompletionRequest.decode(body([text("one"), text("two")]))
        XCTAssertFalse(parts.hasMedia)
        // Equal to a plain message, so template and prefix caches still hit.
        XCTAssertEqual(parts.messages, [ChatMessage(role: "user", content: "one\ntwo")])
        // Marker text only matters next to real media.
        let marker = try ChatCompletionRequest.decode(body([text("say <|image|>")]))
        XCTAssertEqual(marker.messages[0].content, "say <|image|>")
        let dictation = try ChatCompletionRequest.decode(
            body([text("hi")], extra: ["priority": "final", "request_group": "take", "draft_hint": "Hi."]))
        XCTAssertEqual(dictation.priority, .final)
    }

    func testRefusesMalformedParts() {
        assertRefused(body([["type": "image_url"]]), isMalformed)
        assertRefused(body([["type": "image_url", "image_url": ["detail": "low"]]]), isMalformed)
        assertRefused(body([["type": "input_audio", "input_audio": ["format": "wav"]]]), isMalformed)
        assertRefused(body([["type": "audio_url"]]), isMalformed)
        assertRefused(body([image("data:image/png;base64,@@@@")]), isMalformed)
        assertRefused(body([image("data:image/png;base64,")]), isMalformed)
        assertRefused(body([image("data:image/png,abc")]), isMalformed)
        assertRefused(body([image("data:text/html;base64,AAAA")]), isMalformed)
        assertRefused(body([image("data:image/png;base64")]), isMalformed)
        assertRefused(body([image("file://server/share/a.png")]), isMalformed)
        assertRefused(body([image("file:///tmp/a%00.png")]), isMalformed)
        assertRefused(body([image(onePixel)], role: "system"), isMalformed)
        assertRefused(body([image(onePixel), text("and <|image|>")]), isMalformed)
    }

    func testNeverAcceptsARemoteURL() {
        for url in ["http://example.com/a.png", "https://example.com/a.png", "ftp://x/a", "//example.com/a", "a.png", "../a.png", ""] {
            if url.hasPrefix("//") {
                // An absolute path as far as the parser knows; the folder check refuses it later.
                XCTAssertEqual(
                    try ChatCompletionRequest.decode(body([image(url)])).messages[0].parts, [.image(.file(url))])
            } else {
                assertRefused(body([image(url)]), isForbidden)
            }
        }
    }

    func testLimits() {
        assertRefused(body(Array(repeating: image(onePixel), count: MediaLimits.maxImages + 1)), isTooLarge)
        let big = Data(count: MediaLimits.maxImageBytes + 1).base64EncodedString()
        assertRefused(body([image("data:image/png;base64," + big)]), isTooLarge)
    }

    func testLiveDictationStaysTextOnly() throws {
        assertRefused(body([image(onePixel)], extra: ["request_group": "take-1", "request_seq": 1]), isUnsupported)
        assertRefused(body([image(onePixel)], extra: ["draft_hint": "Hi."]), isUnsupported)
        let r = try ChatCompletionRequest.decode(body([image(onePixel)], extra: ["priority": "final"]))
        XCTAssertEqual(r.priority, .normal, "media must not jump ahead of a dictation")
        let low = try ChatCompletionRequest.decode(body([image(onePixel)], extra: ["priority": "low"]))
        XCTAssertEqual(low.priority, .speculative)
    }

    func testChatBodiesMayBeLarger() {
        func parse(_ path: String, _ length: Int) -> HTTPRequest.ParseResult {
            HTTPRequest.parse(Data("POST \(path) HTTP/1.1\r\nContent-Length: \(length)\r\n\r\n".utf8))
        }
        let length = HTTPRequest.maxBodyBytes + 1
        XCTAssertEqual(parse("/v1/chat/completions", length), .incomplete)
        XCTAssertEqual(parse("/v1/warm-prefix", length), .invalid(413, "request body too large"))
        XCTAssertEqual(
            parse("/v1/chat/completions", HTTPRequest.maxChatBodyBytes + 1), .invalid(413, "request body too large"))
    }

    func testMediaRootFlag() throws {
        let o = try CLIOptions.parse(["--model", "a/b", "--media-root", "/tmp/x", "--media-root=/tmp/y"])
        XCTAssertEqual(o.mediaRoots.map(\.path), ["/tmp/x", "/tmp/y"])
        XCTAssertThrowsError(try CLIOptions.parse(["--model", "a/b", "--media-root", "/"]))
        XCTAssertThrowsError(try CLIOptions.parse(["--model", "a/b", "--media-root", "relative"]))
    }
}

final class MediaAccessTests: XCTestCase {
    private var folder: URL!
    private var root: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        root = folder.appendingPathComponent("root", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func read(_ path: String, max: Int = 100) throws -> Data {
        try MediaAccess(roots: [root], isLocked: { false }).read(path, kind: "image", maxBytes: max)
    }

    func testReadsOnlyInsideTheRoots() throws {
        let fm = FileManager.default
        let inside = root.appendingPathComponent("a.png")
        let outside = folder.appendingPathComponent("secret.png")
        let sibling = folder.appendingPathComponent("root-evil", isDirectory: true)
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data("in".utf8).write(to: inside)
        try Data("out".utf8).write(to: outside)
        try Data("evil".utf8).write(to: sibling.appendingPathComponent("b.png"))
        XCTAssertEqual(try read(inside.path), Data("in".utf8))

        try fm.createSymbolicLink(at: root.appendingPathComponent("link.png"), withDestinationURL: outside)
        try fm.createSymbolicLink(at: root.appendingPathComponent("ok.png"), withDestinationURL: inside)
        XCTAssertEqual(try read(root.path + "/ok.png"), Data("in".utf8))
        mkfifo(root.path + "/pipe", 0o600)
        for path in [
            outside.path, root.path + "/../secret.png", root.path + "/link.png", sibling.path + "/b.png",
            root.path + "/pipe", root.path + "/missing.png", root.path, "/etc/passwd", "/dev/zero",
        ] {
            XCTAssertThrowsError(try read(path), path) { XCTAssertTrue(isForbidden($0 as! MediaError), path) }
        }
    }

    func testFileSizeLimitAndEmptyFile() throws {
        let file = root.appendingPathComponent("a.png")
        try Data(count: 101).write(to: file)
        XCTAssertThrowsError(try read(file.path)) { XCTAssertTrue(isTooLarge($0 as! MediaError)) }
        try Data().write(to: file)
        XCTAssertThrowsError(try read(file.path)) { XCTAssertTrue(isMalformed($0 as! MediaError)) }
    }

    func testResolveReplacesPathsWithBytes() throws {
        let file = root.appendingPathComponent("a.png")
        try Data("in".utf8).write(to: file)
        let request = try ChatCompletionRequest.decode(body([image(file.absoluteString), text("hi")]))
        let resolved = try MediaAccess(roots: [root], isLocked: { false }).resolve(request)
        XCTAssertEqual(resolved.messages[0].parts, [.image(.data(Data("in".utf8))), .text("hi")])
        XCTAssertThrowsError(try MediaAccess(roots: [root], isLocked: { true }).resolve(request)) {
            XCTAssertEqual($0 as? MediaError, .locked)
        }
    }

    func testPrivacyLockFailsClosed() throws {
        let config = folder.appendingPathComponent("config.json")
        func locked(_ json: String?, _ env: [String: String] = [:]) throws -> Bool {
            try? FileManager.default.removeItem(at: config)
            if let json { try Data(json.utf8).write(to: config) }
            return PrivacyLockState.isLocked(configURL: config, environment: env)
        }
        XCTAssertFalse(try locked(nil))
        XCTAssertFalse(try locked("{}"))
        XCTAssertFalse(try locked(#"{"privacyLockEnabled":false}"#))
        XCTAssertTrue(try locked(#"{"privacyLockEnabled":true}"#))
        XCTAssertTrue(try locked(#"{"ambientEncryptWithSecureEnclave":true}"#))
        XCTAssertTrue(try locked(#"{"privacyLockEnabled":"no"}"#))
        XCTAssertTrue(try locked("{ broken"))
        XCTAssertTrue(try locked(""))
        XCTAssertTrue(try locked("{}", ["YAP_PRIVACY_LOCK": "1"]))
        _ = try locked("{}")
        chmod(config.path, 0)
        XCTAssertTrue(PrivacyLockState.isLocked(configURL: config, environment: [:]), "unreadable settings")
        // A folder where the file should be cannot be read either.
        XCTAssertTrue(PrivacyLockState.isLocked(configURL: root, environment: [:]))
    }

    func testStandardAccessFollowsYapHome() throws {
        let access = MediaAccess.standard(
            extraRoots: [URL(fileURLWithPath: "/tmp/x")], environment: ["YAP_HOME_DIR": folder.path])
        XCTAssertEqual(access.roots.map(\.path), [folder.path + "/Library/Application Support/yap", "/tmp/x"])
        XCTAssertFalse(access.isLocked())
        let config = folder.appendingPathComponent(".config/yap")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try Data(#"{"privacyLockEnabled":true}"#.utf8).write(to: config.appendingPathComponent("config.json"))
        XCTAssertTrue(access.isLocked(), "read again on every call")
    }
}

final class MediaDecoderTests: XCTestCase {
    func testImagesAreUprightAndBounded() throws {
        let plain = try MediaDecoder.image(png(width: 40, height: 20))
        XCTAssertEqual([plain.width, plain.height], [40, 20])
        let turned = try MediaDecoder.image(png(width: 40, height: 20, orientation: 6, type: "public.jpeg"))
        XCTAssertEqual([turned.width, turned.height], [20, 40])
        let large = try MediaDecoder.image(png(width: 4096, height: 1024))
        XCTAssertEqual([large.width, large.height], [2048, 512])
    }

    func testRefusesWhatIsNotAnImage() {
        for data in [Data(), Data("hello".utf8), Data("%PDF-1.4\n%%EOF".utf8), png(width: 40, height: 20).prefix(30)] {
            XCTAssertThrowsError(try MediaDecoder.image(Data(data)))
        }
    }

    func testRefusesTooManyPixels() {
        // A plain colour, so 101 megapixels fit in a small file.
        let data = png(width: 10_100, height: 10_000)
        XCTAssertLessThan(data.count, MediaLimits.maxImageBytes)
        XCTAssertThrowsError(try MediaDecoder.image(data)) { XCTAssertTrue(isTooLarge($0 as! MediaError), "\($0)") }
    }

    func testAudioIsResampledAndMixedToMono() throws {
        let tone = { (t: Double) in 0.5 * sin(2 * .pi * 440 * t) }
        let samples = try MediaDecoder.audio(wav(seconds: 1, rate: 48_000, channels: [{ _ in 0 }, tone]))
        XCTAssertEqual(Double(samples.count), 16_000, accuracy: 40)
        // Only the right channel has sound: half of it survives the mix, none would if it were dropped.
        XCTAssertEqual(samples[4000..<12_000].map(abs).max()!, 0.25, accuracy: 0.01)
    }

    func testAudioLimits() throws {
        XCTAssertNoThrow(try MediaDecoder.audio(wav(seconds: 30, channels: [{ _ in 0 }])))
        XCTAssertThrowsError(try MediaDecoder.audio(wav(seconds: 31, channels: [{ _ in 0 }]))) {
            XCTAssertTrue(isTooLarge($0 as! MediaError))
        }
        XCTAssertThrowsError(try MediaDecoder.audio(wav(seconds: 0.02, channels: [{ _ in 0 }]))) {
            XCTAssertTrue(isMalformed($0 as! MediaError))
        }
        for data in [Data(), Data("not audio at all".utf8), png(width: 4, height: 4)] {
            XCTAssertThrowsError(try MediaDecoder.audio(data)) { XCTAssertTrue(isMalformed($0 as! MediaError)) }
        }
    }

    /// Values from `Gemma4AudioFeatureExtractor` (the Python reference) on the same samples.
    func testMelMatchesTheReference() {
        let samples = (0..<8000).map { i -> Float in
            let t = Double(i) / 16_000
            return Float(0.3 * sin(2 * .pi * 440 * t) + 0.1 * sin(2 * .pi * 3000 * t))
        }
        let (mel, frames) = Gemma4Mel().features(samples)
        XCTAssertEqual(frames, 49)
        for (frame, bin, value) in golden {
            XCTAssertEqual(mel[frame * Gemma4Mel.bins + bin], value, accuracy: 0.002, "frame \(frame) bin \(bin)")
        }
    }

    private let golden: [(Int, Int, Float)] = [
        (0, 0, -6.9078), (0, 20, 1.1093), (0, 21, 2.1422), (10, 20, -0.8478), (10, 21, 1.8898),
        (10, 70, -6.475), (25, 75, -5.839), (25, 127, -6.8952), (48, 20, -0.8449),
    ]

    func testMelOfTooFewSamplesIsEmpty() {
        XCTAssertEqual(Gemma4Mel().features([Float](repeating: 0, count: 100)).frames, 0)
        XCTAssertEqual(Gemma4Mel.softTokens(frames: 672), 168)
        XCTAssertEqual(Gemma4Mel.softTokens(frames: 2607), 652)
    }
}

final class GPUYieldTests: XCTestCase {
    func testLongJobsStepAsideForUrgentWorkAndDictation() async throws {
        let scheduler = GPUScheduler()
        let job = try await scheduler.acquire(priority: .normal)
        XCTAssertFalse(scheduler.shouldYield(at: .normal))

        func queue(_ priority: RequestPriority, _ group: String?) async throws -> Task<Void, Error> {
            let waiter = Task {
                let lease = try await scheduler.acquire(priority: priority, group: group, seq: group.map { _ in 1 })
                await scheduler.release(lease)
            }
            try await Task.sleep(for: .milliseconds(50))
            return waiter
        }
        let equal = try await queue(.normal, nil)
        XCTAssertFalse(scheduler.shouldYield(at: .normal), "an equal waits its turn")
        let partial = try await queue(.speculative, "take")
        XCTAssertTrue(scheduler.shouldYield(at: .normal), "any live dictation goes first")
        partial.cancel()
        _ = try? await partial.value
        XCTAssertFalse(scheduler.shouldYield(at: .normal))
        let final = try await queue(.final, nil)
        XCTAssertTrue(scheduler.shouldYield(at: .normal))

        await scheduler.release(job)
        try await final.value
        try await equal.value
        XCTAssertFalse(scheduler.shouldYield(at: .speculative))
    }
}

final class MediaServerTests: XCTestCase {
    /// Flips on after `freeChecks` reads.
    private final class Lock: @unchecked Sendable {
        private let mutex = NSLock()
        private var left: Int
        init(freeChecks: Int) { left = freeChecks }
        func isLocked() -> Bool {
            mutex.lock()
            defer { mutex.unlock() }
            left -= 1
            return left < 0
        }
    }

    private func send(
        _ data: Data, path: String = "/v1/chat/completions", lock: Lock = Lock(freeChecks: .max),
        headers: [String: String] = [:]
    ) async throws -> (status: Int, body: String, engine: FakeEngine) {
        let engine = FakeEngine()
        let server = LoopbackServer(engine: engine, media: MediaAccess(roots: [], isLocked: lock.isLocked))
        let port = try await server.start(port: 0)
        defer { server.stop() }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!)
        request.httpMethod = "POST"
        request.httpBody = data
        headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
        let (reply, response) = try await URLSession.shared.data(for: request)
        return ((response as! HTTPURLResponse).statusCode, String(decoding: reply, as: UTF8.self), engine)
    }

    func testMediaReachesTheEngineAsBytes() async throws {
        let r = try await send(body([image(onePixel), text("what is this")]))
        XCTAssertEqual(r.status, 200)
        let seen = await r.engine.lastRequest
        XCTAssertEqual(seen?.messages[0].parts, [.image(.data(png(width: 1, height: 1))), .text("what is this")])
    }

    func testLargeBodyArrivesWhole() async throws {
        let clip = Data((0..<6_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let r = try await send(
            body([["type": "input_audio", "input_audio": ["data": clip.base64EncodedString()]], text("x")]))
        XCTAssertEqual(r.status, 200)
        let seen = await r.engine.lastRequest
        XCTAssertEqual(seen?.messages[0].parts.first, .audio(.data(clip)))
    }

    func testPrivacyLockRefusesMediaButNotText() async throws {
        let media = try await send(body([image(onePixel), text("secret words")]), lock: Lock(freeChecks: 0))
        XCTAssertEqual(media.status, 423)
        XCTAssertTrue(media.body.contains("privacy_locked"))
        let seen = await media.engine.lastRequest
        XCTAssertNil(seen, "the engine must not see it")
        let plain = try await send(body([text("hello")]), lock: Lock(freeChecks: 0))
        XCTAssertEqual(plain.status, 200)
    }

    func testLockTurningOnMidAnswerStopsIt() async throws {
        // Two checks while resolving and one before the first piece pass; the lock comes on after that.
        let whole = try await send(body([image(onePixel), text("one two three")]), lock: Lock(freeChecks: 4))
        XCTAssertEqual(whole.status, 423)
        XCTAssertFalse(whole.body.contains("one"))
        let stream = try await send(
            body([image(onePixel), text("one two three")], extra: ["stream": true]), lock: Lock(freeChecks: 4))
        XCTAssertTrue(stream.body.contains("one"))
        XCTAssertFalse(stream.body.contains("three"))
        XCTAssertTrue(stream.body.contains("privacy_locked"))
    }

    func testRefusesWebPagesAndOutsideFiles() async throws {
        let page = try await send(body([image(onePixel)]), headers: ["Origin": "https://example.com"])
        XCTAssertEqual(page.status, 403)
        let file = try await send(body([image("file:///etc/passwd")]))
        XCTAssertEqual(file.status, 403)
        let remote = try await send(body([image("https://example.com/a.png")]))
        XCTAssertEqual(remote.status, 403)
        let warm = try await send(body([image(onePixel)]), path: "/v1/warm-prefix")
        XCTAssertEqual(warm.status, 400)
        var rebound = HTTPRequest(method: "POST", path: "/", headers: ["host": "evil.test:80"], body: Data())
        XCTAssertThrowsError(try LoopbackServer.requireLocalCaller(rebound))
        rebound.headers["host"] = "127.0.0.1:1234"
        XCTAssertNoThrow(try LoopbackServer.requireLocalCaller(rebound))
    }
}
