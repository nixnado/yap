import Foundation

// Curated built-in film stocks, film rebates, Camera Kits, and viewfinder EV compensation math.
// Strictly Foundation-only so all Optics math runs identically in host unit tests and app targets.

// MARK: - Built-in Film Stocks

/// A built-in, datasheet-inspired film emulsion generated deterministically into a 3D `YapCubeLUT`.
/// Zero external assets or network calls; ships ready to shoot on first launch alongside imported `.cube` files.
public struct YapBuiltInFilmStock: Identifiable, Equatable, Sendable {
    public struct Swatch: Equatable, Sendable {
        public let r: Double, g: Double, b: Double
        public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
    }

    public let id: UUID
    public let code: String
    public let name: String
    public let subtitle: String
    public let isoLabel: String
    /// Accent colors for the visual film-strip chip (top shadow tone, bottom highlight tone).
    public let swatchLow: Swatch
    public let swatchHigh: Swatch
    /// Default aesthetic parameters when first chosen.
    public let defaultGrain: Double
    public let defaultHalation: Double
    public let defaultContrast: Double
    public let defaultWarmth: Double

    let emulsion: YapFilmEmulsion
    public var isMonochrome: Bool { emulsion.silver != nil }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    /// Stable recipe representation for this built-in stock with optional user tweaks.
    public func makeRecipe(
        strength: Double = 1.0,
        grain: Double? = nil,
        halation: Double? = nil,
        pushPull: Double = 0.0,
        warmth: Double? = nil,
        contrast: Double? = nil
    ) -> YapFilmRecipe {
        YapFilmRecipe(
            id: id,
            name: name,
            cubeFileName: YapFilmRecipe.cubeFileName(for: id),
            strength: strength,
            grain: grain ?? defaultGrain,
            halation: halation ?? defaultHalation,
            pushPull: pushPull,
            warmth: warmth ?? defaultWarmth,
            contrast: contrast ?? defaultContrast
        )!
    }

    /// The film as a colour table, `side` colours a side: 17 takes about 1 ms.
    public func lut(side: Int = 17) -> YapCubeLUT {
        let side = max(2, min(YapCubeLUT.storedSide, side))
        return YapCubeLUT(side: side, values: YapFilmSynthesizer(emulsion).table(side: side))!
    }

    // MARK: - Curated Catalog (9 Stocks, then 5 of alo's Own)

