import SwiftUI
import UIKit

/// Process-wide in-memory cache of fetched cover images. AsyncImage doesn't
/// surface URLCache hits synchronously, so re-entering a strip after a
/// player switch briefly flashes the TitleCover fallback even for images we
/// already downloaded. This cache returns the cached UIImage on the first
/// render pass so covers don't "disappear" across view-identity churn.
@MainActor
final class CoverImageCache {
    static let shared = CoverImageCache()

    private let cache = NSCache<NSURL, UIImage>()
    private var inflight: [NSURL: Task<UIImage?, Never>] = [:]
    private let diskDirectory: URL

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 64 * 1024 * 1024 // ~64MB
        let fm = FileManager.default
        let caches = (try? fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? fm.temporaryDirectory
        diskDirectory = caches.appendingPathComponent("CoverImageCache", isDirectory: true)
        try? fm.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    func cached(_ url: URL) -> UIImage? {
        let key = url as NSURL
        if let image = cache.object(forKey: key) { return image }
        guard let data = try? Data(contentsOf: diskURL(for: url)),
              let image = UIImage(data: data)
        else { return nil }
        cache.setObject(image, forKey: key, cost: data.count)
        return image
    }

    func load(_ url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        let key = url as NSURL
        if let task = inflight[key] { return await task.value }
        let diskURL = diskURL(for: url)
        let task = Task<UIImage?, Never> { [cache] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let image = UIImage(data: data) else { return nil }
                try? data.write(to: diskURL, options: .atomic)
                cache.setObject(image, forKey: key, cost: data.count)
                return image
            } catch {
                return nil
            }
        }
        inflight[key] = task
        let image = await task.value
        inflight.removeValue(forKey: key)
        return image
    }

    private func diskURL(for url: URL) -> URL {
        diskDirectory.appendingPathComponent(Self.cacheKey(for: url)).appendingPathExtension("img")
    }

    private static func cacheKey(for url: URL) -> String {
        var hash: UInt64 = 5381
        for byte in url.absoluteString.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        return String(hash, radix: 16)
    }
}
