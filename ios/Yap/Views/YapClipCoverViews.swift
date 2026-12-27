import SwiftUI
import YapCore

/// Tap a face or a screen once, and it is covered for the whole clip. There is one more switch, for the
/// sound, and a list of where it was lost when it was.
struct YapClipCoverEditor: View {
    @ObservedObject var session: YapClipCoverSession
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel", action: onCancel)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("cover_cancel")
                Spacer()
                Button {
                    session.undo()
                    YapHaptics.light()
                } label: {
                    Image(systemName: "arrow.uturn.backward").frame(width: 44, height: 44)
                }
                .disabled(session.recipe.targets.isEmpty || session.isBusy)
                .opacity(session.recipe.targets.isEmpty || session.isBusy ? 0.35 : 1)
                .accessibilityLabel("Undo Cover")
                .accessibilityIdentifier("cover_undo")
                Button("Cover It", action: session.cover)
                    .fontWeight(.semibold)
                    .frame(minHeight: 44)
                    .disabled(session.recipe.isEmpty || session.isBusy)
                    .opacity(session.recipe.isEmpty || session.isBusy ? 0.35 : 1)
                    .accessibilityIdentifier("cover_done")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .frame(height: 52)

            GeometryReader { geo in
                let size = Self.fit(session.size, in: geo.size)
                frame(size)
                    .frame(width: size.width, height: size.height)
                    .position(x: geo.size.width / 2, y: geo.size.height / 2)
            }
            .padding(.horizontal, 8)

            VStack(spacing: 10) {
                Slider(
                    value: Binding(get: { session.seconds }, set: { session.show($0) }), in: 0...max(0.01, session.grid.duration)
                )
                .disabled(session.isBusy)
                .accessibilityLabel("Place in Clip")
                .accessibilityValue(YapCameraReadout.clock(session.seconds))
                .accessibilityIdentifier("cover_scrubber")
                if !session.recipe.options.coversEveryFace, !session.isBusy, session.plan == nil {
                    YapCoverFacesChip(count: session.faces.count, action: session.coverEveryFace)
                }
                if session.phase == .review { lost }
                if session.hasSound {
                    Toggle("Remove Sound", isOn: Binding(
                        get: { session.recipe.options.removeAudio }, set: { session.removeSound($0) }
                    ))
                    .font(.callout)
                    .frame(minHeight: 44)
                    .disabled(session.isBusy)
                    .accessibilityHint("A voice can say who somebody is")
                    .accessibilityIdentifier("cover_remove_sound")
                }
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(isWarning ? YapTheme.danger : Color.white.opacity(0.7))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("cover_message")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
        }
        .background(Color.black.ignoresSafeArea())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .yapScreenAwake(.init(isRecording: session.isBusy, isCamera: true, isFilming: true))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cover_editor")
    }

    // MARK: The Frame

    private func frame(_ size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            if let picture = session.picture {
                Image(decorative: picture, scale: 1).resizable()
            }
            switch session.mask {
            case .covers(let rects):
                ForEach(Array(rects.enumerated()), id: \.offset) { _, rect in
                    Rectangle().fill(.black)
                        .overlay { Rectangle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5) }
                        .frame(width: rect.width * size.width, height: rect.height * size.height)
                        .offset(x: rect.x * size.width, y: rect.y * size.height)
                }
            case .fullFrameBlackout:
                // What is there is shown here alone, for the user to say whether it is to be covered.
                Color.black.opacity(0.55)
                Text("Fully black here")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let progress {
                Color.black.opacity(0.35)
                ProgressView(value: progress)
                    .tint(.white)
                    .frame(width: min(220, size.width * 0.7))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityIdentifier("cover_progress")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { place in
            session.tap(YapPagePoint(x: place.x / max(1, size.width), y: place.y / max(1, size.height)))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clip")
    }

    private var progress: Double? {
        switch session.phase {
        case .following(let part), .making(let part): part
        case .choosing, .review, .failed: nil
        }
    }

    private static func fit(_ size: CGSize, in space: CGSize) -> CGSize {
        let scale = min(space.width / size.width, space.height / size.height)
        return CGSize(width: max(1, size.width * scale), height: max(1, size.height * scale))
    }

    // MARK: What It Says

    private var isWarning: Bool { session.phase == .review || session.phase == .failed }

    private var message: String {
        switch session.phase {
        case .choosing:
            if session.isFull { return "That is as many as can be covered in one clip." }
            return session.recipe.targets.isEmpty
                ? "Tap a face, a screen or a card. It is covered in solid black for the whole clip."
                : "Tap a cover to remove it, or tap something else."
        case .following: return "Following it through the clip…"
        case .making: return "Covering…"
        case .review:
            return YapVideoRedactionPlan.blackoutNotice(seconds: session.plan?.blackoutSeconds ?? 0).map { "\($0). Tap Cover It to save it so." }
                ?? "Nothing is fully black. Tap Cover It to save."
        case .failed: return "That couldn't be done. Nothing has changed."
        }
    }

    /// Where it was lost. Each can be looked at, and let be when there is nothing to cover.
    private var lost: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(session.plan?.gaps ?? []) { gap in
                    HStack {
                        Button { session.show((gap.start + gap.end) / 2) } label: {
                            Label(gap.label, systemImage: "eye")
                                .monospacedDigit()
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows this part of the clip")
                        Toggle("Nothing to cover", isOn: Binding(get: { session.isCleared(gap) }, set: { session.clear(gap, $0) }))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .font(.footnote)
                }
            }
        }
        .frame(maxHeight: 132)
        .fixedSize(horizontal: false, vertical: (session.plan?.gaps.count ?? 0) <= 3)
        .accessibilityIdentifier("cover_gaps")
    }
}
