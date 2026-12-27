import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import YapCore
import YapVision

// A finger on the picture (`YapViewfinderTouch`): a tap focuses there, up and down is the exposure, held and moved
// turns the focus by hand, and held still it reads what is in the picture. What is read is shown and is gone with it.

/// What the picture is told by a finger.
struct YapViewfinderTouchActions {
    /// Nothing is taken unless this says so: not during a clip, under anything, or under Privacy Lock.
    var isAllowed: () -> Bool
    var focus: (CGPoint) -> Void
    var exposure: (_ phase: Phase, _ translation: Double) -> Void
    var manualFocus: (_ phase: Phase, _ translation: Double) -> Void
    var read: () -> Void

    enum Phase { case began, changed, ended }
}

struct YapViewfinderTouchLayer: ViewModifier {
    let actions: YapViewfinderTouchActions

    @State private var touch = YapViewfinderTouch()
    @State private var isDown = false
    @State private var isRefused = false
    @State private var last = CGSize.zero
    @State private var holding: Task<Void, Never>?
    /// iOS sets it back however the touch ends, also when a pinch takes it away.
    @GestureState private var isTouching = false

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($isTouching) { _, isTouching, _ in isTouching = true }
                    .onChanged { moved($0.translation) }
                    .onEnded { value in
                        guard isDown, !isRefused else { return over() }
                        let isTap = touch.ended(x: value.translation.width, y: value.translation.height, at: Self.now)
                        finish()
                        if isTap, actions.isAllowed() { actions.focus(value.startLocation) }
                        over()
                    }
            )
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

    private func moved(_ translation: CGSize) {
        if !isDown {
            isDown = true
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
        settle()
        switch touch.meaning {
        case .exposure: actions.exposure(.changed, translation.height)
        case .manualFocus: actions.manualFocus(.changed, translation.width)
        case .nothing, .reading: break
        }
    }

    private func settle() {
        guard isDown, !isRefused, touch.moved(x: last.width, y: last.height, at: Self.now) else { return }
        switch touch.meaning {
        case .nothing: break
        case .exposure: actions.exposure(.began, last.height)
        case .manualFocus: actions.manualFocus(.began, last.width)
        case .reading: if actions.isAllowed() { actions.read() }
        }
    }

    private func finish() {
        switch touch.meaning {
        case .exposure: actions.exposure(.ended, last.height)
        case .manualFocus: actions.manualFocus(.ended, last.width)
        case .nothing, .reading: break
        }
    }

    private func over() {
        holding?.cancel()
        isDown = false
        isRefused = false
        last = .zero
        touch = YapViewfinderTouch()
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
