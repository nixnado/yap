import Foundation

// How a built-in film turns one colour into another. The colour is worked on as light and as it is seen
// (OKLab), never as the numbers in the file, so that a film can be strong without a face turning orange.
// Foundation only, and the same numbers every time.

/// The sensitometry of one built-in film.
struct YapFilmEmulsion: Sendable {
    /// A colour cast in OKLab: `a` is green to red, `b` is blue to yellow. 0.004 is barely seen, 0.016 is a lot.
    struct Tint: Sendable {
        let a: Float, b: Float
        init(_ a: Float, _ b: Float) { self.a = a; self.b = b }
        static let none = Tint(0, 0)
    }

    /// What the dyes do to one family of colours. Greys have no hue and are never touched.
    struct Dye: Sendable {
        /// Degrees round the hue circle.
        let turn: Float
        let chroma: Float
        /// Lighter above zero, for a colour of chroma 0.1.
        let light: Float
        init(turn: Float = 0, chroma: Float = 1, light: Float = 0) { self.turn = turn; self.chroma = chroma; self.light = light }
        static let plain = Dye()
    }

    // Tone, on sRGB-encoded values.
    var contrast: Float
    /// Where middle grey (0.461) lands, before `black` and `white`.
    var middle: Float
    var black: Float
    var white: Float
    // Colour.
    var inset: Float = 0.10
    var saturation: Float = 1
    /// How much darker a rich colour is than a pale one: dye, and not light.
    var density: Float = 0.10
    /// How much colour the brightest highlights lose.
    var bleach: Float = 0.5
    var reds = Dye.plain
    var greens = Dye.plain
    var blues = Dye.plain
    var shadows = Tint.none
    var middles = Tint.none
    var highlights = Tint.none
    // Skin.
    var skinChroma: Float = 1
    var skinLight: Float = 0
    /// Red, green and blue light as a black and white film sees them, together 1. `nil` for colour.
    var silver: (Float, Float, Float)?
}

/// One emulsion, made ready to be asked for many colours.
struct YapFilmSynthesizer: Sendable {
    private let film: YapFilmEmulsion
    private let tone: [Float]
    private let reds: Band, greens: Band, blues: Band

    private static let steps = 1_024
    private static let encoded: [Float] = (0...steps + 1).map { index in
        let root = Float(index) / Float(steps)
        return encode(min(1, root * root))
    }
    private static let skinX = cosf(55 * .pi / 180), skinY = sinf(55 * .pi / 180)

    private struct Band: Sendable {
        let x: Float, y: Float, edge: Float
        let cosTurn: Float, sinTurn: Float, chroma: Float, light: Float

        init(_ dye: YapFilmEmulsion.Dye, hue: Float, halfWidth: Float) {
            let radians = Float.pi / 180
            (x, y, edge) = (cosf(hue * radians), sinf(hue * radians), cosf(halfWidth * radians))
            (cosTurn, sinTurn) = (cosf(dye.turn * radians), sinf(dye.turn * radians))
            (chroma, light) = (dye.chroma, dye.light)
        }

        @inline(__always)
        func dye(_ a: inout Float, _ b: inout Float, _ lighter: inout Float, _ hueX: Float, _ hueY: Float) {
            let weight = YapFilmSynthesizer.ramp(edge, 1, hueX * x + hueY * y)
            guard weight > 0 else { return }
            let scale = 1 + (chroma - 1) * weight
            let turnedA = a * cosTurn - b * sinTurn, turnedB = a * sinTurn + b * cosTurn
            a = (a + (turnedA - a) * weight) * scale
            b = (b + (turnedB - b) * weight) * scale
            lighter += light * weight
        }
    }

    init(_ film: YapFilmEmulsion) {
        self.film = film
        tone = (0...Self.steps + 1).map { index in
            let root = Float(index) / Float(Self.steps)
            return Self.decode(Self.curve(Self.encode(min(1, root * root)), film))
        }
        reds = Band(film.reds, hue: 25, halfWidth: 50)
        greens = Band(film.greens, hue: 135, halfWidth: 60)
        blues = Band(film.blues, hue: 250, halfWidth: 60)
    }

