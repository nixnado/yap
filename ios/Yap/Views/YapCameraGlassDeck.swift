import SwiftUI
import YapCore

/// Glass: no housing. The lenses in a glass capsule, the surfaces as words with the one in use in
/// the middle, and under them the last capture, a ring shutter and Flip, straight on the picture.
///
/// In Yap's own camera the words are the caret's: what the camera has understood is written beside it, over a
/// shutter that has the shape of what it is about to do (`YapCameraUnderstandingPolicy`).
struct YapCameraGlassDeck: View {
    let state: YapCameraDeckState
    let actions: YapCameraDeckActions

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            if !state.lenses.isEmpty { YapCameraZoomed { lenses } }
            if state.showsSurfaces { words } else { YapCameraCaretLine(state: state, actions: actions) }
            HStack(spacing: 0) {
                YapCameraLastCapture(
                    state: state, action: actions.openLast, width: 46, height: 46, radius: 23, shape: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.24), lineWidth: 1).allowsHitTesting(false))
                    .modifier(YapCameraWhisper(state: state, actions: actions))
                    .frame(maxWidth: .infinity)
                shutter
                YapCameraFlipKey(state: state, actions: actions) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(state.isBackCamera ? .white : YapDeckInk.orange)
                        .frame(width: 46, height: 46)
                        .yapCameraTactile(in: Circle())
                        .contentShape(Circle())
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: 460)
        .padding(.top, 14)
        .padding(.bottom, max(state.bottomInset - 2, 14))
        .frame(maxWidth: .infinity)
        .yapCameraFlat(isOn: state.isOnStage)
        .background {
            if state.showsEdgeGradient {
                // Smooth shade for full-bleed feeds; removed automatically on cropped aspect ratios.
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.42), location: 0.42),
                        .init(color: .black.opacity(0.76), location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom)
                .padding(.top, -56)
                .ignoresSafeArea(.container, edges: .bottom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var lenses: some View {
        HStack(spacing: 3) {
            ForEach(state.lenses) { option in
                YapCameraLensKey(state: state, actions: actions, option: option) { isActive, label in
                    Text(label)
                        .font(.system(size: isActive ? 13 : 12, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isActive ? Color(red: 0.99, green: 0.98, blue: 0.95) : .white.opacity(0.74))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .frame(width: isActive ? 36 : 30, height: isActive ? 36 : 30)
                        .background(
                            isActive ? Color.white.opacity(0.18) : Color.clear,
                            in: Circle()
                        )
                        .overlay {
                            if isActive {
                                Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                            }
                        }
                        .frame(width: 40, height: 44)
                        .contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 40)
        .yapCameraTactile(in: Capsule())
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: state.activeLensID)
        .modifier(YapCameraByHandHold(isOn: !state.showsSurfaces, begin: actions.byHand))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("camera_lens_picker")
    }

    /// Each as wide as the next, so that the one in use can stand in the middle.
    private var words: some View {
        let width: CGFloat = 78
        let count = CGFloat(state.canScanPages ? 3 : 2)
        let selected = state.isOnPages ? count - 1 : CGFloat(YapCameraSurface.allCases.firstIndex(of: state.surface) ?? 0)
        return YapCameraSurfaceKeys(state: state, actions: actions, spacing: 0) { title, _, isSelected in
            Text(title.uppercased())
                .font(.system(size: 13, weight: isSelected ? .bold : .medium))
                .kerning(0.5)
                .foregroundStyle(isSelected ? YapDeckInk.orange : .white)
                .shadow(color: .black.opacity(0.4), radius: 3)
                .lineLimit(1)
                .frame(width: width, height: 26)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
                .padding(.vertical, -9)
        }
        .offset(x: ((count - 1) / 2 - selected) * width)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selected)
        .opacity(state.isRecording ? 0 : 1)
    }

    private var shutter: some View {
        YapCameraShutter(state: state, actions: actions, ring: 76) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white.opacity(0.92), lineWidth: 3)
                    .opacity(state.isRecording ? 0 : 1)
                if state.isRecording {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(YapDeckInk.red)
                        .frame(width: 28, height: 28)
                } else {
                    YapCameraShutterFace(shape: state.understanding.shutter, visualState: state.shutterVisualState)
                        .scaleEffect(state.isBusy ? 0.91 : 1)
                }
            }
            .frame(width: 78, height: 78)
            .background(Color.black.opacity(0.28), in: Circle())
            .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.8), value: state.isRecording)
            .animation(.easeOut(duration: 0.1), value: state.isBusy)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), value: state.understanding.shutter)
        }
        .opacity(state.isPrivacyLocked ? 0.35 : 1)
    }
}
