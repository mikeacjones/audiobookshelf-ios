import SwiftUI
import UIKit
import ImageIO

/// Process-wide cover cache: decoded images in memory (cost-limited), the
/// encoded bytes on disk, keyed by URL. Decoding downsamples to the size
/// asked for, so a 150-point cell never holds a 3000-pixel image.
@MainActor
final class CoverImageCache {
    static let shared = CoverImageCache()

    private let memory = NSCache<NSURL, UIImage>()
    private var inflight: [NSURL: Task<UIImage?, Never>] = [:]
    private let diskDirectory: URL
    /// Set by the app: the session covers are fetched with (demo mode and
    /// custom headers plug in here).
    var session: URLSession = .shared
    var extraHeaders: () -> [String: String] = { [:] }

    private init() {
        memory.totalCostLimit = 96 * 1024 * 1024
        let fm = FileManager.default
        let caches = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)) ?? fm.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("Covers", isDirectory: true)
        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    func memoryHit(_ url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    /// Memory, then disk (this size or any other cached size of the same
    /// cover). Synchronous; used where a cover must show immediately.
    func cached(_ url: URL, maxPixel: CGFloat = 1200) -> UIImage? {
        if let hit = memoryHit(url) { return hit }
        for candidate in [url] + CoverURL.siblings(of: url) {
            if let data = try? Data(contentsOf: diskURL(for: candidate)), let image = Self.decode(data, maxPixel: maxPixel) {
                memory.setObject(image, forKey: url as NSURL, cost: Self.cost(of: image))
                return image
            }
        }
        return nil
    }

    func load(_ url: URL, maxPixel: CGFloat = 1200) async -> UIImage? {
        if let hit = memoryHit(url) { return hit }
        let key = url as NSURL
        if let task = inflight[key] { return await task.value }
        let disk = diskURL(for: url)
        let siblings = CoverURL.siblings(of: url).map(diskURL(for:))
        var request = URLRequest(url: url)
        for (name, value) in extraHeaders() { request.setValue(value, forHTTPHeaderField: name) }
        let session = self.session
        let task = Task.detached(priority: .utility) { () -> UIImage? in
            if let data = try? Data(contentsOf: disk), let image = Self.decode(data, maxPixel: maxPixel) { return image }
            if let (data, response) = try? await session.data(for: request),
               (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
               let image = Self.decode(data, maxPixel: maxPixel) {
                try? data.write(to: disk, options: .atomic)
                return image
            }
            // Offline: any other size of the same cover will do.
            for sibling in siblings {
                if let data = try? Data(contentsOf: sibling), let image = Self.decode(data, maxPixel: maxPixel) { return image }
            }
            return nil
        }
        inflight[key] = task
        let image = await task.value
        inflight.removeValue(forKey: key)
        if let image { memory.setObject(image, forKey: key, cost: Self.cost(of: image)) }
        return image
    }

    /// Loads covers into memory ahead of display, a few at a time, from
    /// disk or the network. A view asking for one of them meanwhile joins
    /// the same load. The returned task finishes when every cover has
    /// loaded or failed.
    @discardableResult
    func preload(_ requests: [CoverRequest]) -> Task<Void, Never>? {
        var seen = Set<URL>()
        let pending = requests.filter { memoryHit($0.url) == nil && inflight[$0.url as NSURL] == nil && seen.insert($0.url).inserted }
        guard !pending.isEmpty else { return nil }
        return Task(priority: .utility) {
            var start = 0
            while start < pending.count {
                let batch = pending[start..<min(start + Self.preloadWidth, pending.count)]
                await withTaskGroup(of: Void.self) { group in
                    for request in batch {
                        group.addTask { _ = await self.load(request.url, maxPixel: request.maxPixel) }
                    }
                }
                start += Self.preloadWidth
            }
        }
    }

    /// Covers loaded at once by `preload`.
    static let preloadWidth = 4

    func removeAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDirectory)
        try? FileManager.default.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    private func diskURL(for url: URL) -> URL {
        var hash: UInt64 = 5381
        for byte in url.absoluteString.utf8 { hash = ((hash << 5) &+ hash) &+ UInt64(byte) }
        return diskDirectory.appendingPathComponent(String(hash, radix: 16)).appendingPathExtension("img")
    }

    private nonisolated static func cost(of image: UIImage) -> Int {
        Int(image.size.width * image.size.height * image.scale * image.scale * 4)
    }

    /// Downsampled decode with ImageIO: the full-size bitmap is never
    /// created.
    nonisolated static func decode(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return nil }
        let thumbOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 64),
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
