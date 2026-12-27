import SwiftUI
import YapCore
import YapVision

/// "Cover 2 Faces". It knows nothing of where it is put: whoever has the faces has it.
struct YapCoverFacesChip: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        if count > 0 {
            Button(action: action) {
                Label(YapCoverFaces.title(count), systemImage: "face.dashed.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .yapViewerGlass(in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Covers every face in the clip with solid black")
            .accessibilityIdentifier("cover_faces_chip")
        }
    }
}

/// The chip over a clip that was just filmed, once faces were found in it. Nothing until then, and
/// nothing on any other clip.
struct YapCoverFacesOffer: View {
    let moment: YapVisualMoment?
    /// It is locked, or may not be shown.
    let isHidden: Bool
    let cover: ([YapVideoRedactionTarget]) -> Void

    @State private var found: (clip: String, faces: [YapVideoRedactionTarget])?

    private var clip: YapVisualMoment? {
        moment.flatMap { !isHidden && YapCoverFaces.isOffered(for: $0, isPrivacyLocked: isHidden) ? $0 : nil }
    }

    var body: some View {
        ZStack {
            if let clip, let found, found.clip == clip.imageFilename {
                YapCoverFacesChip(count: found.faces.count) { cover(found.faces) }
            }
        }
        .task(id: clip?.imageFilename) {
            found = nil
            // Not of a clip that is only being flicked past.
            guard let clip, await YapPolling.pause(0.6) else { return }
            let faces = await Self.faces(in: clip)
            guard !Task.isCancelled else { return }
            found = (clip.imageFilename, faces)
        }
    }

    private static func faces(in moment: YapVisualMoment) async -> [YapVideoRedactionTarget] {
        let visual = YapVisualCaptureService.shared
        guard let gate = visual.coverGate(), let copy = await visual.clipForCovers(of: moment) else { return [] }
        defer { copy.remove() }
        let seen = try? await YapVisionMaskTracker().faces(inMovieAt: copy.url, isAllowed: { gate.isOpen })
        guard gate.isOpen, !visual.isLockedNow() else { return [] }
        return YapCoverFaces.targets(in: seen ?? [])
    }
}
