// Turns raw simulator captures into the App Store screenshots, following
// docs/listing-style.md: each iPhone capture becomes a card with rounded
// corners under a short caption, on a flat background, at exactly the
// capture's own pixel size. Watch captures are passed through unframed and
// uncaptioned. Nothing is drawn that looks like a device.
//
// Usage (from the repository root; scripts/capture_screenshots.sh does this):
//   swift scripts/compose_screenshots.swift RAW_DIR CAPTIONS_JSON LOCALE OUT_DIR
//
// RAW_DIR holds "<Device>-<NN>-<Name>[-light|-dark].png", as the capture
// script exports them. CAPTIONS_JSON maps locale, then "<NN>-<Name>", to a
// caption. OUT_DIR gets "<Device>-<NN>-<Name>.png", with no alpha channel;
// PNGs already there are removed first, so the folder is only ever one
// run's set.
//
// The caption face is Atkinson Hyperlegible Next Bold from the app's own
// bundled fonts (SIL Open Font License). Nothing is downloaded.

import AppKit
import CoreText
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data(("compose_screenshots: " + message + "\n").utf8))
    exit(1)
}

let arguments = CommandLine.arguments
guard arguments.count == 5 else { fail("usage: compose_screenshots.swift RAW_DIR CAPTIONS_JSON LOCALE OUT_DIR") }
let rawDir = URL(fileURLWithPath: arguments[1], isDirectory: true)
let captionsURL = URL(fileURLWithPath: arguments[2])
let locale = arguments[3]
let outDir = URL(fileURLWithPath: arguments[4], isDirectory: true)
let fontURL = URL(fileURLWithPath: "SpokenShelf/Resources/Fonts/AtkinsonHyperlegibleNext-Bold.ttf")

/// Portrait sizes App Store Connect accepts (Screenshot specifications,
/// read 30 November 2026). A capture of any other size is a mistake in the
/// choice of simulator, and is refused here, not at upload.
let phoneSizes: Set<[Int]> = [
    [1320, 2868], [1290, 2796], [1260, 2736],   // iPhone with Dynamic Island, large
    [1206, 2622], [1179, 2556],                 // iPhone with Dynamic Island, medium
    [1398, 2034], [2007, 2853],                 // iPhone Duo, outer and inner display
]
let watchSizes: Set<[Int]> = [[422, 514], [410, 502], [416, 496], [396, 484], [368, 448], [312, 390]]

let captions: [String: String]
do {
    let all = try JSONDecoder().decode([String: [String: String]].self, from: Data(contentsOf: captionsURL))
    guard let forLocale = all[locale] else { fail("\(captionsURL.path) has no captions for \(locale)") }
    captions = forLocale
} catch {
    fail("could not read \(captionsURL.path): \(error)")
}

guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor], let captionFace = descriptors.first else {
    fail("no font at \(fontURL.path); run from the repository root")
}

struct Look {
    let background: NSColor
    let caption: NSColor
    let edge: NSColor
}
// Caption on background is about 15:1 in both, well past the 7:1 the style
// guide asks for.
let light = Look(background: NSColor(srgbRed: 0.945, green: 0.925, blue: 0.890, alpha: 1),
                 caption: NSColor(srgbRed: 0.110, green: 0.098, blue: 0.086, alpha: 1),
                 edge: NSColor(white: 0, alpha: 0.10))
let dark = Look(background: NSColor(srgbRed: 0.110, green: 0.118, blue: 0.133, alpha: 1),
                caption: NSColor(srgbRed: 0.957, green: 0.945, blue: 0.918, alpha: 1),
                edge: NSColor(white: 1, alpha: 0.16))

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func load(_ url: URL) -> CGImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fail("could not read \(url.path)")
    }
    return image
}

func canvas(_ width: Int, _ height: Int) -> CGContext {
    // noneSkipLast: the PNG is written with no alpha channel, which App
    // Store Connect refuses.
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("no bitmap") }
    context.interpolationQuality = .high
    return context
}

func write(_ context: CGContext, to url: URL) {
    guard let image = context.makeImage(), let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fail("could not write \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fail("could not write \(url.path)") }
}

/// The caption set at `size`, and how many lines it takes in `width`.
func set(_ text: String, size: CGFloat, color: NSColor, width: CGFloat) -> (NSAttributedString, CGSize, Int) {
    let font = CTFontCreateWithFontDescriptor(captionFace, size, nil) as NSFont
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byWordWrapping
    style.lineHeightMultiple = 0.98
    let string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style, .kern: -size * 0.01])
    let box = string.boundingRect(with: CGSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
    let lineHeight = (font.ascender - font.descender + font.leading) * 0.98
    return (string, box.size, max(Int((box.height / lineHeight).rounded()), 1))
}

