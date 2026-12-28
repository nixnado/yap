import Foundation
import XCTest

/// The watch is the app's own: its key, its Bluetooth and what it says. Read from the sources and the project, so it holds
/// before anything is built.
final class YapWatchExtensionLeakTests: XCTestCase {
    private let extensions = ["YapKeyboard", "YapLiveActivity", "YapShareExtension", "YapLockedCameraCapture"]
    private let appFiles = ["AloWatchBluetooth.swift", "YapWatchService.swift", "YapWatchView.swift", "YapPebbleTimelineTabView.swift", "YapPebbleCompanionSubpages.swift"]

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
    }

    private func text(_ path: String) throws -> String { try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

    private func swiftFiles(in folder: String) throws -> [String] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(atPath: root.appendingPathComponent(folder).path))
        return enumerator.compactMap { $0 as? String }.filter { $0.hasSuffix(".swift") }.map { "\(folder)/\($0)" }.sorted()
    }

    /// The body of whatever begins with `opening`, up to the brace that closes it.
    private func body(_ opening: String, in source: String) throws -> String {
        let tail = source[try XCTUnwrap(source.range(of: opening), opening).lowerBound...].utf8
        var depth = 0
        for index in tail.indices {
            if tail[index] == UInt8(ascii: "{") { depth += 1 }
            if tail[index] == UInt8(ascii: "}") {
                depth -= 1
                if depth == 0 { return try XCTUnwrap(String(tail[...index])) }
            }
        }
        XCTFail("\(opening) is not closed")
        return ""
    }

    func testOnlyTheAppAndTheTestsLinkYapWatch() throws {
        let project = try text("ios/Yap.xcodeproj/project.pbxproj")
        var targets: [String: String] = [:]
        for part in project.components(separatedBy: "isa = PBXNativeTarget;").dropFirst() {
            let body = part.components(separatedBy: "productType").first ?? part
            targets[try XCTUnwrap(body.components(separatedBy: "name = ").dropFirst().first?.components(separatedBy: ";").first)] = body
        }
        for name in extensions { XCTAssertFalse(try XCTUnwrap(targets[name], name).contains("YapWatch"), name) }
        XCTAssertEqual(targets.filter { $0.value.contains("/* YapWatch */") }.keys.sorted(), ["Yap", "YapCoreTests"])
        XCTAssertEqual(project.components(separatedBy: "/* YapWatch in Frameworks */,").count - 1, 2)
        // Its files are compiled once, with the app.
        let phases = project.components(separatedBy: "isa = PBXSourcesBuildPhase;").dropFirst()
            .map { $0.components(separatedBy: "runOnlyForDeploymentPostprocessing")[0] }
        for file in appFiles {
            let found = phases.filter { $0.contains("/* \(file) in Sources */") }
            XCTAssertEqual(found.count, 1, file)
            XCTAssertTrue(found[0].contains("/* YapApp.swift in Sources */"), file)
        }
        for folder in extensions.map({ "ios/\($0)" }) + ["ios/Shared"] {
            for file in try swiftFiles(in: folder) {
                let source = try text(file)
                for word in ["import YapWatch", "import CSpeexDecoder", "AloWatch", "AloJots", "YapWatchEar", "YapWatchLedger", "YapWatchService"] {
                    XCTAssertFalse(source.contains(word), "\(file): \(word)")
                }
            }
        }
        // YapCore is in every extension. All it knows of a watch is what a day of the journal looks like, and how a key is
        // sealed for a Mac.
        XCTAssertEqual(try swiftFiles(in: "ios/YapCore/Sources/YapCore/Watch").map { ($0 as NSString).lastPathComponent }, ["YapSealedParcel.swift", "YapWatchDay.swift"])
        for file in try swiftFiles(in: "ios/YapCore/Sources/YapCore") {
            let source = try text(file)
            for word in ["YapWatchLedger", "YapWristPresence", "YapWatchEar", "AloWatch", "AloSpeex"] { XCTAssertFalse(source.contains(word), "\(file): \(word)") }
        }
        XCTAssertFalse(project.contains(".pbz"), "alo os is fetched when somebody asks for it, and never comes with the app")
        for name in extensions { XCTAssertFalse(try XCTUnwrap(targets[name], name).contains(".pbw"), name) }
    }

    func testTheModuleNeedsNothingButTheSystem() throws {
        for file in try swiftFiles(in: "ios/YapCore/Sources/YapWatch") {
            for line in try text(file).components(separatedBy: "\n") where line.hasPrefix("import ") {
                if line == "import CSpeexDecoder", file.hasSuffix("/AloAudio.swift") { continue }
                XCTAssertTrue(["import Combine", "import Compression", "import CryptoKit", "import Foundation", "import YapCore"].contains(line), "\(file): \(line)")
            }
        }
        for file in try swiftFiles(in: "ios/YapCore/Sources/YapCore/Watch") {
            let imports = try text(file).components(separatedBy: "\n").filter { $0.hasPrefix("import ") }
            XCTAssertEqual(imports, (file.hasSuffix("/YapSealedParcel.swift") ? ["import CryptoKit"] : []) + ["import Foundation"], file)
        }
    }

    /// Speex is only reached through YapWatch, and there is no more of it than it takes to listen.
    func testSpeexCanOnlyDecodeAndOnlyTheWatchHasIt() throws {
        let manifest = try text("ios/YapCore/Package.swift")
        XCTAssertEqual(manifest.components(separatedBy: "dependencies: [\"YapCore\", \"CSpeexDecoder\"]").count - 1, 1)
        XCTAssertEqual(manifest.components(separatedBy: "\"CSpeexDecoder\"").count - 1, 2, "no product, and nobody else needs it")
        XCTAssertFalse(try text("ios/Yap.xcodeproj/project.pbxproj").contains("Speex"))
        let folder = "ios/YapCore/Sources/CSpeexDecoder"
        XCTAssertTrue(try text("\(folder)/COPYING").contains("Neither the name of the Xiph.org Foundation"))
        XCTAssertTrue(try text("NOTICE").contains("Speex"))
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(atPath: root.appendingPathComponent(folder).path))
        var size = 0
        for case let file as String in enumerator where file.hasSuffix(".c") || file.hasSuffix(".h") {
            let source = try text("\(folder)/\(file)")
            size += source.utf8.count
            if file.hasPrefix("libspeex/") || file == "speex/speex.h" { XCTAssertTrue(source.contains("THIS SOFTWARE IS PROVIDED BY THE") || source.contains("BSD"), file) }
            for word in ["#ifdef FIXED_POINT", "__asm"] + (file.hasSuffix(".c") ? ["int nb_encode(", "int sb_encode("] : []) {
                XCTAssertFalse(source.contains(word), "\(file): \(word)")
            }
        }
        XCTAssertLessThan(size, 260_000)
    }

    /// The diagnostic log goes to a paired Mac. Neither the key nor what the watch says is in it, nor in the App Group.
    func testNothingOfItIsLoggedOrShared() throws {
        let files = try swiftFiles(in: "ios/YapCore/Sources/YapWatch") + swiftFiles(in: "ios/YapCore/Sources/YapCore/Watch")
            + ["ios/YapCore/Sources/YapCore/MacParityExtra/YapSealedParcelClient.swift"]
            + appFiles.map { file in
                if file == "YapWatchView.swift" { return "ios/Yap/Views/\(file)" }
                if file.hasPrefix("YapPebble") { return "ios/Yap/Views/Pebble/\(file)" }
                return "ios/Yap/Services/\(file)"
            }
        for file in files {
            let source = try text(file)
            for word in ["yapLog(", "Log.info(", "NSLog(", "os_log(", "Logger(", " print(", "dump(", "containerURL", "group.com", "UserDefaults"] {
                XCTAssertFalse(source.contains(word), "\(file): \(word)")
            }
        }
        XCTAssertTrue(try text("ios/Yap/Services/YapWatchService.swift").contains(".applicationSupportDirectory"))
        // Ambient Trace has its own schema, and nothing of a watch is in it.
        for file in try swiftFiles(in: "ios/YapCore/Sources/YapCore/Trace") + swiftFiles(in: "ios/YapCore/Sources/YapTrace") {
            XCTAssertFalse(try text(file).contains("YapWatch"), file)
        }
    }

    /// Whatever arrives from the watch asks for the lock before anything else, and what is taken in asks for all three.
    func testEveryWayInAsksForTheLock() throws {
        let manager = try text("ios/YapCore/Sources/YapWatch/AloWatchManager.swift")
        let take = try body("    private func take(_ event: AloRadioEvent) {", in: manager)
        XCTAssertLessThan(try XCTUnwrap(take.range(of: "mayGoOn()")).lowerBound, try XCTUnwrap(take.range(of: "switch event")).lowerBound)
        XCTAssertTrue(manager.contains(
            "private var mayTakeIn: Bool { !host.isLocked() && !host.isGhost() && !isWatchGhost && host.state().contains(.ambient) }"))
        for opening in [
            "    public func beginPairing() {", "    public func pair(with sighting: AloWatchSighting) {", "    public func installOS() {",
            "    public func add(app data: Data) {", "    public func remove(app id: UUID) {", "    public func forget() {", "    public func stateChanged() {",
            "    public func setDay(_ next: AloEnsoDay?) {", "    public func timeChanged() {", "    private func openProtocol() async throws -> PebbleSession {",
        ] { XCTAssertTrue(try body(opening, in: manager).contains("guard mayGoOn()"), opening) }
        // Without an app that says otherwise it is locked, and in Ghost Mode.
        XCTAssertTrue(manager.contains("public var isLocked: () -> Bool = { true }"))
        XCTAssertTrue(manager.contains("public var isGhost: () -> Bool = { true }"))

        let service = try text("ios/Yap/Services/YapWatchService.swift")
        XCTAssertTrue(service.contains("host.isLocked = { [weak app] in app?.isPrivacyLockOnOrUnknown ?? true }"))
        XCTAssertTrue(service.contains("isLockedOnDisk: { store.loadPrivacyLockEnabled() || store.isPrivacyLockOnOrUnknown }"))
        XCTAssertTrue(try body("    private func take(_ all: [AloContext], at date: Date) {", in: service).contains("guard admission.isGranted else { return }"))
        XCTAssertTrue(try body("    private var mayTakeNothingIn: Bool {", in: service).contains("isGhost || "))
        // What may listen, and what is said into it.
        XCTAssertTrue(service.contains("private var isGhost: Bool { app.ghost.isOn || app.isGhostPaused || app.store.ghostModeIfKnown() != false }"))
        XCTAssertTrue(service.contains("jots.mayKeep = { [weak self] in self.map { !$0.app.isPrivacyLockOnOrUnknown && !$0.isGhost } ?? false }"))
        XCTAssertTrue(try body("    func lockChanged() {", in: service).contains("if app.isPrivacyLockOnOrUnknown { dropJots() }"))
        XCTAssertTrue(try body("    private func mayTake(_ kind: AloRecording.Kind) -> Bool {", in: manager).contains("mayKeep && "))
        XCTAssertTrue(manager.contains("private var mayKeep: Bool { !host.isLocked() && !host.isGhost() && !isWatchGhost }"))
        XCTAssertTrue(try body("    private var state: AloPhoneState {", in: manager).contains(
            "guard card.mayListen == true, info?.canListen == true, (session?.version ?? 1) >= 2, mayTakeIn, host.needsEars() else { return state }"))
        let capture = try text("ios/Yap/Services/YapAmbientCapture.swift")
        XCTAssertTrue(try body("    func kept(of captured: YapCapturedUtterance) -> YapCapturedUtterance? {", in: capture)
            .contains("turn != watchTurn || YapSharedStore.shared.isPrivacyLockOnOrUnknown"))
        XCTAssertTrue(try body("    func setPrivacyLocked(_ locked: Bool) {", in: try text("ios/Yap/Services/YapSpeechService.swift")).contains("ambientBox.forgetWatch()"))
        XCTAssertTrue(try body("    func syncKey(always: Bool = false) {", in: service).contains("guard !app.isPrivacyLockOnOrUnknown"))
        let model = try text("ios/Yap/Services/YapDictationBridge.swift")
        XCTAssertTrue(try body("    private func applyPrivacyLockEffects(", in: model).contains("watch.lockChanged()"))
        XCTAssertTrue(try body("    func markFromWatch(at date: Date, isLate: Bool) -> Bool {", in: model).contains("guard !isPrivacyLockOnOrUnknown else { return false }"))
        // Taken back with what somebody in Ghost Mode has had taken back, and deleted with the timeline.
        XCTAssertTrue(try body("    func dropWindow(from cutoff: Date) {", in: try body("extension YapAppModel: YapGhostCapture {", in: model)).contains("watch.takeBack(since: cutoff)"))
        XCTAssertTrue(try body("    private func forgetTimelineGaps() {", in: model).contains("watch.forgetDays()"))
        XCTAssertTrue(try text("ios/Yap/Services/YapEditorialLibraryModel.swift").contains("YapAmbientTimeline.watchByDay($0, isPrivacyLocked: $1)"))
    }

    /// The page has clear input-client feature switches and zero biometric figures about the wearer.
    func testThePageHasOneSwitchAndNoFigures() throws {
        let page = try text("ios/Yap/Views/YapWatchView.swift")
        XCTAssertTrue(page.contains("watch.setMayListen($0)"))
        XCTAssertTrue(page.contains("watch.setAllowVoiceNotes($0)"))
        XCTAssertTrue(page.contains("watch.setAllowMarks($0)"))
        for word in ["Picker(", "Slider(", "Stepper(", "Chart", "step count", "heart", "sleep"] {
            XCTAssertNil(page.range(of: word, options: .caseInsensitive), word)
        }
        XCTAssertTrue(page.contains("if isLocked {"))
        XCTAssertTrue(page.contains("private var isLocked: Bool { watch.isLocked || model.isPrivacyLockOnOrUnknown }"))
    }
}
