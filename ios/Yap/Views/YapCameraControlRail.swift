import SwiftUI
import UIKit
import YapCore

// Everything the photographer can set, one tap away while they shoot: a row of small glass keys over the deck, each
// of which says what it is set to, and over it the choices of the one that is open. Nothing else is on the picture.
//
// The camera decides nothing here that the user has set. What it makes of the scene is the shutter's to show, and
// Mode takes that over.

/// The keys of the rail.
enum YapCameraRailKey: String, CaseIterable, Identifiable {
    case mode, film, ratio, border, kits, focus, exposure, long, look, more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mode: return "Mode"
        case .film: return "Film"
        case .ratio: return "Shape"
        case .border: return "Border"
        case .kits: return "Kits"
        case .focus: return "Focus"
        case .exposure: return "Exposure"
        case .long: return "Long Exposure"
        case .look: return "Day Look"
        case .more: return "More"
        }
    }

    var symbol: String {
        switch self {
        case .mode: return "a.circle"
        case .film: return "film"
        case .ratio: return "aspectratio"
        case .border: return "rectangle.inset.filled"
        case .kits: return "camera.on.rectangle"
        case .focus: return "scope"
        case .exposure: return "plusminus"
        case .long: return "timer"
        case .look: return "circle.lefthalf.filled"
        case .more: return "ellipsis"
        }
    }
}

/// The brightness the user has the picture at, in stops. Apart from the camera, as the zoom is
/// (`YapCameraZoomLevel`): it moves with the finger, and only what shows it is drawn again.
@Observable
final class YapCameraBrightness {
    var bias = 0.0
}

/// How far the finger has the next film rolled in.
@Observable
final class YapFilmWipe {
    var progress = 0.0
}

/// What is measured many times a second. It holds them and never says anything itself, so that whoever keeps this is
/// not drawn again with each reading: the small views that show one observe it.
@MainActor
final class YapCameraGauges: ObservableObject {
    let histogram = YapCameraHistogramWatcher()
    let horizon = YapCameraHorizonWatcher()
}

/// The histogram in the rail's exposure panel, which alone is drawn again with each reading.
private struct YapCameraLiveHistogram: View {
    @ObservedObject var histogram: YapCameraHistogramWatcher

    var body: some View {
        if histogram.isActive { YapCameraHistogramStrip(bins: histogram.bins) }
    }
}

/// What the camera does for the rail. Each of them reads the saved Privacy Lock again.
struct YapCameraRailActions {
    var isLockedNow: () -> Bool
    var setMode: (YapCameraByHand.Mode) -> Void
    var readText: () -> Void
    var scanPages: () -> Void
    var setBorder: (YapFilmRebateStyle) -> Void
    var applyKit: (YapCameraKit) -> Void
    var setEV: (Double) -> Void
    var toggleFocus: () -> Void
    var toggleLook: () -> Void
    var chooseLook: () -> Void
    var importPhotos: () -> Void
    var craft: YapCameraCraftActions
    var tuneFilm: () -> Void
    /// Something was changed, for the reel.
    var note: (YapCameraSessionActionEvent.Kind, String?) -> Void
}

struct YapCameraControlRail<Spaces: View>: View {
    @Binding var open: YapCameraRailKey?
    @ObservedObject var craft: YapCameraCraft
    @ObservedObject var assist: YapCameraAssist
    /// Not observed here: the row would be drawn again eight times a second, also under a finger that scrolls it.
    let histogram: YapCameraHistogramWatcher
    let mode: YapCameraByHand.Mode
    /// Read inside a `YapCameraZoomed`, or the whole rail goes by it.
    let brightness: YapCameraBrightness
    let canFocus: Bool
    let canScanPages: Bool
    let hasLooks: Bool
    let isLookOn: Bool
    let isPrivacyLocked: Bool
    let actions: YapCameraRailActions
    @ViewBuilder let spaces: Spaces

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var exposureBias: Double { brightness.bias }

