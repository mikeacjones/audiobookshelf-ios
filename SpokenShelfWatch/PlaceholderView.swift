import ShelfCore
import SwiftUI

/// A plain readout of what the phone has sent, until the real screens
/// exist: the phone's book and whether it is playing, then the shelf.
struct PlaceholderView: View {
    let model: WatchModel

    var body: some View {
        List {
            Section("On iPhone") {
                if let player = model.link.player, player.bookID != nil {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(player.title).font(.headline)
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text("\(player.isPlaying ? "Playing" : "Paused") · \(TimeFormat.clock(player.position(at: context.date)))")
                                .font(.footnote.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("watch.player")
                } else {
                    Text("Open SpokenShelf on your iPhone to get started.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("watch.placeholder")
                }
            }
            if !model.link.shelf.books.isEmpty {
                Section("Shelf") {
                    ForEach(model.link.shelf.books) { book in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(book.title)
                            Text(book.author).font(.footnote).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .navigationTitle("SpokenShelf")
    }
}