    public static let all: [YapBuiltInFilmStock] = [
        // 1. Portra 400 — Warm skin tones, gentle rolled highlights, subtle teal shadows
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000001")!,
            code: "P400", name: "Portra 400", subtitle: "Warm skin & soft highlights", isoLabel: "ISO 400",
            swatchLow: Swatch(0.22, 0.28, 0.27), swatchHigh: Swatch(0.95, 0.80, 0.64),
            defaultGrain: 0.18, defaultHalation: 0.06, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.06, middle: 0.472, black: 0.018, white: 0.980, inset: 0.10, saturation: 0.96,
                density: 0.12, bleach: 0.55, reds: .init(turn: 3, chroma: 0.96), greens: .init(turn: -6, chroma: 0.84, light: 0.01),
                blues: .init(turn: -3, chroma: 0.90, light: 0.01), shadows: .init(-0.004, -0.002),
                middles: .init(0.002, 0.006), highlights: .init(0.002, 0.009), skinChroma: 1.02, skinLight: 0.008
            )
        ),
        // 2. Gold 200 — Nostalgic golden daylight amber & warm consumer punch
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000002")!,
            code: "G200", name: "Gold 200", subtitle: "Sunny golden nostalgia", isoLabel: "ISO 200",
            swatchLow: Swatch(0.30, 0.22, 0.14), swatchHigh: Swatch(0.98, 0.82, 0.42),
            defaultGrain: 0.24, defaultHalation: 0.08, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.14, middle: 0.466, black: 0.012, white: 0.978, inset: 0.08, saturation: 1.05,
                density: 0.16, bleach: 0.45, reds: .init(turn: 4, chroma: 1.04), greens: .init(turn: -6, chroma: 0.92),
                blues: .init(turn: -5, chroma: 0.86), shadows: .init(0.002, 0.005), middles: .init(0.003, 0.012),
                highlights: .init(0.001, 0.015), skinChroma: 1.02, skinLight: 0.010
            )
        ),
        // 3. CineStill 800T — Tungsten cinema teal shadows + vivid crimson halation
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000003")!,
            code: "800T", name: "CineStill 800T", subtitle: "Tungsten night & red halation", isoLabel: "ISO 800",
            swatchLow: Swatch(0.08, 0.24, 0.32), swatchHigh: Swatch(0.95, 0.34, 0.28),
            defaultGrain: 0.30, defaultHalation: 0.56, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.12, middle: 0.462, black: 0.016, white: 0.976, inset: 0.12, saturation: 0.98,
                density: 0.14, bleach: 0.60, reds: .init(turn: -2, chroma: 1.06), greens: .init(turn: 5, chroma: 0.74),
                blues: .init(turn: -7, chroma: 0.94), shadows: .init(-0.008, -0.011), middles: .init(-0.003, -0.006),
                highlights: .init(0.003, 0.004), skinChroma: 0.98, skinLight: 0.008
            )
        ),
        // 4. Tri-X 400 — Classic punchy street monochrome with silver bite
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000004")!,
            code: "TX400", name: "Tri-X 400", subtitle: "Punchy classic street B&W", isoLabel: "ISO 400",
            swatchLow: Swatch(0.09, 0.09, 0.10), swatchHigh: Swatch(0.92, 0.91, 0.89),
            defaultGrain: 0.38, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.34, middle: 0.450, black: 0.008, white: 0.982, highlights: .init(0.0005, 0.003),
                skinLight: 0.020, silver: (0.30, 0.56, 0.14)
            )
        ),
        // 5. HP5 Soft — Wide-latitude documentary monochrome with silky grays
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000005")!,
            code: "HP5", name: "HP5 Soft", subtitle: "Silky documentary monochrome", isoLabel: "ISO 400",
            swatchLow: Swatch(0.20, 0.21, 0.22), swatchHigh: Swatch(0.84, 0.85, 0.86),
            defaultGrain: 0.24, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.04, middle: 0.474, black: 0.030, white: 0.962, shadows: .init(-0.0005, -0.003),
                highlights: .init(0.0003, 0.002), silver: (0.26, 0.62, 0.12)
            )
        ),
        // 6. Velvia 50 — Vivid slide chrome, deep emerald & vibrant sunset magenta
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000006")!,
            code: "RVP50", name: "Velvia 50", subtitle: "Vivid slide-film color", isoLabel: "ISO 50",
            swatchLow: Swatch(0.08, 0.30, 0.22), swatchHigh: Swatch(0.94, 0.38, 0.56),
            defaultGrain: 0.06, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.24, middle: 0.446, black: 0.002, white: 0.990, inset: 0.05, saturation: 1.20,
                density: 0.20, bleach: 0.30, reds: .init(turn: -3, chroma: 1.06), greens: .init(turn: 5, chroma: 1.12, light: -0.01),
                blues: .init(turn: 0, chroma: 1.04, light: -0.010), shadows: .init(0.002, -0.005),
                middles: .init(0.002, 0.000), highlights: .init(0.002, 0.002), skinChroma: 1.00, skinLight: 0.022
            )
        ),
        // 7. Kodachrome 64 — Archival warm crimson, slate shadows, iconic density
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000007")!,
            code: "KR64", name: "Kodachrome 64", subtitle: "Archival reds & slate depth", isoLabel: "ISO 64",
            swatchLow: Swatch(0.16, 0.20, 0.26), swatchHigh: Swatch(0.86, 0.36, 0.24),
            defaultGrain: 0.12, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.20, middle: 0.450, black: 0.006, white: 0.978, inset: 0.07, saturation: 1.04,
                density: 0.21, bleach: 0.45, reds: .init(turn: -3, chroma: 1.14, light: -0.012),
                greens: .init(turn: -4, chroma: 0.82, light: -0.01), blues: .init(turn: -3, chroma: 0.92, light: -0.012),
                shadows: .init(-0.001, -0.006), middles: .init(0.002, 0.005), highlights: .init(0.002, 0.009),
                skinChroma: 1.00, skinLight: 0.018
            )
        ),
        // 8. Ektar 100 — Ultra-fine modern punch, crisp azure & bold scarlet
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000008")!,
            code: "EK100", name: "Ektar 100", subtitle: "Crisp fine-grain punch", isoLabel: "ISO 100",
            swatchLow: Swatch(0.10, 0.26, 0.44), swatchHigh: Swatch(0.96, 0.44, 0.28),
            defaultGrain: 0.05, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.18, middle: 0.460, black: 0.004, white: 0.988, inset: 0.06, saturation: 1.14,
                density: 0.18, bleach: 0.40, reds: .init(turn: 2, chroma: 1.08), greens: .init(turn: 2, chroma: 1.00),
                blues: .init(turn: -4, chroma: 1.08), shadows: .init(-0.003, -0.004), middles: .init(0.001, 0.002),
                highlights: .init(0.001, 0.004), skinChroma: 1.00, skinLight: 0.012
            )
        ),
        // 9. Superia 400 — Japanese street green-tinted shadows & airy pastel mids
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000001-4F11-4A01-9001-000000000009")!,
            code: "S400", name: "Superia 400", subtitle: "Cool green shadows & Tokyo air", isoLabel: "ISO 400",
            swatchLow: Swatch(0.12, 0.28, 0.20), swatchHigh: Swatch(0.84, 0.90, 0.86),
            defaultGrain: 0.22, defaultHalation: 0.05, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.06, middle: 0.468, black: 0.022, white: 0.976, inset: 0.10, saturation: 0.98,
                density: 0.12, bleach: 0.50, reds: .init(turn: -4, chroma: 1.00), greens: .init(turn: 4, chroma: 0.96),
                blues: .init(turn: -5, chroma: 0.94), shadows: .init(-0.009, 0.003), middles: .init(-0.005, 0.001),
                highlights: .init(-0.001, 0.003), skinChroma: 1.00
            )
        ),
        // 10. Daylight Paper — A clean print for every day. The least there is of a film
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000002-4F11-4A01-9001-000000000001")!,
            code: "PAPER", name: "Daylight Paper", subtitle: "Quiet light, alabaster highlights", isoLabel: "ISO 100",
            swatchLow: Swatch(0.34, 0.32, 0.30), swatchHigh: Swatch(0.80, 0.77, 0.71),
            defaultGrain: 0.08, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.05, middle: 0.468, black: 0.008, white: 0.984, inset: 0.08, saturation: 1.00,
                density: 0.10, bleach: 0.60, greens: .init(turn: -3, chroma: 0.92), blues: .init(turn: -1, chroma: 0.95),
                middles: .init(0.0005, 0.001), highlights: .init(0.001, 0.005)
            )
        ),
        // 11. Kyoto Mist — Open shadows, muted jade and slate, and skin left alone
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000002-4F11-4A01-9001-000000000002")!,
            code: "KYOTO", name: "Kyoto Mist", subtitle: "Jade, slate and rain", isoLabel: "ISO 400",
            swatchLow: Swatch(0.24, 0.33, 0.34), swatchHigh: Swatch(0.62, 0.74, 0.68),
            defaultGrain: 0.16, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 0.96, middle: 0.486, black: 0.036, white: 0.970, inset: 0.13, saturation: 0.86,
                density: 0.08, bleach: 0.60, reds: .init(turn: 2, chroma: 0.92), greens: .init(turn: 12, chroma: 0.74, light: 0.01),
                blues: .init(turn: -2, chroma: 0.74), shadows: .init(-0.005, -0.005), middles: .init(-0.003, -0.001),
                highlights: .init(-0.001, 0.003), skinChroma: 0.98, skinLight: 0.012
            )
        ),
        // 12. Amber Hour — Late sun on a wall, brown shadows and a little glow
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000002-4F11-4A01-9001-000000000003")!,
            code: "AMBER", name: "Amber Hour", subtitle: "Last light, espresso shadows", isoLabel: "ISO 200",
            swatchLow: Swatch(0.22, 0.13, 0.08), swatchHigh: Swatch(0.92, 0.68, 0.38),
            defaultGrain: 0.20, defaultHalation: 0.16, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.10, middle: 0.456, black: 0.012, white: 0.972, inset: 0.10, saturation: 1.00,
                density: 0.20, bleach: 0.45, reds: .init(turn: 5, chroma: 1.02), greens: .init(turn: -7, chroma: 0.76),
                blues: .init(turn: -4, chroma: 0.72), shadows: .init(0.005, 0.009), middles: .init(0.004, 0.013),
                highlights: .init(0.003, 0.018), skinChroma: 1.00, skinLight: 0.012
            )
        ),
        // 13. Silver Gelatin — Little red gets through, as on old plates, and faces are lifted back up
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000002-4F11-4A01-9001-000000000004")!,
            code: "AG", name: "Silver Gelatin", subtitle: "Luminous skin, obsidian blacks", isoLabel: "ISO 100",
            swatchLow: Swatch(0.05, 0.05, 0.05), swatchHigh: Swatch(0.74, 0.73, 0.70),
            defaultGrain: 0.14, defaultHalation: 0.00, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.20, middle: 0.456, black: 0.004, white: 0.976, shadows: .init(0.0008, 0.002),
                middles: .init(0.0008, 0.003), highlights: .init(0.0008, 0.005), skinLight: 0.055, silver: (0.12, 0.62, 0.26)
            )
        ),
        // 14. Midnight 500T — Night cinema with the teal held back. The quiet one beside 800T
        YapBuiltInFilmStock(
            id: UUID(uuidString: "A1000002-4F11-4A01-9001-000000000005")!,
            code: "500T", name: "Midnight 500T", subtitle: "Warm lamps, inked teal", isoLabel: "ISO 500",
            swatchLow: Swatch(0.06, 0.13, 0.20), swatchHigh: Swatch(0.92, 0.70, 0.42),
            defaultGrain: 0.26, defaultHalation: 0.34, defaultContrast: 0.0, defaultWarmth: 0.0,
            emulsion: YapFilmEmulsion(
                contrast: 1.12, middle: 0.452, black: 0.010, white: 0.974, inset: 0.12, saturation: 0.92,
                density: 0.16, bleach: 0.60, reds: .init(turn: 3, chroma: 0.98), greens: .init(turn: 4, chroma: 0.70),
                blues: .init(turn: -6, chroma: 0.84), shadows: .init(-0.007, -0.008), middles: .init(-0.002, -0.002),
                highlights: .init(0.003, 0.009), skinChroma: 1.00, skinLight: 0.012
            )
        ),
    ]

    public static func stock(id: UUID) -> YapBuiltInFilmStock? {
        all.first { $0.id == id }
    }

    public static func stock(idString: String) -> YapBuiltInFilmStock? {
        guard let uuid = UUID(uuidString: idString) else { return nil }
        return stock(id: uuid)
    }
}

