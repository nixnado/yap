import AppKit
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import yap_helper

/// The offer to record a call: who is on one, when it is offered, and that nothing records by itself.
/// Processes and the clock are made up. No microphone is used.
final class CallRecordPromptTests: XCTestCase {
    private let zoom = "us.zoom.xos", chrome = "com.google.Chrome"

    // MARK: - Who is on a call

    private func process(_ object: UInt32, _ owners: String..., playing: Bool = false, microphone: Bool = false) -> AudioProcess {
        AudioProcess(object: object, pid: pid_t(object) + 1000, owners: owners, isPlaying: playing, hasMicrophone: microphone)
    }

    private func calls(_ processes: [AudioProcess], excluded: [String] = []) -> [String] {
        CallSpotter.calls(in: processes, excluded: excluded, ownPID: 42, ownBundleIDs: ["com.yap-dictate.app"])
    }

    func testACallAppIsOnACallOnlyWithTheMicrophone() {
        XCTAssertEqual(calls([process(1, zoom, playing: true, microphone: true)]), [zoom])
        XCTAssertEqual(calls([process(1, zoom, microphone: true)]), [zoom], "nobody else has spoken yet")
        XCTAssertEqual(calls([process(1, zoom, playing: true)]), [], "a chime")
        XCTAssertEqual(calls([process(1, zoom)]), [], "only open")
        XCTAssertEqual(calls([]), [])
    }

    func testAnAppThatAlsoDoesOtherThingsHasToPlayAsWell() {
        for app in [chrome, "com.apple.Safari", "com.tinyspeck.slackmacgap", "com.hnc.Discord", "net.whatsapp.WhatsApp"] {
            XCTAssertEqual(calls([process(1, app, playing: true, microphone: true)]), [app])
            XCTAssertEqual(calls([process(1, app, microphone: true)]), [], "\(app): a voice message or a spoken search")
            XCTAssertEqual(calls([process(1, app, playing: true)]), [], "\(app): a video")
        }
    }

    func testHelpersAndServicesCountForTheirApp() {
        XCTAssertEqual(calls([process(1, "com.google.Chrome.helper", playing: true, microphone: true)]), [chrome])
        XCTAssertEqual(calls([process(1, "com.apple.WebKit.GPU", playing: true, microphone: true)]), ["com.apple.Safari"])
        XCTAssertEqual(calls([process(1, "com.apple.avconferenced", playing: true, microphone: true)]), ["com.apple.FaceTime"])
        XCTAssertEqual(calls([process(1, "com.microsoft.teams2", microphone: true)]), ["com.microsoft.teams"])
        // The microphone and the sound may be in two processes of one app, but not of two apps.
        XCTAssertEqual(calls([process(1, chrome, playing: true), process(2, "com.google.Chrome.helper", microphone: true)]), [chrome])
        XCTAssertEqual(calls([process(1, "com.apple.Safari", playing: true), process(2, chrome, microphone: true)]), [])
    }

    func testAloItselfUnknownAppsAndExcludedAppsAreNeverACall() {
        XCTAssertEqual(calls([AudioProcess(object: 1, pid: 42, owners: [zoom], isPlaying: true, hasMicrophone: true)]), [])
        XCTAssertEqual(calls([process(1, "com.yap-dictate.app", playing: true, microphone: true)]), [])
        XCTAssertEqual(calls([process(1, "com.apple.VoiceMemos", playing: true, microphone: true)]), [])
        XCTAssertEqual(calls([process(1, zoom, microphone: true)], excluded: [zoom]), [])
        // Leaving an app out leaves out the service its calls go through.
        XCTAssertEqual(calls([process(1, "com.apple.avconferenced", playing: true, microphone: true)], excluded: ["com.apple.FaceTime"]), [])
    }

    // MARK: - When it is offered

    private typealias Step = CallOfferPlanner.Step

