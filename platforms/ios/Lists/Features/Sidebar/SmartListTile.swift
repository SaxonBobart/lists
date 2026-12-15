import SwiftUI

/// Grid tile for the Sidebar's "Pinned Lists" section. A faint tinted
/// background (the list color at low opacity) with the SF Symbol, label, and
/// count keep the same hue. Resolve the label against the tinted surface.
struct SmartListTile: View {
    let icon: String
    let label: String
    let tint: Color
    let count: Int?           // nil = hide count
    var glyphSize: CGFloat = 16
    var isHovered: Bool = false
    var isSelected: Bool = false

    /// Convenience init for built-in smart lists.
    init(smartList: SmartList, count: Int, hideCount: Bool = false, isHovered: Bool = false,
         isSelected: Bool = false) {
        self.icon = smartList.iconName
        self.label = smartList.displayName
        self.tint = ListsTokens.smartColor(smartList)
        self.count = hideCount || count == 0 ? nil : count
        self.glyphSize = smartList == .alarms ? 14 : 16
        self.isHovered = isHovered
        self.isSelected = isSelected
    }

    /// Direct init for non-smart-list tiles (Tags, etc.).
    init(icon: String, label: String, tint: Color, count: Int?, glyphSize: CGFloat = 16, isHovered: Bool = false) {
        self.icon = icon
        self.label = label
        self.tint = tint
        self.count = count
        self.glyphSize = glyphSize
        self.isHovered = isHovered
    }

    static let fillOpacity: CGFloat = 0.18

    static func ink(for tint: UIColor, icon: Bool = false) -> UIColor {
        NavigationTitleColor.adaptive(tint, large: icon, on: .systemGroupedBackground, tintOpacity: fillOpacity)
    }

    private func contents(compact: Bool) -> some View {
        let foreground = Color(uiColor: Self.ink(for: UIColor(tint)))
        return HStack(spacing: compact ? 5 : 8) {
            Image(systemName: icon)
                .font(.system(size: compact ? min(14, glyphSize) : glyphSize, weight: .semibold))
                .foregroundStyle(Color(uiColor: Self.ink(for: UIColor(tint), icon: true)))
                .accessibilityHidden(true)
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let count {
                Text(count, format: compact && count >= 10_000 ? .number.notation(.compactName) : .number)
                    .font((compact ? Font.subheadline : .headline).monospacedDigit().weight(.bold))
                    .foregroundStyle(foreground)
                    .fixedSize()
                    .accessibilityLabel(Text(count, format: .number))
            }
        }
        .padding(.horizontal, compact ? 9 : ListsSpacing.s3)
    }

    @ViewBuilder private var labelContent: some View {
        if ListsDensity.usesMacControls {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color(uiColor: Self.ink(for: UIColor(tint), icon: true)))
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    if let count {
                        Text(count, format: .number)
                            .font(.headline.monospacedDigit())
                    }
                }
                Text(label).font(.body.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color(uiColor: Self.ink(for: UIColor(tint))))
            .padding(.horizontal, 10)
        } else {
            ViewThatFits(in: .horizontal) {
                contents(compact: false)
                contents(compact: true)
            }
        }
    }

    var body: some View {
        labelContent
        .padding(.vertical, ListsDensity.usesMacControls ? 7 : 14)
        .frame(maxWidth: .infinity)
        .frame(minHeight: ListsDensity.usesMacControls ? 44 : 60)
        .background(
            RoundedRectangle(cornerRadius: ListsDensity.usesMacControls ? ListsRadius.md : ListsRadius.xl, style: .continuous)
                .fill(tint.opacity(Self.fillOpacity))
        )
        .overlay(
            RoundedRectangle(cornerRadius: ListsDensity.usesMacControls ? ListsRadius.md : ListsRadius.xl, style: .continuous)
                .strokeBorder(tint.opacity(isHovered || isSelected ? 0.7 : 0), lineWidth: 2)
        )
        .scaleEffect(isHovered ? 1.02 : 1.0)
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }
}
