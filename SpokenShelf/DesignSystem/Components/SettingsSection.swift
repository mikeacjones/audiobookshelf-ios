import SwiftUI

struct SettingsSection<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label.uppercased())
                .font(ABSFont.sectionLabel)
                .foregroundStyle(theme.textSecondary)
                .padding(.horizontal, ABSSpacing.screenHorizontal)
            VStack(spacing: 0) {
                content()
            }
            .background(theme.card)
            .clipShape(RoundedRectangle(cornerRadius: ABSSpacing.cardRadius))
            .overlay(
                RoundedRectangle(cornerRadius: ABSSpacing.cardRadius)
                    .stroke(theme.border, lineWidth: 1)
            )
            .padding(.horizontal, ABSSpacing.screenHorizontal)
        }
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String? = nil
    var showsDivider: Bool = true
    var axis: Axis = .horizontal
    @ViewBuilder var control: () -> Control

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if axis == .horizontal {
                    HStack(alignment: .center, spacing: 10) {
                        labels
                        Spacer(minLength: 12)
                        control()
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        labels
                        control()
                    }
                }
            }
            .padding(.horizontal, ABSSpacing.listHorizontal)
            .padding(.vertical, 12)
            if showsDivider {
                Rectangle().fill(theme.border).frame(height: 1)
            }
        }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.text)
            if let detail {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.textTertiary)
            }
        }
    }
}

struct PillGroup<Value: Hashable>: View {
    let options: [Value]
    @Binding var selection: Value
    let labelFor: (Value) -> String

    @Environment(ThemeManager.self) private var themeManager
    private var theme: Theme { themeManager.current }

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button { selection = option } label: {
                    Text(labelFor(option))
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? .white : theme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(selected ? theme.accent : theme.pill)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct DisclosureIcon: View {
    @Environment(ThemeManager.self) private var themeManager
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(themeManager.current.textTertiary)
    }
}