    private func look(
        _ planner: inout CallOfferPlanner, _ calls: [String], at now: TimeInterval, recording: Bool = false, mayOffer: Bool = true
    ) -> Step { planner.consider(calls, isRecording: recording, mayOffer: mayOffer, at: now) }

    func testACallIsOfferedOnceItHasLasted() {
        var planner = CallOfferPlanner()
        XCTAssertEqual(look(&planner, [zoom], at: 100), Step(lookAgain: 3))
        XCTAssertEqual(look(&planner, [zoom], at: 102), Step(lookAgain: 1))
        XCTAssertEqual(look(&planner, [zoom], at: 103), Step(offer: zoom))
        XCTAssertEqual(planner.showing, zoom)
    }

    func testAMicrophoneTestIsNotOffered() {
        var planner = CallOfferPlanner()
        _ = look(&planner, [zoom], at: 0)
        XCTAssertEqual(look(&planner, [], at: 2), Step())
        XCTAssertEqual(look(&planner, [zoom], at: 4), Step(lookAgain: 3), "it starts over")
    }

    func testACallIsOfferedOnlyOnce() {
        var planner = CallOfferPlanner()
        _ = look(&planner, [zoom], at: 0)
        XCTAssertEqual(look(&planner, [zoom], at: 3).offer, zoom)
        XCTAssertTrue(planner.answered())
        for now in stride(from: 13.0, through: 3600, by: 10) { XCTAssertEqual(look(&planner, [zoom], at: now), Step()) }
        XCTAssertEqual(look(&planner, [zoom], at: 9000), Step(), "a look that came very late")
        // The microphone was changed.
        XCTAssertEqual(look(&planner, [], at: 9003), Step())
        XCTAssertEqual(look(&planner, [zoom], at: 9010), Step())
    }

    func testTheNextCallInTheSameAppIsOfferedAgain() {
        var planner = CallOfferPlanner()
        _ = look(&planner, [zoom], at: 0)
        _ = look(&planner, [zoom], at: 3)
        planner.answered()
        _ = look(&planner, [], at: 10)
        // Nothing was looked at in between: the watcher says nothing while there is nothing.
        XCTAssertEqual(look(&planner, [zoom], at: 60), Step(lookAgain: 3))
        XCTAssertEqual(look(&planner, [zoom], at: 63).offer, zoom)
    }

    func testTheOfferGoesWhenTheCallEndsButNotOverABlip() {
        var planner = CallOfferPlanner()
        _ = look(&planner, [zoom], at: 0)
        _ = look(&planner, [zoom], at: 3)
        XCTAssertEqual(look(&planner, [], at: 4), Step(lookAgain: 3))
        XCTAssertEqual(look(&planner, [zoom], at: 5), Step(), "back again")
        XCTAssertEqual(look(&planner, [], at: 7), Step(lookAgain: 3))
        XCTAssertEqual(look(&planner, [], at: 9), Step(lookAgain: 1))
        XCTAssertEqual(look(&planner, [], at: 10), Step(withdraws: true))
        XCTAssertNil(planner.showing)
    }

    func testACallThatWasRecordedIsNotOfferedAfterwards() {
        var planner = CallOfferPlanner()
        XCTAssertEqual(look(&planner, [zoom], at: 0, recording: true), Step())
        XCTAssertEqual(look(&planner, [zoom], at: 60, recording: true), Step())
        XCTAssertEqual(look(&planner, [zoom], at: 65), Step(), "stopped by hand, and the call goes on")
    }

    func testRecordingBetweenTwoLooksTakesTheOfferBack() {
        var planner = CallOfferPlanner()
        _ = look(&planner, [zoom], at: 0)
        _ = look(&planner, [zoom], at: 3)
        XCTAssertEqual(planner.interrupted(isRecording: true), Step(withdraws: true))
        XCTAssertEqual(look(&planner, [zoom], at: 5), Step())
        // And one that had not been offered yet.
        _ = look(&planner, [zoom, chrome], at: 6)
        XCTAssertEqual(planner.interrupted(isRecording: true), Step())
        XCTAssertEqual(look(&planner, [zoom, chrome], at: 12), Step())
    }

