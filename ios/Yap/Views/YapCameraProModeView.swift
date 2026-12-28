import CoreHaptics
import CoreMotion
import SwiftUI
import YapCore

// MARK: - CoreHaptics Tactile Engine (App Target Only)

/// Shared CoreHaptics engine delivering alo's physical camera signatures (focal-plane dual impulse,
/// spring half-press detent, film-roll ratchet, knurled focus ring ticks, magnetic 0.0° horizon snap,
/// vault double-latch, long-exposure heartbeat, and pre-roll moment ripple).
/// Automatically falls back cleanly when hardware lacks CoreHaptics or under Low Power Mode.
@MainActor
final class YapCameraHapticsEngine {
    static let shared = YapCameraHapticsEngine()

    private var engine: CHHapticEngine?
    private var isStarted = false
    private let supportsHaptics: Bool

    private init() {
        supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    }

    func prepare() {
        YapHaptics.cameraCueHandler = { [weak self] cue, enabled in
            self?.play(cue, enabled: enabled)
        }
        guard supportsHaptics, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        ensureEngine()
    }

    /// Plays a CoreHaptics pattern directly if supported and not in Low Power Mode; returns `false` when caller should fall back.
    @discardableResult
    func playIfSupported(_ cue: YapCameraHapticCue, enabled: Bool = true) -> Bool {
        guard enabled, supportsHaptics, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return false }
        ensureEngine()
        guard let engine else { return false }
        do {
            if !isStarted {
                try engine.start()
                isStarted = true
            }
            let events: [CHHapticEvent] = cue.pulses.map { pulse in
                let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(pulse.intensity))
                let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(pulse.sharpness))
                let time = pulse.timeMs / 1000.0
                switch pulse.kind {
                case .transient:
                    return CHHapticEvent(eventType: .hapticTransient, parameters: [intensity, sharpness], relativeTime: time)
                case .continuous:
                    return CHHapticEvent(
                        eventType: .hapticContinuous,
                        parameters: [intensity, sharpness],
                        relativeTime: time,
                        duration: max(0.012, pulse.durationMs / 1000.0)
                    )
                }
            }
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            isStarted = false
            return false
        }
    }

    func play(_ cue: YapCameraHapticCue, enabled: Bool = true) {
        guard enabled else { return }
        if playIfSupported(cue, enabled: enabled) { return }
        let (style, intensity): (UIImpactFeedbackGenerator.FeedbackStyle, CGFloat) = switch cue {
        case .halfPressDetent: (.light, 0.55)
        case .shutterRelease: (.rigid, 0.85)
        case .lensBarrelClick: (.light, 0.50)
        case .horizonMagneticSnap: (.rigid, 0.45)
        case .filmAdvanceRatchet: (.light, 0.65)
        case .focusRingTick(let c): (.light, CGFloat(0.28 + 0.32 * min(1, max(0, c))))
        case .focusRingLimit: (.soft, 0.60)
        case .vaultDoubleLatch: (.medium, 0.78)
        case .longExposureHeartbeat: (.soft, 0.40)
        case .preRollMomentRipple: (.light, 0.60)
        case .modeCycleDetent: (.light, 0.55)
        case .videoRecordStart: (.medium, 0.80)
        case .videoRecordStop: (.soft, 0.65)
        }
        UIImpactFeedbackGenerator(style: style).impactOccurred(intensity: intensity)
    }

    private func ensureEngine() {
        if engine != nil { return }
        guard let created = try? CHHapticEngine() else { return }
        created.isAutoShutdownEnabled = true
        created.playsHapticsOnly = true
        created.stoppedHandler = { [weak self] _ in
            Task { @MainActor in self?.isStarted = false }
        }
        created.resetHandler = { [weak self] in
            Task { @MainActor in
                self?.isStarted = false
                try? self?.engine?.start()
                self?.isStarted = true
            }
        }
        engine = created
    }
}

// MARK: - Pro Mode Parameter Model

/// The four manual optical instruments in alo Camera Pro Mode.
enum YapCameraProParam: String, CaseIterable, Identifiable {
    case ss = "SS"
    case iso = "ISO"
    case wb = "WB"
    case mf = "MF"

    var id: String { rawValue }

    var accessibilityTitle: String {
        switch self {
        case .ss: return "Shutter Speed"
        case .iso: return "ISO Sensitivity"
        case .wb: return "White Balance"
        case .mf: return "Manual Focus"
        }
    }
}

