import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import YapCore
import YapVision

// A finger on the picture (`YapViewfinderTouch`): a tap focuses there, up and down is the exposure, held and moved
// turns the focus by hand, and held still it reads what is in the picture. What is read is shown and is gone with it.

/// What the picture is told by a finger (or two-finger rotary / privacy curtain gestures).
struct YapViewfinderTouchActions {
    /// Nothing is taken unless this says so: not during a clip, under anything, or under Privacy Lock.
    var isAllowed: () -> Bool
    var hasActiveFilm: () -> Bool = { false }
    var focus: (CGPoint) -> Void
    var exposure: (_ phase: Phase, _ translation: Double) -> Void
    var manualFocus: (_ phase: Phase, _ translation: Double) -> Void
    var read: () -> Void
    /// Horizontal swipe across the viewfinder: peels live through alo's 14 film stocks.
    var filmSwipe: (_ phase: Phase, _ translationX: Double, _ predictedEndX: Double) -> Void = { _, _, _ in }
    /// Left-edge vertical drag when a film stock is active: dials film intensity (25%...100%).
    var filmStrength: (_ phase: Phase, _ translationY: Double) -> Void = { _, _ in }
    /// Center rotation ring (two-finger twist around center): velocity-geared optical focus barrel.
    var centerRing: (_ phase: Phase, _ deltaDegrees: Double, _ velocityDegreesPerSec: Double) -> Void = { _, _, _ in }
    /// Two-finger downward pull: arms/disarms Physical Privacy Curtain (instant vault lock).
    var privacyCurtain: () -> Void = {}

    enum Phase { case began, changed, ended }
}

struct YapViewfinderTouchLayer: ViewModifier {
    let actions: YapViewfinderTouchActions

    private enum ActiveGesture {
        case none
        case standard
        case filmSwipe
        case filmStrength
    }

