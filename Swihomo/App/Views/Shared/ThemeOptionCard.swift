import SwiftUI

struct ThemeOptionCard: View, Equatable {
    let theme: AppTheme
    let isSelected: Bool
    let select: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.theme == rhs.theme && lhs.isSelected == rhs.isSelected
    }

    var body: some View {
        let previewRadius = SurfaceMetrics.concentricRadius(outer: SurfaceMetrics.boxCornerRadius, inset: 4)
        Button(action: select) {
            VStack(alignment: .leading, spacing: 12) {
                preview(cornerRadius: previewRadius)
                    .frame(height: 96)

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(theme.titleKey)
                            .font(.headline)
                        Text(theme.subtitleKey)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(12)
            .frame(minWidth: 144, maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: CGFloat(SurfaceMetrics.boxCornerRadius), style: .continuous))
            .contentCard(tint: .accentColor, isSelected: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(theme.titleKey) + Text("preferences.appearance.labelSuffix"))
        .accessibilityValue(Text(LocalizedStringKey(isSelected ? "common.selected" : "common.notSelected")))
    }

    private func preview(cornerRadius: Double) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
                .fill(previewBackground)
                .overlay {
                    RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                }

            HStack(spacing: 8) {
                // Miniature single-column Tahoe sidebar with tinted active pill
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(previewSidebarCard)
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(previewGlassHighlight, lineWidth: 0.5)
                        }
                        .frame(height: 15)
                        .padding(.bottom, 2)

                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(Color.accentColor.opacity(0.28))
                        .frame(height: 10)

                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(previewMutedRow)
                        .frame(width: 34, height: 8)

                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(previewMutedRow)
                        .frame(width: 28, height: 8)

                    Spacer(minLength: 0)
                }
                .frame(width: 44)

                // Miniature detail pane with crisp elevated card
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Capsule()
                            .fill(previewText)
                            .frame(width: 34, height: 6)
                        Spacer(minLength: 0)
                        Capsule()
                            .fill(Color.accentColor.opacity(0.85))
                            .frame(width: 14, height: 6)
                    }

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(previewSurfaceCard)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(previewGlassHighlight, lineWidth: 0.6)
                        }
                        .frame(maxHeight: .infinity)
                }
            }
            .padding(10)
        }
        .clipShape(RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous))
    }

    private var previewSurfaceCard: Color {
        theme == .light ? Color.white : Color.white.opacity(0.08)
    }

    private var previewBackground: AnyShapeStyle {
        switch theme {
        case .light:
            AnyShapeStyle(Color(red: 0.935, green: 0.940, blue: 0.952))
        case .dark:
            AnyShapeStyle(Color(red: 0.115, green: 0.118, blue: 0.130))
        case .system:
            AnyShapeStyle(
                LinearGradient(
                    colors: [Color(red: 0.935, green: 0.940, blue: 0.952), Color(red: 0.115, green: 0.118, blue: 0.130)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
        }
    }

    private var previewText: Color {
        theme == .light ? Color.black.opacity(0.65) : .white.opacity(0.78)
    }

    private var previewSidebarCard: Color {
        theme == .light ? Color.white.opacity(0.86) : .white.opacity(0.11)
    }

    private var previewMutedRow: Color {
        theme == .light ? Color.black.opacity(0.10) : .white.opacity(0.14)
    }

    private var previewGlassHighlight: Color {
        theme == .light ? Color.black.opacity(0.14) : .white.opacity(0.20)
    }
}