    // MARK: The Table

    func table(side: Int) -> [Float] {
        let light = (0..<side).map { Self.decode(Float($0) / Float(side - 1)) }
        var values = [Float](repeating: 0, count: side * side * side * 3)
        var index = 0
        for b in light {
            for g in light {
                for r in light {
                    let out = colour(r, g, b)
                    values[index] = out.0
                    values[index + 1] = out.1
                    values[index + 2] = out.2
                    index += 3
                }
            }
        }
        return values
    }

    // MARK: One Colour

    /// - Returns: sRGB as it is written in a file, for red, green and blue light in `0...1`.
    func colour(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
        // As it was, for its hue and for whether it is skin.
        let was = Self.lab(r, g, b)
        let wasChroma = (was.a * was.a + was.b * was.b).squareRoot()
        let hueX = was.a / max(wasChroma, 1e-5), hueY = was.b / max(wasChroma, 1e-5)
        let skin = Self.skin(was.l, wasChroma, hueX, hueY)

        if let silver = film.silver {
            let seen = Self.look(tone, silver.0 * r + silver.1 * g + silver.2 * b)
            var l = cbrtf(seen)
            l += film.skinLight * skin * 4 * l * (1 - l)
            let cast = tint(l)
            return Self.written(l, cast.a, cast.b)
        }

        // 1. In a little towards grey, through the curve, and most of the way out again.
        let y = 0.2126 * r + 0.7152 * g + 0.0722 * b, k = film.inset
        let tr = Self.look(tone, r + (y - r) * k), tg = Self.look(tone, g + (y - g) * k), tb = Self.look(tone, b + (y - b) * k)
        let ty = 0.2126 * tr + 0.7152 * tg + 0.0722 * tb, out = 1 / (1 - 0.8 * k)
        let toned = Self.lab(ty + (tr - ty) * out, ty + (tg - ty) * out, ty + (tb - ty) * out)
        let l = toned.l
        let tonedChroma = (toned.a * toned.a + toned.b * toned.b).squareRoot()

        // 2. The curve turns hues, and most of that is taken back.
        var a = toned.a + (hueX * tonedChroma - toned.a) * 0.8
        var bb = toned.b + (hueY * tonedChroma - toned.b) * 0.8

        // 3. Highlights lose their colour as they near the paper. Yellow and red paint do not: they have no blue in them.
        // A pale face is not one either, and would look ill.
        let paint = 0.35 + 0.65 * Self.ramp(0, 0.4, min(r, min(g, b)))
        let paper = 1 - film.bleach * Self.ramp(0.76, 1, l) * paint * (1 - 0.7 * skin)
        a *= paper
        bb *= paper

        // Skin goes on from here by itself, with about as much colour as it had, whatever the contrast.
        let evened = film.skinChroma * (0.5 + 0.5 * wasChroma / max(tonedChroma, 1e-5))
        let skinA = a * evened, skinB = bb * evened
        let skinL = l + film.skinLight * 4 * l * (1 - l)

        // 4. The dyes.
        var light: Float = 0
        reds.dye(&a, &bb, &light, hueX, hueY)
        greens.dye(&a, &bb, &light, hueX, hueY)
        blues.dye(&a, &bb, &light, hueX, hueY)

        // 5. More colour where there is little, and never more than dye can hold.
        var chroma = (a * a + bb * bb).squareRoot()
        let wanted = chroma * film.saturation
        let full = wanted / 0.30, held = wanted / (1 + full * full * full).squareRoot()
        let scale = held / max(chroma, 1e-5)
        a *= scale
        bb *= scale
        chroma = held

        // 6. Dye takes light away.
        let body = 4 * l * (1 - l)
        let dyed = l + (light * chroma * 10 - film.density * chroma * 2) * max(0, body)

        // 7. Skin keeps its own, and the casts mostly pass it by.
        let own = skin * 0.85
        let finalL = dyed + (skinL - dyed) * own
        let cast = tint(finalL), share = 1 - 0.7 * skin
        return Self.written(finalL, a + (skinA - a) * own + cast.a * share, bb + (skinB - bb) * own + cast.b * share)
    }

