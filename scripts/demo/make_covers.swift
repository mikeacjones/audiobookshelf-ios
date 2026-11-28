// Generates the demo library's cover art: one 600x900 JPEG per book in
// SpokenShelf/Demo/Fixtures/demo-catalog.json, written to
// SpokenShelf/Demo/Fixtures/Covers/demo-cover-<book id>.jpg.
//
// Each cover is a colour field whose hue comes from a hash of the title (so
// it is stable across runs), with the title and author set in the system
// serif. Nothing is downloaded: the art is entirely generated here.
//
// Usage (from the repository root): swift scripts/demo/make_covers.swift

import AppKit
import Foundation

struct Catalog: Decodable {
    struct Book: Decodable {
        let id: String
        let title: String
        let subtitle: String?
        let authors: [String]
    }
    let books: [Book]
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let catalogURL = root.appendingPathComponent("SpokenShelf/Demo/Fixtures/demo-catalog.json")
let outDir = root.appendingPathComponent("SpokenShelf/Demo/Fixtures/Covers")
let catalog = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: catalogURL))
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

/// FNV-1a, so the colour of a title doesn't change between runs.
func hash(_ s: String) -> UInt64 {
    var h: UInt64 = 0xcbf29ce484222325
    for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
    return h
}

func serif(_ size: CGFloat, weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    if let d = base.fontDescriptor.withDesign(.serif), let f = NSFont(descriptor: d, size: size) { return f }
    return NSFont(name: "Georgia", size: size) ?? base
}

let width = 600, height = 900

for book in catalog.books {
    let h = hash(book.title)
    let hue = CGFloat(h % 360) / 360
    let sat = 0.35 + CGFloat((h >> 12) % 30) / 100
    let bri = 0.42 + CGFloat((h >> 24) % 22) / 100
    let top = NSColor(calibratedHue: hue, saturation: sat, brightness: bri + 0.12, alpha: 1)
    let bottom = NSColor(calibratedHue: (hue + 0.06).truncatingRemainder(dividingBy: 1), saturation: sat + 0.1, brightness: bri - 0.12, alpha: 1)
    let ink = NSColor(calibratedHue: hue, saturation: 0.08, brightness: 0.98, alpha: 1)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    ) else { fatalError("no bitmap") }
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let bounds = NSRect(x: 0, y: 0, width: width, height: height)
    NSGradient(starting: top, ending: bottom)!.draw(in: bounds, angle: -90)

    // A soft circle and an inset frame, placed by the hash, for variety.
    let r = CGFloat(220 + (h >> 32) % 160)
    let cx = CGFloat(80 + (h >> 40) % 440), cy = CGFloat(120 + (h >> 48) % 260)
    ink.withAlphaComponent(0.08).setFill()
    NSBezierPath(ovalIn: NSRect(x: cx - r / 2, y: cy - r / 2, width: r, height: r)).fill()
    ink.withAlphaComponent(0.55).setStroke()
    let frame = NSBezierPath(rect: bounds.insetBy(dx: 28, dy: 28))
    frame.lineWidth = 2
    frame.stroke()

    let center = NSMutableParagraphStyle()
    center.alignment = .center
    center.lineBreakMode = .byWordWrapping

    let titleSize: CGFloat = book.title.count > 30 ? 50 : (book.title.count > 16 ? 60 : 72)
    let title = NSAttributedString(string: book.title, attributes: [
        .font: serif(titleSize, weight: .semibold), .foregroundColor: ink, .paragraphStyle: center,
    ])
    let textWidth = CGFloat(width - 120)
    let titleBox = title.boundingRect(with: NSSize(width: textWidth, height: 600), options: [.usesLineFragmentOrigin])
    let titleTop = CGFloat(height) - 170
    title.draw(with: NSRect(x: 60, y: titleTop - titleBox.height, width: textWidth, height: titleBox.height), options: [.usesLineFragmentOrigin])

    var ruleY = titleTop - titleBox.height - 34
    if let subtitle = book.subtitle {
        let sub = NSAttributedString(string: subtitle, attributes: [
            .font: serif(28, weight: .regular), .foregroundColor: ink.withAlphaComponent(0.85), .paragraphStyle: center,
        ])
        let box = sub.boundingRect(with: NSSize(width: textWidth, height: 200), options: [.usesLineFragmentOrigin])
        sub.draw(with: NSRect(x: 60, y: ruleY - box.height + 10, width: textWidth, height: box.height), options: [.usesLineFragmentOrigin])
        ruleY -= box.height + 20
    }
    ink.withAlphaComponent(0.7).setFill()
    NSRect(x: CGFloat(width) / 2 - 40, y: ruleY, width: 80, height: 2).fill()

    let author = NSAttributedString(string: book.authors.joined(separator: ", ").uppercased(), attributes: [
        .font: serif(26, weight: .medium), .foregroundColor: ink, .paragraphStyle: center, .kern: 3,
    ])
    author.draw(with: NSRect(x: 60, y: 90, width: textWidth, height: 80), options: [.usesLineFragmentOrigin])

    NSGraphicsContext.restoreGraphicsState()
    guard let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { fatalError("no jpeg") }
    try jpeg.write(to: outDir.appendingPathComponent("demo-cover-\(book.id).jpg"))
}
print("Wrote \(catalog.books.count) covers to \(outDir.path)")
