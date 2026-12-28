import Foundation

// Pure Foundation policies for alo's tactile camera instrument:
//   - Cyclable Auto Scene Modes (auto-detected + manual override)
//   - Multi-state Pure Porcelain shutter representation
//   - CoreHaptics cue specifications (hardware-independent timing/intensity envelopes)
//   - Conflict-free viewfinder gesture grammar (film-roll swipe, center rotation ring,
//     left-edge film strength slide, physical privacy curtain, shutter multi-axis flicks)
//   - Dual-mode Horizon & Flat-Lay level math with dead-level hysteresis
//   - RAM-only Pre-Roll + Post-Roll Multi-Version Moment Stack selection
//
// Strictly Foundation-only. Privacy Lock and Ghost Mode fail closed everywhere.

// MARK: - Auto & Cyclable Scene Modes

/// The shooting mode chosen by the user: `.auto` lets alo detect the scene and show a quiet badge;
/// tapping or cycling manually steps through every mode in order.
public enum YapCameraSceneMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case auto
    case photo
    case portrait
    case night
    case macro
    case page

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .auto: return "Auto"
        case .photo: return "Photo"
        case .portrait: return "Portrait"
        case .night: return "Night"
        case .macro: return "Macro"
        case .page: return "Page"
        }
    }

    public var shortCode: String {
        switch self {
        case .auto: return "AUTO"
        case .photo: return "PHOTO"
        case .portrait: return "PORTRAIT"
        case .night: return "NIGHT"
        case .macro: return "MACRO"
        case .page: return "PAGE"
        }
    }

    public var symbolName: String {
        switch self {
        case .auto: return "sparkles"
        case .photo: return "camera.aperture"
        case .portrait: return "person.crop.circle"
        case .night: return "moon.stars.fill"
        case .macro: return "camera.macro"
        case .page: return "doc.viewfinder"
        }
    }

    /// Steps to the next mode (`Auto → Photo → Portrait → Night → Macro → Page → Auto`).
    public var next: YapCameraSceneMode {
        let all = Self.allCases
        guard let index = all.firstIndex(of: self) else { return .auto }
        return all[(index + 1) % all.count]
    }

    /// Maps into the underlying `YapCameraByHand.Mode` for page/photo compatibility.
    public var byHandMode: YapCameraByHand.Mode {
        switch self {
        case .auto: return .auto
        case .page: return .page
        case .photo, .portrait, .night, .macro: return .photo
        }
    }
}

/// Live scene signals fed into `YapCameraSceneModePolicy` (no images, no identities).
public struct YapCameraSceneSignals: Equatable, Sendable {
    public var isPrivacyLocked: Bool
    public var hasSettledPage: Bool
    public var hasSensitivePaper: Bool
    public var isMacroFocus: Bool
    public var isDarkScene: Bool
    public var detectedFaceCount: Int
    public var isFrontCamera: Bool

    public init(
        isPrivacyLocked: Bool = true,
        hasSettledPage: Bool = false,
        hasSensitivePaper: Bool = false,
        isMacroFocus: Bool = false,
        isDarkScene: Bool = false,
        detectedFaceCount: Int = 0,
        isFrontCamera: Bool = false
    ) {
        self.isPrivacyLocked = isPrivacyLocked
        self.hasSettledPage = hasSettledPage
        self.hasSensitivePaper = hasSensitivePaper
        self.isMacroFocus = isMacroFocus
        self.isDarkScene = isDarkScene
        self.detectedFaceCount = detectedFaceCount
        self.isFrontCamera = isFrontCamera
    }
}

/// Resolved scene mode shown in the quiet HUD pill and reflected on the Pure Porcelain shutter.
public struct YapCameraResolvedScene: Equatable, Sendable {
    /// What the user selected (`.auto` or a manual lock).
    public var selected: YapCameraSceneMode
    /// What is actively driving the shutter & framing right now (never `.auto`).
    public var effective: YapCameraSceneMode
    /// Whether the effective mode was auto-detected vs manually locked.
    public var isAutoDetected: Bool
    /// Compact pill label, e.g. `"AUTO · NIGHT"`, `"AUTO"`, `"MACRO"`.
    public var pillLabel: String

