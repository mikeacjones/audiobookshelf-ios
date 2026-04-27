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

    private init() {
        cache.countLimit = 400
        cache.totalCostLimit = 64 * 1024 * 1024 // ~64MB
    }

    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func load(_ url: URL) async -> UIImage? {
        if let hit = cache.object(forKey: url as NSURL) { return hit }
        let key = url as NSURL
        if let task = inflight[key] { return await task.value }
        let task = Task<UIImage?, Never> { [cache] in
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                guard let image = UIImage(data: data) else { return nil }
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
}
