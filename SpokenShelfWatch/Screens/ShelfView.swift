import ShelfCore
import SwiftUI

/// The watch shelf as the phone published it: the phone's current book,
/// Up Next, then the books in progress.
struct ShelfView: View {
    let model: WatchModel
    let showNowPlaying: () -> Void

    var body: some View {
        let shelf = model.link.shelf
        Group {
            if shelf.books.isEmpty {
                ContentUnavailableView {
                    Label("No Books Yet", systemImage: "books.vertical")
                } description: {
                    Text("Open SpokenShelf on your iPhone and start a book.")
                }
                .accessibilityIdentifier("watch.shelf.empty")
            } else {
                List {
                    ForEach(WatchShelfBook.Place.allCases, id: \.self) { place in
                        let books = shelf.books.filter { $0.place == place }
                        if !books.isEmpty {
                            Section(Self.title(place)) {
                                ForEach(books) { book in
                                    NavigationLink(value: book.id) {
                                        ShelfRow(book: book, cover: model.link.coverURL(for: book.id))
                                    }
                                    .accessibilityIdentifier("watch.shelf.book.\(book.id)")
                                }
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let status = model.account?.status, let line = Self.accountLine(status) {
                Text(line)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 8)
                    .accessibilityIdentifier("watch.account")
            }
        }
        .navigationTitle("Shelf")
        .navigationDestination(for: String.self) { id in
            BookView(model: model, bookID: id, showNowPlaying: showNowPlaying)
        }
    }

    /// One line about this watch's own sign-in. Nil when there is nothing
    /// the listener needs to know or do.
    static func accountLine(_ status: WatchAccountSession.Status) -> String? {
        switch status {
        case .waitingForPhone, .signedOut: nil
        case .needsPhone: "Bring your iPhone near to sign this watch in."
        case .signingIn: "Signing in…"
        case .signedIn(let username): "Signed in as \(username)"
        case .singleSignOn: "Single sign-on accounts can't sign in on the watch yet."
        case .failed(let message): "Couldn't sign in: \(message)"
        }
    }

    static func title(_ place: WatchShelfBook.Place) -> String {
        switch place {
        case .current: "On iPhone"
        case .upNext: "Up Next"
        case .inProgress: "In Progress"
        }
    }
}

private struct ShelfRow: View {
    let book: WatchShelfBook
    let cover: URL?

    var body: some View {
        HStack(spacing: 8) {
            CoverThumbnail(url: cover, side: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(book.title).font(.body).lineLimit(2)
                Text(Self.detail(book)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(book.title), \(book.author)")
        .accessibilityValue(Self.spokenDetail(book))
    }

    /// "Jane Austen · 5h 12m left", or just the author when untouched.
    static func detail(_ book: WatchShelfBook) -> String {
        if book.isFinished { return "\(book.author) · Finished" }
        guard book.position > 0, book.duration > book.position else { return book.author }
        return "\(book.author) · \(TimeFormat.left(book.duration - book.position))"
    }

    static func spokenDetail(_ book: WatchShelfBook) -> String {
        if book.isFinished { return "Finished" }
        guard book.position > 0, book.duration > book.position else { return "Not started" }
        return "\(TimeFormat.spoken(book.duration - book.position)) left"
    }
}

/// A small square cover from a file the phone sent, or a placeholder.
struct CoverThumbnail: View {
    let url: URL?
    let side: CGFloat

    var body: some View {
        Group {
            if let url, let image = UIImage(contentsOfFile: url.path) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(.quaternary)
                    Image(systemName: "book.closed").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side / 8))
        .accessibilityHidden(true)
    }
}

/// One shelf book: where the listener is, a way to start it on the phone,
/// and its chapters. Read-only apart from that until the watch plays
/// books itself.
struct BookView: View {
    let model: WatchModel
    let bookID: String
    let showNowPlaying: () -> Void

    var body: some View {
        if let book = model.link.shelf.books.first(where: { $0.id == bookID }) {
            let isCurrent = model.link.player?.bookID == book.id
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top, spacing: 8) {
                            CoverThumbnail(url: model.link.coverURL(for: book.id), side: 48)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(book.title).font(.headline)
                                Text(book.author).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        ProgressView(value: book.progress).tint(.accentColor).accessibilityHidden(true)
                        Text(ShelfRow.spokenDetail(book)).font(.caption2).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .listRowBackground(Color.clear)

                    Button {
                        if !isCurrent { model.send(.playBook(id: book.id)) }
                        showNowPlaying()
                    } label: {
                        Label(isCurrent ? "Now Playing" : "Play on iPhone", systemImage: isCurrent ? "waveform" : "play.fill")
                    }
                    .disabled(!isCurrent && !model.link.isPhoneReachable)
                    .accessibilityIdentifier("watch.book.play")

                    if !model.link.isPhoneReachable {
                        Text("iPhone not reachable").font(.caption2).foregroundStyle(.orange)
                    }
                }
                if !book.chapters.isEmpty {
                    Section("Chapters") {
                        ForEach(book.chapters) { chapter in
                            HStack {
                                Text(chapter.title).lineLimit(2)
                                Spacer()
                                Text(TimeFormat.short(chapter.duration)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(chapter.title), \(TimeFormat.spoken(chapter.duration))")
                            .accessibilityIdentifier("watch.book.chapter.\(chapter.id)")
                        }
                    }
                }
            }
            // The title is in the page itself; a long one in the bar
            // would scroll past the back button.
            .navigationTitle("")
        } else {
            // The book left the shelf while its page was open.
            ContentUnavailableView("No Longer on the Shelf", systemImage: "books.vertical")
        }
    }
}
