import ShelfCore
import SwiftUI

/// Shown until the watch has a shelf: the app's name and where to start.
struct PlaceholderView: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "headphones")
                .font(.title2)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("SpokenShelf")
                .font(.headline)
            Text("Open SpokenShelf on your iPhone to get started.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            // The player's speed limits come from ShelfCore, the code this
            // app shares with the iPhone app.
            Text("Speeds \(TimeFormat.speed(Float(PlaybackSpeed.range.lowerBound))) to \(TimeFormat.speed(Float(PlaybackSpeed.range.upperBound)))")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding()
        .accessibilityIdentifier("watch.placeholder")
    }
}

#Preview {
    PlaceholderView()
}