    var body: some View {
        VStack(spacing: 8) {
            if let open, !isPrivacyLocked {
                panel(open)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 560)
                    .background(Color.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                            .allowsHitTesting(false)
                    )
                    .padding(.horizontal, 10)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("camera_panel_\(open.rawValue)")
            }
            keys
        }
        .disabled(isPrivacyLocked)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.26, dampingFraction: 0.88), value: open)
    }

    // MARK: The Row

    private var shown: [YapCameraRailKey] {
        let order: [YapCameraRailKey] = [.ratio, .film, .exposure, .focus, .look, .long, .border, .kits, .mode, .more]
        return order.filter { $0 != .look || hasLooks }
    }

    private var keys: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(shown) { key in YapCameraZoomed { button(for: key) } }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 44)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera Controls")
        .accessibilityIdentifier("camera_control_rail")
    }

    private func button(for key: YapCameraRailKey) -> some View {
        let value: String? = isPrivacyLocked ? nil : value(of: key)
        let isOpen: Bool = open == key
        return Button {
            guard !actions.isLockedNow() else { return }
            YapHaptics.light()
            open = isOpen ? nil : key
        } label: {
            face(of: key, value: value, isOpen: isOpen)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key.title)
        .accessibilityValue(value ?? "")
        .accessibilityHint(isOpen ? "Closes it" : "Shows what there is")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .accessibilityIdentifier("camera_rail_\(key.rawValue)")
    }

    private func face(of key: YapCameraRailKey, value: String?, isOpen: Bool) -> some View {
        let isLit = value != nil && !(key == .ratio && craft.ratio == .native)
        return HStack(spacing: 5) {
            Image(systemName: key.symbol)
                .font(.system(size: 13, weight: .semibold))
            if let value {
                Text(value)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundStyle(isOpen ? Color.black : (isLit ? Color(red: 0.99, green: 0.98, blue: 0.95) : Color.white.opacity(0.86)))
        .padding(.horizontal, value == nil ? 0 : 12)
        .frame(minWidth: 38, minHeight: 36)
        .yapCameraTactile(in: Capsule(), isActive: isOpen)
        .overlay(alignment: .topTrailing) {
            if isLit && !isOpen {
                Circle()
                    .fill(YapDeckInk.orange)
                    .frame(width: 5, height: 5)
                    .offset(x: -4, y: 5)
                    .allowsHitTesting(false)
            }
        }
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
    }

    /// What a key is set to, once that is not what it is to begin with.
    private func value(of key: YapCameraRailKey) -> String? {
        switch key {
        case .mode: return mode == .auto ? nil : mode.title
        case .film:
            let state = craft.state(showsName: true)
            return state.recipeName ?? (state.isNatural ? YapNaturalOpticsPlan.label : nil)
        case .ratio: return craft.ratio == .native ? nil : craft.ratio.label
        case .border: return craft.rebate == .none ? nil : craft.rebate.label
        case .kits: return nil
        case .focus: return assist.focus.isManual ? YapFocusMode.manual.rawValue : assist.showsPeaks ? "Peaking" : nil
        case .exposure: return exposureBias != 0 ? YapExposureCompensationPolicy.label(for: exposureBias) : assist.showsZebras ? "Zebras" : nil
        case .long: return assist.exposure == .off ? nil : assist.exposure.label
        case .look: return isLookOn ? "On" : nil
        case .more: return nil
        }
    }

    // MARK: What Is Open

    @ViewBuilder
    private func panel(_ key: YapCameraRailKey) -> some View {
        switch key {
        case .mode: modes
        case .film:
            VStack(spacing: 4) {
                YapCameraFilmStrip(craft: craft, store: craft.store, isLockedNow: actions.isLockedNow, onOpenRecipes: actions.tuneFilm) { actions.note(.film, $0) }
                strip {
                    chip(YapNaturalOpticsPlan.label, isOn: craft.isNatural, id: "camera_natural", action: actions.craft.toggleNatural)
                        .accessibilityHint("Less processing: softer sharpening and quieter colors")
                }
            }
        case .ratio:
            strip {
                ForEach(YapCameraAspectRatio.allCases, id: \.self) { ratio in
                    chip(YapFramelineMatte.name(ratio), isOn: craft.ratio == ratio, id: "camera_ratio_\(ratio.label)") { actions.craft.setRatio(ratio) }
                        .accessibilityLabel(ratio.spoken)
                }
            }
        case .border:
            strip {
                ForEach(YapFilmRebateStyle.allCases) { style in
                    chip(style.label, symbol: style.symbol, isOn: craft.rebate == style, id: "camera_rebate_\(style.id)") { actions.setBorder(style) }
                }
            }
        case .kits: kits
        case .focus:
            strip {
                if canFocus {
                    chip("Manual", isOn: assist.focus.isManual, id: "camera_manual_focus", action: actions.toggleFocus).accessibilityLabel("Manual Focus")
                }
                chip("Peaking", isOn: assist.showsPeaks, id: "camera_peaking") {
                    assist.showsPeaks.toggle()
                    actions.note(.assist, assist.showsPeaks ? "Peaking" : nil)
                }
                chip("Loupe", isOn: assist.usesLoupe, id: "camera_loupe") { assist.toggleLoupe() }
            }
        case .exposure:
            VStack(spacing: 4) {
                HStack(spacing: 10) {
                    YapCameraLiveHistogram(histogram: histogram)
                    YapCameraZoomed {
                        VStack(spacing: 3) {
                            evTickRuler
                            Slider(value: Binding(get: { exposureBias }, set: actions.setEV), in: YapExposureCompensationPolicy.range)
                                .tint(YapDeckInk.orange)
                                .accessibilityLabel("Exposure")
                                .accessibilityValue(YapExposureCompensationPolicy.label(for: exposureBias))
                                .accessibilityIdentifier("camera_ev_slider")
                        }
                    }
                }
                .padding(.horizontal, 14)
                strip {
                    YapCameraZoomed {
                        chip(YapExposureCompensationPolicy.label(for: exposureBias), isOn: exposureBias != 0, id: "camera_ev_reset_button") { actions.setEV(0) }
                            .accessibilityLabel("Reset Exposure Compensation")
                    }
                    chip("Zebras", isOn: assist.showsZebras, id: "camera_zebras") {
                        assist.showsZebras.toggle()
                        actions.note(.assist, assist.showsZebras ? "Zebras" : nil)
                    }
                }
            }
        case .long:
            strip {
                chip("Off", isOn: assist.exposure == .off, id: "camera_exposure_off") { set(.off) }
                ForEach(YapLongExposureLength.choices, id: \.self) { length in
                    chip(length.label, isOn: assist.exposure == length, id: "camera_exposure_\(length.label)") { set(length) }
                        .accessibilityLabel("Long Exposure, \(length.spoken)")
                }
            }
        case .look:
            strip {
                chip(isLookOn ? "Day Look On" : "Day Look Off", isOn: isLookOn, id: "camera_look", action: actions.toggleLook)
                chip("Choose a Day", symbol: "calendar", isOn: false, id: "camera_look_days", action: actions.chooseLook)
            }
        case .more:
            strip {
                chip("Import", symbol: "photo.on.rectangle", isOn: false, id: "camera_import_photos", action: actions.importPhotos)
                    .accessibilityLabel("Import Photos")
                spaces
            }
        }
    }

    private func set(_ length: YapLongExposureLength) {
        assist.exposure = length
        actions.note(.longExposure, length == .off ? "Off" : length.label)
    }

    /// The shutter's shape is the camera's to choose in Auto, and the user's in the others.
    private var modes: some View {
        strip {
            ForEach(YapCameraByHand.Mode.allCases, id: \.self) { one in
                chip(one.title, isOn: mode == one, id: "camera_mode_\(one.rawValue)") { actions.setMode(one) }
            }
            mark
            chip("Read Text", symbol: "text.viewfinder", isOn: false, id: "camera_surface_scan", action: actions.readText)
                .accessibilityHint("Reads text and codes, and keeps nothing")
            if canScanPages {
                chip("Scan Pages", symbol: "doc.viewfinder", isOn: false, id: "camera_scan_pages", action: actions.scanPages)
                    .accessibilityHint("Scans several pages of paper")
            }
        }
    }

    private var kits: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(YapCameraKit.all) { kit in
                    let isOn = craft.has(kit)
                    Button {
                        guard !actions.isLockedNow() else { return }
                        YapHaptics.light()
                        actions.applyKit(kit)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kit.name).font(.caption.weight(.semibold)).foregroundStyle(isOn ? .black : .white)
                            Text(kit.subtitle).font(.caption2.weight(.medium)).foregroundStyle(isOn ? .black.opacity(0.72) : .white.opacity(0.7))
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(isOn ? Color.white : Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .accessibilityIdentifier("camera_kit_\(kit.id)")
                }
            }
            .padding(.horizontal, 12)
        }
    }

    // MARK: Pieces

    private func strip<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4, content: content).padding(.horizontal, 8)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .frame(height: 44)
    }

    private var evTickRuler: some View {
        let lower = YapExposureCompensationPolicy.range.lowerBound
        let upper = YapExposureCompensationPolicy.range.upperBound
        let normalized = max(0, min(1, (exposureBias - lower) / max(0.001, upper - lower)))
        let activeTick = Int((normalized * 20).rounded())
        return HStack(spacing: 0) {
            ForEach(0...20, id: \.self) { index in
                let isMajor = index % 5 == 0
                let isCurrent = index == activeTick
                RoundedRectangle(cornerRadius: 0.75, style: .continuous)
                    .fill(isCurrent ? YapDeckInk.orange : Color.white.opacity(isMajor ? 0.55 : 0.24))
                    .frame(width: isCurrent ? 2 : 1, height: isCurrent ? 10 : (isMajor ? 7 : 4))
                if index < 20 { Spacer(minLength: 0) }
            }
        }
        .frame(height: 10)
        .padding(.horizontal, 6)
        .accessibilityHidden(true)
    }

    private var mark: some View { Rectangle().fill(Color.white.opacity(0.2)).frame(width: 1, height: 18).accessibilityHidden(true) }

    private func chip(_ title: String, symbol: String? = nil, isOn: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button {
            guard !actions.isLockedNow() else { return }
            YapHaptics.light()
            action()
        } label: {
            HStack(spacing: 5) {
                if let symbol { Image(systemName: symbol).imageScale(.small) }
                Text(title).lineLimit(1).fixedSize()
            }
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(isOn ? Color.black : .white.opacity(0.9))
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(isOn ? Color.white : Color.white.opacity(0.1), in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(id)
    }
}

/// The light of the camera's reel, beside Close for as long as it rolls. A quiet dot; a tap stops it, and nothing of it is kept.
struct YapReelLight: View {
    @ObservedObject var recorder: YapCameraSessionReelRecorder
    let stop: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if recorder.isRolling {
                Button(action: stop) {
                    YapReelPulse(isStill: reduceMotion)
                        .frame(width: 18, height: 18)
                        .frame(width: 44, height: 44)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
                .accessibilityLabel(recorder.hasSound ? "Filming a behind-the-shot reel, with sound" : "Filming a behind-the-shot reel")
                .accessibilityHint("Stops it and deletes what was filmed")
                .accessibilityIdentifier("camera_reel_light")
            }
        }
        .animation(.easeOut(duration: 0.18), value: recorder.isRolling)
    }
}