    public init(selected: YapCameraSceneMode, effective: YapCameraSceneMode, isAutoDetected: Bool, pillLabel: String) {
        self.selected = selected
        self.effective = effective
        self.isAutoDetected = isAutoDetected
        self.pillLabel = pillLabel
    }
}

public enum YapCameraSceneModePolicy {
    /// Resolves the active scene mode. Fails closed under Privacy Lock.
    public static func resolve(selected: YapCameraSceneMode, signals: YapCameraSceneSignals) -> YapCameraResolvedScene {
        guard !signals.isPrivacyLocked else {
            return YapCameraResolvedScene(selected: .auto, effective: .photo, isAutoDetected: true, pillLabel: "LOCKED")
        }
        if selected != .auto {
            return YapCameraResolvedScene(
                selected: selected,
                effective: selected,
                isAutoDetected: false,
                pillLabel: selected.shortCode
            )
        }
        let detected: YapCameraSceneMode
        if signals.hasSettledPage || signals.hasSensitivePaper {
            detected = .page
        } else if signals.isMacroFocus {
            detected = .macro
        } else if signals.isDarkScene {
            detected = .night
        } else if signals.detectedFaceCount > 0 || signals.isFrontCamera {
            detected = .portrait
        } else {
            detected = .photo
        }
        let label = detected == .photo ? "AUTO" : "AUTO · \(detected.shortCode)"
        return YapCameraResolvedScene(selected: .auto, effective: detected, isAutoDetected: true, pillLabel: label)
    }
}

// MARK: - Multi-State Pure Porcelain Shutter

/// Expressive physical states of alo's Pure Porcelain shutter button.
public enum YapCameraShutterVisualState: Equatable, Sendable {
    /// Ready for a standard or Honest Sensor (`Natural`) photograph.
    case ready(isNatural: Bool)
    /// Soft portrait iris ring when a face or Portrait mode is active.
    case portrait
    /// Recessed night/long-exposure shutter with optional progress (`0...1`).
    case night(progress: Double?)
    /// Concentric macro focal ring when close focus or Macro mode is active.
    case macro
    /// Crisp folded-sheet glyph for Page / Document capture.
    case page
    /// Physical Privacy Curtain / sensitive paper vault lock (closed lock + double latch).
    case privateVault
    /// Ghost Mode nearby — silent hollow hairline ring.
    case ghostSilent
    /// Burst / Multi-Moment Stack armed (3 machined rim notches + stack depth).
    case burstArmed(count: Int)
    /// Pre-roll ring buffer live with buffered moment depth (`1...3`).
    case preRollReady(depth: Int)
    /// Active video clip recording (red stop square + progress arc; vertical pill when hands-free).
    case recording(isHandsFree: Bool)
    /// Shutter flattened inward while photo develops locally.
    case developing
    /// Brief porcelain completion flash after local save.
    case complete

    /// Resolves the physical shutter appearance from camera state. Privacy Lock and Vault always win.
    public static func resolve(
        baseShape: YapCameraShutterShape,
        scene: YapCameraSceneMode,
        isNatural: Bool,
        isPrivacyLocked: Bool,
        isPrivacyCurtainArmed: Bool,
        isRecording: Bool,
        isHandsFree: Bool,
        isDeveloping: Bool,
        isJustSaved: Bool,
        longExposureProgress: Double?,
        burstCount: Int,
        preRollDepth: Int
    ) -> YapCameraShutterVisualState {
        if isPrivacyLocked || isPrivacyCurtainArmed || baseShape == .closedLock {
            return .privateVault
        }
        if isRecording {
            return .recording(isHandsFree: isHandsFree)
        }
        if let progress = longExposureProgress {
            return .night(progress: min(1, max(0, progress)))
        }
        if isDeveloping {
            return .developing
        }
        if isJustSaved {
            return .complete
        }
        if baseShape == .hollow {
            return .ghostSilent
        }
        if baseShape == .sheet || scene == .page {
            return .page
        }
        if burstCount > 1 {
            return .burstArmed(count: min(5, burstCount))
        }
        switch scene {
        case .portrait: return .portrait
        case .night: return .night(progress: nil)
        case .macro: return .macro
        case .page: return .page
        case .auto, .photo:
            if preRollDepth > 0 { return .preRollReady(depth: min(3, preRollDepth)) }
            return .ready(isNatural: isNatural)
        }
    }
}