// MARK: - Film Rebate & Date Stamp

/// Optional archival border or quartz date stamp applied at capture time (bypassed on documents).
public enum YapFilmRebateStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case film35
    case medium120
    case dateStamp

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .none: return "Clean"
        case .film35: return "35mm"
        case .medium120: return "120"
        case .dateStamp: return "Date"
        }
    }

    public var symbol: String {
        switch self {
        case .none: return "rectangle"
        case .film35: return "film"
        case .medium120: return "square.dashed"
        case .dateStamp: return "calendar"
        }
    }

    /// Formats a classic quartz data-back stamp like `'26 12 26`.
    public static func quartzDateString(_ date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let yy = (comps.year ?? 2026) % 100
        let mm = comps.month ?? 1
        let dd = comps.day ?? 1
        return String(format: "'%02d %02d %02d", yy, mm, dd)
    }
}

// MARK: - Camera Kits ("My Camera")

/// One-tap personal camera presets pairing housing theme, film stock, aspect ratio, rebate, and Natural optics.
public struct YapCameraKit: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let subtitle: String
    public let theme: YapCameraThemeID
    public let stockID: UUID?
    public let ratio: YapCameraAspectRatio
    public let rebate: YapFilmRebateStyle
    public let isNatural: Bool

    public static let all: [YapCameraKit] = [
        YapCameraKit(
            id: "everyday", name: "Everyday", subtitle: "Clean minimal glass",
            theme: .glass, stockID: nil, ratio: .native, rebate: .none, isNatural: false
        ),
        YapCameraKit(
            id: "leica-street", name: "Street B&W", subtitle: "Tri-X · 3:2 · 35mm",
            theme: .heritage, stockID: YapBuiltInFilmStock.all[3].id, ratio: .film35, rebate: .film35, isNatural: true
        ),
        YapCameraKit(
            id: "golden-hour", name: "Golden Hour", subtitle: "Portra 400 · 3:2 · Date",
            theme: .lightMeter, stockID: YapBuiltInFilmStock.all[0].id, ratio: .film35, rebate: .dateStamp, isNatural: true
        ),
        YapCameraKit(
            id: "midnight-cinema", name: "Night Cinema", subtitle: "800T · XPan · Halation",
            theme: .reel, stockID: YapBuiltInFilmStock.all[2].id, ratio: .panorama, rebate: .none, isNatural: false
        ),
        YapCameraKit(
            id: "tokyo-pocket", name: "Pocket Point", subtitle: "Superia · 4:3 · Date",
            theme: .dataBack, stockID: YapBuiltInFilmStock.all[8].id, ratio: .native, rebate: .dateStamp, isNatural: false
        ),
        YapCameraKit(
            id: "medium-slide", name: "Medium Format", subtitle: "Velvia · 1:1 · 120",
            theme: .plate, stockID: YapBuiltInFilmStock.all[5].id, ratio: .square, rebate: .medium120, isNatural: true
        ),
    ]
}