/// The light itself. It breathes for as long as the camera is open, so it is Core Animation's to move, ten times a
/// second and without Yap: an animation of SwiftUI's worked out every frame of the screen in the app, for a dot.
private struct YapReelPulse: UIViewRepresentable {
    let isStill: Bool

    func makeUIView(context: Context) -> Lamp { Lamp() }
    func updateUIView(_ lamp: Lamp, context: Context) { lamp.isStill = isStill }

    final class Lamp: UIView {
        var isStill = true { didSet { if isStill != oldValue { breathe() } } }
        private let halo = CALayer()
        private let dot = CALayer()

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            let red = UIColor(YapDeckInk.red)
            halo.backgroundColor = red.withAlphaComponent(0.24).cgColor
            dot.backgroundColor = red.cgColor
            for (part, side) in [(halo, 18.0), (dot, 8.5)] {
                part.bounds = CGRect(x: 0, y: 0, width: side, height: side)
                part.cornerRadius = side / 2
                layer.addSublayer(part)
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for part in [halo, dot] { part.position = CGPoint(x: bounds.midX, y: bounds.midY) }
            CATransaction.commit()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            breathe()
        }

        private func breathe() {
            layer.removeAnimation(forKey: "breath")
            guard window != nil, !isStill else { return }
            let breath = CABasicAnimation(keyPath: "opacity")
            breath.fromValue = 1
            breath.toValue = 0.42
            breath.duration = 1
            breath.autoreverses = true
            breath.repeatCount = .infinity
            breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            breath.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
            // Yap can have been in the background meanwhile.
            breath.isRemovedOnCompletion = false
            layer.add(breath, forKey: "breath")
        }
    }
}