// MARK: - CoreHaptics Choreography Specifications

/// Hardware-independent haptic event primitive mapped directly onto `CHHapticEvent` in the app.
public struct YapCameraHapticPulse: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        case transient
        case continuous
    }

    public let kind: Kind
    /// Start time in milliseconds relative to cue trigger.
    public let timeMs: Double
    /// Duration in milliseconds (`0` for transient events).
    public let durationMs: Double
    /// Normalized intensity (`0...1`).
    public let intensity: Double
    /// Normalized sharpness (`0...1`).
    public let sharpness: Double

    public init(kind: Kind, timeMs: Double, durationMs: Double = 0, intensity: Double, sharpness: Double) {
        self.kind = kind
        self.timeMs = max(0, timeMs)
        self.durationMs = max(0, durationMs)
        self.intensity = min(1, max(0, intensity))
        self.sharpness = min(1, max(0, sharpness))
    }
}

/// Named mechanical & optical tactile cues for alo Camera.
public enum YapCameraHapticCue: Equatable, Sendable {
    /// Spring-loaded half-press detent settling under the fingertip.
    case halfPressDetent
    /// Dual-impulse focal-plane shutter release (curtain snap + body settle + decay tail).
    case shutterRelease
    /// Crisp optical lens-barrel click at semantic zoom stops (`0.5× / 1× / 2× / 5×`).
    case lensBarrelClick
    /// Magnetic pull-and-click snap when crossing `0.0°` level or flat-lay alignment.
    case horizonMagneticSnap
    /// 3-click mechanical film-roll advance ratchet.
    case filmAdvanceRatchet
    /// Knurled manual focus barrel micro-tick scaled by focus confidence (`0...1`).
    case focusRingTick(confidence: Double)
    /// Soft continuous buzz at macro (`0.0`) or infinity (`1.0`) mechanical end-stop.
    case focusRingLimit
    /// Deliberate two-impulse vault latch for Physical Privacy Curtain / locked capture.
    case vaultDoubleLatch
    /// Subtle rhythmic heartbeat during long-exposure accumulation.
    case longExposureHeartbeat
    /// 4-tap rising ripple when scrubbing or capturing a Pre-Roll Moment Stack.
    case preRollMomentRipple
    /// Tactile detent when cycling Auto Scene Modes or shutter flick actions.
    case modeCycleDetent
    /// Soft rising double-click when video recording starts.
    case videoRecordStart
    /// Muted descending click when video recording stops.
    case videoRecordStop