    func testNothingIsOfferedWhileLockedAndACallThatGoesOnIsAfterwards() {
        var planner = CallOfferPlanner()
        XCTAssertEqual(look(&planner, [zoom], at: 0, mayOffer: false), Step())
        XCTAssertEqual(look(&planner, [zoom], at: 10, mayOffer: false), Step())
        XCTAssertEqual(look(&planner, [zoom], at: 20).offer, zoom)
        XCTAssertEqual(look(&planner, [zoom], at: 21, mayOffer: false), Step(withdraws: true))
        XCTAssertEqual(look(&planner, [zoom], at: 22), Step(), "it was offered already")
    }

    func testASecondCallTakesThePlaceOfTheFirst() {
        var planner = CallOfferPlanner()
        _ = look(&planner, [zoom], at: 0)
        _ = look(&planner, [zoom], at: 3)
        XCTAssertEqual(look(&planner, [zoom, chrome], at: 4), Step(lookAgain: 3))
        XCTAssertEqual(look(&planner, [zoom, chrome], at: 7), Step(offer: chrome))
        XCTAssertEqual(planner.showing, chrome)
        // Two that are ready together are one question, about the later one.
        var other = CallOfferPlanner()
        _ = look(&other, [chrome], at: 0, mayOffer: false)
        _ = look(&other, [zoom, chrome], at: 1, mayOffer: false)
        XCTAssertEqual(look(&other, [zoom, chrome], at: 9), Step(offer: zoom))
        XCTAssertEqual(look(&other, [zoom, chrome], at: 19), Step())
    }

    // MARK: - What a click does

    private final class Desk {
        var meeting: String?
        var isRecording: Bool { meeting != nil }
        var starts = true
        var mayOffer = true
        var now: TimeInterval = 0
        var done: [String] = []
        var follows = false
        var isHeard = false
        private(set) lazy var prompter = CallRecordPrompter(.init(
            isRecording: { [unowned self] in isRecording }, meeting: { [unowned self] in meeting }, mayOffer: { [unowned self] in mayOffer },
            startRecording: { [unowned self] in
                done.append("record")
                if starts { meeting = "offered" }
            },
            stopRecording: { [unowned self] in
                done.append("stop")
                meeting = nil
            },
            askToEnd: { [unowned self] in done.append("ask \($0)") }, isHeard: { [unowned self] in isHeard },
            follow: { [unowned self] in follows = $0 }, show: { [unowned self] in done.append("show \($0)") },
            hide: { [unowned self] in done.append("hide") }, lookAgain: { [unowned self] in done.append("look \($0)") },
            now: { [unowned self] in now }))

        func offer(_ app: String) {
            look([app])
            now += 3
            look([app])
        }

        func look(_ calls: [String], playing: [String] = []) {
            prompter.saw(CallSighting(calls: calls, withMicrophone: calls, playing: calls + playing))
        }

        /// Looks when it was asked to, for `seconds`.
        func pass(_ seconds: TimeInterval, calls: [String] = [], playing: [String] = []) {
            for _ in 0..<Int(seconds) {
                now += 1
                look(calls, playing: playing)
            }
        }

        var stops: Int { done.filter { $0 == "stop" }.count }
    }

    func testNothingRecordsUntilRecordIsClicked() {
        let desk = Desk()
        desk.offer(zoom)
        XCTAssertEqual(desk.done, ["look 3.0", "show \(zoom)"])
        desk.prompter.record()
        XCTAssertEqual(desk.done.suffix(2), ["hide", "record"])
        desk.prompter.record()
        XCTAssertEqual(desk.done.filter { $0 == "record" }.count, 1, "a double click")
    }

