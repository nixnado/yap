// Draws alo's app icons for macOS and iOS from the vector layers in brand/svg.
// Run from the repo root:
//
//   swift scripts/make-icon.swift                   # AppIcon.icns, and the three iOS icons
//   swift scripts/make-icon.swift --preview <png>   # the 512 px Mac icon, for the README
//   swift scripts/make-icon.swift --sheet <png>     # every icon at the sizes people see it
//
// The shapes come from lettering.svg and accent.svg alone. Light, material and size are added here,
// after the approved render (brand/alo-master-1024.png): a soft bevel, a coral tail that starts
// inside the o, and a pearl that reaches every edge on iOS, where the system cuts the corners.
import AppKit
import SwiftUI

// MARK: - Shapes

struct Letters {
    let blue: [CGPath]
    let coral: [CGPath]
    let blueWidth: CGFloat
    let coralWidth: CGFloat

    /// Everything the ink covers, in the 1024 pt canvas of the SVGs (y down).
    var bounds: CGRect {
        (blue.map { outline($0, blueWidth) } + coral.map { outline($0, coralWidth) })
            .reduce(CGRect.null) { $0.union($1.boundingBoxOfPath) }
    }

    /// The blue `alo` wordmark bounds (excluding the coral accent tail).
    var wordBounds: CGRect {
        blue.map { outline($0, blueWidth).boundingBoxOfPath }
            .reduce(CGRect.null) { $0.union($1) }
    }

    /// The `a` and `o` bowls (x-height bounds, excluding the `l` ascender).
    var xHeightBounds: CGRect {
        [blue.first!, blue.last!].map { outline($0, blueWidth).boundingBoxOfPath }
            .reduce(CGRect.null) { $0.union($1) }
    }

    /// Optical center: blends the blue `alo` wordmark with the coral tail horizontally (55% tail weight)
    /// and the `a`/`o` x-height with the full wordmark vertically (45% ascender weight) for balanced visual weight.
    var opticalCenter: CGPoint {
        CGPoint(
            x: wordBounds.midX * 0.45 + bounds.midX * 0.55,
            y: xHeightBounds.midY * 0.55 + wordBounds.midY * 0.45)
    }
}

func outline(_ path: CGPath, _ width: CGFloat) -> CGPath {
    path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 2)
}

func stop(_ message: String) -> Never {
    FileHandle.standardError.write(Data("make-icon: \(message)\n".utf8))
    exit(1)
}

/// The `M`, `C` and `Z` of an SVG path, which is all these files use.
func path(_ data: String) -> CGPath {
    let path = CGMutablePath()
    let scanner = Scanner(string: data)
    scanner.charactersToBeSkipped = CharacterSet(charactersIn: ", \n")
    var command: Character = "M"
    func point() -> CGPoint {
        guard let x = scanner.scanDouble(), let y = scanner.scanDouble() else { stop("cannot read a path: \(data)") }
        return CGPoint(x: x, y: y)
    }
    while !scanner.isAtEnd {
        if let next = scanner.scanCharacters(from: CharacterSet(charactersIn: "MCZ")) { command = next.last! }
        switch command {
        case "M": path.move(to: point())
        case "C":
            let first = point(), second = point()
            path.addCurve(to: point(), control1: first, control2: second)
        default: path.closeSubpath()
        }
    }
    return path
}

func layer(_ name: String) -> (paths: [CGPath], width: CGFloat) {
    let url = URL(fileURLWithPath: "brand/svg/\(name).svg")
    guard let svg = try? XMLDocument(contentsOf: url),
        let group = try? svg.nodes(forXPath: "//*[local-name()='g'][@id='\(name)']").first as? XMLElement,
        let width = group.attribute(forName: "stroke-width")?.stringValue.flatMap(Double.init),
        let paths = try? group.nodes(forXPath: "*[local-name()='path']/@d").compactMap(\.stringValue), !paths.isEmpty
    else { stop("cannot read \(url.path). Run this from the repo root.") }
    return (paths.map(path), width)
}

let letters: Letters = {
    let lettering = layer("lettering"), accent = layer("accent")
    return Letters(blue: lettering.paths, coral: accent.paths, blueWidth: lettering.width, coralWidth: accent.width)
}()

// MARK: - Material

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: sRGB, components: [
        CGFloat(hex >> 16 & 0xFF) / 255, CGFloat(hex >> 8 & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha,
    ])!
}

