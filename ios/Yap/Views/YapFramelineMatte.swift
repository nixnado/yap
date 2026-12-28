import SwiftUI
import YapCore

/// The lines round what is kept of the picture, and the rest of it darkened. It goes by the same
/// arithmetic the photo is cut with (`YapCameraAspectRatio`).
///
/// The bars close in from the edges of the screen as a shape is chosen, and open again as it is let go of. The
/// corners are marked, and the shape is named for a moment.
struct YapFramelineMatte: View {
    let ratio: YapCameraAspectRatio
    let viewport: YapFramelineViewport
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isNamed = false
    @State private var naming: Task<Void, Never>?

    /// `65:24 · XPan`.
    static func name(_ ratio: YapCameraAspectRatio) -> String {
        switch ratio {
        case .panorama: return "\(ratio.label) · XPan"
        case .film35: return "\(ratio.label) · 35mm"
        case .native, .wide, .square: return ratio.label
        }
    }

    private var inside: CGRect {
        ratio.frame(in: viewport).map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            ?? CGRect(x: 0, y: 0, width: viewport.width, height: viewport.height)
    }

    var body: some View {
        let isCut = ratio.frame(in: viewport) != nil, rect = inside
        ZStack {
            YapFramelineOutside(inside: rect)
                .fill(Color.black.opacity(0.86), style: FillStyle(eoFill: true))
            Rectangle()
                .strokeBorder(Color.white.opacity(0.42), lineWidth: 0.75)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .opacity(isCut ? 1 : 0)
            YapFramelineCorners(inside: rect)
                .stroke(Color.white.opacity(0.92), style: StrokeStyle(lineWidth: 2.5, lineCap: .square))
                .opacity(isCut ? 1 : 0)
            Text(Self.name(ratio))
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Color.black.opacity(0.55), in: Capsule())
                .fixedSize()
                // Under the row with Close, and clear of the Dynamic Island, also when the shape is as high as the screen.
                .position(x: rect.midX, y: max(rect.minY + 24, 136))
                .opacity(isCut && isNamed ? 1 : 0)
        }
        .frame(width: viewport.width, height: viewport.height)
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.9), value: ratio)
        .animation(.easeOut(duration: 0.2), value: isNamed)
        .allowsHitTesting(false)
        .onChange(of: ratio) { _, _ in nameIt() }
        .accessibilityElement()
        .accessibilityLabel("Frame \(ratio.label)")
        .accessibilityHidden(ratio == .native)
        .accessibilityIdentifier("camera_framelines")
    }

    private func nameIt() {
        naming?.cancel()
        isNamed = true
        naming = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { isNamed = false }
        }
    }
}

/// All of the picture but one rectangle.
private struct YapFramelineOutside: Shape {
    var inside: CGRect

    var animatableData: CGRect.AnimatableData {
        get { inside.animatableData }
        set { inside.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path(rect)
        path.addRect(inside)
        return path
    }
}

/// A tick at each corner, along both edges.
private struct YapFramelineCorners: Shape {
    var inside: CGRect

    var animatableData: CGRect.AnimatableData {
        get { inside.animatableData }
        set { inside.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let frame = inside.insetBy(dx: 1.5, dy: 1.5), length = min(18, min(frame.width, frame.height) / 5)
        var path = Path()
        for (x, along) in [(frame.minX, 1.0), (frame.maxX, -1.0)] {
            for (y, down) in [(frame.minY, 1.0), (frame.maxY, -1.0)] {
                path.move(to: CGPoint(x: x + along * length, y: y))
                path.addLine(to: CGPoint(x: x, y: y))
                path.addLine(to: CGPoint(x: x, y: y + down * length))
            }
        }
        return path
    }
}
