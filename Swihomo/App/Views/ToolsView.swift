import SwiftUI

/// A utility entry on the Tools page. Placeholder set until real tools land.
struct Tool: Identifiable {
    let id: String
    let titleKey: LocalizedStringKey
    let icon: String
    let tint: Color

    static let placeholderTools: [Tool] = [
        Tool(id: "icloudSync", titleKey: "tools.iCloudSync", icon: "icloud", tint: .blue),
        Tool(id: "speedTest", titleKey: "tools.speedTest", icon: "speedometer", tint: .orange),
        Tool(id: "ping", titleKey: "tools.ping", icon: "dot.radiowaves.right", tint: .green),
        Tool(id: "dnsLookup", titleKey: "tools.dnsLookup", icon: "magnifyingglass", tint: .purple),
    ]

    /// Detail page for a tool id, shared by the macOS detail-column page host
    /// and the iOS typed-stack destinations.
    @ViewBuilder
    static func detailView(id: String) -> some View {
        if id == "icloudSync" {
            ICloudSyncSettingsView()
        } else if let tool = placeholderTools.first(where: { $0.id == id }) {
            ToolPlaceholderView(tool: tool)
        }
    }
}

// Wide layouts (macOS, iPad) never push tool pages inside the sidebar
// column — macOS has no usable sidebar push (a NavigationStack there renders
// broken inline chrome), and on both the tool page belongs in the detail
// column. Tool taps therefore hand the selection to the container through
// onSelectTool: ContentView swaps the macOS detail page / iPad detail
// column, while the compact iPhone layout pushes onto its outer typed stack
// (the system owns the push animation, back button, and pop state).
struct ToolsView: View {
    let selectedTool: Binding<Tool?>?

    /// macOS only: closes the drill-in and restores the home sidebar. Nil when the
    /// view is rendered as a detail-column page (FeatureDetailView needs the
    /// case for switch exhaustiveness, but macOS never selects .tools there).
    let onClose: (() -> Void)?

    /// Tool tap handler. Wide layouts drive their detail column with it; the
    /// compact iPhone layout pushes onto the enclosing typed stack. Threaded
    /// explicitly — custom environment values do not reliably reach
    /// navigationDestination content (probed: row taps no-op'd).
    let onSelectTool: ((Tool) -> Void)?

    #if os(iOS)
    @Environment(\.compactTabLayout) private var compactTabLayout
    #endif
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var toolsSelectionNamespace

    init(
        selectedTool: Binding<Tool?>? = nil,
        onClose: (() -> Void)? = nil,
        onSelectTool: ((Tool) -> Void)? = nil
    ) {
        self.selectedTool = selectedTool
        self.onClose = onClose
        self.onSelectTool = onSelectTool
    }

    private var currentSelectedTool: Tool? {
        selectedTool?.wrappedValue
    }

    var body: some View {
        #if os(macOS)
        toolsList
        #else
        if compactTabLayout {
            PageScrollContainer {
                SurfaceSection {
                    ForEach(Array(Tool.placeholderTools.enumerated()), id: \.element.id) { index, tool in
                        if index > 0 {
                            SurfaceDivider(leadingInset: 58)
                        }
                        Button {
                            onSelectTool?(tool)
                        } label: {
                            HStack(spacing: 12) {
                                IconBadge(
                                    systemName: tool.icon,
                                    tint: tool.tint,
                                    size: 32,
                                    iconSize: 15,
                                    cornerRadius: 9
                                )
                                Text(tool.titleKey)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.tertiary)
                            }
                            .surfaceRow()
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .detailPageTitle("navigation.tools")
        } else {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Tool.placeholderTools) { tool in
                        SidebarToolRow(
                            tool: tool,
                            isSelected: currentSelectedTool?.id == tool.id,
                            selectionNamespace: toolsSelectionNamespace,
                            action: { onSelectTool?(tool) }
                        )
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: currentSelectedTool?.id)
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .uniformTopScrollEdge()
            .detailPageTitle("navigation.tools")
        }
        #endif
    }

    #if os(macOS)
    private var toolsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ToolsPageHeader(titleKey: "navigation.tools", onBack: onClose)

                VStack(spacing: 2) {
                    ForEach(Tool.placeholderTools) { tool in
                        SidebarToolRow(
                            tool: tool,
                            isSelected: currentSelectedTool?.id == tool.id,
                            selectionNamespace: toolsSelectionNamespace,
                            action: { onSelectTool?(tool) }
                        )
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80), value: currentSelectedTool?.id)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            // macOS scroll indicators overlay the rows; reserve their lane.
            .padding(.trailing, 4)
        }
        .uniformTopScrollEdge()
    }
    #endif
}