func composePhone(_ raw: CGImage, caption: String, look: Look, to url: URL) {
    let width = CGFloat(raw.width), height = CGFloat(raw.height)
    let context = canvas(raw.width, raw.height)
    context.setFillColor(look.background.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))

    // The capture at 83% of the canvas, centred, with a little room under
    // it and the rest above it for the caption.
    let scale: CGFloat = 0.83
    let cardWidth = (width * scale).rounded(), cardHeight = (height * scale).rounded()
    let bottom = (height * 0.03).rounded()
    let card = CGRect(x: ((width - cardWidth) / 2).rounded(), y: bottom, width: cardWidth, height: cardHeight)
    let radius = cardWidth * 0.095
    let outline = CGPath(roundedRect: card, cornerWidth: radius, cornerHeight: radius, transform: nil)

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -height * 0.006), blur: height * 0.02, color: NSColor(white: 0, alpha: 0.28).cgColor)
    context.setFillColor(NSColor.black.cgColor)
    context.addPath(outline)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(outline)
    context.clip()
    context.draw(raw, in: card)
    context.restoreGState()

    context.addPath(outline)
    context.setStrokeColor(look.edge.cgColor)
    context.setLineWidth(max(width * 0.002, 2))
    context.strokePath()

    // The caption: 7% of the width, less on a short canvas, two lines at
    // most, centred in the space above the card.
    let area = CGRect(x: width * 0.07, y: card.maxY, width: width * 0.86, height: height - card.maxY)
    var size = min(width * 0.07, height * 0.043)
    var (string, box, lines) = set(caption, size: size, color: look.caption, width: area.width)
    while (lines > 2 || box.height > area.height * 0.82) && size > width * 0.04 {
        size -= 2
        (string, box, lines) = set(caption, size: size, color: look.caption, width: area.width)
    }
    if lines > 2 { fail("the caption \"\(caption)\" does not fit in two lines; shorten it") }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    string.draw(with: CGRect(x: area.minX, y: area.midY - box.height / 2, width: area.width, height: box.height),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState()
    write(context, to: url)
}

/// A watch capture as it is, redrawn without an alpha channel.
func passThrough(_ raw: CGImage, to url: URL) {
    let context = canvas(raw.width, raw.height)
    context.setFillColor(NSColor.black.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
    context.draw(raw, in: CGRect(x: 0, y: 0, width: raw.width, height: raw.height))
    write(context, to: url)
}

let fm = FileManager.default
guard let names = try? fm.contentsOfDirectory(atPath: rawDir.path).filter({ $0.hasSuffix(".png") }).sorted(), !names.isEmpty else {
    fail("no PNGs in \(rawDir.path)")
}
try? fm.createDirectory(at: outDir, withIntermediateDirectories: true)
for old in ((try? fm.contentsOfDirectory(atPath: outDir.path)) ?? []) where old.hasSuffix(".png") {
    try? fm.removeItem(at: outDir.appendingPathComponent(old))
}

// "<Device>-<NN>-<Name>[-light|-dark].png"
let pattern = try! NSRegularExpression(pattern: #"^(.+)-(\d\d-[A-Za-z]+)(?:-(light|dark))?\.png$"#)
var written = 0
for name in names {
    guard let match = pattern.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
          let deviceRange = Range(match.range(at: 1), in: name), let keyRange = Range(match.range(at: 2), in: name) else {
        fail("\(name) is not named <Device>-<NN>-<Name>[-light|-dark].png")
    }
    let device = String(name[deviceRange]), key = String(name[keyRange])
    let appearance = Range(match.range(at: 3), in: name).map { String(name[$0]) }
    let raw = load(rawDir.appendingPathComponent(name))
    let out = outDir.appendingPathComponent("\(device)-\(key).png")
    let size = [raw.width, raw.height]
    if watchSizes.contains(size) {
        passThrough(raw, to: out)
    } else if phoneSizes.contains(size) {
        guard let caption = captions[key] else { fail("no caption for \(key) (\(locale)) in \(captionsURL.path)") }
        composePhone(raw, caption: caption, look: appearance == "dark" ? dark : light, to: out)
    } else {
        fail("\(name) is \(raw.width) x \(raw.height), which is not a size App Store Connect accepts for iPhone or Apple Watch")
    }
    written += 1
}
print("Composed \(written) screenshots into \(outDir.path)")
