import SwiftUI

struct ProxiesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedGroupNames: Set<String> = []
    @State private var frozenGroups: [MihomoProxyGroup]?
    @AppSetting(\.proxyGroupSortCriterion) private var groupSortCriterion
    @AppSetting(\.proxyGroupSortDirection) private var groupSortDirection
    @AppSetting(\.proxyNodeSortCriterion) private var nodeSortCriterion
    @AppSetting(\.proxyNodeSortDirection) private var nodeSortDirection

    private var sortedGroups: [MihomoProxyGroup] {
        model.sortedProxyGroups(by: groupSortCriterion, direction: groupSortDirection)
    }

    var body: some View {
        let groups = frozenGroups ?? sortedGroups
        let effectiveDelayRevision: UInt64 = nodeSortCriterion == .delay ? model.delaySortRevision : 0
        PageNavigationStack {
            Group {
                if model.tunnelStatus == .connected {
                    // ScrollView, not List: expansion animates row height, and List rows
                    // hand height changes to UICollectionView, which fights SwiftUI's
                    // layout animation (double animation). Laziness that matters — the
                    // node grids — stays lazy inside each card via LazyVGrid.
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            ForEach(groups) { group in
                                ProxyGroupSection(
                                    group: group,
                                    isExpanded: expandedGroupNames.contains(group.id),
                                    isTesting: model.testingProxyGroupIDs.contains(group.id),
                                    toggleExpansion: { toggle(group) },
                                    testGroup: { test(group) },
                                    nodeSortCriterion: nodeSortCriterion,
                                    nodeSortDirection: nodeSortDirection,
                                    delaySortRevision: effectiveDelayRevision
                                )
                                .equatable()
                            }
                        }
                        .frame(maxWidth: 920)
                        .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                    }
                    .uniformTopScrollEdge()
                    .background(PageCanvasBackground())
                    .freezeWhileScrolling(sortedGroups, into: $frozenGroups)
                    .overlay {
                        if model.proxyGroups.isEmpty {
                            ContentUnavailableView(
                                LocalizedStringKey("proxies.empty"),
                                systemImage: "point.3.connected.trianglepath.dotted",
                                description: Text(LocalizedStringKey("proxies.empty.description"))
                            )
                            .transition(.opacity)
                        }
                    }
                } else {
                    ContentUnavailableView {
                        Label {
                            Text(LocalizedStringKey("proxies.connectToUse"))
                        } icon: {
                            Image(systemName: "point.3.connected.trianglepath.dotted")
                                .frame(height: 40)
                        }
                    } description: {
                        Text(LocalizedStringKey("proxies.connectToUse.description"))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PageCanvasBackground())
                }
            }
            .detailPageTitle("navigation.proxies")
            #if os(macOS)
            // Chrome is hoisted to the detail container; per-page .toolbar inside
            // nested hosting controllers collides in the shared window toolbar.
            .background(ChromeProvider(
                section: .proxies,
                toolbar: { AnyView(ProxiesToolbarContent()) }
            ))
            #else
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    ProxiesToolbarContent()
                }
            }
            #endif
            .task(id: model.tunnelStatus == .connected) {
                guard model.tunnelStatus == .connected else { return }
                await model.reloadProxyGroups()
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    guard !Task.isCancelled else { return }
                    await model.reloadProxyGroups(showErrors: false)
                }
            }
            .onChange(of: model.proxyGroupNames) { _, names in
                synchronizeExpandedGroups(names)
            }
        }
    }

    private func toggle(_ group: MihomoProxyGroup) {
        // Near-critically damped spring: organic deceleration without overshoot on tall cards.
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.96)) {
            if expandedGroupNames.contains(group.id) {
                expandedGroupNames.remove(group.id)
            } else if SettingsStore.shared.settings.autoCollapseProxyGroups {
                expandedGroupNames = [group.id]
            } else {
                expandedGroupNames.insert(group.id)
            }
        }
    }

    private func test(_ group: MihomoProxyGroup) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.96)) {
            if SettingsStore.shared.settings.autoCollapseProxyGroups {
                expandedGroupNames = [group.id]
            } else {
                _ = expandedGroupNames.insert(group.id)
            }
        }
        Task { await model.testDelays(in: group) }
    }

    private func synchronizeExpandedGroups(_ names: [String]) {
        let availableNames = Set(names)
        guard !availableNames.isEmpty else {
            expandedGroupNames = []
            return
        }
        expandedGroupNames.formIntersection(availableNames)
    }
}

