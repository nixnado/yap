import Combine
import CoreGraphics
import Foundation
import YapCore
import YapVision

/// "Cover It", from the tap on a face or a screen until the clip was made anew: the page it is chosen on
/// goes by this.
///
/// It has a copy of the clip as it was filmed for as long as it is there. That, and whatever is under
/// way, goes with `end()`, which Privacy Lock comes to as well.
@MainActor
final class YapClipCoverSession: ObservableObject {
    enum Phase: Equatable {
        case choosing
        /// Something is being looked for, or followed through the clip.
        case following(Double)
        /// It was lost somewhere. Nothing is made yet: the user sees where it will be black.
        case review
        case making(Double)
        case failed
    }

    let moment: YapVisualMoment
    let grid: YapVideoFrameGrid
    let hasSound: Bool
    /// Upright, as it is shown.
    let size: CGSize

    @Published private(set) var phase = Phase.choosing
    @Published private(set) var picture: CGImage?
    @Published private(set) var seconds = 0.0
    @Published private(set) var recipe: YapVideoRedactionRecipe
    /// What will be painted. `nil` until it was followed, and again once something else is chosen.
    @Published private(set) var plan: YapVideoRedactionPlan?
    @Published private(set) var faces: [YapVideoRedactionTarget] = []

    private let clip: YapStagedMoment
    private let gate: YapVideoRedactionGate
    private let pictures: YapClipPictures
    private let tracker: any YapVideoMaskTrackingProvider
    /// Makes the clip. Returns whether it is there.
    private let save: (YapClipCoverSession, YapVideoRedactionPlan) async -> Bool
    private var tracks: YapVideoRedactionTracks?
    private var loading: Task<Void, Never>?

    /// - Parameter faces: what "Cover N Faces" was tapped for. They are covered without another tap.
    init(
        moment: YapVisualMoment, clip: YapStagedMoment, gate: YapVideoRedactionGate, pictures: YapClipPictures,
        faces: [YapVideoRedactionTarget], tracker: any YapVideoMaskTrackingProvider = YapVisionMaskTracker(),
        save: @escaping (YapClipCoverSession, YapVideoRedactionPlan) async -> Bool
    ) {
        self.moment = moment
        self.clip = clip
        self.gate = gate
        self.pictures = pictures
        self.tracker = tracker
        self.save = save
        self.faces = faces
        grid = pictures.grid
        // Without sound there is none to remove.
        hasSound = pictures.hasAudio
        size = CGSize(width: max(1, moment.video?.pixelWidth ?? 1), height: max(1, moment.video?.pixelHeight ?? 1))
        // Where a stretch was cleared is asked again: it goes by what is followed this time.
        recipe = YapVideoRedactionRecipe(
            targets: moment.videoRedaction?.targets ?? [], options: moment.videoRedaction?.options ?? YapVideoRedactionOptions()
        )
        show(faces.first?.time ?? 0)
        guard faces.isEmpty else {
            coverEveryFace()
            cover()
            return
        }
        Task { [weak self, url = clip.url, gate] in
            let found = try? await tracker.faces(inMovieAt: url, isAllowed: { gate.isOpen })
            guard let self, let found, gate.isOpen else { return }
            self.faces = YapCoverFaces.targets(in: found)
        }
    }

    var clipURL: URL { clip.url }
    var clipGate: YapVideoRedactionGate { gate }

    var isBusy: Bool {
        switch phase {
        case .following, .making: true
        case .choosing, .review, .failed: false
        }
    }

    var isFull: Bool { recipe.targets.count >= YapVideoRedactionRecipe.limit }

    /// Everything goes: the copy, the picture, and whatever is being made.
    func end() {
        gate.close()
        loading?.cancel()
        picture = nil
        plan = nil
        tracks = nil
        clip.remove()
    }

    // MARK: Looking

    func show(_ seconds: Double) {
        self.seconds = min(max(0, seconds.isFinite ? seconds : 0), grid.duration)
        guard loading == nil else { return }
        // One picture at a time, and always the last one that was asked for.
        loading = Task { [weak self] in
            while let self, !Task.isCancelled {
                let wanted = self.seconds
                let next = await self.pictures.picture(at: wanted)
                guard !Task.isCancelled, self.gate.isOpen else { break }
                self.picture = next
                if self.seconds == wanted { break }
            }
            self?.loading = nil
        }
    }