    @State private var touch = YapViewfinderTouch()
    @State private var active: ActiveGesture = .none
    @State private var isDown = false
    @State private var isRefused = false
    @State private var startLocation = CGPoint.zero
    @State private var last = CGSize.zero
    @State private var lastPredictedEnd = CGSize.zero
    @State private var holding: Task<Void, Never>?
    /// Two-finger rotation state for Not Boring Camera-style center optical ring.
    @State private var lastRotationDegrees: Double?
    @State private var lastRotationTimestamp: TimeInterval = 0
    @State private var ringEngaged = false
    /// iOS sets it back however the touch ends, also when a pinch takes it away.
    @GestureState private var isTouching = false

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, isTouching, _ in isTouching = true }
                    .onChanged { value in
                        moved(value)
                    }
                    .onEnded { value in
                        guard isDown, !isRefused else { return over() }
                        last = value.translation
                        lastPredictedEnd = value.predictedEndTranslation
                        let isTap = active == .none && touch.ended(x: value.translation.width, y: value.translation.height, at: Self.now)
                        finish()
                        if isTap, actions.isAllowed() { actions.focus(value.startLocation) }
                        over()
                    }
            )
            .simultaneousGesture(
                RotationGesture(minimumAngleDelta: .degrees(3))
                    .onChanged { angle in
                        guard actions.isAllowed() else { return }
                        let deg = angle.degrees
                        let now = Self.now
                        if !ringEngaged {
                            if abs(deg) < YapViewfinderGestureGrammar.ringDeadzoneDegrees { return }
                            ringEngaged = true
                            lastRotationDegrees = deg
                            lastRotationTimestamp = now
                            actions.centerRing(.began, 0, 0)
                            return
                        }
                        let prev = lastRotationDegrees ?? deg
                        let dt = max(0.008, now - lastRotationTimestamp)
                        let delta = deg - prev
                        let velocity = delta / dt
                        lastRotationDegrees = deg
                        lastRotationTimestamp = now
                        actions.centerRing(.changed, delta, velocity)
                    }
                    .onEnded { _ in
                        guard ringEngaged else { return }
                        ringEngaged = false
                        lastRotationDegrees = nil
                        actions.centerRing(.ended, 0, 0)
                    }
            )
            .overlay {
                YapTwoFingerCurtainRecognizer(
                    isAllowed: actions.isAllowed,
                    onPullDown: actions.privacyCurtain
                )
            }
            .onChange(of: isTouching) { _, isTouching in
                guard !isTouching else { return }
                // Lifted, `onEnded` has been called or is about to be. Taken away, it never is.
                Task { @MainActor in
                    guard isDown else { return }
                    finish()
                    over()
                }
            }
    }

    private func moved(_ value: DragGesture.Value) {
        let translation = value.translation
        if !isDown {
            isDown = true
            active = .none
            startLocation = value.startLocation
            isRefused = !actions.isAllowed()
            touch.began(at: Self.now)
            guard !isRefused else { return }
            // A finger that lies still says nothing more.
            holding = Task { @MainActor in
                try? await Task.sleep(for: .seconds(YapViewfinderTouch.readDelay + 0.02))
                if !Task.isCancelled { settle() }
            }
        }
        guard !isRefused else { return }
        guard actions.isAllowed() else {
            finish()
            isRefused = true
            return
        }
        last = translation
        lastPredictedEnd = value.predictedEndTranslation

        if active == .none && touch.meaning == .nothing {
            let route = YapViewfinderGestureGrammar.classifySingleFingerDrag(
                startX: Double(startLocation.x),
                dx: Double(translation.width),
                dy: Double(translation.height),
                hasActiveFilm: actions.hasActiveFilm()
            )
            switch route {
            case .filmRollSwipe:
                holding?.cancel()
                active = .filmSwipe
                actions.filmSwipe(.began, Double(translation.width), Double(lastPredictedEnd.width))
                return
            case .leftEdgeFilmStrength:
                holding?.cancel()
                active = .filmStrength
                actions.filmStrength(.began, Double(translation.height))
                return
            case .verticalExposure, .undecided:
                break
            }
        }

        switch active {
        case .filmSwipe:
            actions.filmSwipe(.changed, Double(translation.width), Double(lastPredictedEnd.width))
        case .filmStrength:
            actions.filmStrength(.changed, Double(translation.height))
        case .none, .standard:
            settle()
            switch touch.meaning {
            case .exposure: actions.exposure(.changed, translation.height)
            case .manualFocus: actions.manualFocus(.changed, translation.width)
            case .nothing, .reading: break
            }
        }
    }

    private func settle() {
        guard isDown, !isRefused, active == .none, touch.moved(x: last.width, y: last.height, at: Self.now) else { return }
        active = .standard
        switch touch.meaning {
        case .nothing: break
        case .exposure: actions.exposure(.began, last.height)
        case .manualFocus: actions.manualFocus(.began, last.width)
        case .reading: if actions.isAllowed() { actions.read() }
        }
    }

    private func finish() {
        switch active {
        case .filmSwipe:
            actions.filmSwipe(.ended, Double(last.width), Double(lastPredictedEnd.width))
        case .filmStrength:
            actions.filmStrength(.ended, Double(last.height))
        case .none, .standard:
            switch touch.meaning {
            case .exposure: actions.exposure(.ended, last.height)
            case .manualFocus: actions.manualFocus(.ended, last.width)
            case .nothing, .reading: break
            }
        }
    }

    private func over() {
        holding?.cancel()
        isDown = false
        isRefused = false
        active = .none
        last = .zero
        lastPredictedEnd = .zero
        touch = YapViewfinderTouch()
    }
}

/// Non-intrusive UIKit two-finger downward swipe recognizer for alo's Physical Privacy Curtain.
/// Passes single-finger touches and pinches straight through without consuming them.
private struct YapTwoFingerCurtainRecognizer: UIViewRepresentable {
    let isAllowed: () -> Bool
    let onPullDown: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(isAllowed: isAllowed, onPullDown: onPullDown) }

    func makeUIView(context: Context) -> PassthroughView {
        let view = PassthroughView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: PassthroughView, context: Context) {
        context.coordinator.isAllowed = isAllowed
        context.coordinator.onPullDown = onPullDown
    }

    final class PassthroughView: UIView {
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            // Only participate when at least 2 touches are active so SwiftUI single-finger drags stay crisp.
            (event?.allTouches?.count ?? 0) >= 2
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isAllowed: () -> Bool
        var onPullDown: () -> Void
        private var fired = false

        init(isAllowed: @escaping () -> Bool, onPullDown: @escaping () -> Void) {
            self.isAllowed = isAllowed
            self.onPullDown = onPullDown
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            switch recognizer.state {
            case .began:
                fired = false
            case .changed:
                guard !fired, isAllowed(), let view = recognizer.view else { return }
                let t = recognizer.translation(in: view)
                if YapViewfinderGestureGrammar.isTwoFingerPrivacyCurtain(dx: Double(t.x), dy: Double(t.y), pinchScale: 1.0) {
                    fired = true
                    onPullDown()
                }
            case .ended, .cancelled, .failed:
                fired = false
            default:
                break
            }
        }
    }
}

