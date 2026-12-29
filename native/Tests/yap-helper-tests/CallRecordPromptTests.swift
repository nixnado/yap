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
        /// The way it is while locked.
        func lock() { mayOffer = false; mayAsk = false }
        var mayAsk = true
        /// What CoreAudio would say at this moment, whatever was told so far.
        var isOnCall = true
        var asked: [String] = []
        /// The buttons of the offer that was shown last.
        var offer: CallOffer?
        var now: TimeInterval = 0
        var done: [String] = []
        var follows = false
        var isHeard = false
        private(set) lazy var prompter = CallRecordPrompter(.init(
            isRecording: { [unowned self] in isRecording }, meeting: { [unowned self] in meeting }, mayOffer: { [unowned self] in mayOffer },
            mayAsk: { [unowned self] in mayAsk },
            startRecording: { [unowned self] in
                done.append("record")
                if starts { meeting = "offered" }
            },
            stopRecording: { [unowned self] in
                done.append("stop")
                meeting = nil
            },
            askToEnd: { [unowned self] in done.append("ask \($0)") }, isHeard: { [unowned self] in isHeard },
            follow: { [unowned self] in follows = $0 }, show: { [unowned self] in
                offer = $0
                done.append("show \($0.app)")
            },
            hide: { [unowned self] in done.append("hide") }, lookAgain: { [unowned self] in done.append("look \($0)") },
            isOnCall: { [unowned self] in
                asked.append($0)
                return isOnCall
            },
            now: { [unowned self] in now }))

        func offer(_ app: String) {
            look([app])
            now += 3
            look([app])
        }

        func look(_ calls: [String], playing: [String] = []) {
            prompter.saw(CallSighting(calls: calls, withMicrophone: calls, playing: calls + playing))
        }

        /// Clicks Record on the offer that was shown last, whether or not it still is.
        func record() {
            if let offer { prompter.record(offer) }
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
        desk.record()
        XCTAssertEqual(desk.done.suffix(2), ["hide", "record"])
        desk.record()
        XCTAssertEqual(desk.done.filter { $0 == "record" }.count, 1, "a double click")
    }

    func testDecliningRecordsNothing() {
        let desk = Desk()
        desk.offer(zoom)
        desk.prompter.dismiss()
        desk.record()
        desk.prompter.dismiss()
        XCTAssertEqual(desk.done, ["look 3.0", "show \(zoom)", "hide"])
    }

    func testALockOrARecordingBeforeTheClickStopsIt() {
        for change in [{ (desk: Desk) in desk.mayOffer = false }, { $0.meeting = "by hand" }] {
            let desk = Desk()
            desk.offer(zoom)
            change(desk)
            desk.record()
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
        desk.record()
        return desk
    }

    /// As measured in Chrome: the microphone goes at once, and it is said to play long afterwards. That
    /// looks like somebody muted in a call where nobody speaks, and takes longer to be sure of.
    func testTheRecordingStopsOnceTheCallHasEnded() {
        for (playing, asking, ending) in [([], 3.0, 10.0), ([chrome], 45, 60)] {
            let desk = recording(chrome)
            XCTAssertTrue(desk.follows)
            desk.pass(600, calls: [chrome])
            desk.pass(asking, playing: playing)
            XCTAssertEqual(desk.done.last, "look 1.0", "nobody tells that it is over")
            XCTAssertFalse(desk.done.contains("ask \(chrome)"))
            desk.pass(1, playing: playing)
            XCTAssertEqual(desk.done.suffix(2), ["ask \(chrome)", "look 1.0"])
            desk.pass(ending - asking - 1, playing: playing)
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
        stopped.prompter.stopNow()
        stopped.prompter.stopNow()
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
        desk.lock()
        desk.prompter.conditionsChanged()
        XCTAssertEqual(desk.done.last, "hide", "the name of the app is not left on a locked screen")
        desk.pass(10)
        XCTAssertEqual(desk.stops, 0, "it is counted from the beginning")
        desk.pass(1)
        XCTAssertEqual(desk.stops, 1)
        XCTAssertEqual(desk.done.filter { $0 == "ask \(zoom)" }.count, 1)
    }

    func testARecordingThatDidNotStartIsNotFollowed() {
        let desk = Desk()
        desk.starts = false
        desk.offer(zoom)
        desk.record()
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
        other.record()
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
            "slides.stop(.locked)\n        callPrompter?.dismiss()", "triggers.letGo()\n        callPrompter?.dismiss()",
            "startRecording: { _ = actions.startMeeting() }", "actions.meetingGate().mayStart }", "!actions.meetingGate().isLocked }",
            "screensDidSleepNotification) { $0.nobodyIsHere(", "willSleepNotification) { $0.nobodyIsHere(",
            "sessionDidResignActiveNotification) { $0.nobodyIsHere(", "\"com.apple.screenIsLocked\")) { $0.nobodyIsHere(",
            "actions.stopMeeting()", "self?.callWatcher?.follow($0)",
            "offerCalls(hardware.offersToRecordCalls)", "triggers.shutdown()\n        offerCalls(false)",
        ] { XCTAssertTrue(pack.contains(part), part) }
        // The last thing asked before anything records.
        let app = try String(
            contentsOf: file.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App.swift"), encoding: .utf8)
        let start = try XCTUnwrap(app.range(of: "actions.startMeeting = {"))
        let body = app[start.upperBound...].prefix(900)
        let gate = try XCTUnwrap(body.range(of: "if let refusal = self.meetingStartGate().refusal {"))
        let recording = try XCTUnwrap(body.range(of: "self.startMeetingRecording(title: nil)"))
        XCTAssertLessThan(gate.lowerBound, recording.lowerBound)
        XCTAssertTrue(app.contains("actions.meetingGate = { [weak self] in self?.meetingStartGate() ?? .closed }"))
        XCTAssertTrue(app.contains("privacy: systemPrivacy(), isPaused: config.paused,"))
    }

    // MARK: - What may begin a recording

    private func settings(_ json: String?) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("call-gate-\(UUID().uuidString).json")
        addTeardownBlock { try? FileManager.default.removeItem(at: file) }
        if let json { try Data(json.utf8).write(to: file) }
        return file
    }

    /// Nothing in memory is locked in any of these: only the file is.
    func testASavedLockAndSettingsThatCannotBeReadKeepAMeetingFromStarting() throws {
        let cases: [(String?, Bool)] = [
            (nil, false), ("{}", false), (#"{"privacyLockEnabled": false}"#, false), (#"{"privacyMuted": false}"#, false),
            // The vault seals Ambient, and is no lock for a meeting. Damaged it does not matter either.
            (#"{"ambientEncryptWithSecureEnclave": true}"#, false),
            (#"{"privacyLockEnabled": true}"#, true), (#"{"privacyLocked": true}"#, true), (#"{"privacyLockEnabled": "no"}"#, true),
            (#"{"privacyMuted": true}"#, true), (#"{"privacyMuteUntil": 12}"#, true),
            (#"{"privacyLockEnabled": true, "privacyLockEnabled": false}"#, true), ("{cut off", true), ("", true), ("[]", true),
        ]
        for (json, isLocked) in cases {
            let file = try settings(json)
            XCTAssertEqual(JournalCLI.isMeetingLocked(configURL: file, env: [:]), isLocked, json ?? "no file")
            let gate = MeetingStartGate(
                privacy: .open, isPaused: false, isGhost: false, isWithContacts: false,
                isSavedLocked: JournalCLI.isMeetingLocked(configURL: file, env: [:]))
            XCTAssertEqual(gate.mayStart, !isLocked, json ?? "no file")
        }
        let file = try settings("{}")
        XCTAssertTrue(JournalCLI.isMeetingLocked(configURL: file, env: ["YAP_PRIVACY_LOCK": "1"]))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertTrue(JournalCLI.isMeetingLocked(configURL: file, env: [:]), "there, and not to be read")
        XCTAssertTrue(JournalCLI.isMeetingLocked(configURL: FileManager.default.temporaryDirectory, env: [:]), "a folder")
    }

    func testEveryGateAloneKeepsAMeetingFromStarting() {
        func gate(
            _ privacy: MacSystemPrivacy = .open, paused: Bool = false, ghost: Bool? = false, contacts: Bool = false, saved: Bool = false
        ) -> MeetingStartGate {
            MeetingStartGate(privacy: privacy, isPaused: paused, isGhost: ghost, isWithContacts: contacts, isSavedLocked: saved)
        }
        XCTAssertTrue(gate().mayStart)
        XCTAssertTrue(gate(MacSystemPrivacy(privacyLocked: false, vaultLocked: true, macLocked: false)).mayStart)
        XCTAssertFalse(gate(MacSystemPrivacy(privacyLocked: true, vaultLocked: false, macLocked: false)).mayStart)
        XCTAssertFalse(gate(MacSystemPrivacy(privacyLocked: false, vaultLocked: false, macLocked: true)).mayStart)
        XCTAssertFalse(gate(paused: true).mayStart)
        XCTAssertFalse(gate(ghost: true).mayStart)
        XCTAssertFalse(gate(ghost: nil).mayStart, "it cannot be told")
        XCTAssertFalse(gate(contacts: true).mayStart)
        XCTAssertFalse(gate(saved: true).mayStart)
        XCTAssertFalse(MacSystemActions().meetingGate().mayStart, "before anybody could be asked")
    }

    /// A lock another process wrote, with nothing locked in memory: no offer, no recording on a click that
    /// was made before it, and none either when it comes after the last thing the click asked.
    func testALockThatIsOnlySavedStopsTheOfferAndTheClick() throws {
        for json in [#"{"privacyLockEnabled": true}"#, "{damaged"] {
            let file = try settings("{}")
            func gate() -> MeetingStartGate {
                MeetingStartGate(
                    privacy: .open, isPaused: false, isGhost: false, isWithContacts: false,
                    isSavedLocked: JournalCLI.isMeetingLocked(configURL: file, env: [:]))
            }
            var shown: [CallOffer] = [], started = 0, now = 0.0, onProbe: () -> Void = {}
            let prompter = CallRecordPrompter(.init(
                isRecording: { started > 0 }, meeting: { nil }, mayOffer: { gate().mayStart }, mayAsk: { !gate().isLocked },
                // As `AppDelegate` does.
                startRecording: { if gate().mayStart { started += 1 } },
                stopRecording: {}, askToEnd: { _ in }, isHeard: { true }, follow: { _ in }, show: { shown.append($0) },
                hide: {}, lookAgain: { _ in },
                isOnCall: { _ in
                    onProbe()
                    return true
                },
                now: { now }))
            func offer() {
                for _ in 0..<2 {
                    prompter.saw(CallSighting(calls: [zoom], withMicrophone: [zoom], playing: [zoom]))
                    now += 3
                }
            }
            try Data(json.utf8).write(to: file)
            offer()
            XCTAssertEqual(shown.count, 0)

            try Data("{}".utf8).write(to: file)
            offer()
            XCTAssertEqual(shown.count, 1)
            try Data(json.utf8).write(to: file)
            prompter.record(shown[0])
            XCTAssertEqual(started, 0)

            try Data("{}".utf8).write(to: file)
            prompter.reset()
            offer()
            XCTAssertEqual(shown.count, 2)
            onProbe = { _ = try? Data(json.utf8).write(to: file) }
            prompter.record(shown[1])
            XCTAssertEqual(started, 0, "it came between the click's own checks and the recording")

            onProbe = {}
            try Data("{}".utf8).write(to: file)
            prompter.reset()
            offer()
            prompter.record(shown[2])
            XCTAssertEqual(started, 1, "and with nothing locked it records")
        }
    }

    // MARK: - A click that comes too late

    func testAClickRecordsOnlyACallThatIsStillOn() {
        // Over, and nobody has told yet.
        let ended = Desk()
        ended.offer(zoom)
        ended.isOnCall = false
        ended.record()
        XCTAssertEqual(ended.asked, [zoom])
        XCTAssertEqual(ended.done.last, "hide")
        XCTAssertFalse(ended.done.contains("record"))
        XCTAssertFalse(ended.follows)
        // It goes on after all: a call to ask about again.
        ended.isOnCall = true
        ended.pass(4, calls: [zoom])
        XCTAssertEqual(ended.done.last, "show \(zoom)")
        ended.record()
        XCTAssertEqual(ended.done.last, "record")

        // Told, and still showing in case it comes back.
        let gone = Desk()
        gone.offer(zoom)
        gone.look([])
        XCTAssertNotEqual(gone.done.last, "hide")
        gone.record()
        XCTAssertFalse(gone.done.contains("record"))
    }

    /// The one the app uses, asked of CoreAudio itself.
    func testAnAppThatIsNotRunningIsNotOnACall() {
        XCTAssertFalse(CallWatcher.isOnCall("com.example.not-installed"))
    }

    func testAClickOnAnOfferThatWasTakenBackDoesNothing() throws {
        let takenBack: [(String, (Desk) -> Void)] = [
            ("the call ended", { $0.pass(5) }), ("declined", { $0.prompter.dismiss() }), ("switched off", { $0.prompter.reset() }),
            ("locked, and unlocked again", {
                $0.lock()
                $0.prompter.conditionsChanged()
                $0.mayOffer = true
                $0.mayAsk = true
            }),
        ]
        for (name, takeBack) in takenBack {
            let desk = Desk()
            desk.offer(zoom)
            let old = try XCTUnwrap(desk.offer)
            takeBack(desk)
            desk.prompter.record(old)
            XCTAssertFalse(desk.done.contains("record"), name)
            // The next call in the same app is offered. The old click is not good for that one.
            desk.pass(20)
            desk.pass(4, calls: [zoom])
            let new = try XCTUnwrap(desk.offer)
            XCTAssertNotEqual(old, new, name)
            desk.prompter.record(old)
            XCTAssertFalse(desk.done.contains("record"), name)
            desk.prompter.record(new)
            XCTAssertEqual(desk.done.last, "record", name)
        }
    }

    // MARK: - Nobody is there

    /// Screen lock, sleep, another user's session and Privacy Mute all come to `dismiss`.
    func testDismissTakesBackBothQuestionsAndWhatWasCounted() {
        let offered = Desk()
        offered.offer(zoom)
        offered.prompter.dismiss()
        XCTAssertEqual(offered.done.last, "hide")

        for (playing, seconds) in [([], 9.0), ([chrome], 59)] {
            let desk = recording(chrome)
            desk.pass(seconds, playing: playing)
            XCTAssertEqual(desk.done.suffix(2).last, "look 1.0")
            XCTAssertTrue(desk.done.contains("ask \(chrome)"))
            desk.lock()
            desk.prompter.dismiss()
            XCTAssertEqual(desk.done.last, "hide")
            // Buttons that are gone do nothing.
            desk.prompter.stopNow()
            desk.prompter.keepRecording()
            XCTAssertTrue(desk.follows)
            desk.pass(5, playing: playing)
            XCTAssertEqual(desk.stops, 0, "what was counted before counts for nothing")
            XCTAssertEqual(desk.done.filter { $0 == "ask \(chrome)" }.count, 1, "and nothing is asked while locked")
            // A call that is over does not leave its recording running, locked or not.
            desk.pass(60, playing: playing)
            XCTAssertEqual(desk.stops, 1)
            XCTAssertEqual(desk.done.filter { $0 == "ask \(chrome)" }.count, 1)
        }
    }

    /// Another process saved it: nobody is told, and it is found at the next look.
    func testALockNobodyToldOfTakesTheLastQuestionBack() {
        let desk = recording(zoom)
        desk.pass(5)
        XCTAssertTrue(desk.done.contains("ask \(zoom)"))
        desk.lock()
        desk.pass(1)
        XCTAssertEqual(desk.done.suffix(2), ["hide", "look 1.0"])
        desk.pass(1)
        XCTAssertEqual(desk.done.filter { $0 == "ask \(zoom)" }.count, 1)
    }

    func testDismissLeavesTheRecordingOfACallThatGoesOnAlone() {
        let desk = recording(zoom)
        desk.pass(5, calls: [zoom])
        desk.lock()
        desk.prompter.dismiss()
        desk.pass(600, calls: [zoom])
        XCTAssertEqual(desk.stops, 0)
        XCTAssertTrue(desk.follows)
    }

    // MARK: - Muted, and nobody speaks

    func testAMutedCallInWhichNobodySpeaksIsNotStopped() {
        let desk = recording(chrome)
        // Muted in a browser, which lets go of the microphone, with pauses in what the others say.
        for _ in 0..<10 {
            desk.isHeard = false
            desk.pass(44, playing: [chrome])
            desk.isHeard = true
            desk.pass(2, playing: [chrome])
        }
        XCTAssertEqual(desk.stops, 0)
        XCTAssertFalse(desk.done.contains("ask \(chrome)"))

        // Asked, and then somebody speaks.
        desk.isHeard = false
        desk.pass(50, playing: [chrome])
        XCTAssertTrue(desk.done.contains("ask \(chrome)"))
        desk.isHeard = true
        desk.pass(1, playing: [chrome])
        XCTAssertEqual(desk.done.last, "hide")
        desk.isHeard = false
        desk.pass(44, playing: [chrome])
        XCTAssertEqual(desk.stops, 0, "it starts over")
        // It hangs up: from here on it is quick.
        desk.isHeard = true
        desk.pass(1, playing: [chrome])
        desk.isHeard = false
        desk.pass(20, playing: [chrome])
        desk.pass(10)
        XCTAssertEqual(desk.stops, 0)
        desk.pass(1)
        XCTAssertEqual(desk.stops, 1)
    }

    func testAnAppThatPlaysAgainWithoutASoundIsNotSaidToHaveEnded() {
        let desk = recording(chrome)
        desk.pass(5)
        XCTAssertTrue(desk.done.contains("ask \(chrome)"))
        desk.pass(1, playing: [chrome])
        XCTAssertEqual(desk.done.suffix(2), ["hide", "look 1.0"])
        desk.pass(30, playing: [chrome])
        XCTAssertEqual(desk.stops, 0)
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

    /// Stands for all the view was given: the name, the icon and what the buttons do.
    private final class Held {}

    @MainActor
    func testAPanelThatIsGoneHoldsNothingOfWhatItSaid() throws {
        for question in [CallQuestion.record, .ending] {
            let panel = CallRecordPanel()
            weak var content: NSView?
            weak var held: Held?
            for _ in 0..<2 {
                autoreleasepool {
                    let mine = Held()
                    held = mine
                    panel.show("com.example.not-installed", question, onNo: { _ = mine }, onYes: { _ = mine })
                    content = panel.panel?.contentView
                    XCTAssertNotNil(content)
                    XCTAssertEqual(panel.panel?.isVisible, true)
                    XCTAssertEqual(panel.isWaiting, question == .record)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                    panel.hide()
                }
                XCTAssertNil(panel.panel?.contentView)
                XCTAssertEqual(panel.panel?.isVisible, false)
                XCTAssertFalse(panel.isWaiting)
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
                XCTAssertNil(held, "what the buttons did")
                XCTAssertNil(content, "the view with the name and the icon")
            }
        }
    }

    /// A real click, which takes away the very view it is in the middle of.
    @MainActor
    func testAClickCanHideThePanelItIsOn() throws {
        for (question, x, expected) in [(CallQuestion.record, 275.0, "yes"), (.record, 200, "no"), (.ending, 275, "yes"), (.ending, 170, "no")] {
            let panel = CallRecordPanel()
            var clicked: [String] = []
            panel.show(
                "com.example.not-installed", question,
                onNo: { clicked.append("no"); panel.hide() }, onYes: { clicked.append("yes"); panel.hide() })
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let window = try XCTUnwrap(panel.panel)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 27), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)))
                RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            }
            XCTAssertEqual(clicked, [expected], "\(question)")
            XCTAssertNil(window.contentView)
            panel.hide()
        }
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
