import SwiftUI

struct DownloadButton: View {
    let item: LibraryItem
    @Environment(DownloadStore.self) private var store
    @Environment(DownloadManagerHolder.self) private var holder
    @Environment(AuthStore.self) private var auth
    @Environment(ThemeManager.self) private var themeManager

    private var theme: Theme { themeManager.current }

    private var record: DownloadRecord? { store.record(for: item.id) }

    var body: some View {
        Button(action: tap) {
            ZStack {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(iconColor)
                if let progress = activeProgress {
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(theme.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .frame(width: 28, height: 28)
                        .rotationEffect(.degrees(-90))
                }
            }
            .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
    }

    private var icon: String {
        switch record?.status {
        case .completed: return "checkmark.circle.fill"
        case .downloading, .queued: return "stop.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "arrow.down.circle"
        }
    }

    private var iconColor: Color {
        switch record?.status {
        case .completed: return theme.accent
        case .failed: return .red
        default: return theme.textSecondary
        }
    }

    private var activeProgress: Double? {
        guard let record, record.status == .downloading, let total = record.totalBytes, total > 0 else { return nil }
        return record.progress
    }

    private func tap() {
        let manager = holder.manager
        switch record?.status {
        case .completed:
            manager.remove(id: item.id)
        case .downloading, .queued:
            manager.cancel(id: item.id)
        default:
            Task {
                do {
                    let session = try await LibraryService(client: auth.client)
                        .startPlaybackSession(itemId: item.id, deviceId: DeviceID.current)
                    guard let track = session.audioTracks.first else { return }
                    let rel = track.contentUrl.hasPrefix("/") ? track.contentUrl : "/" + track.contentUrl
                    guard var url = URL(string: rel, relativeTo: auth.client.baseURL)?.absoluteURL else { return }
                    if let token = auth.token, !token.isEmpty,
                       var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                        var items = comps.queryItems ?? []
                        items.append(URLQueryItem(name: "token", value: token))
                        comps.queryItems = items
                        if let signed = comps.url { url = signed }
                    }
                    let ext = url.pathExtension.isEmpty ? "m4b" : url.pathExtension
                    let fileName = DownloadButton.makeFileName(for: item, ext: ext)
                    let coverURL = LibraryService(client: auth.client).coverURL(itemId: item.id, token: auth.token)
                    manager.start(
                        item: item,
                        audioURL: url,
                        fileName: fileName,
                        coverURL: coverURL,
                        chapters: session.chapters
                    )
                } catch {
                    #if DEBUG
                    print("[DownloadButton] failed to start: \(error)")
                    #endif
                }
            }
        }
    }

    /// Build a Files-app-friendly filename and include a short item id so
    /// same-title books cannot overwrite each other's downloaded audio.
    static func makeFileName(for item: LibraryItem, ext: String) -> String {
        let disallowed = CharacterSet(charactersIn: "/\\:*?\"<>|\0")
        let trimmedTitle = item.title
            .components(separatedBy: disallowed)
            .joined(separator: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmedTitle.isEmpty ? item.id : trimmedTitle
        let suffix = String(item.id.prefix(8))
        return "\(base) - \(suffix).\(ext)"
    }
}

/// Lightweight observable wrapper so the DownloadManager — an NSObject with
/// URLSession delegate — can ride in SwiftUI's environment.
@Observable
@MainActor
final class DownloadManagerHolder {
    let manager: DownloadManager
    init(manager: DownloadManager) { self.manager = manager }
}
