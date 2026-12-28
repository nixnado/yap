import Combine
import SwiftUI
import YapCore

// What the photographer sets on the camera besides the lens: Natural, the shape and the film recipe.
// The camera has one of these and asks it at a few places: as the shutter is pressed, for what the
// viewfinder shows, and for what a deck shows.

/// The film recipe over the viewfinder's picture. Its grain is only in the photo.
///
/// Natural by itself is not drawn: what it leaves out is done to photos and never to the viewfinder.
struct YapFilmStage: YapViewfinderStage, Equatable {
    let grade: YapFilmGrade
    /// As the frames come, and at most thirty a second once the iPhone is warm: each is drawn as large as the screen.
    var interval: TimeInterval = 0
    static let warmInterval: TimeInterval = 1.0 / 30
    private let cube: Cube

    init(grade: YapFilmGrade) {
        self.grade = grade
        cube = Cube(grade)
    }

    func draw(_ frame: CIImage) -> CIImage { cube.draw(frame) }

    static func == (one: YapFilmStage, other: YapFilmStage) -> Bool { one.grade == other.grade }

    /// The one filter for every frame, with the table in it, and not a new one 60 times a second. A
    /// filter is for one thread at a time.
    private final class Cube: @unchecked Sendable {
        private let lock = NSLock()
        private let filter: CIFilter
        private let halation: Double

        init(_ grade: YapFilmGrade) {
            filter = YapFilmDeveloper.filter(for: grade)
            halation = grade.halation
        }

        func draw(_ frame: CIImage) -> CIImage {
            lock.withLock {
                let input = halation > 0.04 ? YapFilmDeveloper.halation(halation, over: frame, radiusScale: 0.75) : frame
                filter.setValue(input, forKey: kCIInputImageKey)
                // The camera wants its frame back.
                defer { filter.setValue(nil, forKey: kCIInputImageKey) }
                return filter.outputImage ?? frame
            }
        }
    }
}

@MainActor
final class YapCameraCraft: ObservableObject {
    nonisolated static let naturalKey = "yap.camera.natural"
    nonisolated static let ratioKey = "yap.camera.ratio"
    nonisolated static let rebateKey = "yap.camera.rebate"

    @AppStorage(naturalKey) var isNatural = true
    @AppStorage(ratioKey) var ratio = YapCameraAspectRatio.native
    @AppStorage(rebateKey) var rebate = YapFilmRebateStyle.none
    /// The recipe that is chosen, by its number. What it is called is only asked for to be shown.
    @AppStorage("yap.camera.recipe") private(set) var recipeID = ""
    /// Live film intensity override (`0.25...1.0`) dialed via left-edge viewfinder slide.
    @Published private(set) var liveStrength: Double = 1.0

    /// The page with the recipes is up.
    @Published var isShowingRecipes = false
    /// The recipe for the viewfinder. `nil` without one, and nothing is drawn then.
    @Published private(set) var stage: YapFilmStage?
    /// Where the camera's picture is on the screen.
    var viewport = YapFramelineViewport(width: 0, height: 0, isLandscape: false)

    let store: YapFilmRecipeStore
    private var subscription: AnyCancellable?
    private var loading: Task<Void, Never>?