// MARK: - Tactile Viewfinder Overlays (Knurled Focus Barrel, Film Wipe Stamp & Strength Rail)

/// Not Boring Camera-inspired knurled optical focus ring summoned around the viewfinder center.
struct YapOpticalFocusBarrelOverlay: View {
    let position: Double
    let parameterTitle: String
    let valueLabel: String
    let isProMode: Bool
    let onCycleParameter: () -> Void

    var body: some View {
        ZStack {
            // Outer knurled brass/porcelain optical barrel
            Circle()
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                .frame(width: 176, height: 176)
                .background(Circle().fill(Color.black.opacity(0.18)))

            // 36 machined radial ticks rotating with the focus position
            ForEach(0..<36, id: \.self) { idx in
                let isMajor = idx % 6 == 0
                Capsule()
                    .fill(isMajor ? Color(red: 0.98, green: 0.78, blue: 0.30).opacity(0.92) : Color.white.opacity(0.42))
                    .frame(width: isMajor ? 2 : 1, height: isMajor ? 10 : 5)
                    .offset(y: -80)
                    .rotationEffect(.degrees(Double(idx) * 10 - position * 220))
            }

            // Top index triangle
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 8))
                .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.30))
                .offset(y: -96)

            // Center readout pill
            Button(action: { if isProMode { onCycleParameter() } }) {
                VStack(spacing: 2) {
                    Text(parameterTitle)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .kerning(1.0)
                        .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.30))
                    Text(valueLabel)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.62), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .allowsHitTesting(isProMode)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(parameterTitle) \(valueLabel)")
        .accessibilityIdentifier("camera_optical_focus_barrel")
    }
}

/// Embossed film code stamp & subtle optical curtain wipe line shown briefly during horizontal film-roll swipe.
struct YapFilmRollStampOverlay: View {
    let code: String
    let name: String
    let wipeProgress: Double
    let isDragging: Bool

    var body: some View {
        ZStack {
            if isDragging {
                GeometryReader { proxy in
                    let x = proxy.size.width * CGFloat(max(0.05, min(0.95, 1.0 - wipeProgress)))
                    Rectangle()
                        .fill(
                            LinearGradient(
                                colors: [.clear, Color(red: 0.98, green: 0.95, blue: 0.88).opacity(0.45), .clear],
                                startPoint: .leading, endPoint: .trailing
                            )
                        )
                        .frame(width: 28)
                        .position(x: x, y: proxy.size.height / 2)
                }
            }
            VStack(spacing: 3) {
                Text(code)
                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                    .kerning(2.4)
                    .foregroundStyle(Color(red: 0.99, green: 0.97, blue: 0.92))
                Text(name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(Color.black.opacity(0.56), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Compact vertical intensity bar on the left edge while dialing Film Strength / Halation Breath.
struct YapFilmStrengthRailOverlay: View {
    let strength: Double
    let filmCode: String

    var body: some View {
        VStack(spacing: 6) {
            Text(filmCode)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.30))
            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 4, height: 116)
                Capsule()
                    .fill(Color(red: 0.98, green: 0.78, blue: 0.30))
                    .frame(width: 4, height: max(10, 116 * CGFloat(min(1, max(0, strength)))))
            }
            Text("\(Int((strength * 100).rounded()))%")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.58), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - The Focus Mark

/// Where the focus was put: one thin stroke that closes round the place and fades.
struct YapFocusMark: View {
    struct Place: Equatable {
        let id = UUID()
        let point: CGPoint
    }

    let place: Place?
    @State private var isClosed = false
    @State private var isGone = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let place {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .trim(from: 0, to: isClosed ? 1 : 0.72)
                    .stroke(Color(red: 0.98, green: 0.96, blue: 0.92), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
                    .frame(width: 68, height: 68)
                    .scaleEffect(isClosed || reduceMotion ? 1 : 1.25)
                    .shadow(color: .black.opacity(0.35), radius: 1.5)
                    .opacity(isGone ? 0 : 1)
                    .position(place.point)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: place?.id) {
            guard place != nil else { return }
            isClosed = false
            isGone = false
            withAnimation(.easeOut(duration: 0.22)) { isClosed = true }
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.35)) { isGone = true }
        }
    }
}

// MARK: - Reading Without Keeping

/// What is in the picture while a finger is held on it: one frame that stands still, and the words in it. In memory
/// only, and gone as it is closed.
@MainActor
final class YapViewfinderReader: ObservableObject {
    struct Page {
        let picture: UIImage
        var text: String?
        var isReading = true
    }

    @Published private(set) var page: Page?
    private var generation = 0
    private nonisolated static let key = "read-once"

    func read(_ camera: YapCameraController) {
        guard page == nil, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        generation += 1
        let mine = generation, frames = camera.frames, angle = camera.previewOrientation.angle
        YapHaptics.medium()
        let once = Once()
        let found: @Sendable (CGImage) -> Void = { [weak self] image in Task { @MainActor in self?.found(image, mine) } }
        frames.listen(Self.key) { [weak frames] sample in
            guard once.isFirst(), let frame = CMSampleBufferGetImageBuffer(sample) else { return }
            frames?.listen(Self.key, nil)
            nonisolated(unsafe) let picture = frame
            DispatchQueue.global(qos: .userInitiated).async {
                guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
                let whole = CIImage(cvPixelBuffer: picture).yapTurned(clockwise: angle)
                guard let image = CIContext(options: [.cacheIntermediates: false]).createCGImage(whole, from: whole.extent) else { return }
                found(image)
            }
        }
    }

    private func found(_ image: CGImage, _ mine: Int) {
        guard mine == generation, YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return }
        page = Page(picture: UIImage(cgImage: image))
        Task { [weak self] in
            let text = await Task.detached(priority: .userInitiated) { YapVisualTextRecognizer.recognizeText(in: image) }.value
            guard let self, mine == self.generation, self.page != nil else { return }
            // Asked again: the lock may have come on while it was being read.
            guard YapSharedStore.shared.isPrivacyLockConfirmedOff() else { return self.close() }
            self.page?.text = text
            self.page?.isReading = false
            AccessibilityNotification.Announcement(text ?? "No text here").post()
        }
    }

    func close() {
        generation += 1
        if page != nil { page = nil }
    }

    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var isDone = false
        func isFirst() -> Bool {
            lock.withLock {
                defer { isDone = true }
                return !isDone
            }
        }
    }
}