    /// What is covered in the frame that is shown, as far as that is known.
    var mask: YapVideoRedactionFrameMask {
        if let plan { return plan.mask(at: min(seconds, grid.duration - grid.frameDuration / 2)) }
        let shown = grid.nearestIndex(to: seconds)
        return .covers(recipe.targets.filter { $0.kind == .manualRegion || grid.nearestIndex(to: $0.time) == shown }
            .compactMap { $0.cover(at: $0.rect, padding: recipe.options.paddingFraction) })
    }

    // MARK: Choosing

    /// Covers what was tapped, or takes the cover off that is there.
    func tap(_ point: YapPagePoint) {
        guard !isBusy else { return }
        let shown = grid.nearestIndex(to: seconds)
        if let index = recipe.targets.lastIndex(where: { grid.nearestIndex(to: $0.time) == shown && $0.rect.contains(point) }) {
            remove(at: index)
            return
        }
        guard !isFull else { return }
        phase = .following(0)
        let at = seconds
        Task { [weak self, tracker, url = clip.url, gate] in
            let target = try? await tracker.target(at: point, seconds: at, inMovieAt: url)
            guard let self, gate.isOpen else { return }
            guard let target else {
                self.phase = .failed
                return
            }
            self.choose(self.recipe.targets + [target])
            YapHaptics.light()
        }
    }

    func undo() {
        guard !isBusy, !recipe.targets.isEmpty else { return }
        remove(at: recipe.targets.count - 1)
    }

    /// Without one of its faces it is not every face any more.
    private func remove(at index: Int) {
        var targets = recipe.targets
        if targets.remove(at: index).kind == .face { recipe.options.coversEveryFace = false }
        choose(targets)
    }

    /// The faces that were found, and every other that turns up.
    func coverEveryFace() {
        guard !isBusy else { return }
        recipe.options.coversEveryFace = true
        choose(recipe.targets.filter { $0.kind != .face } + faces)
        if let first = faces.first { show(first.time) }
    }

    func removeSound(_ isRemoved: Bool) {
        guard !isBusy else { return }
        recipe.options.removeAudio = isRemoved
    }

    private func choose(_ targets: [YapVideoRedactionTarget]) {
        recipe = YapVideoRedactionRecipe(targets: targets, options: recipe.options)
        tracks = nil
        plan = nil
        phase = .choosing
    }

    // MARK: Where It Was Lost

    func isCleared(_ gap: YapVideoRedactionGap) -> Bool { recipe.clearances.contains(YapVideoRedactionClearance(gap)) }

    /// The user looked, and says whether there is something to cover.
    func clear(_ gap: YapVideoRedactionGap, _ isCleared: Bool) {
        guard phase == .review, let tracks else { return }
        recipe.clearances.removeAll { $0 == YapVideoRedactionClearance(gap) }
        if isCleared { recipe.clearances.append(YapVideoRedactionClearance(gap)) }
        plan = YapVideoRedactionPlanner.plan(recipe, from: tracks)
    }

    // MARK: Covering

    /// Follows what was chosen, and makes the clip. Where something was lost it stops in between, and is
    /// asked a second time.
    func cover() {
        guard !isBusy, !recipe.isEmpty else { return }
        if let plan, phase == .review || phase == .failed {
            make(plan)
            return
        }
        phase = .following(0)
        let targets = recipe.targets, everyFace = recipe.options.coversEveryFace
        Task { [weak self, tracker, url = clip.url, gate] in
            let followed = await Task.detached(priority: .userInitiated) {
                try? await tracker.track(targets, coversEveryFace: everyFace, inMovieAt: url, isAllowed: { gate.isOpen }) { part in
                    Task { @MainActor in self?.progressed(.following(part)) }
                }
            }.value
            guard let self, gate.isOpen else { return }
            guard let followed else {
                self.phase = .failed
                YapHaptics.warning()
                return
            }
            let plan = YapVideoRedactionPlanner.plan(self.recipe, from: followed)
            self.tracks = followed
            self.plan = plan
            guard plan.blackoutFrames == 0 else {
                self.phase = .review
                if let first = plan.gaps.first { self.show((first.start + first.end) / 2) }
                YapHaptics.warning()
                return
            }
            self.make(plan)
        }
    }

    private func make(_ plan: YapVideoRedactionPlan) {
        phase = .making(0)
        Task { [weak self] in
            guard let self, await !self.save(self, plan), self.gate.isOpen else { return }
            self.phase = .failed
            YapHaptics.warning()
        }
    }

    /// Never back, and not once it is over.
    func progressed(_ next: Phase) {
        switch (phase, next) {
        case (.following(let before), .following(let part)) where part > before + 0.01: phase = next
        case (.making(let before), .making(let part)) where part > before + 0.01: phase = next
        default: break
        }
    }
}