/// A straight gradient between two points of the 1024 pt canvas.
struct Ramp {
    let from: CGPoint
    let to: CGPoint
    let stops: [(CGFloat, UInt32)]

    func fill(_ context: CGContext) {
        let gradient = CGGradient(
            colorsSpace: sRGB, colors: stops.map { color($0.1) } as CFArray, locations: stops.map(\.0))!
        context.drawLinearGradient(
            gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}

/// The tile: one even colour, and light of another that comes in from a corner and fades to nothing.
struct Ground {
    let base: Ramp
    let glows: [(at: CGPoint, radius: CGFloat, hex: UInt32, strength: CGFloat)]

    func fill(_ context: CGContext) {
        base.fill(context)
        for glow in glows {
            // Eased, because a straight fade shows where it ends.
            let steps = 16
            let stops = (0...steps).map { CGFloat($0) / CGFloat(steps) }
            let colors = stops.map { color(glow.hex, glow.strength * pow(cos($0 * .pi / 2), 2)) }
            context.drawRadialGradient(
                CGGradient(colorsSpace: sRGB, colors: colors as CFArray, locations: stops)!,
                startCenter: glow.at, startRadius: 0, endCenter: glow.at, endRadius: glow.radius, options: [])
        }
    }
}

struct Look {
    let ground: Ground
    let blue: Ramp
    let coral: Ramp
    let shadow: CGColor
    /// Light along the upper edge of a stroke, and shade along its lower one.
    let gleam: CGFloat
    let shade: CGColor

    private static let blueRun = (CGPoint(x: 388, y: 350), CGPoint(x: 517, y: 705))
    private static let coralRun = (CGPoint(x: 745, y: 622), CGPoint(x: 865, y: 480))

    /// Blue and coral on pearl, as approved.
    static let light = Look(
        ground: Ground(
            base: Ramp(from: .zero, to: CGPoint(x: 0, y: 1024), stops: [(0, 0xFAF4F7), (1, 0xF4EFF8)]),
            glows: [
                (CGPoint(x: -20, y: 1010), 900, 0xCFCFFC, 1), (CGPoint(x: 1050, y: 60), 820, 0xFFD9D7, 0.95),
            ]),
        blue: Ramp(from: blueRun.0, to: blueRun.1, stops: [(0, 0x1E7EFF), (0.5, 0x1561FE), (1, 0x3831DD)]),
        coral: Ramp(from: coralRun.0, to: coralRun.1, stops: [(0, 0xEE5A78), (0.5, 0xFF6B70), (1, 0xFF7D74)]),
        shadow: color(0x2A1C7A, 0.30), gleam: 0.34, shade: color(0x160A86, 0.42))

    /// The same colours, raised to stand out at night.
    static let dark = Look(
        ground: Ground(
            base: Ramp(from: .zero, to: CGPoint(x: 0, y: 1024), stops: [(0, 0x1B1C3D), (1, 0x0B0B17)]),
            glows: [(CGPoint(x: 210, y: -60), 980, 0x3A3C86, 0.75)]),
        blue: Ramp(from: blueRun.0, to: blueRun.1, stops: [(0, 0x6CC1FF), (0.5, 0x5597FF), (1, 0x7C7BFF)]),
        coral: Ramp(from: coralRun.0, to: coralRun.1, stops: [(0, 0xFF7088), (0.5, 0xFF8480), (1, 0xFF9A88)]),
        shadow: color(0x000000, 0.55), gleam: 0.42, shade: color(0x1B1470, 0.40))

    /// Only brightness: iOS lays its tint over it.
    static let tinted = Look(
        ground: Ground(base: Ramp(from: .zero, to: CGPoint(x: 0, y: 1024), stops: [(0, 0x000000), (1, 0x000000)]), glows: []),
        blue: Ramp(from: blueRun.0, to: blueRun.1, stops: [(0, 0xFFFFFF), (0.5, 0xF2F2F2), (1, 0xD6D6D6)]),
        coral: Ramp(from: coralRun.0, to: coralRun.1, stops: [(0, 0x8C8C8C), (1, 0xB4B4B4)]),
        shadow: color(0x000000, 0), gleam: 0, shade: color(0x000000, 0))
}

/// One colour of the lettering: its shadow, its gradient, and the bevel that makes it an object.
func draw(_ shape: CGPath, _ ramp: Ramp, _ look: Look, detail: CGFloat, scale: CGFloat, in context: CGContext) {
    // Shadows are measured in pixels and upwards, whatever the canvas is.
    if detail > 0 {
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 24 * scale, color: look.shadow)
        context.addPath(shape)
        context.setFillColor(color(ramp.stops[ramp.stops.count / 2].1))
        context.fillPath()
        context.restoreGState()
    }
    context.saveGState()
    context.addPath(shape)
    context.clip()
    ramp.fill(context)
    if detail > 0 {
        // Everything but the shape throws a shadow into it: light from above, shade from below. It
        // stands far off the canvas, or its own edge would leave a dark line along the letters.
        let away: CGFloat = 4096
        let around = CGMutablePath()
        around.addRect(CGRect(x: -512 - away, y: -512, width: 2048, height: 2048))
        around.addPath(shape, transform: CGAffineTransform(translationX: -away, y: 0))
        for (drop, blur, tone) in [(CGFloat(7), CGFloat(9), look.shade), (-5, 7, color(0xFFFFFF, look.gleam))] {
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: away * scale, height: drop * scale), blur: blur * scale, color: tone.copy(alpha: tone.alpha * detail))
            context.addPath(around)
            context.setFillColor(color(0x000000))
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }
    }
    context.restoreGState()
}