    /// Exact pulse choreography for `CHHapticPattern` synthesis.
    public var pulses: [YapCameraHapticPulse] {
        switch self {
        case .halfPressDetent:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.34, sharpness: 0.82),
                .init(kind: .continuous, timeMs: 4, durationMs: 32, intensity: 0.12, sharpness: 0.35),
                .init(kind: .transient, timeMs: 42, intensity: 0.18, sharpness: 0.65)
            ]
        case .shutterRelease:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.68, sharpness: 0.94),
                .init(kind: .transient, timeMs: 44, intensity: 0.44, sharpness: 0.70),
                .init(kind: .continuous, timeMs: 48, durationMs: 85, intensity: 0.14, sharpness: 0.25)
            ]
        case .lensBarrelClick:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.28, sharpness: 0.88)
            ]
        case .horizonMagneticSnap:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.14, sharpness: 0.48),
                .init(kind: .continuous, timeMs: 6, durationMs: 26, intensity: 0.20, sharpness: 0.62),
                .init(kind: .transient, timeMs: 34, intensity: 0.22, sharpness: 0.82)
            ]
        case .filmAdvanceRatchet:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.18, sharpness: 0.75),
                .init(kind: .transient, timeMs: 29, intensity: 0.24, sharpness: 0.84),
                .init(kind: .transient, timeMs: 58, intensity: 0.15, sharpness: 0.68),
                .init(kind: .continuous, timeMs: 62, durationMs: 70, intensity: 0.05, sharpness: 0.25)
            ]
        case .focusRingTick(let confidence):
            let clamped = min(1, max(0, confidence))
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.12 + 0.14 * clamped, sharpness: 0.90)
            ]
        case .focusRingLimit:
            return [
                .init(kind: .continuous, timeMs: 0, durationMs: 26, intensity: 0.16, sharpness: 0.55)
            ]
        case .vaultDoubleLatch:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.34, sharpness: 0.74),
                .init(kind: .transient, timeMs: 74, intensity: 0.42, sharpness: 0.86),
                .init(kind: .continuous, timeMs: 82, durationMs: 140, intensity: 0.09, sharpness: 0.22)
            ]
        case .longExposureHeartbeat:
            return [
                .init(kind: .continuous, timeMs: 0, durationMs: 90, intensity: 0.14, sharpness: 0.42),
                .init(kind: .transient, timeMs: 45, intensity: 0.16, sharpness: 0.55)
            ]
        case .preRollMomentRipple:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.12, sharpness: 0.38),
                .init(kind: .transient, timeMs: 52, intensity: 0.18, sharpness: 0.54),
                .init(kind: .transient, timeMs: 108, intensity: 0.24, sharpness: 0.72),
                .init(kind: .transient, timeMs: 168, intensity: 0.15, sharpness: 0.80)
            ]
        case .modeCycleDetent:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.26, sharpness: 0.78)
            ]
        case .videoRecordStart:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.36, sharpness: 0.72),
                .init(kind: .transient, timeMs: 55, intensity: 0.52, sharpness: 0.88)
            ]
        case .videoRecordStop:
            return [
                .init(kind: .transient, timeMs: 0, intensity: 0.42, sharpness: 0.58),
                .init(kind: .transient, timeMs: 48, intensity: 0.22, sharpness: 0.36)
            ]
        }
    }
}

// MARK: - Conflict-Free Viewfinder Gesture Grammar

/// Pure classifier for alo's tactile viewfinder and shutter gestures.
public enum YapViewfinderGestureGrammar {
    /// Minimum horizontal travel (pt) to commit a Film-Stock Roll swipe.
    public static let filmSwipeThreshold: Double = 18
    /// Detent pitch (pt) per film stock during live horizontal scrub.
    public static let filmDetentSpacing: Double = 44
    /// Horizontal distance from the left edge (pt) for Film Intensity vertical scrub
    /// (leaves 0...14 pt clear of iOS system edge swipe).
    public static let leftEdgeMinX: Double = 14
    public static let leftEdgeMaxX: Double = 64
    /// Angular deadzone (degrees) before engaging the center knurled rotation ring.
    public static let ringDeadzoneDegrees: Double = 6
    /// Angular velocity threshold (deg/s) below which precision gearing applies.
    public static let ringPrecisionSpeedDegreesPerSec: Double = 30
    /// Horizontal shutter flick threshold (pt) for Privacy Curtain (left) or Burst Arm (right).
    public static let shutterHorizontalFlickThreshold: Double = 34
    /// Two-finger downward swipe threshold (pt) for Physical Privacy Curtain.
    public static let privacyCurtainDownThreshold: Double = 48

    public enum SingleFingerRoute: Equatable, Sendable {
        case undecided
        case filmRollSwipe
        case leftEdgeFilmStrength
        case verticalExposure
    }

    public enum ShutterAxisAction: Equatable, Sendable {
        case none
        case lockHandsFreeVideo
        case togglePrivacyCurtain
        case toggleBurstArm
    }

