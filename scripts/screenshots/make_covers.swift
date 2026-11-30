// Makes the screenshot library's covers: one 1200 x 1200 JPEG per book in
// scripts/screenshots/catalog.json, in the style of an audiobook series.
//
// Each cover is a piece of public-domain artwork, cropped to fill the top
// of the square, over a coloured panel with the series, title and author.
// Books of one series share a panel colour, so a shelf of them reads as a
// set. Line drawings and engravings are printed in two colours (a dark ink
// on a pale paper) so that they sit with the paintings.
//
// The artwork is not in the repository. build_library.py downloads each
// original from the address in the catalogue, checks its SHA-256 and then
// runs this script; sources and licences are in SOURCES.md.
//
// Usage (build_library.py does this):
//   swift scripts/screenshots/make_covers.swift CATALOG ORIGINALS_DIR FONTS_DIR OUT_DIR [BOOK_ID ...]
// Writes OUT_DIR/<book id>.jpg. With book ids, only those covers.

import AppKit
import CoreText
import Foundation

struct Catalog: Decodable {
    struct Book: Decodable {
        struct Series: Decodable {
            let name: String
            let sequence: String
        }
        struct Cover: Decodable {
            struct Crop: Decodable {
                /// The point of the original that sits at the centre of the
                /// artwork, as fractions of its width and height from the
                /// top left.
                let x: Double
                let y: Double
                /// 1 is the largest crop of the right shape; more is closer.
                let zoom: Double?
            }
            /// The original's file name in ORIGINALS_DIR.
            let file: String
            let crop: Crop?
            /// "colour" keeps the original's colours; "ink" prints it in
            /// the design's two colours.
            let tone: String
        }
        let id: String
        let title: String
        let subtitle: String?
        let author: String
        let series: Series?
        /// The design to use; the series name or the author when absent.
        let design: String?
        let cover: Cover
    }
    struct Design: Decodable {
        /// The panel behind the title.
        let panel: String
        /// Title and author.
        let text: String
        /// The rule and the series line.
        let accent: String
        /// The two colours a drawing is printed in.
        let ink: String?
        let paper: String?
    }
    let books: [Book]
    let designs: [String: Design]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func color(_ hex: String) -> NSColor {
    var value: UInt64 = 0
    guard Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value) else { fail("Not a colour: \(hex)") }
    return NSColor(srgbRed: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255, blue: CGFloat(value & 0xFF) / 255, alpha: 1)
}

let arguments = CommandLine.arguments
guard arguments.count >= 5 else { fail("Usage: make_covers.swift CATALOG ORIGINALS_DIR FONTS_DIR OUT_DIR [BOOK_ID ...]") }
let catalogURL = URL(fileURLWithPath: arguments[1])
let originals = URL(fileURLWithPath: arguments[2], isDirectory: true)
let fonts = URL(fileURLWithPath: arguments[3], isDirectory: true)
let outDir = URL(fileURLWithPath: arguments[4], isDirectory: true)
let only = Set(arguments.dropFirst(5))

let catalog: Catalog
do {
    catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: catalogURL))
    try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
} catch {
    fail("Could not read \(catalogURL.path): \(error)")
}

/// A face from one of the app's bundled font files (SIL Open Font License),
/// so the covers use no typeface that needs a licence of its own.
func face(_ file: String, _ size: CGFloat) -> NSFont {
    let url = fonts.appendingPathComponent(file)
    guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor], let first = descriptors.first else {
        fail("No font at \(url.path)")
    }
    return CTFontCreateWithFontDescriptor(first, size, nil) as NSFont
}

// The square, and how it is divided.
let side: CGFloat = 1200
let panelHeight: CGFloat = 424
/// Kept clear at the foot of the panel: the app draws a book's progress
/// bar across the bottom of its cover, about a twentieth of the way up.
let footClearance: CGFloat = 84
let ruleHeight: CGFloat = 8
let artHeight = side - panelHeight
let margin: CGFloat = 64
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func load(_ file: String) -> CGImage {
    let url = originals.appendingPathComponent(file)
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        fail("Could not read the image \(url.path)")
    }
    return image
}