/// - Parameters:
///   - weight: how much heavier than drawn. Small icons need more.
///   - place: moves and sizes the letters in their canvas.
///   - detail: 0 without shadow and bevel, which only blur a small icon.
func drawLetters(
    _ look: Look, weight: CGFloat = 1, place: CGAffineTransform = .identity, detail: CGFloat = 1, scale: CGFloat,
    in context: CGContext
) {
    context.saveGState()
    context.concatenate(place)
    func union(_ paths: [CGPath], _ width: CGFloat) -> CGPath {
        let outlines = paths.map { outline($0, width * weight) }
        return outlines.dropFirst().reduce(outlines[0].normalized()) { $0.union($1.normalized()) }
    }
    // The coral goes first. The o covers where it starts, so there is no seam to see.
    draw(union(letters.coral, letters.coralWidth), look.coral, look, detail: detail, scale: scale * place.a, in: context)
    draw(union(letters.blue, letters.blueWidth), look.blue, look, detail: detail, scale: scale * place.a, in: context)
    context.restoreGState()
}

// MARK: - Canvases

/// A square drawing with a 1024 pt canvas and y down, like the SVGs.
func image(pixels: Int, opaque: Bool, _ body: (CGContext, CGFloat) -> Void) -> CGImage {
    let info: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    guard let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: info.rawValue)
    else { stop("no canvas of \(pixels) px") }
    let scale = CGFloat(pixels) / 1024
    context.interpolationQuality = .high
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    body(context, scale)
    return context.makeImage()!
}

/// Edge to edge and opaque: iOS cuts the corners itself, and rejects an icon with an alpha channel.
func iOSIcon(_ look: Look) -> CGImage {
    let center = letters.opticalCenter
    let place = CGAffineTransform(translationX: 512 - center.x, y: 512 - center.y)
    return image(pixels: 1024, opaque: true) { context, scale in
        look.ground.fill(context)
        drawLetters(look, place: place, scale: scale, in: context)
    }
}

func tile(_ rect: CGRect) -> CGPath {
    // Apple's own continuous corner: 185.4 pt on the 824 pt body of the macOS grid.
    RoundedRectangle(cornerRadius: rect.width * 0.225, style: .continuous).path(in: rect).cgPath
}

/// How the Mac icon sits on the pixels of one size. An edge between two pixels is a blur, so the
/// small ones have a tile, an x-height and a baseline of whole pixels.
struct Fit {
    let inset: CGFloat
    /// The height of the o in pixels, or nil to keep the proportions of the drawing.
    let bowl: CGFloat?
    let weight: CGFloat

    init(pixels: Int) {
        switch pixels {
        case ...16: (inset, bowl, weight) = (1, 3, 1.3)
        case ...32: (inset, bowl, weight) = (3, 5, 1.18)
        case ...64: (inset, bowl, weight) = (6, 10, 1.08)
        case ...128: (inset, bowl, weight) = (12, nil, 1)
        default: (inset, bowl, weight) = (CGFloat(pixels) * 100 / 1024, nil, 1)
        }
    }