// MARK: - Exposure Compensation Policy

/// Pure math for vertical viewfinder drag EV compensation (−2.0 to +2.0 stops, 0.1 EV detents).
public enum YapExposureCompensationPolicy {
    public static let range: ClosedRange<Double> = -2.0...2.0
    public static let step: Double = 0.1
    public static let pointsPerStop: Double = 85.0
    public static let activationDeadzone: Double = 14.0

    public static func clamped(_ ev: Double, deviceMin: Double = -2.0, deviceMax: Double = 2.0) -> Double {
        guard ev.isFinite else { return 0 }
        let lo = max(range.lowerBound, deviceMin)
        let hi = min(range.upperBound, deviceMax)
        guard lo <= hi else { return 0 }
        let quantized = (ev / step).rounded() * step
        let clamped = min(hi, max(lo, quantized))
        return abs(clamped) < 0.05 ? 0 : clamped
    }

    /// Maps a vertical drag delta (negative = dragging up = brighter) to a new quantized EV value.
    public static func adjusted(from startEV: Double, verticalTranslation: Double, deviceMin: Double = -2.0, deviceMax: Double = 2.0) -> Double {
        let raw = startEV - (verticalTranslation / pointsPerStop)
        return clamped(raw, deviceMin: deviceMin, deviceMax: deviceMax)
    }

    public static func label(for ev: Double) -> String {
        let q = clamped(ev)
        if q == 0 { return "0.0 EV" }
        return String(format: "%+.1f EV", q)
    }
}