/// Curated optical stop tables for Pro Mode manual dials.
enum YapCameraProDial {
    struct ShutterStop: Equatable {
        let label: String
        let seconds: Double?
    }

    struct AngleStop: Equatable {
        let label: String
        let degrees: Double
        /// Effective shutter speed for a given frame rate (e.g. 180° at 24fps = 1/48s).
        func seconds(fps: Double = 24) -> Double {
            (degrees / 360.0) / max(1, fps)
        }
    }

    struct ISOStop: Equatable {
        let label: String
        let value: Double?
    }

    struct KelvinStop: Equatable {
        let label: String
        let kelvin: Double?
    }

    static let shutterStops: [ShutterStop] = [
        .init(label: "AUTO", seconds: nil),
        .init(label: "1/30", seconds: 1.0 / 30.0),
        .init(label: "1/60", seconds: 1.0 / 60.0),
        .init(label: "1/125", seconds: 1.0 / 125.0),
        .init(label: "1/250", seconds: 1.0 / 250.0),
        .init(label: "1/500", seconds: 1.0 / 500.0),
        .init(label: "1/1000", seconds: 1.0 / 1000.0),
        .init(label: "1/2000", seconds: 1.0 / 2000.0),
        .init(label: "1/4000", seconds: 1.0 / 4000.0)
    ]

    static let cinemaAngles: [AngleStop] = [
        .init(label: "90°", degrees: 90),
        .init(label: "144°", degrees: 144),
        .init(label: "180°", degrees: 180),
        .init(label: "270°", degrees: 270),
        .init(label: "360°", degrees: 360)
    ]

    static let isoStops: [ISOStop] = [
        .init(label: "AUTO", value: nil),
        .init(label: "50", value: 50),
        .init(label: "100", value: 100),
        .init(label: "200", value: 200),
        .init(label: "400", value: 400),
        .init(label: "800", value: 800),
        .init(label: "1600", value: 1600),
        .init(label: "3200", value: 3200)
    ]

    static let kelvinStops: [KelvinStop] = [
        .init(label: "AUTO", kelvin: nil),
        .init(label: "2800K", kelvin: 2800),
        .init(label: "3200K", kelvin: 3200),
        .init(label: "4000K", kelvin: 4000),
        .init(label: "4800K", kelvin: 4800),
        .init(label: "5200K", kelvin: 5200),
        .init(label: "5600K", kelvin: 5600),
        .init(label: "6500K", kelvin: 6500),
        .init(label: "7500K", kelvin: 7500)
    ]

    static func focusLabel(isManual: Bool, position: Double) -> String {
        guard isManual else { return "AF" }
        if position >= 0.94 { return "∞" }
        let meters = 0.12 + pow(max(0, min(1, position)), 2.2) * 4.88
        return String(format: "%.1fm", meters)
    }
}

// MARK: - Top HUD Live Histogram

/// Compact 16-bin luminance histogram for the Pro Mode top bar, flagging highlight clipping in ember-red.
struct YapCameraProHistogram: View {
    @ObservedObject var histogram: YapCameraHistogramWatcher

    private static let fallbackBins: [Float] = [
        0.16, 0.24, 0.36, 0.48, 0.56, 0.50, 0.44, 0.40,
        0.46, 0.54, 0.62, 0.58, 0.48, 0.38, 0.28, 0.18
    ]