    /// Classifies an immediate single-finger drag (before the 0.35s hold threshold).
    public static func classifySingleFingerDrag(
        startX: Double,
        dx: Double,
        dy: Double,
        hasActiveFilm: Bool
    ) -> SingleFingerRoute {
        let absX = abs(dx), absY = abs(dy)
        guard hypot(absX, absY) >= 12 else { return .undecided }
        if absX >= filmSwipeThreshold && absX > absY * 1.45 {
            return .filmRollSwipe
        }
        if absY > absX * 1.4 {
            if hasActiveFilm && startX >= leftEdgeMinX && startX <= leftEdgeMaxX {
                return .leftEdgeFilmStrength
            }
            return .verticalExposure
        }
        return .undecided
    }

    /// Maps horizontal drag distance + optional predicted velocity to stock index delta and wipe progress (`0...1`).
    public static func filmRollStep(dx: Double, predictedEndDx: Double) -> (delta: Int, progress: Double) {
        let rawSteps = dx / filmDetentSpacing
        let progress = min(1, abs(rawSteps).truncatingRemainder(dividingBy: 1))
        let direct = Int(rawSteps.rounded(.towardZero))
        if direct != 0 {
            return (-direct, progress)
        }
        let velocityDelta = predictedEndDx - dx
        if abs(velocityDelta) >= 85 && abs(dx) >= filmSwipeThreshold {
            return (dx > 0 ? -1 : 1, 1)
        }
        return (0, progress)
    }

    /// Computes a velocity-geared delta in `0...1` for the Not Boring Camera-style center rotation ring.
    /// Slow rotation (`< 30°/s`) drops into micro-precision gearing (0.45×) so critical focus snaps cleanly.
    public static func ringDelta(
        deltaDegrees: Double,
        angularVelocityDegreesPerSec: Double,
        fullTravelDegrees: Double = 220
    ) -> Double {
        guard fullTravelDegrees > 0, deltaDegrees.isFinite else { return 0 }
        let speed = abs(angularVelocityDegreesPerSec)
        let gain: Double = speed < ringPrecisionSpeedDegreesPerSec ? 0.45 : 1.0
        return (deltaDegrees * gain) / fullTravelDegrees
    }

    /// Returns true if a two-finger gesture should engage the center rotary ring instead of pinch-zoom.
    public static func isTwoFingerRotation(rotationDegrees: Double, pinchScale: Double) -> Bool {
        abs(rotationDegrees) >= ringDeadzoneDegrees && abs(pinchScale - 1.0) < 0.08
    }

    /// Returns true if a two-finger downward drag should pull the Physical Privacy Curtain.
    public static func isTwoFingerPrivacyCurtain(dx: Double, dy: Double, pinchScale: Double) -> Bool {
        dy >= privacyCurtainDownThreshold && abs(dx) < 36 && abs(pinchScale - 1.0) < 0.14
    }

    /// Classifies a directional drag starting on the Pure Porcelain shutter button.
    public static func classifyShutterAxis(dx: Double, dy: Double, isRecording: Bool) -> ShutterAxisAction {
        let up = -dy
        if isRecording && up >= 28 {
            return .lockHandsFreeVideo
        }
        if !isRecording && abs(dx) >= shutterHorizontalFlickThreshold && abs(dx) > abs(dy) * 1.4 {
            return dx < 0 ? .togglePrivacyCurtain : .toggleBurstArm
        }
        return .none
    }

    /// Maps vertical left-edge translation (up = stronger, down = whisper) to film intensity `0.25...1.0`.
    public static func filmStrength(from start: Double, verticalTranslation dy: Double) -> Double {
        let delta = -dy / 220.0
        return min(1.0, max(0.25, start + delta))
    }
}

// MARK: - Dual-Mode Horizon & Flat-Lay Level Policy

