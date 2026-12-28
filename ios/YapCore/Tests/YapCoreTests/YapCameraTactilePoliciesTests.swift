import Foundation
import XCTest
@testable import YapCore

final class YapCameraTactilePoliciesTests: XCTestCase {
    func testAutoSceneModeDetectionAndManualCycling() {
        // Privacy Lock always fails closed.
        let locked = YapCameraSceneModePolicy.resolve(
            selected: .night,
            signals: YapCameraSceneSignals(isPrivacyLocked: true, isDarkScene: true)
        )
        XCTAssertEqual(locked.effective, .photo)
        XCTAssertEqual(locked.pillLabel, "LOCKED")

        // Auto detection priority: Page > Macro > Night > Portrait > Photo.
        let page = YapCameraSceneModePolicy.resolve(
            selected: .auto,
            signals: YapCameraSceneSignals(isPrivacyLocked: false, hasSettledPage: true, isMacroFocus: true, isDarkScene: true, detectedFaceCount: 2)
        )
        XCTAssertEqual(page.effective, .page)
        XCTAssertEqual(page.pillLabel, "AUTO · PAGE")

        let macro = YapCameraSceneModePolicy.resolve(
            selected: .auto,
            signals: YapCameraSceneSignals(isPrivacyLocked: false, isMacroFocus: true, isDarkScene: true)
        )
        XCTAssertEqual(macro.effective, .macro)
        XCTAssertEqual(macro.pillLabel, "AUTO · MACRO")

        let night = YapCameraSceneModePolicy.resolve(
            selected: .auto,
            signals: YapCameraSceneSignals(isPrivacyLocked: false, isDarkScene: true, detectedFaceCount: 1)
        )
        XCTAssertEqual(night.effective, .night)
        XCTAssertEqual(night.pillLabel, "AUTO · NIGHT")

        let portrait = YapCameraSceneModePolicy.resolve(
            selected: .auto,
            signals: YapCameraSceneSignals(isPrivacyLocked: false, detectedFaceCount: 1)
        )
        XCTAssertEqual(portrait.effective, .portrait)
        XCTAssertEqual(portrait.pillLabel, "AUTO · PORTRAIT")

        // Manual override cycles cleanly through all 6 modes and back to Auto.
        var mode = YapCameraSceneMode.auto
        var visited: [YapCameraSceneMode] = []
        for _ in 0..<YapCameraSceneMode.allCases.count {
            visited.append(mode)
            mode = mode.next
        }
        XCTAssertEqual(visited, [.auto, .photo, .portrait, .night, .macro, .page])
        XCTAssertEqual(mode, .auto)
    }

    func testShutterVisualStatePriorities() {
        // Privacy Curtain / Lock always wins over recording or burst.
        let vault = YapCameraShutterVisualState.resolve(
            baseShape: .circle, scene: .portrait, isNatural: true,
            isPrivacyLocked: false, isPrivacyCurtainArmed: true,
            isRecording: true, isHandsFree: true, isDeveloping: false, isJustSaved: false,
            longExposureProgress: nil, burstCount: 3, preRollDepth: 3
        )
        XCTAssertEqual(vault, .privateVault)

        let natural = YapCameraShutterVisualState.resolve(
            baseShape: .circle, scene: .auto, isNatural: true,
            isPrivacyLocked: false, isPrivacyCurtainArmed: false,
            isRecording: false, isHandsFree: false, isDeveloping: false, isJustSaved: false,
            longExposureProgress: nil, burstCount: 1, preRollDepth: 0
        )
        XCTAssertEqual(natural, .ready(isNatural: true))

        let nightProgress = YapCameraShutterVisualState.resolve(
            baseShape: .circle, scene: .night, isNatural: true,
            isPrivacyLocked: false, isPrivacyCurtainArmed: false,
            isRecording: false, isHandsFree: false, isDeveloping: false, isJustSaved: false,
            longExposureProgress: 0.42, burstCount: 1, preRollDepth: 2
        )
        XCTAssertEqual(nightProgress, .night(progress: 0.42))

        let burst = YapCameraShutterVisualState.resolve(
            baseShape: .circle, scene: .photo, isNatural: true,
            isPrivacyLocked: false, isPrivacyCurtainArmed: false,
            isRecording: false, isHandsFree: false, isDeveloping: false, isJustSaved: false,
            longExposureProgress: nil, burstCount: 3, preRollDepth: 2
        )
        XCTAssertEqual(burst, .burstArmed(count: 3))
    }