    func testDecliningRecordsNothing() {
        let desk = Desk()
        desk.offer(zoom)
        desk.prompter.dismiss()
        desk.prompter.record()
        desk.prompter.dismiss()
        XCTAssertEqual(desk.done, ["look 3.0", "show \(zoom)", "hide"])
    }

    func testALockOrARecordingBeforeTheClickStopsIt() {
        for change in [{ (desk: Desk) in desk.mayOffer = false }, { $0.meeting = "by hand" }] {
            let desk = Desk()
            desk.offer(zoom)
            change(desk)
            desk.prompter.record()
            XCTAssertEqual(desk.done.last, "hide")
            XCTAssertFalse(desk.done.contains("record"))
        }
    }

    func testAChangeOfConditionsTakesTheOfferBack() {
        for change in [{ (desk: Desk) in desk.mayOffer = false }, { $0.meeting = "by hand" }] {
            let desk = Desk()
            desk.offer(zoom)
            desk.prompter.conditionsChanged()
            XCTAssertEqual(desk.done.last, "show \(zoom)", "nothing changed")
            change(desk)
            desk.prompter.conditionsChanged()
            XCTAssertEqual(desk.done.last, "hide")
        }
    }

    // MARK: - The recording ends with the call

    private func recording(_ app: String) -> Desk {
        let desk = Desk()
        desk.offer(app)
        desk.prompter.record()
        return desk
    }

    /// As measured in Chrome: the microphone goes at once, and it is said to play long afterwards.
    func testTheRecordingStopsOnceTheCallHasEnded() {
        for playing in [[], [chrome]] {
            let desk = recording(chrome)
            XCTAssertTrue(desk.follows)
            desk.pass(600, calls: [chrome])
            desk.pass(3, playing: playing)
            XCTAssertEqual(desk.done.last, "look 1.0", "nobody tells that it is over")
            XCTAssertFalse(desk.done.contains("ask \(chrome)"))
            desk.pass(1, playing: playing)
            XCTAssertEqual(desk.done.suffix(2), ["ask \(chrome)", "look 1.0"])
            desk.pass(6, playing: playing)
            XCTAssertEqual(desk.stops, 0)
            desk.pass(1, playing: playing)
            XCTAssertEqual(desk.done.suffix(2), ["hide", "stop"])
            XCTAssertFalse(desk.follows)
            desk.pass(60, playing: playing)
            XCTAssertEqual(desk.stops, 1)
            XCTAssertEqual(desk.done.filter { $0 == "ask \(chrome)" }.count, 1)
        }
    }

    func testMutedOrReconnectingIsStillTheCall() {
        let desk = recording(chrome)
        desk.isHeard = true
        desk.pass(1800, playing: [chrome])
        XCTAssertEqual(desk.stops, 0, "muted, and the others are heard")
        desk.isHeard = false
        for _ in 0..<5 {
            desk.pass(9)
            desk.pass(3, calls: [chrome])
            XCTAssertEqual(desk.done.last, "hide", "it came back")
        }
        XCTAssertEqual(desk.stops, 0)
        // Neither another app's call nor another app's sound is this one.
        desk.isHeard = true
        desk.pass(11, calls: [zoom])
        XCTAssertEqual(desk.stops, 1)
    }

    func testTheRecordingCanBeKeptOrStoppedAtOnce() {
        let kept = recording(zoom)
        kept.pass(5)
        kept.prompter.keepRecording()
        XCTAssertEqual(kept.done.last, "hide")
        XCTAssertFalse(kept.follows)
        kept.pass(60)
        XCTAssertEqual(kept.stops, 0)

        let stopped = recording(zoom)
        stopped.pass(5)
        stopped.prompter.end()
        stopped.prompter.end()
        XCTAssertEqual(stopped.done.suffix(2), ["hide", "stop"])
        XCTAssertEqual(stopped.stops, 1)
    }