// Toolbar content for the proxies page, rendered by the container on macOS (via
// ChromeProvider) and in-page on iOS. Declares its own AppSetting so it stays
// reactive in whichever view graph renders it.
private struct ProxiesToolbarContent: View {
    @AppSetting(\.proxyGroupSortCriterion) private var groupSortCriterion
    @AppSetting(\.proxyGroupSortDirection) private var groupSortDirection
    @AppSetting(\.proxyNodeSortCriterion) private var nodeSortCriterion
    @AppSetting(\.proxyNodeSortDirection) private var nodeSortDirection

    var body: some View {
        Menu {
            Section("proxies.sort.groupCards.sortBy") {
                ForEach(ProxyGroupSortCriterion.allCases) { criterion in
                    // macOS 27 hides menu item symbol images by default; the
                    // checkmark/direction glyphs carry selection state, so opt
                    // every item in this menu back into icons.
                    Button {
                        groupSortCriterion = criterion
                    } label: {
                        Label(
                            LocalizedStringKey(criterion.localizationKey),
                            systemImage: groupSortCriterion == criterion ? "checkmark" : "circle"
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            Section("proxies.sort.groupCards.direction") {
                ForEach(ProxySortDirection.allCases) { direction in
                    Button {
                        groupSortDirection = direction
                    } label: {
                        Label(
                            LocalizedStringKey(direction.localizationKey),
                            systemImage: groupSortDirection == direction ? "checkmark" : direction.systemImage
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            Section("proxies.sort.nodes.sortBy") {
                ForEach(ProxyNodeSortCriterion.allCases) { criterion in
                    Button {
                        nodeSortCriterion = criterion
                    } label: {
                        Label(
                            LocalizedStringKey(criterion.localizationKey),
                            systemImage: nodeSortCriterion == criterion ? "checkmark" : "circle"
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            Section("proxies.sort.nodes.direction") {
                ForEach(ProxySortDirection.allCases) { direction in
                    Button {
                        nodeSortDirection = direction
                    } label: {
                        Label(
                            LocalizedStringKey(direction.localizationKey),
                            systemImage: nodeSortDirection == direction ? "checkmark" : direction.systemImage
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        } label: {
            Label(LocalizedStringKey(groupSortCriterion.localizationKey), systemImage: groupSortDirection.systemImage)
                .font(.subheadline.weight(.medium))
        }
    }
}

private struct ProxyGroupSection: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    let group: MihomoProxyGroup
    let isExpanded: Bool
    let isTesting: Bool
    let toggleExpansion: () -> Void
    let testGroup: () -> Void
    let nodeSortCriterion: ProxyNodeSortCriterion
    let nodeSortDirection: ProxySortDirection
    let delaySortRevision: UInt64

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.group == rhs.group
            && lhs.isExpanded == rhs.isExpanded
            && lhs.isTesting == rhs.isTesting
            && lhs.nodeSortCriterion == rhs.nodeSortCriterion
            && lhs.nodeSortDirection == rhs.nodeSortDirection
            && lhs.delaySortRevision == rhs.delaySortRevision
    }

    private static let compactColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 120, maximum: 180), spacing: 10)
    ]

    private static let regularColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 180, maximum: 300), spacing: 12)
    ]

    private var usesCompactLayout: Bool {
        horizontalSizeClass == .compact
    }

    private var columns: [GridItem] {
        usesCompactLayout ? Self.compactColumns : Self.regularColumns
    }

    var body: some View {
        sectionContent
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .contentCard(cornerRadius: SurfaceMetrics.sectionCornerRadius)
    }

    private var sectionContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: toggleExpansion) {
                    HStack(spacing: 12) {
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 26, height: 26)
                            .background(Color.primary.opacity(0.055), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(group.name)
                                .font(.headline)
                            if let selected = group.selected {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Color.green)
                                        .frame(width: 6, height: 6)
                                    Text(selected)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            } else {
                                Text("common.noSelection")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer()
                        StatusPill(verbatim: "\(group.candidates.count)", tint: .secondary)
                            .equatable()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: testGroup) {
                    if isTesting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("proxies.testGroupDelay", systemImage: "timer")
                            .labelStyle(.iconOnly)
                    }
                }
                .contentActionButton()
                .disabled(isTesting)
                .accessibilityLabel(Text("accessibility.testAllDelays") + Text(verbatim: " \(group.name)"))
            }

            if isExpanded {
                LazyVGrid(columns: columns, alignment: .leading, spacing: usesCompactLayout ? 10 : 12) {
                    ForEach(
                        model.sortedCandidates(
                            in: group,
                            by: nodeSortCriterion,
                            direction: nodeSortDirection
                        ),
                        id: \.self
                    ) { node in
                        ProxyNodeCard(
                            node: node,
                            group: group,
                            isSelected: group.selected == node,
                            usesCompactLayout: usesCompactLayout,
                            nodeState: model.proxyNodeState(for: node)
                        )
                        .equatable()
                    }
                }
                .padding(.top, 14)
                .transition(.opacity)
            }
        }
    }
}

private struct ProxyNodeCard: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @State private var isHovered = false
    #endif
    let node: String
    let group: MihomoProxyGroup
    let isSelected: Bool
    let usesCompactLayout: Bool
    let nodeState: ProxyNodeState

    private var hovered: Bool {
        #if os(macOS)
        isHovered
        #else
        false
        #endif
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.node == rhs.node
            && lhs.group.name == rhs.group.name
            && lhs.isSelected == rhs.isSelected
            && lhs.usesCompactLayout == rhs.usesCompactLayout
            && lhs.nodeState === rhs.nodeState
    }

    private func selectNode() {
        guard !isSelected else { return }
        Task { await model.select(node: node, in: group) }
    }

    var body: some View {
        // Parallel two-row layout; the container owns selection taps for the whole card
        // and the test capsule — a parallel child control — intercepts its own touches.
        VStack(alignment: .leading, spacing: usesCompactLayout ? 8 : 12) {
            HStack(alignment: .top, spacing: usesCompactLayout ? 6 : 8) {
                Text(node)
                    .font(usesCompactLayout ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(usesCompactLayout ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                        .transition(.opacity)
                }
            }

            ProxyNodeDelayFooter(
                node: node,
                usesCompactLayout: usesCompactLayout,
                nodeState: nodeState
            )
        }
        .padding(usesCompactLayout ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture(perform: selectNode)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(LocalizedStringKey(isSelected ? "accessibility.currentlySelected" : "accessibility.selectNode"))
        .contentCard(cornerRadius: SurfaceMetrics.rowCornerRadius, tint: .green, isSelected: isSelected)
        .scaleEffect(hovered && !reduceMotion ? 1.012 : 1.0)
        // Scoped to isSelected and hover only — never replay on background group polls.
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.80), value: isSelected)
        #if os(macOS)
        .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.78), value: isHovered)
        .onHover { isHovered = $0 }
        #endif
    }
}

/// Narrow observable leaf for a single node's delay and testing state.
private struct ProxyNodeDelayFooter: View {
    @Environment(AppModel.self) private var model
    let node: String
    let usesCompactLayout: Bool
    let nodeState: ProxyNodeState

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            Group {
                if let delay = nodeState.delay {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(delay < 300 ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text("\(delay) ms")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(delay < 300 ? .green : .orange)
                    }
                } else if let failure = nodeState.failure {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 6, height: 6)
                        Text(failure == .timeout ? "proxies.testTimeout" : "proxies.testFailed")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                    }
                } else {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.secondary.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(LocalizedStringKey(usesCompactLayout ? "proxies.noResult" : "proxies.noDelayResult"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .bottomLeading)

            Button {
                Task { await model.testDelay(for: node) }
            } label: {
                if nodeState.isTesting {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("proxies.testDelay", systemImage: "timer")
                        .labelStyle(.iconOnly)
                }
            }
            .contentActionButton()
            .disabled(nodeState.isTesting)
            .controlSize(.small)
        }
    }
}