/// The part of the original that fills the artwork area.
func cropped(_ image: CGImage, _ crop: Catalog.Book.Cover.Crop?) -> CGImage {
    let width = CGFloat(image.width), height = CGFloat(image.height)
    let shape = side / artHeight
    var cropWidth = width, cropHeight = width / shape
    if cropHeight > height {
        cropHeight = height
        cropWidth = height * shape
    }
    let zoom = CGFloat(max(crop?.zoom ?? 1, 1))
    cropWidth /= zoom
    cropHeight /= zoom
    let centreX = CGFloat(crop?.x ?? 0.5) * width, centreY = CGFloat(crop?.y ?? 0.5) * height
    let x = min(max(centreX - cropWidth / 2, 0), width - cropWidth)
    let y = min(max(centreY - cropHeight / 2, 0), height - cropHeight)
    guard let result = image.cropping(to: CGRect(x: x.rounded(), y: y.rounded(), width: cropWidth.rounded(.down), height: cropHeight.rounded(.down))) else {
        fail("Could not crop")
    }
    return result
}

/// A drawing printed in two colours: its darks in `ink`, its lights in
/// `paper`. Old scans are grey on grey, so the tones are first stretched
/// to run from the darkest two percent to the lightest two percent.
func printed(_ image: CGImage, ink: NSColor, paper: NSColor) -> CGImage {
    let width = Int(side), height = Int(artHeight)
    var grey = [UInt8](repeating: 255, count: width * height)
    grey.withUnsafeMutableBytes { buffer in
        guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { fail("No bitmap") }
        context.interpolationQuality = .high
        // White first: some scans are drawings on a transparent ground.
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var histogram = [Int](repeating: 0, count: 256)
    for value in grey { histogram[Int(value)] += 1 }
    func level(_ fraction: Double) -> Double {
        var seen = 0
        let target = Int(Double(grey.count) * fraction)
        for (value, count) in histogram.enumerated() {
            seen += count
            if seen >= target { return Double(value) }
        }
        return 255
    }
    let low = level(0.02), high = max(level(0.98), low + 1)
    func channels(_ color: NSColor) -> [Double] {
        let c = color.usingColorSpace(.sRGB) ?? color
        return [Double(c.redComponent), Double(c.greenComponent), Double(c.blueComponent)]
    }
    let dark = channels(ink), light = channels(paper)
    // One entry a grey level, so the loop over the pixels only copies.
    var table = [[UInt8]](repeating: [0, 0, 0], count: 256)
    for value in 0..<256 {
        let t = min(max((Double(value) - low) / (high - low), 0), 1)
        table[value] = (0..<3).map { UInt8((dark[$0] + (light[$0] - dark[$0]) * t) * 255) }
    }
    var pixels = [UInt8](repeating: 255, count: width * height * 4)
    for index in 0..<grey.count {
        let entry = table[Int(grey[index])]
        pixels[index * 4] = entry[0]
        pixels[index * 4 + 1] = entry[1]
        pixels[index * 4 + 2] = entry[2]
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let result = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: colorSpace,
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                               shouldInterpolate: true, intent: .defaultIntent) else { fail("Could not tone") }
    return result
}

func paragraph() -> NSMutableParagraphStyle {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byWordWrapping
    return style
}

/// The title at the largest size at which it fits the panel: within its
/// width with no word broken, and within `height` in at most three lines.
func fittedTitle(_ text: String, color: NSColor, width: CGFloat, height: CGFloat) -> (NSAttributedString, CGSize) {
    let words = text.split(separator: " ").map(String.init)
    for size in stride(from: CGFloat(88), through: 44, by: -4) {
        let font = face("Literata-SemiBold.ttf", size)
        let style = paragraph()
        style.lineHeightMultiple = 0.92
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .paragraphStyle: style]
        let widest = words.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        guard widest <= width else { continue }
        let string = NSAttributedString(string: text, attributes: attributes)
        let box = string.boundingRect(with: CGSize(width: width, height: 2000), options: [.usesLineFragmentOrigin, .usesFontLeading])
        let lineHeight = (font.ascender - font.descender + font.leading) * 0.92
        let lines = Int((box.height / lineHeight).rounded())
        if lines <= 3, box.height <= height { return (string, box.size) }
    }
    fail("The title \"\(text)\" does not fit")
}