    /// From the canvas of the SVGs to the pixels of the icon.
    func place(pixels: Int) -> CGAffineTransform {
        let side = CGFloat(pixels) - 2 * inset
        let word = letters.wordBounds, bowls = letters.xHeightBounds, center = letters.opticalCenter
        guard let bowl else {
            // A little larger than on iOS: a Dock is seen from further away.
            let zoom: CGFloat = 1.04 * side / 1024
            return CGAffineTransform(translationX: inset + side / 2, y: inset + side / 2).scaledBy(x: zoom, y: zoom)
                .translatedBy(x: -center.x, y: -center.y)
        }
        let zoom = bowl / bowls.height
        let left = (inset + side / 2 - (center.x - word.minX) * zoom).rounded()
        let baseline = (inset + side / 2 + (bowls.maxY - center.y) * zoom).rounded()
        return CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: left - word.minX * zoom, ty: baseline - bowls.maxY * zoom)
    }
}

/// The macOS grid: an 824 pt tile in the middle of 1024 pt, with room for its shadow.
func macIcon(pixels: Int) -> CGImage {
    let look = Look.light, fit = Fit(pixels: pixels)
    return image(pixels: pixels, opaque: false) { context, scale in
        let unit = 1 / scale
        let body = CGRect(x: 0, y: 0, width: 1024, height: 1024).insetBy(dx: fit.inset * unit, dy: fit.inset * unit)
        // One layer with one shadow, so that no edge is drawn twice.
        context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 24 * scale, color: color(0x000000, 0.30))
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        context.addPath(tile(body))
        context.clip()
        context.saveGState()
        context.translateBy(x: body.minX, y: body.minY)
        context.scaleBy(x: body.width / 1024, y: body.height / 1024)
        look.ground.fill(context)
        context.restoreGState()
        drawLetters(
            look, weight: fit.weight, place: fit.place(pixels: pixels).concatenating(CGAffineTransform(scaleX: unit, y: unit)),
            detail: pixels > 64 ? 1 : 0, scale: scale, in: context)
        // A hairline keeps the pearl apart from a white window.
        if pixels > 64 {
            context.addPath(tile(body))
            context.setStrokeColor(color(0x3A2F6B, 0.12))
            context.setLineWidth(4)
            context.strokePath()
        }
        context.endTransparencyLayer()
    }
}

func write(_ image: CGImage, to path: String) {
    let url = URL(fileURLWithPath: path)
    try! FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    guard let file = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { stop("cannot write \(path)") }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { stop("cannot write \(path)") }
}

// MARK: - Contact sheet

