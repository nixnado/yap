import CoreImage
import XCTest
@testable import YapCore
@testable import YapVision

/// Focusing by hand, and what is drawn over the viewfinder for it: who has the lens, where the wheel puts
/// it, and which pixels peaking and zebras mark.
final class YapFocusOpticsTests: XCTestCase {

    // MARK: - Who Has the Lens

    func testTheKeyGoesFromTheCameraToTheUserAndBack() {
        var focus = YapFocusControl()
        XCTAssertEqual(focus.mode, .auto)
        XCTAssertNil(focus.reminder)
        XCTAssertNil(focus.turn(to: 0.2), "the camera has it")
        XCTAssertEqual(focus.toggle(isAvailable: true, lens: 0.73), .lock(0.73), "it begins where the camera had it")
        XCTAssertTrue(focus.isManual)
        XCTAssertEqual(focus.reminder, .lock(0.73))
        XCTAssertEqual(focus.turn(to: 0.4), .lock(0.4))
        XCTAssertEqual(focus.toggle(isAvailable: true, lens: 0.4), .auto)
        XCTAssertEqual(focus, YapFocusControl())
        XCTAssertNil(focus.release(), "the camera has it already")
        XCTAssertEqual(YapFocusMode.allCases.map(\.rawValue), ["AF", "MF"])
    }

    func testACameraThatCannotIsNotAsked() {
        var focus = YapFocusControl()
        XCTAssertNil(focus.toggle(isAvailable: false, lens: 0.5))
        XCTAssertEqual(focus.mode, .auto)
        // One that no longer can, as after Flip, is still given back.
        _ = focus.toggle(isAvailable: true, lens: 0.5)
        XCTAssertEqual(focus.toggle(isAvailable: false, lens: nil), .auto)
    }

    func testTheLensIsNeverToldAnythingButZeroToOne() {
        for (asked, told) in [(-3.0, 0.0), (0, 0), (0.25, 0.25), (1, 1), (7, 1), (.nan, 0.5), (.infinity, 0.5), (-.infinity, 0.5)] {
            XCTAssertEqual(YapFocusScale.clamped(asked), told)
            var focus = YapFocusControl()
            XCTAssertEqual(focus.toggle(isAvailable: true, lens: asked), .lock(Float(told)))
        }
        var focus = YapFocusControl()
        XCTAssertEqual(focus.toggle(isAvailable: true, lens: nil), .lock(0.5))
        XCTAssertNil(focus.turn(to: .nan))
        XCTAssertNil(focus.turn(to: 0.5002), "less than the lens can do")
        XCTAssertEqual(focus.turn(to: 9), .lock(1))
        XCTAssertNil(focus.turn(to: 12), "it is there")
        XCTAssertEqual(focus.turn(to: 0.9995), nil)
        XCTAssertEqual(focus.turn(to: -1), .lock(0))
        for _ in 0..<2_000 {
            guard case .lock(let position)? = focus.turn(to: .random(in: -2...3)) else { continue }
            XCTAssertTrue((0...1).contains(position))
        }
    }

    // MARK: - The Wheel

    func testTheWheelGoesWithTheFingerAndStopsAtItsEnds() {
        XCTAssertEqual(YapFocusScale.position(from: 0.5, draggedBy: 0), 0.5)
        // The wheel to the left brings what is further away under the needle.
        XCTAssertEqual(YapFocusScale.position(from: 0.5, draggedBy: -YapFocusScale.throwLength / 4), 0.75, accuracy: 1e-9)
        XCTAssertEqual(YapFocusScale.position(from: 0.5, draggedBy: 5_000), 0)
        XCTAssertEqual(YapFocusScale.position(from: 0.5, draggedBy: -5_000), 1)
        XCTAssertEqual(YapFocusScale.position(from: 0.5, draggedBy: .nan), 0.5)
        // One point of a finger is less than a fiftieth of the way: precise, and no finer than the lens.
        XCTAssertLessThan(1 / YapFocusScale.throwLength, 0.002)
        XCTAssertGreaterThanOrEqual(1 / YapFocusScale.throwLength, YapFocusScale.smallestStep)
    }