    func testACallThatWasNotOverAfterAllIsOfferedAgain() {
        let desk = recording(zoom)
        desk.pass(11)
        XCTAssertEqual(desk.stops, 1)
        desk.pass(4, calls: [zoom])
        XCTAssertEqual(desk.done.last, "show \(zoom)")
    }

    func testARecordingStartedInAnotherWayIsNeverStopped() {
        let desk = Desk()
        desk.meeting = "by hand"
        desk.pass(30, calls: [zoom])
        desk.pass(60)
        XCTAssertEqual(desk.stops, 0)
        // Stopped by hand, and another one started: before or after anybody was told of it.
        for isTold in [true, false] {
            let desk = recording(zoom)
            desk.meeting = nil
            if isTold {
                desk.prompter.conditionsChanged()
                XCTAssertFalse(desk.follows)
            }
            desk.meeting = "by hand"
            desk.pass(60)
            XCTAssertEqual(desk.stops, 0)
        }
    }

    func testItStopsAlsoWhileLockedOrSwitchedOffElsewhere() {
        let desk = recording(zoom)
        desk.pass(5)
        desk.mayOffer = false
        desk.prompter.conditionsChanged()
        XCTAssertEqual(desk.done.last, "hide", "the name of the app is not left on a locked screen")
        desk.pass(6)
        XCTAssertEqual(desk.stops, 1)
        XCTAssertEqual(desk.done.filter { $0 == "ask \(zoom)" }.count, 1)
    }

    func testARecordingThatDidNotStartIsNotFollowed() {
        let desk = Desk()
        desk.starts = false
        desk.offer(zoom)
        desk.prompter.record()
        XCTAssertFalse(desk.follows)
        desk.pass(60)
        XCTAssertEqual(desk.stops, 0)
    }

    func testACallJoinedWhileRecordingIsOfferedOnceTheRecordedOneEnds() {
        let desk = recording(zoom)
        desk.pass(5, calls: [zoom, chrome])
        XCTAssertFalse(desk.done.contains("show \(chrome)"))
        desk.pass(16, calls: [chrome])
        XCTAssertEqual(desk.done.suffix(2), ["stop", "show \(chrome)"])
        // One that was declined before is not asked about again.
        let other = Desk()
        other.offer(chrome)
        other.prompter.dismiss()
        other.pass(4, calls: [zoom, chrome])
        other.prompter.record()
        XCTAssertTrue(other.follows)
        other.pass(20, calls: [chrome])
        XCTAssertEqual(other.stops, 1)
        XCTAssertEqual(other.done.filter { $0 == "show \(chrome)" }.count, 1)
    }

    func testWhoHasTheMicrophoneAndWhoPlaysIsToldApart() {
        let processes = [
            process(1, "com.google.Chrome.helper", playing: true), process(2, zoom, microphone: true),
            process(3, "com.apple.Music", playing: true),
        ]
        XCTAssertEqual(CallSpotter.using(\.isPlaying, in: processes), [chrome])
        XCTAssertEqual(CallSpotter.using(\.hasMicrophone, in: processes), [zoom])
    }

    func testSwitchedOffAndOnItStartsOver() {
        let desk = Desk()
        desk.offer(zoom)
        desk.prompter.reset()
        XCTAssertEqual(desk.done.last, "hide")
        desk.now += 1
        desk.offer(zoom)
        XCTAssertEqual(desk.done.last, "show \(zoom)")
    }