var written = 0
for book in catalog.books where only.isEmpty || only.contains(book.id) {
    let designName = book.design ?? book.series?.name ?? book.author
    guard let design = catalog.designs[designName] else { fail("\(book.id): no design named \"\(designName)\"") }
    let panel = color(design.panel), text = color(design.text), accent = color(design.accent)

    var art = cropped(load(book.cover.file), book.cover.crop)
    if book.cover.tone == "ink" {
        art = printed(art, ink: color(design.ink ?? design.panel), paper: color(design.paper ?? design.text))
    }

    guard let context = CGContext(data: nil, width: Int(side), height: Int(side), bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { fail("No bitmap") }
    context.interpolationQuality = .high
    // CoreGraphics counts from the bottom: the panel is at the bottom, the
    // artwork above it.
    context.setFillColor(panel.cgColor)
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    context.draw(art, in: CGRect(x: 0, y: panelHeight, width: side, height: artHeight))
    context.setFillColor(accent.cgColor)
    context.fill(CGRect(x: 0, y: panelHeight - ruleHeight, width: side, height: ruleHeight))

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
    let textWidth = side - 2 * margin

    // The line over the title: the series and the book's number in it, or
    // the subtitle.
    var kicker: NSAttributedString?
    let kickerText = book.series.map { "\($0.name) · Book \($0.sequence)" } ?? book.subtitle
    if let kickerText {
        kicker = NSAttributedString(string: kickerText.uppercased(), attributes: [
            .font: face("Manrope-SemiBold.ttf", 30), .foregroundColor: accent, .kern: 4.5, .paragraphStyle: paragraph(),
        ])
    }
    let author = NSAttributedString(string: book.author.uppercased(), attributes: [
        .font: face("Manrope-Medium.ttf", 34), .foregroundColor: text.withAlphaComponent(0.86), .kern: 6, .paragraphStyle: paragraph(),
    ])
    let kickerHeight: CGFloat = kicker == nil ? 0 : 36
    let kickerGap: CGFloat = kicker == nil ? 0 : 8
    let authorHeight: CGFloat = 42, authorGap: CGFloat = 14
    // What the title may take: the panel less the other lines and a
    // margin above and below.
    let space = panelHeight - ruleHeight
    let room = space - 14 - footClearance - kickerHeight - kickerGap - authorGap - authorHeight
    let (title, titleSize) = fittedTitle(book.title, color: text, width: textWidth, height: room)
    let block = kickerHeight + kickerGap + titleSize.height + authorGap + authorHeight
    // Centred in the panel, or higher when that would reach into the
    // clearance at the foot.
    var top = space - min((space - block) / 2, space - block - footClearance)
    if let kicker {
        kicker.draw(with: CGRect(x: margin, y: top - kickerHeight, width: textWidth, height: kickerHeight), options: [.usesLineFragmentOrigin])
        top -= kickerHeight + kickerGap
    }
    title.draw(with: CGRect(x: margin, y: top - titleSize.height, width: textWidth, height: titleSize.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
    top -= titleSize.height + authorGap
    author.draw(with: CGRect(x: margin, y: top - authorHeight, width: textWidth, height: authorHeight), options: [.usesLineFragmentOrigin])
    NSGraphicsContext.restoreGraphicsState()

    guard let image = context.makeImage() else { fail("No image") }
    let url = outDir.appendingPathComponent("\(book.id).jpg")
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else { fail("Could not write \(url.path)") }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { fail("Could not write \(url.path)") }
    written += 1
}
print("Wrote \(written) covers to \(outDir.path)")