    var body: some View {
        let bins = histogram.isActive ? histogram.bins : Self.fallbackBins
        let peak = max(0.05, bins.max() ?? 1)
        HStack(alignment: .bottom, spacing: 1.5) {
            ForEach(0..<min(16, bins.count), id: \.self) { idx in
                let normalized = CGFloat(min(1, max(0.08, bins[idx] / peak)))
                let isClipped = idx >= 14 && bins[idx] > 0.22
                RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                    .fill(isClipped ? YapDeckInk.red : Color.white.opacity(histogram.isActive ? 0.82 : 0.42))
                    .frame(width: 2.5, height: max(3, normalized * 18))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(height: 30)
        .background(Color.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Luminance Histogram")
        .accessibilityIdentifier("camera_pro_histogram")
    }
}

// MARK: - Live Horizon & Flat-Lay Level

/// Whisper-thin horizon bar & overhead flat-lay crosshairs powered by `YapHorizonLevelPolicy`.
/// In normal mode it fades in silently within ±3.5° of level (or flat-lay overhead) and snaps at 0.0°
/// with a magnetic CoreHaptics cue; in Pro Mode it stays continuously visible. Fails closed under Privacy Lock.
@MainActor
final class YapCameraHorizonWatcher: ObservableObject {
    @Published private(set) var state: YapHorizonLevelState = .hidden

    var rollDegrees: Double { state.rollDegrees }
    var isLevel: Bool { state.isLevel }

    private let motion = CMMotionManager()
    private let reader = Reader()
    private var isRunning = false
    /// Goes up when what is under way is not to be heard of any more.
    private var generation = 0

    /// Works out the level twenty times a second, and not on the main thread, which has a finger to follow. The saved
    /// lock is read there for each of them too.
    private final class Reader: @unchecked Sendable {
        let queue: OperationQueue = {
            let queue = OperationQueue()
            queue.name = "com.yap-dictate.ios.camera.level"
            queue.qualityOfService = .utility
            queue.maxConcurrentOperationCount = 1
            return queue
        }()
        private let lock = NSLock()
        private var policy = YapHorizonLevelPolicy()
        private var shown = YapHorizonLevelState.hidden
        private var alwaysShows = false

        func setAlwaysShows(_ always: Bool) { lock.withLock { alwaysShows = always } }

        func reset() {
            lock.withLock {
                policy.reset()
                shown = .hidden
            }
        }

        /// What to draw, and whether it has just come level. `nil` when that is what is drawn already.
        func read(_ gravity: CMAcceleration) -> (state: YapHorizonLevelState, didSnap: Bool)? {
            let isLocked = !YapSharedStore.shared.isPrivacyLockConfirmedOff()
            return lock.withLock {
                let next = policy.evaluate(
                    gx: gravity.x, gy: gravity.y, gz: gravity.z, alwaysShowHorizon: alwaysShows, isPrivacyLocked: isLocked)
                guard next.didSnapLevel || next.drawn != shown else { return nil }
                shown = next.drawn
                return (shown, next.didSnapLevel)
            }
        }
    }

    func setActive(_ active: Bool, alwaysShowHorizon: Bool = false) {
        reader.setAlwaysShows(alwaysShowHorizon)
        if active { start() } else { stop() }
    }

    private func start() {
        guard !isRunning, motion.isDeviceMotionAvailable else { return }
        isRunning = true
        generation += 1
        let started = generation
        reader.reset()
        motion.deviceMotionUpdateInterval = 1.0 / 20.0
        motion.startDeviceMotionUpdates(to: reader.queue) { [weak self, reader] sample, _ in
            guard let gravity = sample?.gravity, let next = reader.read(gravity) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == started, self.isRunning else { return }
                if next.didSnap { YapHaptics.cameraCue(.horizonMagneticSnap) }
                if next.state != self.state { self.state = next.state }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        generation += 1
        motion.stopDeviceMotionUpdates()
        reader.reset()
        if state != .hidden { state = .hidden }
    }

    deinit {
        motion.stopDeviceMotionUpdates()
    }
}

struct YapCameraProHorizonLevel: View {
    @ObservedObject var watcher: YapCameraHorizonWatcher

    var body: some View {
        let level = watcher.state
        let gold = Color(red: 0.98, green: 0.78, blue: 0.30)
        Group {
            switch level.mode {
            case .hidden:
                EmptyView()
            case .horizon:
                let color = level.isLevel ? gold : Color.white.opacity(0.68)
                HStack(spacing: 32) {
                    Capsule()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: 22, height: 1)
                    Capsule()
                        .fill(color)
                        .frame(width: 44, height: level.isLevel ? 1.75 : 1.25)
                        .rotationEffect(.degrees(level.isLevel ? 0 : -level.rollDegrees))
                        .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.85), value: level.rollDegrees)
                    Capsule()
                        .fill(Color.white.opacity(0.32))
                        .frame(width: 22, height: 1)
                }
                .transition(.opacity)
            case .flatLay:
                // Twin overhead crosshairs that snap together into a single gold reticle at dead-flat 0.0°.
                let offsetX = level.isLevel ? 0 : CGFloat(level.flatOffsetX) * 28
                let offsetY = level.isLevel ? 0 : CGFloat(level.flatOffsetY) * 28
                ZStack {
                    flatCrosshair(color: Color.white.opacity(0.45), size: 22, thickness: 1)
                    flatCrosshair(color: level.isLevel ? gold : Color.white.opacity(0.88), size: 22, thickness: level.isLevel ? 1.8 : 1.2)
                        .offset(x: offsetX, y: offsetY)
                        .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.84), value: offsetX)
                        .animation(.interactiveSpring(response: 0.14, dampingFraction: 0.84), value: offsetY)
                }
                .transition(.opacity)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func flatCrosshair(color: Color, size: CGFloat, thickness: CGFloat) -> some View {
        ZStack {
            Capsule().fill(color).frame(width: size, height: thickness)
            Capsule().fill(color).frame(width: thickness, height: size)
        }
    }
}

// MARK: - Cinema Stereo Audio Level Meter

/// Live L/R segmented VU meter visible only during Pro Mode video recording with sound enabled.
/// Strictly flat/muted when Ghost Mode is active or clip audio is off.
struct YapCameraProAudioMeter: View {
    @ObservedObject var meter: YapDeckMeter
    let isMuted: Bool

    var body: some View {
        let base = isMuted ? 0.0 : min(1.0, max(0.0, meter.level))
        let leftActive = Int((base * 20).rounded())
        let rightActive = Int((max(0, base * 0.92) * 20).rounded())
        VStack(spacing: 3) {
            channelRow("L", active: leftActive)
            channelRow("R", active: rightActive)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.black.opacity(0.54), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMuted ? "Audio muted" : "Audio level meter")
        .accessibilityIdentifier("camera_pro_audio_meter")
    }

    private func channelRow(_ label: String, active: Int) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(.white.opacity(isMuted ? 0.35 : 0.62))
                .frame(width: 10)
            HStack(spacing: 2) {
                ForEach(0..<20, id: \.self) { idx in
                    let color: Color = idx >= 17 ? YapDeckInk.red
                        : (idx >= 13 ? Color(red: 0.98, green: 0.78, blue: 0.30) : Color(red: 0.34, green: 0.88, blue: 0.56))
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(idx < active ? color : Color.white.opacity(0.12))
                        .frame(height: 4)
                }
            }
        }
    }
}