/// The words that were read, over the deck. Never in the reel.
struct YapViewfinderReadingCard: View {
    let page: YapViewfinderReader.Page
    let copy: (String) -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Reading. Nothing is saved.").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("camera_reading_close")
            }
            if let text = page.text {
                ScrollView { Text(text).font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 180)
                    .accessibilityIdentifier("camera_reading_text")
                Button { copy(text) } label: {
                    Label("Copy", systemImage: "doc.on.doc").font(.footnote.weight(.semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 16).frame(minHeight: 44).background(.white, in: Capsule())
                }
                .accessibilityIdentifier("camera_reading_copy")
            } else {
                HStack(spacing: 8) {
                    if page.isReading { ProgressView().tint(.white) }
                    Text(page.isReading ? "Reading…" : "No text here")
                }
                .padding(.bottom, 12)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 4)
        .padding(.bottom, 12)
        .background(Color.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .yapCameraGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal, 12)
        .yapReelPrivate("reading")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera_reading")
    }
}

// MARK: - Over the Picture

/// The photo that was taken from here before, faint, to stand in the same place again.
struct YapEarlierPhotoGhost: View {
    let momentID: UUID
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { Image(uiImage: image).resizable().scaledToFill().opacity(0.38) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .task(id: momentID) {
            let visual = YapVisualCaptureService.shared
            // As it is now: it may have been locked or covered since it was matched.
            guard !visual.isLockedNow(), let moment = visual.moment(momentID), !moment.isLocked, !moment.isRedacted else { return }
            let loaded = await visual.images.image(filename: moment.imageFilename, maxPixel: YapVisualImageProcessor.maxLongEdge)
            if !Task.isCancelled, !visual.isLockedNow() { image = loaded }
        }
    }
}

/// Something held close is about to be lifted out: the light falls off towards an edge like paper's.
struct YapPickUpVignette: View {
    var body: some View {
        RadialGradient(colors: [.clear, .clear, .black.opacity(0.42)], center: .center, startRadius: 90, endRadius: 460)
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color(red: 0.98, green: 0.96, blue: 0.92).opacity(0.7), lineWidth: 1)
                    .padding(.horizontal, 34)
                    .padding(.top, 120)
                    .padding(.bottom, 260)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
