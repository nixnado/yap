import Foundation

// "The Negative Stays". The film, the shape and the border are chosen in the camera and seen in it, and the
// photo that is kept has them. Beside it is the whole picture as the camera took it, with nothing done to it,
// and what was done to make the one of the other. So any of it can be changed or taken back later.
//
// The negative is the photo as much as the photo is. It is in the record, and so it is locked, covered,
// deleted and cleared in the same step (`YapVisualMomentVault`), and a file no record names is deleted. It
// stays on this iPhone: a Mac and Photos are sent the developed photo and nothing else.

/// What was done to a negative. All of it can be done again, and none of it is in the negative.
public struct YapDevelopRecipe: Codable, Equatable, Sendable {
    public var film: YapFilmRecipe?
    public var isNatural: Bool
    public var ratio: YapCameraAspectRatio
    public var rebate: YapFilmRebateStyle
    public var stockCode: String?
    /// What the viewfinder showed of the picture: a shape is cut from that, then and later.
    public var viewport: YapFramelineViewport

    public init(
        film: YapFilmRecipe? = nil, isNatural: Bool = false, ratio: YapCameraAspectRatio = .native,
        rebate: YapFilmRebateStyle = .none, stockCode: String? = nil, viewport: YapFramelineViewport
    ) {
        self.film = film
        self.isNatural = isNatural
        self.ratio = ratio
        self.rebate = rebate
        self.stockCode = stockCode
        self.viewport = viewport
    }

    /// The photo is other than the negative.
    public var isAnything: Bool { film != nil || isNatural || ratio != .native || rebate != .none }

    /// The negative as it is, with the same viewfinder.
    public var cleared: YapDevelopRecipe { YapDevelopRecipe(viewport: viewport) }

    private enum CodingKeys: String, CodingKey { case film, isNatural, ratio, rebate, stockCode, viewport }

    /// A film that cannot be read costs the film, and not the shape.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            film: try? c.decodeIfPresent(YapFilmRecipe.self, forKey: .film),
            isNatural: (try? c.decodeIfPresent(Bool.self, forKey: .isNatural)) ?? false,
            ratio: (try? c.decodeIfPresent(YapCameraAspectRatio.self, forKey: .ratio)) ?? .native,
            rebate: (try? c.decodeIfPresent(YapFilmRebateStyle.self, forKey: .rebate)) ?? .none,
            stockCode: c.yapString(.stockCode),
            viewport: (try? c.decodeIfPresent(YapFramelineViewport.self, forKey: .viewport))
                ?? YapFramelineViewport(width: 0, height: 0, isLandscape: false)
        )
    }
}

public struct YapPhotoNegative: Codable, Equatable, Sendable {
    /// Large enough for a square or a panorama cut from it to be as large as a photo that is kept.
    public static let maxLongEdge = 3_600
    public static let jpegQuality = 0.86

    /// `<uuid>.negative.jpg` inside `visual-moments/`. Never a path.
    public var filename: String
    public var recipe: YapDevelopRecipe
    /// The light it was taken in, for which film to show first (`YapFilmOrderPolicy`).
    public var kelvin: Double?
    public var iso: Double?

    public init(filename: String = YapPhotoNegative.filename(for: UUID()), recipe: YapDevelopRecipe, kelvin: Double? = nil, iso: Double? = nil) {
        self.filename = filename
        self.recipe = recipe
        self.kelvin = kelvin.flatMap { $0.isFinite ? $0.rounded() : nil }
        self.iso = iso.flatMap { $0.isFinite ? $0.rounded() : nil }
    }

    private static let suffix = ".negative.jpg"

    public static func filename(for id: UUID) -> String { id.uuidString.lowercased() + suffix }

    /// A UUID and `.negative.jpg`, nothing else: no slash, no dot-dot.
    public static func isValidFilename(_ filename: String) -> Bool {
        guard filename.hasSuffix(suffix), filename.utf8.count == 36 + suffix.utf8.count else { return false }
        return UUID(uuidString: String(filename.dropLast(suffix.count))) != nil
    }
}

#if canImport(ImageIO) && canImport(CoreGraphics)
public extension YapPhotoNegative {
    /// The camera's own file as a negative: upright, large, and with nothing in it of when and where.
    static func jpeg(of file: Data) -> Data? {
        YapVisualImageProcessor.decode(file, maxPixel: maxLongEdge).flatMap { YapVisualImageProcessor.jpegData($0, quality: jpegQuality) }
    }
}
#endif

/// Which film to show first after the shot, from the light it was taken in. All of them are there: this only
/// says in which order.
public enum YapFilmOrderPolicy {
    /// - Parameters:
    ///   - kelvin: the light's temperature, as the camera balanced for it.
    ///   - iso: how far the sensor was turned up.
    public static func sorted(_ stocks: [YapBuiltInFilmStock], kelvin: Double?, iso: Double?) -> [YapBuiltInFilmStock] {
        guard kelvin?.isFinite == true || iso?.isFinite == true else { return stocks }
        let isTungsten = kelvin.map { $0 < 3_900 } ?? false, isDark = iso.map { $0 >= 800 } ?? false, isBright = iso.map { $0 <= 125 } ?? false
        func score(_ stock: YapBuiltInFilmStock) -> Int {
            let speed = Int(stock.isoLabel.filter(\.isNumber)) ?? 400
            var score = 0
            if isTungsten { score += stock.code == "800T" ? 4 : stock.code == "500T" ? 3 : 0 }
            if isDark { score += speed >= 800 ? 3 : speed >= 400 ? 2 : 0 }
            if isBright { score += speed <= 100 ? 3 : speed <= 200 ? 2 : 0 }
            if !isDark, !isBright { score += speed == 400 ? 1 : 0 }
            return score
        }
        // Those that are as good as each other stay as they were.
        return stocks.enumerated().sorted {
            let (one, other) = (score($0.element), score($1.element))
            return one != other ? one > other : $0.offset < $1.offset
        }.map(\.element)
    }
}

// MARK: - Store

public extension YapSharedStore {
    /// How much room the negatives have. Past it the oldest go, and their photos stay.
    static let visualNegativeByteLimit = 1_024 * 1_024 * 1_024

    /// The photo without anything done to it. `nil` for one behind a lock or under covers, whose negative is
    /// in the vault, and for one from before there were negatives.
    func negativeData(of moment: YapVisualMoment) -> Data? {
        guard !moment.isLocked, !moment.isRedacted, let name = moment.negative?.filename, YapPhotoNegative.isValidFilename(name) else { return nil }
        return (try? withSubfolder(Self.visualMomentsDirectoryName) { try $0.data(of: name, maximumBytes: .max - 1) }) ?? nil
    }

    /// Puts another print of the same negative in the photo's place.
    ///
    /// - Parameter jpeg: the negative with `recipe` done to it.
    @discardableResult
    func develop(id: UUID, as recipe: YapDevelopRecipe, jpeg: Data) -> YapVisualMoment? {
        guard !jpeg.isEmpty, let before = loadVisualMomentRecords().first(where: { $0.id == id }), !before.isLocked,
              !before.isRedacted, !before.isVideo, before.negative != nil else { return nil }
        var moment = before
        moment.imageFilename = YapVisualMoment.imageFilename(for: UUID())
        moment.negative?.recipe = recipe
        moment.needsUploadAgain()
        guard (try? withSubfolder(Self.visualMomentsDirectoryName, { try $0.save(jpeg, as: moment.imageFilename, replacingLinks: true) })) != nil else {
            removeVisualMomentFiles([moment.imageFilename])
            return nil
        }
        return replace(before, with: moment, made: [moment.imageFilename])
    }
}