/// Evaluates device gravity into either a subtle Horizon hairline (`±3.5°`) or Flat-Lay twin crosshairs.
public struct YapHorizonLevelState: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case hidden
        case horizon
        case flatLay
    }

    public var mode: Mode
    public var rollDegrees: Double
    /// Normalized offset in `-1...1` for flat-lay overhead target alignment.
    public var flatOffsetX: Double
    public var flatOffsetY: Double
    public var isLevel: Bool
    /// True on the exact transition frame into dead-level alignment (triggers magnetic snap haptic).
    public var didSnapLevel: Bool

    public static let hidden = YapHorizonLevelState(
        mode: .hidden, rollDegrees: 0, flatOffsetX: 0, flatOffsetY: 0, isLevel: false, didSnapLevel: false
    )

    /// What of it can be seen: a hand is never still, and a line that moves by less than a point is the same line.
    /// Level, it does not move at all.
    public var drawn: YapHorizonLevelState {
        func step(_ value: Double, _ size: Double) -> Double { isLevel ? 0 : (value / size).rounded() * size }
        return YapHorizonLevelState(
            mode: mode, rollDegrees: step(rollDegrees, 0.25), flatOffsetX: step(flatOffsetX, 0.025), flatOffsetY: step(flatOffsetY, 0.025),
            isLevel: isLevel, didSnapLevel: false
        )
    }
}

public struct YapHorizonLevelPolicy: Equatable, Sendable {
    public static let normalVisibilityDegrees: Double = 3.5
    public static let horizonSnapEnterDegrees: Double = 0.65
    public static let horizonSnapExitDegrees: Double = 1.15
    public static let flatLayGravityZThreshold: Double = 0.88
    public static let flatLaySnapEnterDegrees: Double = 1.2
    public static let flatLaySnapExitDegrees: Double = 2.0

    private var wasLevel = false

    public init() {}

    public mutating func reset() { wasLevel = false }

    /// Evaluates normalized gravity vector `(gx, gy, gz)` for level state.
    public mutating func evaluate(
        gx: Double, gy: Double, gz: Double,
        alwaysShowHorizon: Bool,
        isPrivacyLocked: Bool
    ) -> YapHorizonLevelState {
        guard !isPrivacyLocked, gx.isFinite, gy.isFinite, gz.isFinite else {
            wasLevel = false
            return .hidden
        }
        // Flat-lay overhead detection (pointing straight down at table/document/coffee or straight up).
        if abs(gz) >= Self.flatLayGravityZThreshold {
            let tiltRadians = atan2(hypot(gx, gy), abs(gz))
            let tiltDegrees = tiltRadians * 180 / .pi
            let nowLevel = wasLevel ? tiltDegrees <= Self.flatLaySnapExitDegrees : tiltDegrees <= Self.flatLaySnapEnterDegrees
            let snapped = nowLevel && !wasLevel
            wasLevel = nowLevel
            let scale = 1.0 / 0.25
            return YapHorizonLevelState(
                mode: .flatLay,
                rollDegrees: 0,
                flatOffsetX: min(1, max(-1, gx * scale)),
                flatOffsetY: min(1, max(-1, -gy * scale)),
                isLevel: nowLevel,
                didSnapLevel: snapped
            )
        }

        // Upright / landscape horizon roll relative to the nearest 90° cardinal orientation.
        let angleDeg = atan2(gx, -gy) * 180 / .pi
        var relative = angleDeg.truncatingRemainder(dividingBy: 90)
        if relative > 45 { relative -= 90 }
        if relative < -45 { relative += 90 }

        let visible = alwaysShowHorizon || abs(relative) <= Self.normalVisibilityDegrees
        guard visible else {
            wasLevel = false
            return .hidden
        }
        let nowLevel = wasLevel ? abs(relative) <= Self.horizonSnapExitDegrees : abs(relative) <= Self.horizonSnapEnterDegrees
        let snapped = nowLevel && !wasLevel
        wasLevel = nowLevel
        let clamped = min(45, max(-45, relative))
        return YapHorizonLevelState(
            mode: .horizon,
            rollDegrees: clamped,
            flatOffsetX: 0,
            flatOffsetY: 0,
            isLevel: nowLevel,
            didSnapLevel: snapped
        )
    }
}

// MARK: - RAM-Only Pre-Roll + Post-Roll Multi-Version Moment Stack