    func testCoreHapticsCueChoreographiesAreBoundedAndValid() {
        let cues: [YapCameraHapticCue] = [
            .halfPressDetent, .shutterRelease, .lensBarrelClick, .horizonMagneticSnap,
            .filmAdvanceRatchet, .focusRingTick(confidence: 0.8), .focusRingLimit,
            .vaultDoubleLatch, .longExposureHeartbeat, .preRollMomentRipple,
            .modeCycleDetent, .videoRecordStart, .videoRecordStop
        ]
        for cue in cues {
            XCTAssertFalse(cue.pulses.isEmpty)
            for pulse in cue.pulses {
                XCTAssertGreaterThanOrEqual(pulse.timeMs, 0)
                XCTAssertTrue((0...1).contains(pulse.intensity))
                XCTAssertTrue((0...1).contains(pulse.sharpness))
            }
        }
        // Shutter release must be dual-impulse focal plane.
        XCTAssertGreaterThanOrEqual(YapCameraHapticCue.shutterRelease.pulses.count, 2)
        // Film ratchet has 3 mechanical ticks + tail.
        XCTAssertEqual(YapCameraHapticCue.filmAdvanceRatchet.pulses.filter { $0.kind == .transient }.count, 3)
        // Pre-roll ripple has 4 rising taps.
        XCTAssertEqual(YapCameraHapticCue.preRollMomentRipple.pulses.count, 4)
    }

    func testConflictFreeViewfinderGestureGrammar() {
        // Horizontal swipe -> Film Roll
        XCTAssertEqual(
            YapViewfinderGestureGrammar.classifySingleFingerDrag(startX: 180, dx: -36, dy: 4, hasActiveFilm: true),
            .filmRollSwipe
        )
        // Left-edge vertical drag with active film -> Film Strength
        XCTAssertEqual(
            YapViewfinderGestureGrammar.classifySingleFingerDrag(startX: 34, dx: 2, dy: -30, hasActiveFilm: true),
            .leftEdgeFilmStrength
        )
        // Left-edge vertical drag with NO active film -> falls back to EV exposure
        XCTAssertEqual(
            YapViewfinderGestureGrammar.classifySingleFingerDrag(startX: 34, dx: 2, dy: -30, hasActiveFilm: false),
            .verticalExposure
        )
        // Center vertical drag -> EV exposure
        XCTAssertEqual(
            YapViewfinderGestureGrammar.classifySingleFingerDrag(startX: 200, dx: 2, dy: -30, hasActiveFilm: true),
            .verticalExposure
        )
        // Two-finger rotation vs pinch separation
        XCTAssertTrue(YapViewfinderGestureGrammar.isTwoFingerRotation(rotationDegrees: 10, pinchScale: 1.02))
        XCTAssertFalse(YapViewfinderGestureGrammar.isTwoFingerRotation(rotationDegrees: 10, pinchScale: 1.20))
        // Two-finger downward swipe -> Physical Privacy Curtain
        XCTAssertTrue(YapViewfinderGestureGrammar.isTwoFingerPrivacyCurtain(dx: 8, dy: 56, pinchScale: 1.03))
        XCTAssertFalse(YapViewfinderGestureGrammar.isTwoFingerPrivacyCurtain(dx: 8, dy: 20, pinchScale: 1.0))
        // Shutter horizontal flicks
        XCTAssertEqual(YapViewfinderGestureGrammar.classifyShutterAxis(dx: -42, dy: 4, isRecording: false), .togglePrivacyCurtain)
        XCTAssertEqual(YapViewfinderGestureGrammar.classifyShutterAxis(dx: 42, dy: 4, isRecording: false), .toggleBurstArm)
        XCTAssertEqual(YapViewfinderGestureGrammar.classifyShutterAxis(dx: 2, dy: -36, isRecording: true), .lockHandsFreeVideo)
        // Precision ring gearing below 30 deg/s
        let slow = YapViewfinderGestureGrammar.ringDelta(deltaDegrees: 10, angularVelocityDegreesPerSec: 15)
        let fast = YapViewfinderGestureGrammar.ringDelta(deltaDegrees: 10, angularVelocityDegreesPerSec: 90)
        XCTAssertLessThan(slow, fast)
    }

