import XCTest
import YapCore

/// What only the app does, read from its source: that Vision stays off the Neural Engine, that a clip and the reel
/// have no sound near Ghost Mode, that the saved Privacy Lock is read before each step, and that nothing of the
/// camera is in an extension that must not have it.
final class YapCameraV2WiringTests: XCTestCase {
    private static let services = ["YapCameraSessionReelRecorder", "YapVisualCaptureService+Camera", "YapCameraSense", "YapPhotoDoor", "YapCameraOffers"]
    private static let views = ["YapCameraControlRail", "YapCameraTouchLayer", "YapBehindTheShotView", "YapDevelopView"]
    private var files: [String] { Self.services.map { "Yap/Services/\($0).swift" } + Self.views.map { "Yap/Views/\($0).swift" } }

    // MARK: - The Neural Engine Is for Speech

    /// Every request there is in the app and in what it links, wherever it is made.
    func testEveryVisionRequestIsKeptOffTheNeuralEngine() throws {
        let request = try NSRegularExpression(pattern: #"\b(VN[A-Z][A-Za-z]+Request|(Detect|Calculate|Generate|Recognize|Classify)[A-Za-z]+Request)\("#)
        var found = 0
        for folder in ["Yap", "Shared", "YapCore/Sources/YapVision", "YapLockedCameraCapture", "YapKeyboard", "YapShareExtension", "YapLiveActivity"] {
            let all = try XCTUnwrap(FileManager.default.enumerator(at: ios.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in all where file.pathExtension == "swift" {
                let lines = try code(file).components(separatedBy: "\n")
                for (index, line) in lines.enumerated() where request.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    found += 1
                    // Pinned as it is made, or within the few lines that set it up.
                    let near = lines[max(0, index - 2)...min(lines.count - 1, index + 12)].joined(separator: "\n")
                    XCTAssertTrue(near.contains("keepOffNeuralEngine") || near.contains("keptOffNeuralEngine"), "\(file.lastPathComponent):\(index + 1): \(line)")
                }
            }
        }
        XCTAssertGreaterThan(found, 12)
    }

    /// The careful reading takes twenty times as long. Live, only the quick one is used, and on the CPU.
    func testNothingSlowIsReadWhileTheViewfinderRuns() throws {
        let sense = try code("Yap/Services/YapCameraSense.swift"), vision = try code("YapCore/Sources/YapVision/YapCameraVision.swift")
        for part in [".accurate", "YapVisualTextRecognizer", "FoundationModels", "URLSession", "yapLog("] { XCTAssertFalse(sense.contains(part), part) }
        XCTAssertTrue(sense.contains("YapCameraVision.quickLines("))
        assertInOrder(["request.recognitionLevel = .fast", "request.usesLanguageCorrection = false", "keepOffNeuralEngine(request, preferring: .cpu)"], in: vision)
        XCTAssertFalse(vision.contains(".accurate"))
        // At the shutter nothing is looked at: what the shutter shows was settled before.
        let shoot = try block("private func shoot() {", in: camera())
        for part in ["Vision", "quickLines", "await "] { XCTAssertFalse(shoot.contains(part), part) }
    }

    /// Faces are counted, and nobody is recognized.
    func testNobodyIsRecognizedAndNoModelWritesAnything() throws {
        for path in files + ["YapCore/Sources/YapVision/YapCameraVision.swift", "YapCore/Sources/YapCore/VisualCapture/YapLiveCameraPolicies.swift"] {
            let text = try code(path)
            for banned in [
                "FoundationModels", "LanguageModelSession", "URLSession", "NWConnection", "RPScreenRecorder", "ReplayKit", "VNFaceprint", "faceprint",
                "VNDetectFaceLandmarksRequest", "CNContact"
            ] { XCTAssertFalse(text.contains(banned), "\(banned) in \(path)") }
        }
    }

    // MARK: - Ghost Mode

    func testAClipNearGhostModeHasNoSound() throws {
        let clips = try code("Yap/Services/YapClipRecorder.swift"), camera = try camera()
        XCTAssertTrue(clips.contains("var isGhostNearby: () -> Bool = { true }"), "until somebody says otherwise there is no sound")
        XCTAssertTrue(try block("func plannedTrack() -> YapClipAudio.Track {", in: clips).contains("isGhostNearby: isGhostNearby()"))
        assertInOrder(["guard self.hasSound, self.losesSound || self.isGhostNearby() else {", "YapSessionReelWriter.silent(outputFileURL)", "removeItem(at: outputFileURL)", "hasAudio: false"], in: clips)
        XCTAssertTrue(camera.contains("camera.clips.isGhostNearby = { YapVisualCaptureService.shared.isGhostNearby }"))
        XCTAssertTrue(camera.contains("model.isCameraUp = true"))

        let model = try code("Yap/Services/YapDictationBridge.swift")
        XCTAssertTrue(try block("private func setupGhostMode() {", in: model).contains("$isCameraUp, $cameraWantsSound"), "it is listened for while the camera is up")
        XCTAssertTrue(try block("func dropWindow(from cutoff: Date) {", in: model).contains("YapVisualCaptureService.shared.somebodyNearbyIsOut(since: cutoff)"))
        XCTAssertTrue(try block("func dropWindow(from cutoff: Date) {", in: model).contains("dropCaptions(madeOf:"))
        let service = try code("Yap/Services/YapVisualCaptureService+Camera.swift")
        XCTAssertTrue(try block("var isGhostNearby: Bool {", in: service).contains("guard let app else { return true }"))
        // In the same turn, and the movies after that.
        assertInOrder(
            ["clipRecorder?.somebodyIsOut()", "reel?.somebodyIsOut()", ".strip()", "store.silenceClips(since: cutoff)", "store.dropCameraSessionWords(since: cutoff", "Task {"],
            in: try block("func somebodyNearbyIsOut(since cutoff: Date) {", in: service))
        // Nothing says that there was anybody.
        XCTAssertFalse(try block("func somebodyNearbyIsOut(since cutoff: Date) {", in: service).contains("yapLog"))
    }

    // MARK: - The Reel

    func testTheReelRollsOnlyInTheOpenAndIsShown() throws {
        let reel = try code("Yap/Services/YapCameraSessionReelRecorder.swift"), camera = try camera()
        let begins = try block("func setClear(_ isClear: Bool, frames: YapCameraFrameTap, screen: CGSize) {", in: reel)
        assertInOrder(["YapSessionReelPolicy.rolls(isEnabled: isEnabled(), isPrivacyLocked: !YapSharedStore.shared.isPrivacyLockConfirmedOff()", "pause()", "frames.listen(", "isRolling = true"], in: begins)
        XCTAssertEqual(reel.components(separatedBy: "isRolling = true").count - 1, 1, "one way to roll, and the light goes by it")
        XCTAssertTrue(camera.contains("YapReelLight(recorder: reel)"))
        XCTAssertTrue(try block("struct YapReelLight: View {", in: code("Yap/Views/YapCameraControlRail.swift")).contains("if recorder.isRolling {"))
        // Before every frame, and nothing is left of it then.
        assertInOrder(
            ["guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else {", "writer.discard()", "sound.strip()", "return", "writer.append("],
            in: try block("func see(_ sample: CMSampleBuffer) {", in: reel))
        // Only what Yap hears already. No session, no microphone.
        for part in ["AVAudioSession", "AVCaptureAudio", "AVAudioEngine", ".addInput("] { XCTAssertFalse(reel.contains(part), part) }
        XCTAssertTrue(try code("Yap/Services/YapAmbientCapture.swift").contains("YapSessionReelTap.shared.pass(audio.samples)"))
    }

    func testAReelWithoutAPhotoOrUnderTheLockIsDeleted() throws {
        let service = try code("Yap/Services/YapVisualCaptureService+Camera.swift"), whole = try code("Yap/Services/YapVisualCaptureService.swift")
        let finish = try block("func finish(_ closed: YapCameraSessionReelRecorder.Take) {", in: service)
        assertInOrder(["ending() == .keep, let permit = lookPermit() else { return take.discard() }", "take.finish(", "lookPermit() == permit", "removeItem(at: made.movie)", "store.addCameraSession("], in: finish)
        XCTAssertTrue(finish.contains("locksReel: take.session.hasPrivatePaper"))
        XCTAssertTrue(try block("func refreshPrivacyLock(enabled: Bool? = nil) {", in: whole).contains("dropReels()"))
        assertInOrder([".map(\\.cameraSessionReelEnabled)", "self?.dropReels()"], in: whole)
        XCTAssertTrue(try block(".onDisappear {", in: camera()).contains("if let take = reel.close() { visual.finish(take) }"))
        XCTAssertTrue(whole.contains("YapSessionReelWriter.removeLeftovers()"))
    }

    /// What was said or read, and a photo from another day, are on the screen and not in the reel.
    func testWordsAndPhotosAreLeftOutOfItsPicture() throws {
        for (path, key) in [
            ("Yap/Views/YapCameraLastCapture.swift", "last"), ("Yap/Views/YapSnapOfferSlot.swift", "words"), ("Yap/Views/YapCameraTouchLayer.swift", "reading"),
            ("Yap/Views/YapCameraCaptureView.swift", "code"), ("Yap/Views/YapCameraCaptureView.swift", "whisper")
        ] { XCTAssertTrue(try code(path).contains(".yapReelPrivate(\"\(key)\")"), key) }
        XCTAssertTrue(try camera().contains("reel.setPrivatePaper(isPrivate)"))
        XCTAssertEqual(try code("Yap/Services/YapCameraSessionReelRecorder.swift").components(separatedBy: "roller?.forgetSighting()").count - 1, 2, "a paper and a code")
    }

    // MARK: - The Shutter

    func testWhatTheShutterShowsAtThePressIsWhatIsDone() throws {
        let camera = try camera()
        assertInOrder(["!isLockedNow() else { return }", "pressed = sense.press()", "press.began("], in: try block("private func shutter(_ event: YapShutterEvent) {", in: camera))
        assertInOrder(["let shape = pressed", "shape.flattensPage", "shot = Shot(", "camera.capturePhoto {"], in: try block("private func shoot() {", in: camera))
        // Frames of after the shutter are asked for once the camera has the photo, and never before.
        assertInOrder(["camera.capturePhoto {", "offers.shutterWasPressed("], in: try block("private func shoot() {", in: camera))
        XCTAssertEqual(camera.components(separatedBy: "offers.shutterWasPressed(").count - 1, 1)
        // One that locks itself is locked before anybody is told of it.
        let service = try code("Yap/Services/YapVisualCaptureService.swift")
        assertInOrder(["store.addVisualMoment(moment, jpegData:", "if locks || prepared.isPrivate {", "lock(moment)", "return", "reload()", "momentPhotoSaves.take("], in: service)
        XCTAssertTrue(service.contains("isUncheckedPage == true { hold.holdOpen(id) }"), "a page is read before it goes to a Mac")
    }

    func testTheFocusGoesWhereTheFingerIs() throws {
        let focus = try block("func focus(at point: CGPoint) {", in: camera())
        assertInOrder(
            ["isPrivacyLockConfirmedOff()", "captureDevicePointConverted(fromLayerPoint: point)", "!self.isRefusedByPrivacyLock()", "lockForConfiguration()", "isFocusPointOfInterestSupported", "device.focusPointOfInterest = place",
             "device.focusMode = .autoFocus", "isExposurePointOfInterestSupported", "device.exposurePointOfInterest = place", "device.exposureMode = .continuousAutoExposure"], in: focus)
        XCTAssertTrue(focus.contains("self.heldFocus == nil"), "a lens the user has turned stays where it is")
    }

    // MARK: - On the Way Out

    /// Every way a photo leaves by hand goes past the door.
    func testFacesAreAskedAboutWhereverAPhotoLeaves() throws {
        XCTAssertTrue(try code("Yap/Services/YapMediaViewerModel.swift").contains("await YapPhotoDoor.shared.ask(moments, from: presenter)"))
        XCTAssertTrue(try code("Yap/Services/YapChatMediaService.swift").contains("await YapPhotoDoor.shared.ask([taken]"))
        XCTAssertTrue(try code("Yap/Services/YapCameraOffers.swift").contains("await YapPhotoDoor.shared.ask([moment], from: presenter)"))
        XCTAssertFalse(try camera().contains("YapCameraVision.faces("), "never while one is taken")
    }

    // MARK: - Where It Is

    func testNoneOfItIsInAnExtension() throws {
        let project = try String(contentsOf: ios.appendingPathComponent("Yap.xcodeproj/project.pbxproj"), encoding: .utf8)
        for path in files {
            let name = (path as NSString).lastPathComponent
            XCTAssertEqual(project.components(separatedBy: "/* \(name) in Sources */").count - 1, 2, name)
        }
        // YapCore is in all of them, and has none of the camera's frameworks.
        for file in ["YapCameraUnderstandingPolicy", "YapSensitivePaperPolicy", "YapLiveCameraPolicies", "YapPhotoNegative", "YapCameraSession", "YapCameraSessionStore", "YapClipSilence"] {
            let imports = Set(try code("YapCore/Sources/YapCore/VisualCapture/\(file).swift").components(separatedBy: "\n").filter { $0.hasPrefix("import ") })
            XCTAssertTrue(imports.isSubset(of: ["import Foundation", "import CryptoKit"]), "\(file): \(imports)")
        }
    }

    // MARK: - Helpers

    private var ios: URL { (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() } }
    private func camera() throws -> String { try code("Yap/Views/YapCameraCaptureView.swift") }
    private func code(_ path: String) throws -> String { try code(ios.appendingPathComponent(path)) }

    private func code(_ file: URL) throws -> String {
        try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
    }

    /// From `opening` to the line that closes it, by its indentation.
    private func block(_ opening: String, in code: String) throws -> String {
        let start = try XCTUnwrap(code.range(of: opening), opening)
        let lineStart = code[..<start.lowerBound].lastIndex(of: "\n").map(code.index(after:)) ?? code.startIndex
        let indent = code[lineStart...].prefix { $0 == " " }
        let end = try XCTUnwrap(code.range(of: "\n\(indent)}", range: start.upperBound..<code.endIndex), opening)
        return String(code[start.lowerBound..<end.upperBound])
    }

    private func assertInOrder(_ parts: [String], in text: String, line: UInt = #line) {
        var from = text.startIndex
        for part in parts {
            guard let found = text.range(of: part, range: from..<text.endIndex) else { return XCTFail("\(part) is missing, or comes too early", line: line) }
            from = found.upperBound
        }
    }
}