// MARK: - Pro Mode Actions & Bottom Instrument Dock

struct YapCameraProActions {
    var isLockedNow: () -> Bool
    var selectShutterIndex: (Int) -> Void
    var selectCinemaAngleIndex: (Int) -> Void
    var selectISOIndex: (Int) -> Void
    var selectKelvinIndex: (Int) -> Void
    var turnManualFocus: (Double) -> Void
    var toggleManualFocus: () -> Void
    var togglePeaking: () -> Void
    var toggleZebras: () -> Void
    var toggleLoupe: () -> Void
    var cycleRatio: () -> Void
    var toggleNatural: () -> Void
}

/// Tactile 4-slot manual instrument dock (`SS · ISO · WB · MF`) with a shared precision tick wheel.
/// Switches seamlessly into Cinema 180° shutter-angle + stereo audio meter while recording.
struct YapCameraProInstrumentDock: View {
    @Binding var activeParam: YapCameraProParam
    @ObservedObject var craft: YapCameraCraft
    @ObservedObject var assist: YapCameraAssist
    /// Observed by the meter that shows it, and not here.
    let meter: YapDeckMeter
    let shutterIndex: Int
    let cinemaAngleIndex: Int
    let isoIndex: Int
    let kelvinIndex: Int
    let canFocus: Bool
    let isRecording: Bool
    let isAudioMuted: Bool
    let isPrivacyLocked: Bool
    let actions: YapCameraProActions

    @State private var dragStartIndex: Int?
    @State private var dragStartFocus: Double?
    @State private var lastTickStep: Int = -1