    func testHorizonAndFlatLayLevelHysteresisAndPrivacyLock() {
        var policy = YapHorizonLevelPolicy()
        // Tilted 12 deg -> hidden in normal mode
        let tilted = policy.evaluate(gx: sin(12 * .pi / 180), gy: -cos(12 * .pi / 180), gz: 0, alwaysShowHorizon: false, isPrivacyLocked: false)
        XCTAssertEqual(tilted.mode, .hidden)

        // Tilted 2 deg -> visible, not snapped yet
        let near = policy.evaluate(gx: sin(2 * .pi / 180), gy: -cos(2 * .pi / 180), gz: 0, alwaysShowHorizon: false, isPrivacyLocked: false)
        XCTAssertEqual(near.mode, .horizon)
        // A hand is never still. What moves by less than can be seen is drawn as it was, and level does not move.
        func state(_ roll: Double, level: Bool = false) -> YapHorizonLevelState {
            .init(mode: .horizon, rollDegrees: roll, flatOffsetX: 0, flatOffsetY: 0, isLevel: level, didSnapLevel: level)
        }
        XCTAssertEqual(state(2.04).drawn, state(1.95).drawn)
        XCTAssertNotEqual(state(2.04).drawn, state(2.6).drawn)
        XCTAssertEqual(state(0.4, level: true).drawn, state(-0.5, level: true).drawn)
        XCTAssertFalse(state(0.4, level: true).drawn.didSnapLevel)
        XCTAssertFalse(near.isLevel)
        XCTAssertFalse(near.didSnapLevel)

        // Dead level 0.2 deg -> snaps once
        let level = policy.evaluate(gx: sin(0.2 * .pi / 180), gy: -cos(0.2 * .pi / 180), gz: 0, alwaysShowHorizon: false, isPrivacyLocked: false)
        XCTAssertTrue(level.isLevel)
        XCTAssertTrue(level.didSnapLevel)

        // Still level -> no duplicate haptic snap
        let stillLevel = policy.evaluate(gx: sin(0.3 * .pi / 180), gy: -cos(0.3 * .pi / 180), gz: 0, alwaysShowHorizon: false, isPrivacyLocked: false)
        XCTAssertTrue(stillLevel.isLevel)
        XCTAssertFalse(stillLevel.didSnapLevel)

        // Flat-lay overhead detection
        policy.reset()
        let flat = policy.evaluate(gx: 0.005, gy: 0.005, gz: -0.999, alwaysShowHorizon: false, isPrivacyLocked: false)
        XCTAssertEqual(flat.mode, .flatLay)
        XCTAssertTrue(flat.isLevel)
        XCTAssertTrue(flat.didSnapLevel)

        // Privacy Lock fails closed
        let locked = policy.evaluate(gx: 0, gy: -1, gz: 0, alwaysShowHorizon: true, isPrivacyLocked: true)
        XCTAssertEqual(locked.mode, .hidden)
    }

    func testPreRollMomentStackPreservesMultipleGoodVersionsAndFailsClosed() {
        XCTAssertFalse(YapPreRollMomentStackPolicy.mayBufferInRAM(isPrivacyLocked: true, isGhostNearby: false, isPrivateShutter: false))
        XCTAssertFalse(YapPreRollMomentStackPolicy.mayBufferInRAM(isPrivacyLocked: false, isGhostNearby: true, isPrivateShutter: false))
        XCTAssertFalse(YapPreRollMomentStackPolicy.mayBufferInRAM(isPrivacyLocked: false, isGhostNearby: false, isPrivateShutter: true))
        XCTAssertTrue(YapPreRollMomentStackPolicy.mayBufferInRAM(isPrivacyLocked: false, isGhostNearby: false, isPrivateShutter: false))

        let pruned = YapPreRollMomentStackPolicy.prunePreRoll(
            [(9.2, "stale"), (9.6, "a"), (9.75, "b"), (9.9, "c")],
            now: 10.0,
            mayBuffer: true
        )
        XCTAssertEqual(pruned.map(\.value), ["a", "b", "c"])
        XCTAssertTrue(YapPreRollMomentStackPolicy.prunePreRoll([(9.9, "c")], now: 10.0, mayBuffer: false).isEmpty)

        let candidates: [YapPreRollMomentStackPolicy.Candidate] = [
            .init(offset: -0.35, quality: 0.86, faceCount: 2),
            .init(offset: -0.18, quality: 0.78, faceCount: 2),
            .init(offset: 0.25, quality: 0.91, faceCount: 2, hasLaughter: true),
            .init(offset: 0.30, quality: 0.88, faceCount: 2), // too close to 0.25
            .init(offset: 0.60, quality: 0.95, faceCount: 1)  // dropped a face
        ]
        let chosen = YapPreRollMomentStackPolicy.selectAlternates(
            primaryQuality: 0.72,
            primaryFaceCount: 2,
            candidates: candidates,
            isPrivacyLocked: false,
            isGhostNearby: false
        )
        XCTAssertEqual(chosen.map(\.offset), [-0.35, -0.18, 0.25])
        XCTAssertTrue(YapPreRollMomentStackPolicy.selectAlternates(
            primaryQuality: 0.72, primaryFaceCount: 2, candidates: candidates, isPrivacyLocked: true, isGhostNearby: false
        ).isEmpty)
        XCTAssertTrue(YapPreRollMomentStackPolicy.selectAlternates(
            primaryQuality: 0.72, primaryFaceCount: 2, candidates: candidates, isPrivacyLocked: false, isGhostNearby: true
        ).isEmpty)
    }
}
