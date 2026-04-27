import SwiftUI

struct ProgressBar: View {
    let progress: Double
    var height: CGFloat = 3
    var trackColor: Color? = nil
    var fillColor: Color? = nil

    @Environment(ThemeManager.self) private var themeManager

    var body: some View {
        let theme = themeManager.current
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(trackColor ?? theme.pill)
                Capsule()
                    .fill(fillColor ?? theme.accent)
                    .frame(width: geo.size.width * clamped)
            }
        }
        .frame(height: height)
    }

    private var clamped: Double { min(max(progress, 0), 1) }
}
