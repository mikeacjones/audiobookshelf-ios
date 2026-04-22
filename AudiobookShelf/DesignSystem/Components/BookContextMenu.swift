import SwiftUI

/// Which shelf (if any) a book card is being displayed within. Controls
/// which contextual actions are offered when the user long-presses the
/// cover art.
enum BookShelfContext {
    case none
    case continueListening
    case continueSeries
}

private struct BookContextMenu: ViewModifier {
    let item: LibraryItem
    let store: LibraryStore
    let context: BookShelfContext

    func body(content: Content) -> some View {
        content.contextMenu {
            let isFinished = store.progressByItem[item.id]?.isFinished == true
            Button {
                Task { await store.setFinished(item, !isFinished) }
            } label: {
                Label(
                    isFinished ? "Mark as Unplayed" : "Mark as Played",
                    systemImage: isFinished ? "circle" : "checkmark.circle"
                )
            }

            switch context {
            case .continueListening:
                Button(role: .destructive) {
                    Task { await store.hideFromContinueListening(item) }
                } label: {
                    Label("Remove from Continue Listening", systemImage: "minus.circle")
                }
            case .continueSeries:
                if let seriesID = store.seriesID(containing: item.id) {
                    Button(role: .destructive) {
                        Task { await store.removeSeriesFromContinue(seriesID) }
                    } label: {
                        Label("Remove from Continue Series", systemImage: "minus.circle")
                    }
                }
            case .none:
                EmptyView()
            }
        }
    }
}

extension View {
    /// Long-press context menu for a book cover. Always includes a
    /// mark-as-played toggle; shelf-specific actions are added based on
    /// the shelf the card appears in.
    func bookContextMenu(
        item: LibraryItem,
        store: LibraryStore,
        context: BookShelfContext = .none
    ) -> some View {
        modifier(BookContextMenu(item: item, store: store, context: context))
    }
}
