import SwiftUI
import UIKit
import YapCore
import YapVision

// "The Door": what is asked as a photo is on its way out, and never while one is taken. The faces in it are counted,
// on this iPhone. With more of them than there are people the user knows nearby, or with somebody near who asked not
// to be recorded, covering them is offered. Whose faces they are is not known here, and nothing looks for it.

/// Whoever can put covers over faces. Photos are done here. Another one can take clips on, and is asked first.
@MainActor
protocol YapFaceCovering: AnyObject {
    func canCover(_ moment: YapVisualMoment) -> Bool
    /// Paints them over for good, with the uncovered one in the vault. The moment as it is then, or `nil`.
    func cover(_ faces: [YapRedactionRect], in moment: YapVisualMoment) async -> YapVisualMoment?
}

@MainActor
final class YapPhotoFaceCovering: YapFaceCovering {
    func canCover(_ moment: YapVisualMoment) -> Bool { !moment.isVideo && !moment.isLocked && !moment.isRedacted }

    func cover(_ faces: [YapRedactionRect], in moment: YapVisualMoment) async -> YapVisualMoment? {
        let visual = YapVisualCaptureService.shared
        guard canCover(moment), await visual.redact(moment, with: YapRedactionRecipe(faces)) else { return nil }
        return visual.moment(moment.id)
    }
}

@MainActor
final class YapPhotoDoor {
    static let shared = YapPhotoDoor()

    /// Asked in this order.
    var covering: [YapFaceCovering] = [YapPhotoFaceCovering()]
    private weak var sheet: UIViewController?
    private var visual: YapVisualCaptureService { .shared }

    struct Page: Identifiable {
        let moment: YapVisualMoment
        let image: UIImage
        let faces: [YapRedactionRect]
        var id: UUID { moment.id }
    }

    enum Answer { case cover([UUID: [YapRedactionRect]]), asItIs, cancelled }

    /// The photos as they may go, or `nil` when they are not to. Most of the time nothing is asked.
    func ask(_ moments: [YapVisualMoment], from presenter: () -> UIViewController?) async -> [YapVisualMoment]? {
        guard !visual.isLockedNow() else { return nil }
        let isGhostNearby = visual.isGhostNearby, people = peopleNearby
        var pages: [Page] = []
        var isDefault = false
        for moment in moments where covering.contains(where: { $0.canCover(moment) }) {
            guard let image = await visual.images.image(filename: moment.imageFilename, maxPixel: YapVisualImageProcessor.maxLongEdge),
                  let picture = image.cgImage else { continue }
            let found = await Task.detached(priority: .userInitiated) { YapCameraVision.faces(in: picture) }.value
            // It could not be told, and somebody is near who asks not to be seen.
            if found == nil, isGhostNearby { return nil }
            guard let faces = found, let offer = YapPhotoDoorPolicy.offer(
                faces: faces.count, peopleNearby: people, isGhostNearby: isGhostNearby, isAlreadyCovered: moment.isRedacted) else { continue }
            pages.append(Page(moment: moment, image: image, faces: faces))
            isDefault = isDefault || offer.coversByDefault
        }
        guard !visual.isLockedNow() else { return nil }
        guard !pages.isEmpty else { return moments }
        guard let presenter = presenter() else { return nil }
        switch await show(pages, coversByDefault: isDefault, from: presenter) {
        case .cancelled: return nil
        case .asItIs: return visual.isLockedNow() ? nil : moments
        case .cover(let chosen):
            var covered: [UUID: YapVisualMoment] = [:]
            for page in pages {
                guard let faces = chosen[page.id], !faces.isEmpty else { continue }
                guard !visual.isLockedNow(), let by = covering.first(where: { $0.canCover(page.moment) }),
                      let done = await by.cover(faces, in: page.moment) else { return nil }
                covered[page.id] = done
            }
            return visual.isLockedNow() ? nil : moments.map { covered[$0.id] ?? $0 }
        }
    }

    /// The user, and whoever of their contacts is linked with this iPhone.
    private var peopleNearby: Int {
        guard let app = visual.app else { return 0 }
        return 1 + app.yapper.snapshot.book.contacts.filter { app.chats.status.linked.contains($0.id) }.count
    }