    func testTheMarkUnderTheNeedleIsWhereTheLensIs() {
        XCTAssertEqual(YapFocusScale.mark(at: 0), 0)
        XCTAssertEqual(YapFocusScale.mark(at: 1), YapFocusScale.marks)
        for mark in 0...YapFocusScale.marks {
            let position = Double(mark) / Double(YapFocusScale.marks)
            XCTAssertEqual(YapFocusScale.mark(at: position), mark)
            XCTAssertEqual(YapFocusScale.offset(ofMark: mark, at: position), 0, accuracy: 1e-9)
        }
        // A finger's way to the right takes the marks as far with it.
        let next = YapFocusScale.position(from: 0.5, draggedBy: 40)
        XCTAssertEqual(YapFocusScale.offset(ofMark: 25, at: next) - YapFocusScale.offset(ofMark: 25, at: 0.5), 40, accuracy: 1e-9)
        XCTAssertEqual(YapFocusScale.spoken(0), "Nearest")
        XCTAssertEqual(YapFocusScale.spoken(1), "Farthest")
        XCTAssertEqual(YapFocusScale.spoken(0.35), "35 percent to far")
    }

    // MARK: - Peaking, Zebras and the Loupe

    func testThresholdsAreKeptWhereTheyMeanSomething() {
        XCTAssertEqual(YapFocusAssistThresholds.standard.clip, 0.96)
        XCTAssertEqual(YapFocusAssistThresholds.standard.edge, 0.16)
        XCTAssertEqual(YapFocusAssistThresholds(edge: 0, clip: 0), YapFocusAssistThresholds(edge: 0.04, clip: 0.8))
        XCTAssertEqual(YapFocusAssistThresholds(edge: 9, clip: 9), YapFocusAssistThresholds(edge: 0.6, clip: 1))
        XCTAssertEqual(YapFocusAssistThresholds(edge: .nan, clip: .nan), .standard)
        XCTAssertFalse(YapFocusAssist().isAnything)
        XCTAssertTrue(YapFocusAssist(showsPeaks: true).isAnything)
        XCTAssertTrue(YapFocusAssist(showsZebras: true).isAnything)
    }

    func testAWarmCameraIsLookedAtLessAndAHotOneNotAtAll() throws {
        XCTAssertEqual(try XCTUnwrap(YapFocusAssistPolicy.interval(for: .nominal)), 1.0 / 20)
        XCTAssertEqual(try XCTUnwrap(YapFocusAssistPolicy.interval(for: .fair)), 1.0 / 12)
        for hot in [YapCameraPressure.serious, .critical, .shutdown] { XCTAssertNil(YapFocusAssistPolicy.interval(for: hot)) }
        XCTAssertLessThanOrEqual(YapFocusAssistPolicy.longEdge, 960)
    }

    func testTheLoupeShowsTheMiddleThreeTimesAsLarge() throws {
        // A frame of 1,920 by 1,080 fills a screen of 402 by 874: 874 points to 1,920 pixels.
        let side = try XCTUnwrap(YapFocusLoupe.side(frameWidth: 1_920, frameHeight: 1_080, viewportWidth: 402, viewportHeight: 874))
        XCTAssertEqual(side, YapFocusLoupe.diameter / YapFocusLoupe.magnification * 1_920 / 874, accuracy: 1e-6)
        // However either of them lies.
        XCTAssertEqual(YapFocusLoupe.side(frameWidth: 1_080, frameHeight: 1_920, viewportWidth: 874, viewportHeight: 402), side)
        // Never more than there is.
        XCTAssertEqual(YapFocusLoupe.side(frameWidth: 60, frameHeight: 40, viewportWidth: 10, viewportHeight: 10), 40)
        for bad in [0, -1, Double.nan] {
            XCTAssertNil(YapFocusLoupe.side(frameWidth: bad, frameHeight: 1_080, viewportWidth: 402, viewportHeight: 874))
            XCTAssertNil(YapFocusLoupe.side(frameWidth: 1_920, frameHeight: 1_080, viewportWidth: 402, viewportHeight: bad))
        }
    }

