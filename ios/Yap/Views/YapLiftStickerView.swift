import SwiftUI
import UIKit
import YapCore

/// What the page to lift a sticker is opened with.
struct YapLiftSession {
    /// The photo as it is shown, in its look and with its blocks.
    let picture: UIImage
    let caption: String?
    /// Privacy Lock is on, or has been since the page was opened.
    let isPrivacyLocked: @Sendable () -> Bool
}

/// A tap on something in the photo lifts it, and a tap on something else lifts that instead. Lift
/// Sticker keeps it. Until something is tapped it is everything that stands out.
struct YapLiftStickerView: View {
    let session: YapLiftSession
    let onCancel: () -> Void
    /// Keeps the object at a place, or everything. Returns what went wrong.
    let onSave: (YapLiftPhoto, CGPoint?) async -> YapStickerLiftError?

    @State private var photo: YapLiftPhoto?
    @State private var picked: (cutout: YapObjectCutout, point: CGPoint)?
    @State private var picking: Task<Void, Never>?
    @State private var isSaving = false
    @State private var problem: YapStickerLiftError?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var objects: [YapLiftObject] { photo?.objects ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel", action: onCancel)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityIdentifier("lift_cancel")
                Spacer()
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 52)
            GeometryReader { geo in
                let frame = YapMediaFit.fitted(size: session.picture.size, in: CGRect(origin: .zero, size: geo.size))
                canvas(frame.size)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX, y: frame.midY)
            }
            .padding(.horizontal, 8)
            Text(hint)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.top, 14)
                .accessibilityIdentifier("lift_hint")
            Button(action: save) {
                Text(picked == nil && objects.count > 1 ? "Lift All" : "Lift Sticker")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 28)
                    .frame(minHeight: 50)
                    .background(.white, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!canSave)
            .opacity(canSave ? 1 : 0.4)
            .padding(.vertical, 14)
            .accessibilityIdentifier("lift_save")
        }
        .background(Color.black.ignoresSafeArea())
        .overlay { if (photo == nil && problem == nil) || isSaving { ProgressView().tint(.white).controlSize(.large) } }
        .task { await open() }
        .onChange(of: problem) { _, problem in
            guard problem == .privacyLocked else { return }
            // The viewer may not have heard of the lock. If it has been on and is off again, this page
            // is of no more use either.
            YapVisualCaptureService.shared.refreshPrivacyLock()
            onCancel()
        }
        .onDisappear { picking?.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("lift_sticker_page")
    }

    private var canSave: Bool { !isSaving && (picked != nil || !objects.isEmpty) }

    private var hint: String {
        if let problem { return problem.message }
        if photo == nil { return "Looking for things to lift…" }
        return picked == nil ? "Tap what you want to lift." : "Tap something else to lift that instead."
    }

    private func canvas(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Image(uiImage: session.picture).resizable()
                .accessibilityHidden(true)
            Color.black.opacity(picked == nil ? 0 : 0.55)
                .accessibilityHidden(true)
            if let cutout = picked?.cutout, let picture = session.picture.cgImage {
                let scale = size.width / CGFloat(picture.width)
                Image(decorative: cutout.sticker, scale: 1).resizable()
                    .frame(width: cutout.frame.width * scale, height: cutout.frame.height * scale)
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 5)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.94).combined(with: .opacity))
                    .offset(x: cutout.frame.minX * scale, y: cutout.frame.minY * scale)
                    .id(ObjectIdentifier(cutout.sticker))
            }
            accessibleObjects(in: size)
        }
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .local) { place in
            guard let point = YapLiftTapPoint(location: place, in: size) else { return }
            pick(point.topLeft, isTap: true)
        }
    }

    /// The objects for VoiceOver, which has no place to tap.
    private func accessibleObjects(in size: CGSize) -> some View {
        ForEach(Array(objects.enumerated()), id: \.element.id) { index, object in
            Color.clear
                .frame(width: object.frame.width * size.width, height: object.frame.height * size.height)
                .offset(x: object.frame.minX * size.width, y: object.frame.minY * size.height)
                .allowsHitTesting(false)
                .accessibilityElement()
                .accessibilityLabel("Object \(index + 1) of \(objects.count)")
                .accessibilityAddTraits(picked?.cutout.instance == object.id ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { pick(object.anchor.topLeft, isTap: true) }
        }
    }

    private func open() async {
        guard photo == nil, let picture = session.picture.cgImage else { return }
        do {
            let opened = try await YapStickerCutoutService.open(picture, isPrivacyLocked: session.isPrivacyLocked)
            guard !Task.isCancelled else { return }
            photo = opened
            if opened.objects.isEmpty { problem = .nothingToLift }
            // There is nothing to choose between.
            if opened.objects.count == 1, let only = opened.objects.first { pick(only.anchor.topLeft, isTap: false) }
        } catch {
            guard !Task.isCancelled else { return }
            problem = error as? YapStickerLiftError ?? .nothingToLift
        }
    }

    private func pick(_ point: CGPoint, isTap: Bool) {
        guard let photo, !isSaving else { return }
        picking?.cancel()
        picking = Task {
            do {
                let cutout = try await YapStickerCutoutService.previewSingleObjectCutout(
                    in: photo, at: point, isPrivacyLocked: session.isPrivacyLocked
                )
                guard !Task.isCancelled, !isSaving else { return }
                problem = nil
                let isSame = cutout.instance != nil && cutout.instance == picked?.cutout.instance
                // A second tap puts it back, when there is more than it to lift.
                if isSame, objects.count == 1 { return }
                if isTap { YapHaptics.light() }
                withAnimation(.spring(duration: 0.3, bounce: reduceMotion ? 0 : 0.3)) { picked = isSame ? nil : (cutout, point) }
            } catch {
                guard !Task.isCancelled, !isSaving else { return }
                // What was lifted stays: a tap beside it is no reason to lose it.
                let missed = error as? YapStickerLiftError ?? .nothingThere
                problem = missed
                if isTap { YapHaptics.warning() }
                AccessibilityNotification.Announcement(missed.message).post()
            }
        }
    }

    private func save() {
        guard let photo, canSave else { return }
        picking?.cancel()
        isSaving = true
        problem = nil
        Task {
            problem = await onSave(photo, picked?.point)
            isSaving = false
        }
    }
}