    private func show(_ pages: [Page], coversByDefault: Bool, from presenter: UIViewController) async -> Answer {
        await withCheckedContinuation { done in
            var waiting: CheckedContinuation<Answer, Never>? = done
            func answer(_ answer: Answer) {
                waiting?.resume(returning: answer)
                waiting = nil
            }
            let host = YapDoorHost(rootView: YapPhotoDoorView(pages: pages, coversByDefault: coversByDefault) { [weak self] given in
                guard let sheet = self?.sheet else { return answer(given) }
                // Whatever comes next is presented where this was.
                sheet.dismiss(animated: true) { answer(given) }
            })
            host.onGone = { answer(.cancelled) }
            host.overrideUserInterfaceStyle = .dark
            host.sheetPresentationController?.prefersGrabberVisible = true
            sheet = host
            presenter.present(host, animated: true)
        }
    }

    /// Privacy Lock came on.
    func dismiss() { sheet?.presentingViewController?.dismiss(animated: false) }
}

private final class YapDoorHost: UIHostingController<YapPhotoDoorView> {
    var onGone: () -> Void = {}

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { onGone() }
    }
}

/// The photo with its faces covered as they would be. A tap on one spares it.
struct YapPhotoDoorView: View {
    let pages: [YapPhotoDoor.Page]
    let coversByDefault: Bool
    let answer: (YapPhotoDoor.Answer) -> Void

    @State private var spared: [UUID: Set<Int>] = [:]
    @State private var shown: UUID?

    private func covered(_ page: YapPhotoDoor.Page) -> [YapRedactionRect] {
        YapPhotoDoorPolicy.covered(page.faces, sparing: spared[page.id] ?? [])
    }

    private var count: Int { pages.reduce(0) { $0 + covered($1).count } }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(pages.count == 1 ? "Before it goes" : "Before they go").font(.headline)
                Text("Tap a face to leave it as it is.").font(.subheadline).foregroundStyle(.secondary)
            }
            .padding(.top, 24)
            TabView(selection: $shown) {
                ForEach(pages) { page in photo(page).tag(Optional(page.id)) }
            }
            .tabViewStyle(.page(indexDisplayMode: pages.count > 1 ? .automatic : .never))
            VStack(spacing: 10) {
                Button {
                    YapHaptics.light()
                    answer(.cover(Dictionary(uniqueKeysWithValues: pages.map { ($0.id, covered($0)) })))
                } label: {
                    Text(YapPhotoDoorPolicy.Offer(faces: count, coversByDefault: coversByDefault).title)
                        .font(.headline)
                        .foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(Color.white, in: Capsule())
                }
                .disabled(count == 0)
                .opacity(count == 0 ? 0.4 : 1)
                .accessibilityIdentifier("door_cover_faces")
                Button { answer(.asItIs) } label: {
                    Text(pages.count == 1 ? "Send It as It Is" : "Send Them as They Are")
                        .font(coversByDefault ? .subheadline : .headline)
                        .foregroundStyle(.white.opacity(coversByDefault ? 0.7 : 1))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("door_send_as_it_is")
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
        .background(Color.black.ignoresSafeArea())
        .onReceive(YapVisualCaptureService.shared.$isPrivacyLocked) { if $0 { answer(.cancelled) } }
        .accessibilityIdentifier("photo_door")
    }

    private func photo(_ page: YapPhotoDoor.Page) -> some View {
        GeometryReader { geo in
            let size = page.image.size, scale = min(geo.size.width / max(1, size.width), geo.size.height / max(1, size.height))
            let frame = CGSize(width: size.width * scale, height: size.height * scale)
            ZStack(alignment: .topLeading) {
                Image(uiImage: page.image).resizable().frame(width: frame.width, height: frame.height)
                ForEach(Array(page.faces.enumerated()), id: \.offset) { index, face in
                    let isSpared = spared[page.id]?.contains(index) == true
                    let rect = CGRect(x: face.x * frame.width, y: face.y * frame.height, width: face.width * frame.width, height: face.height * frame.height)
                    Button {
                        YapHaptics.selection()
                        spared[page.id, default: []].formSymmetricDifference([index])
                    } label: {
                        Rectangle()
                            .fill(Color.black.opacity(isSpared ? 0.001 : 1))
                            .overlay { if isSpared { Rectangle().strokeBorder(.white.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) } }
                            .frame(width: rect.width, height: rect.height)
                            // A small face is as easy to tap.
                            .padding(max(0, (44 - min(rect.width, rect.height)) / 2))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .position(x: rect.midX, y: rect.midY)
                    .accessibilityLabel("Face \(index + 1)")
                    .accessibilityValue(isSpared ? "Left as it is" : "Covered")
                }
            }
            .frame(width: frame.width, height: frame.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 16)
    }
}
