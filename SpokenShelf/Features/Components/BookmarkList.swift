import ShelfCore
import SwiftUI

/// A run of bookmarks under one heading: a book's name in a list across
/// books, or no heading for one book's bookmarks.
struct BookmarkGroup: Identifiable {
    let id: String
    var title: String?
    var entries: [BookmarkEntry]

    /// One group per book, in the order the books first appear.
    static func byBook(_ entries: [BookmarkEntry]) -> [BookmarkGroup] {
        var order: [String] = []
        var groups: [String: BookmarkGroup] = [:]
        for entry in entries {
            let key = entry.bookmark.libraryItemId
            if groups[key] == nil {
                order.append(key)
                groups[key] = BookmarkGroup(id: key, title: entry.bookTitle ?? "Unknown Book", entries: [])
            }
            groups[key]?.entries.append(entry)
        }
        return order.compactMap { groups[$0] }
    }
}

/// The one list of bookmarks: in the player's sheet, in Library and
/// anywhere else they are listed. Tap to go there; swipe, the context menu
/// or Edit to change the note or delete. It brings its own Edit button;
/// callers supply what a tap does, any other toolbar items and the empty
/// state.
struct BookmarkList: View {
    let groups: [BookmarkGroup]
    let onSelect: (BookmarkEntry) -> Void

    @Environment(BookmarkStore.self) private var bookmarks
    /// Owned here and handed to both the list and its Edit button, so a
    /// row can tell whether a tap means "go there" or "edit the note".
    @State private var editMode = EditMode.inactive
    @Environment(\.theme) private var theme
    @State private var editing: Bookmark?
    @State private var note = ""

    var body: some View {
        ThemedList {
            ForEach(groups) { group in
                if let title = group.title {
                    Section(title) { rows(group) }
                } else {
                    Section { rows(group) }
                }
            }
        }
        .toolbar {
            if groups.contains(where: { !$0.entries.isEmpty }) {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
        }
        .environment(\.editMode, $editMode)
        .alert("Edit Note", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Note", text: $note)
            Button("Save") {
                if let editing { Task { await bookmarks.rename(editing, to: note) } }
                editing = nil
            }
            Button("Cancel", role: .cancel) { editing = nil }
        }
    }

    private func rows(_ group: BookmarkGroup) -> some View {
        ForEach(group.entries) { entry in
            Button {
                // In edit mode a tap edits the note, so editing needs no
                // swipe or long press.
                if editMode.isEditing { edit(entry.bookmark) } else { onSelect(entry) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.bookmark.title).lineLimit(3)
                        Text(TimeFormat.clock(entry.bookmark.time))
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            // The swipe actions and the top of the context menu match.
            .swipeActions {
                Button("Delete", role: .destructive) { delete(entry.bookmark) }
                Button("Edit Note") { edit(entry.bookmark) }.tint(theme?.accent.color ?? .accentColor)
            }
            .contextMenu {
                Button("Edit Note", systemImage: "pencil") { edit(entry.bookmark) }
                ShareLink(item: shareText(entry)) { Label("Share", systemImage: "square.and.arrow.up") }
                Button("Delete", systemImage: "trash", role: .destructive) { delete(entry.bookmark) }
            }
            .accessibilityHint("Plays from this bookmark")
            .accessibilityAction(named: "Edit note") { edit(entry.bookmark) }
            .accessibilityAction(named: "Delete") { delete(entry.bookmark) }
            .accessibilityIdentifier("bookmark.row")
        }
        .onDelete { offsets in
            for index in offsets where group.entries.indices.contains(index) { delete(group.entries[index].bookmark) }
        }
    }

    private func edit(_ bookmark: Bookmark) {
        note = bookmark.title
        editing = bookmark
    }

    private func delete(_ bookmark: Bookmark) {
        Task { await bookmarks.delete(bookmark) }
    }

    private func shareText(_ entry: BookmarkEntry) -> String {
        let place = [entry.bookTitle, TimeFormat.clock(entry.bookmark.time)].compactMap { $0 }.joined(separator: ", ")
        return "\(entry.bookmark.title)\n\(place)"
    }
}