#if os(macOS)
/// In-content header of the tools list itself: circular glass back button + title,
/// matching HomeView's compact sidebar masthead.
private struct ToolsPageHeader: View {
    let titleKey: LocalizedStringKey
    let onBack: (() -> Void)?

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 24, height: 24)
                }
                .liquidGlassActionButton()
                .buttonBorderShape(.circle)
                .accessibilityLabel(Text("common.back"))
            }
            Text(titleKey)
                .font(.title2.bold())
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
    }
}
#endif

/// Single-column Tahoe sidebar tool row matching `SidebarNavRow` with sliding tinted gradient pill and icon motion.
private struct SidebarToolRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @State private var isHovered = false
    #endif
    @State private var iconBounceTrigger = 0
    let tool: Tool
    let isSelected: Bool
    let selectionNamespace: Namespace.ID
    let action: () -> Void

    private var hovered: Bool {
        #if os(macOS)
        isHovered
        #else
        false
        #endif
    }

    private var rowShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    private var badgeShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
    }

    private var selectionFill: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [tool.tint.opacity(0.32), tool.tint.opacity(0.14)]
                : [tool.tint.opacity(0.20), tool.tint.opacity(0.08)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var selectionRim: LinearGradient {
        LinearGradient(
            colors: [
                tool.tint.opacity(colorScheme == .dark ? 0.52 : 0.36),
                tool.tint.opacity(colorScheme == .dark ? 0.18 : 0.12)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var badgeActiveFill: LinearGradient {
        LinearGradient(
            colors: [tool.tint.opacity(0.90), tool.tint],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        #if os(macOS)
        let badgeSize: CGFloat = 26
        let iconSize: CGFloat = 13
        let verticalPadding: CGFloat = 7.5
        let horizontalPadding: CGFloat = 10
        #else
        let badgeSize: CGFloat = 28
        let iconSize: CGFloat = 14
        let verticalPadding: CGFloat = 9.5
        let horizontalPadding: CGFloat = 11
        #endif

        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tool.icon)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : tool.tint)
                    .symbolEffect(.bounce.up.byLayer, value: iconBounceTrigger)
                    .frame(width: badgeSize, height: badgeSize)
                    .background {
                        if isSelected {
                            badgeShape
                                .fill(badgeActiveFill)
                                .overlay {
                                    badgeShape.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                                }
                                .shadow(
                                    color: tool.tint.opacity(colorScheme == .dark ? 0.38 : 0.26),
                                    radius: 5,
                                    x: 0,
                                    y: 2
                                )
                        } else {
                            badgeShape.fill(tool.tint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        }
                    }
                    .scaleEffect(hovered && !isSelected && !reduceMotion ? 1.08 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: hovered)
                    .accessibilityHidden(true)

                Text(tool.titleKey)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(isSelected ? AnyShapeStyle(tool.tint) : AnyShapeStyle(.tertiary))
                    .offset(x: hovered && !reduceMotion ? 2 : 0)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .contentShape(rowShape)
            .background {
                rowShape
                    .fill(hovered && !isSelected ? Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.055) : Color.clear)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
            }
            .background {
                if isSelected {
                    rowShape
                        .fill(selectionFill)
                        .overlay {
                            rowShape.strokeBorder(selectionRim, lineWidth: 0.9)
                        }
                        .matchedGeometryEffect(id: "toolsActivePill", in: selectionNamespace)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
        }
        .buttonStyle(InteractivePressButtonStyle(pressedScale: 0.98))
        .onChange(of: isSelected) { _, selected in
            if selected && !reduceMotion {
                iconBounceTrigger += 1
            }
        }
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

struct ToolPlaceholderView: View {
    let tool: Tool

    // Chrome (title, back) is owned by the hosting container on every
    // platform: the macOS detail column and the iOS navigation stacks.
    var body: some View {
        ContentUnavailableView {
            Label(tool.titleKey, systemImage: tool.icon)
        } description: {
            Text("tools.placeholder")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PageCanvasBackground())
        .detailPageTitle(tool.titleKey)
    }
}