func sheet() -> CGImage {
    let width = 1960, height = 1550
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    context.interpolationQuality = .high
    context.setFillColor(color(0xF4F2EE))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

    func label(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat = 20, tone: UInt32 = 0x55524C, bold: Bool = false) {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular),
            .foregroundColor: NSColor(cgColor: color(tone))!,
        ]).draw(at: NSPoint(x: x, y: CGFloat(height) - y - size * 1.2))
    }
    func place(_ image: CGImage, x: CGFloat, y: CGFloat, side: CGFloat, masked: Bool) {
        let rect = CGRect(x: x, y: CGFloat(height) - y - side, width: side, height: side)
        context.saveGState()
        if masked {
            context.addPath(tile(rect))
            context.clip()
        }
        context.draw(image, in: rect)
        context.restoreGState()
    }
    func band(_ top: UInt32, _ bottom: UInt32, x: CGFloat, y: CGFloat, width: CGFloat, height side: CGFloat) {
        let rect = CGRect(x: x, y: CGFloat(height) - y - side, width: width, height: side)
        context.saveGState()
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 28, cornerHeight: 28, transform: nil))
        context.clip()
        Ramp(from: CGPoint(x: rect.minX, y: rect.maxY), to: CGPoint(x: rect.maxX, y: rect.minY), stops: [(0, top), (1, bottom)])
            .fill(context)
        context.restoreGState()
    }

    label("alo app icon", x: 60, y: 40, size: 38, tone: 0x1B1A18, bold: true)
    let looks: [(String, Look, UInt32, UInt32, UInt32)] = [
        ("iOS Light", .light, 0xBFD9EE, 0x8FB1D6, 0x24313F), ("iOS Dark", .dark, 0x33363F, 0x14151A, 0xC9CBD3),
        ("iOS Tinted (before the tint)", .tinted, 0x33363F, 0x14151A, 0xC9CBD3),
    ]
    for (index, (name, look, top, bottom, tone)) in looks.enumerated() {
        let x = 60 + CGFloat(index) * 625, icon = iOSIcon(look)
        band(top, bottom, x: x, y: 110, width: 590, height: 810)
        label(name, x: x + 35, y: 135, size: 24, tone: tone, bold: true)
        place(icon, x: x + 39, y: 185, side: 512, masked: true)
        var left = x + 39
        for side: CGFloat in [180, 120, 60, 40, 29] {
            place(icon, x: left, y: 725 + (180 - side) / 2, side: side, masked: true)
            left += side + 21
        }
    }
    label("macOS", x: 60, y: 950, size: 24, tone: 0x1B1A18, bold: true)
    var left: CGFloat = 60
    for side in [512, 256, 128, 64, 32, 16] {
        place(macIcon(pixels: side), x: left, y: 990 + (512 - CGFloat(side)) / 2, side: CGFloat(side), masked: false)
        label("\(side)", x: left + CGFloat(side) / 2 - 14, y: 1512, size: 17)
        left += CGFloat(side) + 34
    }
    // In a row of the icons it will stand beside, where a tile of the wrong size shows at once.
    band(0xA9C5E4, 0x6E86B8, x: 1285, y: 1010, width: 615, height: 210)
    band(0xE7E9F0, 0xD6DAE6, x: 1305, y: 1095, width: 575, height: 100)
    label("Beside Apple’s own", x: 1310, y: 1035, size: 20, tone: 0x1B2A40, bold: true)
    let beside = ["/System/Library/CoreServices/Finder.app", "/System/Applications/Notes.app", "alo",
        "/System/Applications/Messages.app", "/System/Applications/Calendar.app", "/System/Applications/System Settings.app"]
    for (index, app) in beside.enumerated() {
        let rect = CGRect(x: 1325 + CGFloat(index) * 92, y: CGFloat(height) - 1105 - 80, width: 80, height: 80)
        if app == "alo" {
            context.draw(macIcon(pixels: 160), in: rect)
        } else {
            NSWorkspace.shared.icon(forFile: app).draw(in: rect)
        }
    }
    band(0xFFFFFF, 0xFFFFFF, x: 1285, y: 1245, width: 295, height: 250)
    band(0x1E1E22, 0x1E1E22, x: 1605, y: 1245, width: 295, height: 250)
    place(macIcon(pixels: 180), x: 1342, y: 1280, side: 180, masked: false)
    place(macIcon(pixels: 180), x: 1662, y: 1280, side: 180, masked: false)
    return context.makeImage()!
}

// MARK: - Output

let arguments = CommandLine.arguments
func file(after flag: String) -> String? {
    guard let index = arguments.firstIndex(of: flag) else { return nil }
    guard index + 1 < arguments.count else { stop("\(flag) takes a file") }
    return arguments[index + 1]
}

if let output = file(after: "--preview") {
    write(macIcon(pixels: 512), to: output)
    exit(0)
}
if let output = file(after: "--sheet") {
    write(sheet(), to: output)
    exit(0)
}

let catalog = "ios/Yap/Assets.xcassets/AppIcon.appiconset"
let lightIcon = iOSIcon(.light)
write(lightIcon, to: "\(catalog)/AppIcon-1024.png")
write(iOSIcon(.dark), to: "\(catalog)/AppIcon-Dark-1024.png")
write(iOSIcon(.tinted), to: "\(catalog)/AppIcon-Tinted-1024.png")
let watchCatalog = "ios/YapAppleWatch/Assets.xcassets/AppIcon.appiconset"
write(lightIcon, to: "\(watchCatalog)/AppIcon-1024.png")

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("alo-\(getpid()).iconset")
for points in [16, 32, 128, 256, 512] {
    write(macIcon(pixels: points), to: iconset.appendingPathComponent("icon_\(points)x\(points).png").path)
    write(macIcon(pixels: points * 2), to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png").path)
}
let output = "native/Resources/AppIcon.icns"
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", output]
try! iconutil.run()
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else { stop("iconutil failed") }
print("Wrote \(output) and \(catalog)")