    // MARK: - In Pixels

    /// As the viewfinder's renderer has it.
    private static let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])

    private func alpha(_ image: CIImage, width: Int, height: Int) -> (alpha: [UInt8], colors: [UInt8]) {
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        Self.context.render(
            image, toBitmap: &bytes, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height), format: .RGBA8,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
        return (stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }, bytes)
    }

    /// Black on the left and grey on the right, sharp above and soft below.
    private func edges() -> CIImage {
        let whole = CGRect(x: 0, y: 0, width: 480, height: 270)
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 240, height: 270))
        let picture = black.composited(over: CIImage(color: CIColor(red: 0.7, green: 0.7, blue: 0.7))).cropped(to: whole)
        let soft = picture.clampedToExtent().applyingGaussianBlur(sigma: 14).cropped(to: CGRect(x: 0, y: 0, width: 480, height: 135))
        return soft.composited(over: picture)
    }

    func testPeakingMarksWhatIsSharpAndNothingThatIsSoft() {
        let drawn = alpha(YapFocusAssistPicture.draw(YapFocusAssist(showsPeaks: true), over: edges()), width: 480, height: 270)
        func marked(row: Int) -> [Int] { (0..<480).filter { drawn.alpha[row * 480 + $0] > 128 } }
        // Rows from the top.
        let sharp = marked(row: 60)
        XCTAssertFalse(sharp.isEmpty)
        XCTAssertTrue(sharp.allSatisfy { abs($0 - 240) <= 3 }, "\(sharp)")
        XCTAssertEqual(marked(row: 220), [], "soft")
        let index = (60 * 480 + (sharp.first ?? 0)) * 4
        XCTAssertGreaterThan(drawn.colors[index], 230)
        XCTAssertEqual(Double(drawn.colors[index + 1]), 0x5A, accuracy: 6)
        XCTAssertEqual(Double(drawn.colors[index + 2]), 0x1F, accuracy: 6)
    }

    func testZebrasAreOnlyWhereThePictureIsBurntOut() {
        // From the left: grey, nearly white, white.
        let whole = CGRect(x: 0, y: 0, width: 480, height: 270)
        func band(_ value: CGFloat, _ x: CGFloat) -> CIImage { CIImage(color: CIColor(red: value, green: value, blue: value)).cropped(to: CGRect(x: x, y: 0, width: 160, height: 270)) }
        let picture = band(0.5, 0).composited(over: band(0.93, 160)).composited(over: band(1, 320)).cropped(to: whole)
        let drawn = alpha(YapFocusAssistPicture.draw(YapFocusAssist(showsZebras: true), over: picture), width: 480, height: 270)
        func share(_ columns: Range<Int>) -> Double {
            let values = (0..<270).flatMap { row in columns.map { drawn.alpha[row * 480 + $0] } }
            return Double(values.filter { $0 > 100 }.count) / Double(values.count)
        }
        XCTAssertEqual(share(0..<158), 0)
        XCTAssertEqual(share(162..<318), 0)
        // Stripes, and as much of the picture between them.
        XCTAssertEqual(share(322..<480), 0.5, accuracy: 0.12)
        // They lean: a row further down they have moved on.
        let rows = [20, 23].map { row in (322..<480).map { drawn.alpha[row * 480 + $0] > 100 } }
        XCTAssertNotEqual(rows[0], rows[1])
    }

    func testWithNeitherOnNothingIsDrawnAndNothingIsLargerThanItNeedsToBe() {
        let empty = alpha(YapFocusAssistPicture.draw(YapFocusAssist(), over: edges()), width: 480, height: 270)
        XCTAssertTrue(empty.alpha.allSatisfy { $0 == 0 })
        let large = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 1_920, height: 1_080))
        let drawn = YapFocusAssistPicture.draw(YapFocusAssist(showsPeaks: true, showsZebras: true), over: large)
        XCTAssertEqual(drawn.extent, CGRect(x: 0, y: 0, width: 960, height: 540))
        let middle = YapFocusAssistPicture.middle(of: large, side: 111)
        XCTAssertEqual(middle.extent.midX, 960, accuracy: 1)
        XCTAssertEqual(middle.extent.midY, 540, accuracy: 1)
        XCTAssertEqual(middle.extent.width, 111, accuracy: 1)
    }

    // MARK: - How the App Is Wired

    private static let appFiles = ["Yap/Services/YapCameraAssist.swift", "Yap/Views/YapFocusViews.swift"]
    private static let kitFiles = ["YapLongExposureStack", "YapLongExposureEngine", "YapFocusAssistPicture"].map { "YapCore/Sources/YapVision/\($0).swift" }

    func testPrivacyLockTakesTheExposureTheFocusAndThePictureAway() throws {
        let camera = try code("Yap/Views/YapCameraCaptureView.swift")
        try assertInOrder(
            ["holdTimer?.cancel()", "camera.cancelExposure()", "assist.close()", "camera.discardRecording()", "camera.stop()"],
            in: block("private func closeForPrivacyLock() {", in: camera))
        XCTAssertTrue(try block(".onChange(of: isPrivacyLocked, initial: true) { _, locked in", in: camera).contains("if locked { assist.close() }"))
        XCTAssertTrue(try block(".onChange(of: camera.lockRefusals) {", in: camera).contains("assist.close()"))
        // The saved settings are asked before anything is drawn over the picture, and by the exposure itself.
        XCTAssertTrue(try block("private var canAssist: Bool {", in: camera).contains("visual.store.isPrivacyLockConfirmedOff()"))
        for part in ["private var assistPicture: some View {", "private var loupe: some View {"] {
            XCTAssertTrue(try block(part, in: camera).contains("canAssist"), part)
        }
        XCTAssertTrue(try block("private var craftPicture: some View {", in: camera).contains("if let exposure = camera.exposure, !isPrivacyLocked {"))
        XCTAssertTrue(try block("private var focusWheel: some View {", in: camera).contains("!isPrivacyLocked"))
        XCTAssertTrue(try block("private func toggleFocus() {", in: camera).contains("!isLockedNow()"))
        let expose = try block("private func expose(_ order: YapFilmOrder?", in: camera)
        XCTAssertTrue(expose.contains("isLocked: { !YapSharedStore.shared.isPrivacyLockConfirmedOff() }"))
        assertInOrder(
            ["guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else {", "completion(nil)", "return true", "YapLongExposureShot(", "[weak self] ending in",
             "!self.isRefusedByPrivacyLock()", "YapCameraStillness.hold(device)", "frames.listen(Self.exposureKey)"], in: expose)
        try assertInOrder(
            ["let ending = YapSharedStore.shared.isPrivacyLockConfirmedOff() ? ending : .cancelled", "accepted()", "develop((data, nil)"],
            in: block("private func exposureEnded(", in: camera))
        // It goes the way of any photo from there: developed under the lock's eye, and asked about before it is kept.
        XCTAssertTrue(try block("private func exposureEnded(", in: camera).contains("develop((data, nil), order, completion)"))
        try assertInOrder(
            ["guard !isLockedNow(), visual.lookPermit() == permit else {", "guard let data else {", "guard !camera.isShotCalledOff else { return }", "save(data,"],
            in: block("private func shoot() {", in: camera))
        // What there is of it goes before anybody is told.
        let engine = try code("YapCore/Sources/YapVision/YapLongExposureEngine.swift")
        try assertInOrder(
            ["isOver = true", "shown = nil", "onEnd = nil", "stack = nil", "tell(ending)"], in: block("private func end(_ ending: Ending) {", in: engine))
        // For every frame, and with no time in between that it is not asked in.
        try assertInOrder(
            ["guard !isLocked() else { return end(.cancelled) }", "stack.add(frame)", "guard !isLocked() else { return end(.cancelled) }", "shown = preview"],
            in: block("private func add(_ frame: CVPixelBuffer) {", in: engine))
        XCTAssertFalse(engine.contains("lockInterval"))
    }

    /// Another process can turn the lock on while the viewfinder is up, and nobody here has heard of it yet:
    /// each thing that moves the camera reads what is saved, as it is asked for and again as it is done.
    func testTheSavedLockIsReadBeforeTheCameraIsMoved() throws {
        let camera = try code("Yap/Views/YapCameraCaptureView.swift")
        let refused = "!self.isRefusedByPrivacyLock()"
        for (part, change) in [
            ("func setFocus(_ command: YapFocusControl.Command) {", "self.heldFocus = position"),
            ("private func applyZoom(", "self.setZoom("),
            ("private func startOpticalRamp(", "device.ramp(toVideoZoomFactor:"),
            ("    func flip() {", "self.configure(position: next)")
        ] {
            try assertInOrder(["queue.async {", refused, change], in: block(part, in: camera))
        }
        for (part, change) in [
            ("func selectLens(_ option: YapCameraLensOption) {", "startOpticalRamp("),
            ("func setPinchZoom(rawFactor: CGFloat) {", "applyZoom("),
            ("    func flip() {", "queue.async {")
        ] {
            try assertInOrder(["YapSharedStore.shared.isPrivacyLockConfirmedOff()", change], in: block(part, in: camera))
        }
        // The viewfinder hears of it, and closes.
        XCTAssertTrue(try block("private func isRefusedByPrivacyLock() -> Bool {", in: camera).contains("return isRefusedByPrivacyLock(activeTicket)"))
        // As the finger moves, and for every key.
        try assertInOrder(["!isLockedNow()", "assist.turnFocus(to: position)", "camera.setFocus(command)"], in: block("private func turnFocus(to position: Double) {", in: camera))
        XCTAssertTrue(try block("private var focusWheel: some View {", in: camera).contains("turn: turnFocus,"))
        try assertInOrder(["!isLockedNow()", "assist.forgetFocus()", "camera.flip()"], in: block("    private func flip() {", in: camera))
        XCTAssertTrue(try block("private var railActions: YapCameraRailActions {", in: camera).contains("isLockedNow: isLockedNow,"))
        try assertInOrder(
            ["guard !actions.isLockedNow() else { return }", "action()"],
            in: block("private func chip(", in: code("Yap/Views/YapCameraControlRail.swift")))
    }

    /// What is drawn over the viewfinder stops by itself, whether or not its view is still there.
    func testNothingIsDrawnOverTheViewfinderUnderTheSavedLock() throws {
        let renderer = try code("Yap/Services/YapViewfinderRenderer.swift")
        try assertInOrder(
            ["guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else {", "draw(CIImage(color: .clear)", "return", "stage.draw(frame)"],
            in: block("private func show(_ frame: CIImage, _ stage: YapViewfinderStage", in: renderer))
        XCTAssertEqual(renderer.components(separatedBy: "stage.draw(").count - 1, 1, "one that nobody checked")
        // Nor does a live frame take the place of an exposure that is over.
        let assist = try code("Yap/Services/YapCameraAssist.swift")
        try assertInOrder(
            ["engine.preview", "guard !engine.hasEnded else { return CIImage(color: .clear)", "?? frame"], in: block("struct YapExposureStage: YapViewfinderStage {", in: assist))
    }

    /// Drawn as seldom as the rest on a warm iPhone.
    func testTheLoupeKeepsToTheHeatAsPeakingDoes() throws {
        XCTAssertTrue(try block("struct YapLoupeStage: YapViewfinderStage {", in: code("Yap/Services/YapCameraAssist.swift")).contains("let interval: TimeInterval"))
        try assertInOrder(
            ["let interval = YapFocusAssistPolicy.interval(for: camera.pressure)", "YapLoupeStage(", "interval: interval)"],
            in: block("private var loupe: some View {", in: code("Yap/Views/YapCameraCaptureView.swift")))
        XCTAssertGreaterThan(try XCTUnwrap(YapFocusAssistPolicy.interval(for: .fair)), try XCTUnwrap(YapFocusAssistPolicy.interval(for: .nominal)))
    }

    func testWhateverComesInBetweenEndsTheExposureAndGivesTheCameraBack() throws {
        let camera = try code("Yap/Views/YapCameraCaptureView.swift")
        XCTAssertTrue(try block(".onChange(of: isViewfinderClear) { _, isClear in", in: camera).contains("if !isClear { camera.cancelExposure() }"))
        for part in [
            "    func stop() {", "    func flip() {", "@objc private func sessionWasInterrupted(", "@objc private func sessionFailed(",
            "@objc private func memoryIsShort() {", "private func tellPressure("
        ] {
            XCTAssertTrue(try block(part, in: camera).contains("cancelExposure("), part)
        }
        let ended = try block("private func exposureEnded(", in: camera)
        assertInOrder(["frames.listen(Self.exposureKey, nil)", "exposure = nil", "holdPageWatch(false)", "YapCameraStillness.release(", "switch ending {"], in: ended)
        // Neither the lens nor the zoom moves while the shutter is open, and no clip begins.
        for part in ["func selectLens(_ option: YapCameraLensOption) {", "func setPinchZoom(rawFactor: CGFloat) {"] {
            XCTAssertTrue(try block(part, in: camera).contains("exposure == nil"), part)
        }
        try assertInOrder(["guard camera.exposure == nil else {", "camera.finishExposure()", "return", "press.began("], in: block("private func shutter(_ event: YapShutterEvent) {", in: camera))
        XCTAssertTrue(try block("private func recordHandsFree() {", in: camera).contains("camera.exposure == nil"))
    }

    /// iOS ends an app that tells a camera of several lenses where to put them, or any camera a number it
    /// does not take.
    func testTheCameraIsAskedWhatItCanDoBeforeItIsTold() throws {
        let camera = try code("Yap/Views/YapCameraCaptureView.swift")
        let takes = try block("private static func takesFocus(_ device: AVCaptureDevice) -> Bool {", in: camera)
        for part in ["!device.isVirtualDevice", "isFocusModeSupported(.locked)", "isLockingFocusWithCustomLensPositionSupported"] { XCTAssertTrue(takes.contains(part), part) }
        XCTAssertEqual(camera.components(separatedBy: "setFocusModeLocked(").count - 1, 1)
        try assertInOrder(["Self.takesFocus(device)", "lockForConfiguration()", "min(1, max(0, heldFocus))"], in: block("private func holdFocus() {", in: camera))
        // The camera opens with all its lenses, focusing by itself.
        try assertInOrder(["if heldFocus != nil { needsRebuild = true }", "letGoOfFocus()"], in: block("    func stop() {", in: camera))
        XCTAssertTrue(try block("private func changeCamera(from device: AVCaptureDevice) {", in: camera).contains("isMainLensBroken = true"))
        let still = try block("static func hold(_ device: AVCaptureDevice) {", in: code("Yap/Services/YapCameraAssist.swift"))
        assertInOrder(
            ["isExposureModeSupported(.custom)", "frame.isNumeric", "YapLongExposurePolicy.longestShutter(", "YapLongExposurePolicy.shutter(",
             "device.exposureMode = .locked", "return", "setExposureModeCustom("], in: still)
        // The place of the lens that is in use, and not of the camera that is several.
        try assertInOrder(
            ["device.isVirtualDevice ? device.activePrimaryConstituent : device", "lens.lensPosition"], in: block("var lensPosition: Double? {", in: camera))
        assertInOrder(["!= .unsupported", "setPrimaryConstituentDeviceSwitchingBehavior("], in: still)
    }

    func testNothingOfItIsOnUntilItIsAskedFor() throws {
        let assist = try code("Yap/Services/YapCameraAssist.swift")
        XCTAssertTrue(assist.contains("@AppStorage(\"yap.camera.peaking\") var showsPeaks = false"))
        XCTAssertTrue(assist.contains("@AppStorage(\"yap.camera.zebras\") var showsZebras = false"))
        // A long exposure is never left over from the last time.
        XCTAssertTrue(assist.contains("@Published var exposure = YapLongExposureLength.off"))
        XCTAssertTrue(try block("    func close() {", in: assist).contains("exposure = .off"))
        let camera = try code("Yap/Views/YapCameraCaptureView.swift")
        XCTAssertTrue(try block("private var assistPicture: some View {", in: camera).contains("if assist.picture.isAnything, let interval ="))
        // Each has a key of its own, and none of them is behind another. A finger on the picture shows them while it is there.
        let rail = try code("Yap/Views/YapCameraControlRail.swift")
        for id in ["camera_manual_focus", "camera_peaking", "camera_loupe", "camera_zebras", "camera_exposure_off"] { XCTAssertTrue(rail.contains("\"\(id)\""), id) }
        XCTAssertTrue(assist.contains("showsPeaks: showsPeaks || isTurningFocus, showsZebras: showsZebras || isTurningExposure"))
        XCTAssertTrue(assist.contains("(isTurningFocus, isTurningExposure) = (false, false)"))
    }

    func testTheDrawingIsTheAppsAloneAndSaysNothingToTheLog() throws {
        let project = try String(contentsOf: ios.appendingPathComponent("Yap.xcodeproj/project.pbxproj"), encoding: .utf8)
        for file in Self.appFiles {
            let name = (file as NSString).lastPathComponent
            XCTAssertEqual(project.components(separatedBy: "/* \(name) in Sources */").count - 1, 2, name)
        }
        for file in Self.appFiles + Self.kitFiles {
            let text = try code(file)
            for word in ["yapLog(", "print(", "NSLog"] { XCTAssertFalse(text.contains(word), "\(word) in \(file)") }
        }
        for target in ["YapKeyboard", "YapLiveActivity", "YapShareExtension", "YapLockedCameraCapture", "Shared"] {
            let sources = try XCTUnwrap(FileManager.default.enumerator(at: ios.appendingPathComponent(target), includingPropertiesForKeys: nil))
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            XCTAssertFalse(sources.isEmpty, target)
            for file in sources {
                let text = try String(contentsOf: file, encoding: .utf8)
                for name in ["YapLongExposure", "YapFocusAssist", "YapFocusControl", "YapFocusLoupe", "YapFrameAligner", "YapCameraAssist"] {
                    XCTAssertFalse(text.contains(name), "\(name) in \(file.lastPathComponent)")
                }
            }
        }
    }

    func testViewfinderPlacementAlignsWithPreviewLayerAndStabilizationStaysOffWhileIdle() throws {
        // 1. Portrait 16:9 frame on iPhone 16 Pro (402×874 pt → 1206×2622 px) with exact normalized preview rect.
        let canvas = CGSize(width: 1206, height: 2622)
        let image = CGSize(width: 360, height: 640) // 9:16 upright
        let previewW = 874.0 * 9.0 / 16.0 // 491.625 pt
        let normalized = CGRect(x: (402.0 - previewW) / 2.0 / 402.0, y: 0, width: previewW / 402.0, height: 1.0)
        let mapped = YapViewfinderPlacement.destinationRect(imageSize: image, canvasSize: canvas, normalizedPreviewRect: normalized)
        XCTAssertEqual(mapped.midX, canvas.width / 2, accuracy: 0.5)
        XCTAssertEqual(mapped.midY, canvas.height / 2, accuracy: 0.5)
        XCTAssertEqual(mapped.height, canvas.height, accuracy: 0.5)
        XCTAssertEqual(mapped.width / mapped.height, image.width / image.height, accuracy: 0.001)

        // 2. Vertically offset preview rect flips cleanly from UIKit top-left origin to Core Image bottom-left origin.
        let topInsetNorm = CGRect(x: 0.1, y: 0.05, width: 0.8, height: 0.8 * (1206.0 / 2622.0) / (360.0 / 640.0))
        let flipped = YapViewfinderPlacement.destinationRect(imageSize: image, canvasSize: canvas, normalizedPreviewRect: topInsetNorm)
        XCTAssertEqual(flipped.maxY, canvas.height * 0.95, accuracy: 0.5, "5% from top in UIKit must be 95% up in Core Image")

        // 3. Stale/uninitialized identity rect (wrong aspect ratio) safely falls back to centered aspect-fill.
        let stale = YapViewfinderPlacement.destinationRect(
            imageSize: image, canvasSize: canvas, normalizedPreviewRect: CGRect(x: 0, y: 0, width: 1, height: 1)
        )
        let fallback = YapViewfinderPlacement.destinationRect(imageSize: image, canvasSize: canvas, normalizedPreviewRect: nil)
        XCTAssertEqual(stale, fallback)
        XCTAssertEqual(fallback.midX, canvas.width / 2, accuracy: 0.5)
        XCTAssertEqual(fallback.midY, canvas.height / 2, accuracy: 0.5)
        XCTAssertEqual(fallback.height, canvas.height, accuracy: 0.5)

        // 4. Source-audit invariants: idle stabilization stays off (preventing ~23% overscan FOV mismatch on iPhone 16 Pro),
        //    and full-screen overlays align via previewLayer.layerRectConverted while the circular loupe stays aspect-fill.
        let clips = try code("Yap/Services/YapClipRecorder.swift")
        XCTAssertTrue(try block("func attach(to session: AVCaptureSession, track: YapClipAudio.Track) -> YapClipAudio.Track? {", in: clips).contains("setVideoStabilization(enabled: false)"))
        XCTAssertTrue(try block("func start(", in: clips).contains("setVideoStabilization(enabled: true)"))
        let camera = try code("Yap/Views/YapCameraCaptureView.swift")
        let recording = try block("func startRecording(_ completion: @escaping (YapRecordedClip?) -> Void) {", in: camera)
        XCTAssertEqual(recording.components(separatedBy: "setVideoStabilization(enabled: false)").count - 1, 2)
        XCTAssertTrue(try block("func previewPlacement(matchesPreviewFrame: Bool) -> YapViewfinderRenderer.Placement {", in: camera).contains("layerRectConverted("))
        XCTAssertTrue(try block("private var loupe: some View {", in: camera).contains("matchesPreviewFrame: false"))
        let renderer = try code("Yap/Services/YapViewfinderRenderer.swift")
        XCTAssertTrue(try block("private func placed(_ picture: CIImage, _ placement: Placement, in size: CGSize) -> CIImage {", in: renderer).contains("YapViewfinderPlacement.destinationRect("))
    }

    // MARK: - Helpers

    private var ios: URL { (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() } }

    private func code(_ path: String) throws -> String {
        try String(contentsOf: ios.appendingPathComponent(path), encoding: .utf8)
            .components(separatedBy: .newlines).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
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
