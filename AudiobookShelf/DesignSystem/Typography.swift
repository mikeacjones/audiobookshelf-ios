import SwiftUI

enum ABSFont {
    static func rounded(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static let sectionLabel = rounded(11, weight: .bold)
    static let pageTitle = rounded(28, weight: .bold)
    static let cardTitle = rounded(13, weight: .semibold)
    static let cardAuthor = rounded(11, weight: .regular)
    static let listTitle = rounded(15, weight: .semibold)
    static let listMeta = rounded(12, weight: .regular)
    static let remaining = rounded(10, weight: .regular)
    static let nowTitle = rounded(22, weight: .bold)
    static let nowMetaPrimary = rounded(14, weight: .regular)
    static let nowMetaSecondary = rounded(13, weight: .regular)
    static let chip = rounded(12, weight: .semibold)
    static let body = rounded(15, weight: .regular)
    static let button = rounded(15, weight: .semibold)
}

enum ABSSpacing {
    static let screenHorizontal: CGFloat = 20
    static let listHorizontal: CGFloat = 16
    static let sectionGap: CGFloat = 28
    static let rowHeight: CGFloat = 54
    static let cardRadius: CGFloat = 16
    static let largeCardRadius: CGFloat = 22
    static let coverRadiusSmall: CGFloat = 8
    static let coverRadiusMedium: CGFloat = 10
    static let coverRadiusLarge: CGFloat = 20
    static let progressHeight: CGFloat = 3
}