/// Policy for alo's RAM-only pre-roll (`-0.45 s`) + post-roll (`+1.0 s`) Moment Stack.
/// Always preserves the exact shutter click AND returns additional high-quality versions so
/// users can keep & browse every good frame captured around their tap.
public enum YapPreRollMomentStackPolicy {
    /// Pre-shutter RAM ring buffer duration (seconds). Never persisted while previewing.
    public static let preRollWindow: TimeInterval = 0.45
    /// Post-shutter capture window (seconds).
    public static let postRollWindow: TimeInterval = 1.0
    /// Maximum frames held in RAM before shutter click.
    public static let maxPreRollFrames = 4
    /// Maximum additional versions offered beside the primary shutter shot.
    public static let maxAlternateVersions = 3
    /// Minimum time separation (seconds) between distinct kept versions so duplicates are skipped.
    public static let minimumSpacing: TimeInterval = 0.14

    public struct Candidate: Equatable, Sendable {
        public let id: UUID
        /// Offset in seconds relative to shutter tap (`< 0` = pre-roll, `0` = shutter, `> 0` = post-roll).
        public let offset: TimeInterval
        /// Composite sharpness + face-openness quality score (`0...1`).
        public let quality: Double
        /// Number of faces seen in this frame (`0` for non-portrait scenes).
        public let faceCount: Int
        /// Whether laughter occurred near the shutter tap.
        public let hasLaughter: Bool

        public init(id: UUID = UUID(), offset: TimeInterval, quality: Double, faceCount: Int = 0, hasLaughter: Bool = false) {
            self.id = id
            self.offset = offset
            self.quality = min(1, max(0, quality))
            self.faceCount = max(0, faceCount)
            self.hasLaughter = hasLaughter
        }
    }

    /// Whether the RAM ring buffer is permitted to hold preview frames right now.
    /// Fails closed under Privacy Lock, Ghost Mode, or locked/private paper capture.
    public static func mayBufferInRAM(isPrivacyLocked: Bool, isGhostNearby: Bool, isPrivateShutter: Bool) -> Bool {
        !isPrivacyLocked && !isGhostNearby && !isPrivateShutter
    }

    /// Prunes a RAM pre-roll buffer to stay strictly inside `preRollWindow` and `maxPreRollFrames`.
    public static func prunePreRoll<T>(
        _ items: [(timestamp: TimeInterval, value: T)],
        now: TimeInterval,
        mayBuffer: Bool
    ) -> [(timestamp: TimeInterval, value: T)] {
        guard mayBuffer else { return [] }
        let cutoff = now - preRollWindow
        let fresh = items.filter { $0.timestamp >= cutoff && $0.timestamp <= now }
        if fresh.count <= maxPreRollFrames { return fresh }
        return Array(fresh.suffix(maxPreRollFrames))
    }

    /// Selects up to `maxAlternateVersions` distinct good alternate frames to store alongside the
    /// exact shutter click. Returns empty when locked or when no alternate clears the quality bar.
    public static func selectAlternates(
        primaryQuality: Double,
        primaryFaceCount: Int,
        candidates: [Candidate],
        isPrivacyLocked: Bool,
        isGhostNearby: Bool
    ) -> [Candidate] {
        guard !isPrivacyLocked, !isGhostNearby else { return [] }
        let eligible = candidates.filter { candidate in
            guard candidate.offset >= -preRollWindow, candidate.offset <= postRollWindow else { return false }
            guard abs(candidate.offset) >= minimumSpacing * 0.5 else { return false }
            if primaryFaceCount > 0 && candidate.faceCount < primaryFaceCount { return false }
            let boost = candidate.hasLaughter ? 0.08 : 0.0
            return (candidate.quality + boost) >= max(0.35, primaryQuality - 0.08)
        }
        let ranked = eligible.sorted { lhs, rhs in
            let lScore = lhs.quality + (lhs.hasLaughter ? 0.08 : 0)
            let rScore = rhs.quality + (rhs.hasLaughter ? 0.08 : 0)
            if abs(lScore - rScore) > 0.001 { return lScore > rScore }
            return abs(lhs.offset) < abs(rhs.offset)
        }
        var chosen: [Candidate] = []
        for candidate in ranked {
            guard chosen.count < maxAlternateVersions else { break }
            let tooClose = chosen.contains { abs($0.offset - candidate.offset) < minimumSpacing }
            if !tooClose { chosen.append(candidate) }
        }
        return chosen.sorted { $0.offset < $1.offset }
    }
}