    /// The cast at a lightness. None in black, which would only turn muddy.
    private func tint(_ l: Float) -> (a: Float, b: Float) {
        let low = Self.ramp(0.04, 0.24, l) * (1 - Self.ramp(0.30, 0.66, l))
        let high = Self.ramp(0.62, 0.94, l)
        let mid = Self.ramp(0.24, 0.52, l) * (1 - Self.ramp(0.66, 0.92, l))
        return (
            film.shadows.a * low + film.middles.a * mid + film.highlights.a * high,
            film.shadows.b * low + film.middles.b * mid + film.highlights.b * high
        )
    }

    /// `0...1`: how much a colour is like skin, of any depth.
    static func skin(_ l: Float, _ chroma: Float, _ hueX: Float, _ hueY: Float) -> Float {
        let turn = hueX * skinX + hueY * skinY
        // All of it within 20° of 55°, and none beyond 42°.
        return ramp(0.7431, 0.9397, turn) * ramp(0.012, 0.035, chroma) * (1 - ramp(0.125, 0.19, chroma)) * ramp(0.16, 0.30, l)
    }

    // MARK: Curves

    /// Two powers that meet at middle grey with the same slope: a soft toe below and a soft shoulder above.
    static func curve(_ x: Float, _ film: YapFilmEmulsion) -> Float {
        let pivot: Float = 0.461, m = film.middle, s = film.contrast
        let y = x <= pivot
            ? m * powf(max(0, x) / pivot, s * pivot / m)
            : 1 - (1 - m) * powf(max(0, 1 - x) / (1 - pivot), s * (1 - pivot) / (1 - m))
        return film.black + (film.white - film.black) * y
    }

    static func ramp(_ from: Float, _ to: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    static func encode(_ x: Float) -> Float { x <= 0.0031308 ? 12.92 * x : 1.055 * powf(x, 1 / 2.4) - 0.055 }
    static func decode(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4) }

    /// `table` is spaced by the square root, which is where the dark tones have room.
    private static func look(_ table: [Float], _ x: Float) -> Float {
        let place = min(1, max(0, x)).squareRoot() * Float(steps), low = Int(place)
        return table[low] + (table[low + 1] - table[low]) * (place - Float(low))
    }

    // MARK: OKLab

    static func lab(_ r: Float, _ g: Float, _ b: Float) -> (l: Float, a: Float, b: Float) {
        let l = cbrtf(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrtf(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrtf(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    /// Back to sRGB. What does not fit loses colour and keeps its light, and is not cut off.
    private static func written(_ l: Float, _ a: Float, _ b: Float) -> (Float, Float, Float) {
        let p = l + 0.3963377774 * a + 0.2158037573 * b
        let q = l - 0.1055613458 * a - 0.0638541728 * b
        let t = l - 0.0894841775 * a - 1.2914855480 * b
        let x = p * p * p, y = q * q * q, z = t * t * t
        let red = 4.0767416621 * x - 3.3077115913 * y + 0.2309699292 * z
        let green = -1.2684380046 * x + 2.6097574011 * y - 0.3413193965 * z
        let blue = -0.0041960863 * x - 0.7034186147 * y + 1.7076147010 * z
        let grey = min(1, max(0, 0.2126 * red + 0.7152 * green + 0.0722 * blue))
        let most = max(red, max(green, blue)), least = min(red, min(green, blue))
        var fit: Float = 1
        if most > 1 { fit = min(fit, (1 - grey) / (most - grey)) }
        if least < 0 { fit = min(fit, grey / (grey - least)) }
        return (
            look(encoded, grey + (red - grey) * fit), look(encoded, grey + (green - grey) * fit), look(encoded, grey + (blue - grey) * fit)
        )
    }
}