    /// The offer goes when anything is locked, and a click goes through the checks of every other way to start.
    func testThePackIsWiredToIt() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/yap-helper/CaptureHardware/CaptureHardwarePack.swift")
        let pack = try String(contentsOf: file, encoding: .utf8)
        for part in [
            "slides.stop(.locked)\n        callPrompter?.conditionsChanged()", "triggers.letGo()\n        callPrompter?.dismiss()",
            "startRecording: { _ = actions.startMeeting() }", "!privacy.privacyLocked && !privacy.macLocked",
            "actions.stopMeeting()", "self?.callWatcher?.follow($0)",
            "offerCalls(hardware.offersToRecordCalls)", "triggers.shutdown()\n        offerCalls(false)",
        ] { XCTAssertTrue(pack.contains(part), part) }
    }

    // MARK: - Settings

    func testTheSettingIsOnUntilItIsSwitchedOffAndSurvivesDamage() throws {
        func read(_ json: String) throws -> MacCaptureHardwareConfig {
            try JSONDecoder().decode(MacCaptureHardwareConfig.self, from: Data(json.utf8))
        }
        XCTAssertTrue(MacCaptureHardwareConfig().offersToRecordCalls)
        XCTAssertTrue(try read("{}").offersToRecordCalls, "a config from before it")
        XCTAssertFalse(try read(#"{"offersToRecordCalls": false}"#).offersToRecordCalls)
        XCTAssertTrue(try read(#"{"offersToRecordCalls": "no"}"#).offersToRecordCalls)
        var config = MacCaptureHardwareConfig()
        config.offersToRecordCalls = false
        XCTAssertEqual(try JSONDecoder().decode(MacCaptureHardwareConfig.self, from: JSONEncoder().encode(config)), config)
        XCTAssertEqual(MacSettingsCatalog.search("offer to record calls").first?.id, "recording-offer")
    }

    // MARK: - The panel

    @MainActor
    func testThePanelTakesNoFocusAndIsSeenOverAFullScreenCall() {
        let panel = CallRecordPanel().makePanel()
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertEqual(panel.level, .statusBar)
        XCTAssertTrue(panel.collectionBehavior.contains([.canJoinAllSpaces, .fullScreenAuxiliary]))
        XCTAssertEqual(panel.frame.size, CallRecordPromptView.size)
    }

    func testAnAppIsCalledWhatPeopleCallIt() {
        XCTAssertEqual(CallAppFace.tidy("zoom.us"), "Zoom")
        XCTAssertEqual(CallAppFace.tidy("FaceTime"), "FaceTime")
        XCTAssertEqual(CallAppFace.of("com.example.not-installed").name, "Another app")
    }

    /// With `YAP_PREVIEW_DIR` set, each picture is written there, to be looked at.
    @MainActor
    func testThePromptDrawsInLightAndDark() throws {
        let size = CallRecordPromptView.size
        let faces = [
            ("icon", CallAppFace(name: "Safari", icon: NSWorkspace.shared.icon(for: .applicationBundle))),
            ("no-icon", CallAppFace(name: "Another app")),
            ("long", CallAppFace(name: "Microsoft Teams (work or school) Preview Edition")),
        ]
        for (name, face, question) in faces.flatMap({ [($0.0, $0.1, CallQuestion.record), ("ending-" + $0.0, $0.1, .ending)] }) {
            for dark in [false, true] {
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let host = NSHostingView(rootView: CallRecordPromptView(face: face, question: question))
                XCTAssertLessThanOrEqual(host.fittingSize.width, size.width, name)
                XCTAssertLessThanOrEqual(host.fittingSize.height, size.height, name)
                host.sizingOptions = []
                host.frame = NSRect(origin: .zero, size: size)
                window.contentView = host
                RunLoop.main.run(until: Date().addingTimeInterval(0.2))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                let paper = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: 8)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(paper.brightnessComponent > 0.5, !dark, "\(name), dark: \(dark)")
                if let folder = ProcessInfo.processInfo.environment["YAP_PREVIEW_DIR"], !folder.isEmpty {
                    let url = URL(fileURLWithPath: folder).appendingPathComponent("call-\(name)-\(dark ? "dark" : "light").png")
                    try rep.representation(using: .png, properties: [:])?.write(to: url)
                }
            }
        }
    }
}