    init(store: YapFilmRecipeStore? = nil) {
        self.store = store ?? .shared
        // It says so before it changes.
        subscription = self.store.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.recipesChanged() }
        refreshStage()
    }

    /// The camera is closed. Privacy Lock coming on later finds nothing in memory.
    deinit {
        loading?.cancel()
        YapFilmRecipeStore.forgetDrawn()
    }

    private var recipe: YapFilmRecipe? {
        guard var active = store.armed(recipeID) else { return nil }
        if abs(liveStrength - 1.0) > 0.005 {
            active.strength = min(1.0, max(0.25, active.strength * liveStrength))
        }
        return active
    }

    func choose(_ id: UUID?) {
        recipeID = id?.uuidString ?? ""
        liveStrength = 1.0
        refreshStage()
    }

    /// Steps across `Clean` (`nil`) and all 14 built-in film stocks during horizontal viewfinder swipe.
    /// Returns `(code, name)` for the embossed film-advance stamp.
    @discardableResult
    func stepBuiltInFilm(by delta: Int) -> (code: String, name: String)? {
        guard delta != 0, store.isOpen() else { return nil }
        let stocks = YapBuiltInFilmStock.all
        let total = stocks.count + 1 // index 0 = Clean
        let currentIndex: Int = {
            guard !recipeID.isEmpty, let uuid = UUID(uuidString: recipeID),
                  let idx = stocks.firstIndex(where: { $0.id == uuid }) else { return 0 }
            return idx + 1
        }()
        let nextIndex = ((currentIndex + delta) % total + total) % total
        guard nextIndex != currentIndex else { return nil }
        if nextIndex == 0 {
            choose(nil)
            return ("CLEAN", "Honest Sensor")
        }
        let stock = stocks[nextIndex - 1]
        choose(stock.id)
        return (stock.code, stock.name)
    }

    /// Active built-in film stock code, if any (`nil` when Clean).
    var activeFilmCode: String? {
        guard !recipeID.isEmpty, let uuid = UUID(uuidString: recipeID) else { return nil }
        return YapBuiltInFilmStock.stock(id: uuid)?.code ?? recipe.map { String($0.name.prefix(6)).uppercased() }
    }

    var hasActiveFilm: Bool { recipe != nil }

    /// Adjusts the live intensity (`0.25...1.0`) of the active film stock for both viewfinder and shutter.
    func setLiveStrength(_ value: Double) {
        let clamped = min(1.0, max(0.25, value))
        guard abs(clamped - liveStrength) >= 0.01 else { return }
        liveStrength = clamped
        refreshStage()
    }

    /// Privacy Lock came on. What is chosen stays chosen, and nothing of its table is kept in memory.
    func close() {
        isShowingRecipes = false
        loading?.cancel()
        if stage != nil { stage = nil }
        YapFilmRecipeStore.forgetDrawn()
    }

    /// - Parameter showsName: the name is asked for, and with it the saved settings whether it may be shown.
    func state(showsName: Bool) -> YapCameraCraftState {
        let activeName: String? = {
            guard showsName, !recipeID.isEmpty, store.isOpen() else { return nil }
            return store.armed(recipeID)?.name
        }()
        return YapCameraCraftState(
            isNatural: isNatural, ratio: ratio, hasRecipe: recipe != nil,
            recipeName: activeName, rebate: rebate
        )
    }

    func applyKit(_ kit: YapCameraKit) {
        isNatural = kit.isNatural
        ratio = kit.ratio
        rebate = kit.rebate
        choose(kit.stockID)
    }

    /// Everything a kit sets is as it sets it.
    func has(_ kit: YapCameraKit) -> Bool {
        ratio == kit.ratio && rebate == kit.rebate && isNatural == kit.isNatural && recipeID == (kit.stockID?.uuidString ?? "")
    }

    /// What the photo that is about to be taken is to become.
    ///
    /// - Parameter kind: what it is taken as. What is there to be read is taken as it is, as Day Look
    ///   leaves it: the recipe could not be taken out of it again, and its text is read from the photo.
    /// - Parameter hasPage: a page's edge is on the screen. It is laid flat, and there is no shape to cut.
    ///
    /// The camera's own picture is kept beside it whatever this is (`YapPhotoNegative`), so that none of it is for good.
    func atShutter(kind: YapVisualMomentKind, hasPage: Bool) -> YapFilmOrder {
        let isBypassed = YapFilmRecipe.isBypassed(kind: kind, hasPage: hasPage)
        let activeRecipe = isBypassed ? nil : recipe
        let stockCode: String? = activeRecipe.map { rec in
            YapBuiltInFilmStock.stock(id: rec.id)?.code ?? String(rec.name.prefix(8))
        }
        let order = YapFilmOrder(
            recipe: activeRecipe,
            isNatural: isNatural && !isBypassed,
            ratio: hasPage ? .native : ratio,
            rebate: isBypassed ? .none : rebate,
            stockCode: stockCode,
            capturedAt: Date(),
            viewport: viewport
        )
        return order
    }

    private func recipesChanged() {
        if !recipeID.isEmpty, recipe == nil { recipeID = "" }
        refreshStage()
    }

    /// The table is read and set up off the main thread. The photo does not wait for this. Under Privacy
    /// Lock there is none, and whoever starts the camera again asks for it again.
    func refreshStage() {
        loading?.cancel()
        guard let recipe, store.isOpen() else {
            if stage != nil { stage = nil }
            YapFilmRecipeStore.forgetDrawn()
            return
        }
        loading = Task { [weak self] in
            let grade = await Task.detached(priority: .userInitiated) { YapFilmRecipeStore.grade(recipe) }.value
            guard !Task.isCancelled, let self else { return }
            // The lock can have come on while it was read.
            let next = store.isOpen() ? grade.map(YapFilmStage.init) : nil
            if stage != next { stage = next }
        }
    }
}