    var body: some View {
        VStack(spacing: 10) {
            if isRecording {
                YapCameraProAudioMeter(meter: meter, isMuted: isAudioMuted)
                    .padding(.horizontal, 28)
            } else {
                quickUtilityRow
            }

            YapCameraZoomed { dialWheel }
                .padding(.horizontal, 20)

            HStack(spacing: 8) {
                paramTile(.ss, value: shutterLabel)
                paramTile(.iso, value: YapCameraProDial.isoStops[clampedIndex(isoIndex, count: YapCameraProDial.isoStops.count)].label)
                paramTile(.wb, value: YapCameraProDial.kelvinStops[clampedIndex(kelvinIndex, count: YapCameraProDial.kelvinStops.count)].label)
                YapCameraZoomed {
                    paramTile(.mf, value: YapCameraProDial.focusLabel(isManual: assist.focus.isManual, position: assist.focus.position))
                }
            }
            .padding(.horizontal, 14)
        }
        .disabled(isPrivacyLocked)
        .opacity(isPrivacyLocked ? 0.35 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera_pro_dock")
    }

    private var shutterLabel: String {
        if isRecording {
            return YapCameraProDial.cinemaAngles[clampedIndex(cinemaAngleIndex, count: YapCameraProDial.cinemaAngles.count)].label
        }
        return YapCameraProDial.shutterStops[clampedIndex(shutterIndex, count: YapCameraProDial.shutterStops.count)].label
    }

    private var quickUtilityRow: some View {
        HStack(spacing: 6) {
            utilityChip(craft.ratio.label, symbol: "aspectratio", isOn: craft.ratio != .native, id: "camera_pro_ratio") {
                actions.cycleRatio()
            }
            utilityChip("Natural", symbol: "camera.aperture", isOn: craft.isNatural, id: "camera_pro_natural") {
                actions.toggleNatural()
            }
            utilityChip("Peak", symbol: "scope", isOn: assist.showsPeaks, id: "camera_pro_peaking") {
                actions.togglePeaking()
            }
            utilityChip("Zebra", symbol: "sun.max.trianglebadge.exclamationmark", isOn: assist.showsZebras, id: "camera_pro_zebras") {
                actions.toggleZebras()
            }
            if assist.focus.isManual {
                utilityChip("3×", symbol: "magnifyingglass", isOn: assist.usesLoupe, id: "camera_pro_loupe") {
                    actions.toggleLoupe()
                }
            }
        }
        .padding(.horizontal, 14)
    }

    private func utilityChip(_ title: String, symbol: String, isOn: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            guard !actions.isLockedNow() else { return }
            YapHaptics.light()
            action()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? Color.black : Color.white.opacity(0.84))
            .padding(.horizontal, 9)
            .frame(height: 30)
            .yapCameraTactile(in: Capsule(), isActive: isOn)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    private func paramTile(_ param: YapCameraProParam, value: String) -> some View {
        let isActive = activeParam == param
        return Button {
            guard !actions.isLockedNow() else { return }
            YapHaptics.light()
            if param == .mf && activeParam == .mf && canFocus {
                actions.toggleManualFocus()
            } else {
                activeParam = param
                if param == .mf && !assist.focus.isManual && canFocus {
                    actions.toggleManualFocus()
                }
            }
        } label: {
            VStack(spacing: 2) {
                Text(param.rawValue)
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(isActive ? Color.black.opacity(0.60) : Color.white.opacity(0.55))
                Text(value)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(isActive ? Color.black : Color.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .yapCameraTactile(in: RoundedRectangle(cornerRadius: 12, style: .continuous), isActive: isActive)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(param.accessibilityTitle)
        .accessibilityValue(value)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .accessibilityIdentifier("camera_pro_param_\(param.rawValue.lowercased())")
    }

    private var dialWheel: some View {
        let (labels, currentIdx, totalCount) = currentDialReadout()
        let activeTick = totalCount > 1
            ? Int((Double(currentIdx) / Double(totalCount - 1) * 32.0).rounded())
            : 16

        return VStack(spacing: 4) {
            HStack(spacing: 0) {
                ForEach(Array(labels.enumerated()), id: \.offset) { offset, text in
                    let isCenter = offset == 2
                    Text(text)
                        .font(.system(size: isCenter ? 11 : 10, weight: isCenter ? .bold : .medium, design: .monospaced))
                        .foregroundStyle(isCenter ? Color(red: 0.99, green: 0.98, blue: 0.95) : .white.opacity(0.45))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 0) {
                ForEach(0...32, id: \.self) { idx in
                    let isCurrent = idx == activeTick
                    let isMajor = idx % 8 == 0
                    RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                        .fill(isCurrent ? YapDeckInk.orange : Color.white.opacity(isMajor ? 0.62 : 0.24))
                        .frame(width: isCurrent ? 2.2 : 1, height: isCurrent ? 14 : (isMajor ? 9 : 5))
                    if idx < 32 { Spacer(minLength: 0) }
                }
            }
            .frame(height: 16)
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .gesture(dialDragGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activeParam.accessibilityTitle)
        .accessibilityValue(labels[2])
        .accessibilityAdjustableAction { direction in
            guard !actions.isLockedNow() else { return }
            stepDial(by: direction == .increment ? 1 : -1)
        }
        .accessibilityIdentifier("camera_pro_dial_wheel")
    }

    private var dialDragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard !actions.isLockedNow() else { return }
                let dx = Double(value.translation.width)
                switch activeParam {
                case .mf:
                    guard canFocus else { return }
                    let start = dragStartFocus ?? assist.focus.position
                    dragStartFocus = start
                    let next = max(0, min(1, start + dx / 220.0))
                    let step = Int((next * 24).rounded())
                    if step != lastTickStep {
                        lastTickStep = step
                        YapHaptics.light()
                    }
                    actions.turnManualFocus(next)
                case .ss:
                    let count = isRecording ? YapCameraProDial.cinemaAngles.count : YapCameraProDial.shutterStops.count
                    let current = isRecording ? cinemaAngleIndex : shutterIndex
                    let start = dragStartIndex ?? current
                    dragStartIndex = start
                    let delta = Int((dx / 32.0).rounded())
                    let next = clampedIndex(start + delta, count: count)
                    if next != current {
                        YapHaptics.light()
                        if isRecording { actions.selectCinemaAngleIndex(next) } else { actions.selectShutterIndex(next) }
                    }
                case .iso:
                    let start = dragStartIndex ?? isoIndex
                    dragStartIndex = start
                    let delta = Int((dx / 32.0).rounded())
                    let next = clampedIndex(start + delta, count: YapCameraProDial.isoStops.count)
                    if next != isoIndex {
                        YapHaptics.light()
                        actions.selectISOIndex(next)
                    }
                case .wb:
                    let start = dragStartIndex ?? kelvinIndex
                    dragStartIndex = start
                    let delta = Int((dx / 32.0).rounded())
                    let next = clampedIndex(start + delta, count: YapCameraProDial.kelvinStops.count)
                    if next != kelvinIndex {
                        YapHaptics.light()
                        actions.selectKelvinIndex(next)
                    }
                }
            }
            .onEnded { _ in
                dragStartIndex = nil
                dragStartFocus = nil
                lastTickStep = -1
                if activeParam == .mf { assist.restFocus() }
            }
    }

    private func stepDial(by delta: Int) {
        switch activeParam {
        case .ss:
            if isRecording {
                actions.selectCinemaAngleIndex(clampedIndex(cinemaAngleIndex + delta, count: YapCameraProDial.cinemaAngles.count))
            } else {
                actions.selectShutterIndex(clampedIndex(shutterIndex + delta, count: YapCameraProDial.shutterStops.count))
            }
        case .iso:
            actions.selectISOIndex(clampedIndex(isoIndex + delta, count: YapCameraProDial.isoStops.count))
        case .wb:
            actions.selectKelvinIndex(clampedIndex(kelvinIndex + delta, count: YapCameraProDial.kelvinStops.count))
        case .mf:
            guard canFocus else { return }
            actions.turnManualFocus(max(0, min(1, assist.focus.position + Double(delta) * 0.08)))
        }
    }

    private func currentDialReadout() -> (labels: [String], current: Int, count: Int) {
        switch activeParam {
        case .ss:
            if isRecording {
                let all = YapCameraProDial.cinemaAngles.map(\.label)
                let cur = clampedIndex(cinemaAngleIndex, count: all.count)
                return (window(of: all, around: cur), cur, all.count)
            }
            let all = YapCameraProDial.shutterStops.map(\.label)
            let cur = clampedIndex(shutterIndex, count: all.count)
            return (window(of: all, around: cur), cur, all.count)
        case .iso:
            let all = YapCameraProDial.isoStops.map(\.label)
            let cur = clampedIndex(isoIndex, count: all.count)
            return (window(of: all, around: cur), cur, all.count)
        case .wb:
            let all = YapCameraProDial.kelvinStops.map(\.label)
            let cur = clampedIndex(kelvinIndex, count: all.count)
            return (window(of: all, around: cur), cur, all.count)
        case .mf:
            let cur = Int((max(0, min(1, assist.focus.position)) * 100).rounded())
            return (["0.2m", "0.6m", YapCameraProDial.focusLabel(isManual: assist.focus.isManual, position: assist.focus.position), "2.5m", "∞"], cur, 101)
        }
    }

    private func window(of values: [String], around index: Int) -> [String] {
        (-2...2).map { offset in
            let target = index + offset
            guard target >= 0, target < values.count else { return "" }
            return values[target]
        }
    }

    private func clampedIndex(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return max(0, min(count - 1, index))
    }
}
