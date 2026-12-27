import SwiftUI

struct ProxiesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedGroupNames: Set<String> = []
    @State private var settledExpandedGroupNames: Set<String> = []
    @State private var expandGenerations: [String: UInt64] = [:]
    @State private var pendingTransitionTask: Task<Void, Never>?
    @State private var frozenGroups: [MihomoProxyGroup]?
    @State private var columnCount: Int = 2
    @AppSetting(\.proxyGroupSortCriterion) private var groupSortCriterion
    @AppSetting(\.proxyGroupSortDirection) private var groupSortDirection
    @AppSetting(\.proxyNodeSortCriterion) private var nodeSortCriterion
    @AppSetting(\.proxyNodeSortDirection) private var nodeSortDirection

    private var usesCompactLayout: Bool {
        horizontalSizeClass == .compact
    }

    private var gridSpacing: CGFloat {
        usesCompactLayout ? 10 : 12
    }

    private var maxDrawerRows: Int {
        usesCompactLayout ? 10 : 12
    }

    private var sortedGroups: [MihomoProxyGroup] {
        model.sortedProxyGroups(by: groupSortCriterion, direction: groupSortDirection)
    }

    private func buildDisplayItems(
        groups: [MihomoProxyGroup],
        effectiveDelayRevision: UInt64,
        columns: Int
    ) -> [ProxyListItem] {
        var items: [ProxyListItem] = []
        items.reserveCapacity(groups.count + settledExpandedGroupNames.count * 8)
        let testingIDs = model.testingProxyGroupIDs
        for group in groups {
            let isExpanded = expandedGroupNames.contains(group.id)
            let isTesting = testingIDs.contains(group.id)
            let totalRowCount = (group.candidates.count + columns - 1) / columns
            let hasOverflow = totalRowCount > maxDrawerRows
            let showOverflow = isExpanded && settledExpandedGroupNames.contains(group.id) && hasOverflow
            items.append(.groupCard(
                group: group,
                isExpanded: isExpanded,
                isTesting: isTesting,
                showOverflow: showOverflow,
                delaySortRevision: effectiveDelayRevision
            ))
            if showOverflow {
                let candidates = model.sortedCandidates(
                    in: group,
                    by: nodeSortCriterion,
                    direction: nodeSortDirection
                )
                for rowIndex in maxDrawerRows..<totalRowCount {
                    let start = rowIndex * columns
                    let end = min(start + columns, candidates.count)
                    items.append(.nodeRow(
                        group: group,
                        rowIndex: rowIndex,
                        nodes: Array(candidates[start..<end]),
                        isLastRow: rowIndex == totalRowCount - 1,
                        delaySortRevision: effectiveDelayRevision
                    ))
                }
            }
        }
        return items
    }

    var body: some View {
        let groups = frozenGroups ?? sortedGroups
        let effectiveDelayRevision: UInt64 = nodeSortCriterion == .delay ? model.delaySortRevision : 0
        let activeColumns = max(1, columnCount)
        let items = buildDisplayItems(
            groups: groups,
            effectiveDelayRevision: effectiveDelayRevision,
            columns: activeColumns
        )
        let scheme = colorScheme
        let compact = usesCompactLayout
        let spacing = gridSpacing

        PageNavigationStack {
            Group {
                if model.tunnelStatus == .connected {
                    // Each group card owns its header + top drawer rows for smooth animated height
                    // changes; huge groups lazily attach overflow rows after expansion settles.
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(items) { item in
                                switch item.kind {
                                case let .groupCard(group, isExpanded, isTesting, showOverflow):
                                    ProxyGroupCard(
                                        group: group,
                                        isExpanded: isExpanded,
                                        isTesting: isTesting,
                                        showOverflow: showOverflow,
                                        maxDrawerRows: maxDrawerRows,
                                        columnCount: activeColumns,
                                        usesCompactLayout: compact,
                                        gridSpacing: spacing,
                                        colorScheme: scheme,
                                        nodeSortCriterion: nodeSortCriterion,
                                        nodeSortDirection: nodeSortDirection,
                                        delaySortRevision: effectiveDelayRevision,
                                        toggleExpansion: { toggle(group) },
                                        testGroup: { test(group) }
                                    )
                                    .equatable()
                                case let .nodeRow(group, rowIndex, nodes, isLastRow):
                                    ProxyNodeGridRow(
                                        group: group,
                                        rowIndex: rowIndex,
                                        nodes: nodes,
                                        columnCount: activeColumns,
                                        usesCompactLayout: compact,
                                        gridSpacing: spacing,
                                        isLastRow: isLastRow,
                                        colorScheme: scheme
                                    )
                                    .equatable()
                                    .transition(.identity)
                                }
                            }
                        }
                        .frame(maxWidth: 920)
                        .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
                        .padding(.vertical, 18)
                        .frame(maxWidth: .infinity)
                    }
                    .measureProxyColumnCount(isCompact: compact, into: $columnCount)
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
            .onDisappear {
                pendingTransitionTask?.cancel()
                pendingTransitionTask = nil
            }
        }
    }

    private func toggle(_ group: MihomoProxyGroup) {
        if expandedGroupNames.contains(group.id) {
            transitionGroups(expand: nil, collapse: [group.id])
        } else if SettingsStore.shared.settings.autoCollapseProxyGroups {
            transitionGroups(expand: group.id, collapse: expandedGroupNames.subtracting([group.id]))
        } else {
            transitionGroups(expand: group.id, collapse: [])
        }
    }

    private func test(_ group: MihomoProxyGroup) {
        let shouldAutoCollapse = SettingsStore.shared.settings.autoCollapseProxyGroups
        if !expandedGroupNames.contains(group.id) || (shouldAutoCollapse && expandedGroupNames.count > 1) {
            let toCollapse = shouldAutoCollapse ? expandedGroupNames.subtracting([group.id]) : []
            let toExpand = expandedGroupNames.contains(group.id) ? nil : group.id
            transitionGroups(expand: toExpand, collapse: toCollapse)
        }
        Task { await model.testDelays(in: group) }
    }

    private func groupHasOverflow(_ groupID: String) -> Bool {
        let activeColumns = max(1, columnCount)
        let groups = frozenGroups ?? sortedGroups
        guard let group = groups.first(where: { $0.id == groupID }) else { return false }
        let totalRowCount = (group.candidates.count + activeColumns - 1) / activeColumns
        return totalRowCount > maxDrawerRows
    }

    private func transitionGroups(expand: String?, collapse: Set<String>) {
        pendingTransitionTask?.cancel()
        pendingTransitionTask = nil

        if reduceMotion {
            for id in collapse {
                expandGenerations[id, default: 0] &+= 1
            }
            if let expand {
                expandGenerations[expand, default: 0] &+= 1
            }
            settledExpandedGroupNames.subtract(collapse)
            expandedGroupNames.subtract(collapse)
            if let expand {
                expandedGroupNames.insert(expand)
                settledExpandedGroupNames.insert(expand)
            }
            return
        }

        let detachOverflowIDs = collapse.filter { settledExpandedGroupNames.contains($0) && groupHasOverflow($0) }
        if detachOverflowIDs.isEmpty {
            applyAnimatedTransition(expand: expand, collapse: collapse)
        } else {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                settledExpandedGroupNames.subtract(detachOverflowIDs)
            }
            pendingTransitionTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 16_000_000)
                guard !Task.isCancelled else { return }
                pendingTransitionTask = nil
                applyAnimatedTransition(expand: expand, collapse: collapse)
            }
        }
    }

    private func applyAnimatedTransition(expand: String?, collapse: Set<String>) {
        for id in collapse {
            expandGenerations[id, default: 0] &+= 1
        }
        if let expand {
            expandGenerations[expand, default: 0] &+= 1
        }
        let expandGen = expand.map { expandGenerations[$0] ?? 0 }

        settledExpandedGroupNames.subtract(collapse)

        withAnimation(.spring(response: 0.32, dampingFraction: 0.96), completionCriteria: .logicallyComplete) {
            expandedGroupNames.subtract(collapse)
            if let expand {
                expandedGroupNames.insert(expand)
            }
        } completion: {
            guard let expand,
                  expandedGroupNames.contains(expand),
                  expandGenerations[expand] == expandGen else { return }
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                _ = settledExpandedGroupNames.insert(expand)
            }
        }
    }

    private func synchronizeExpandedGroups(_ names: [String]) {
        let availableNames = Set(names)
        guard !availableNames.isEmpty else {
            pendingTransitionTask?.cancel()
            pendingTransitionTask = nil
            expandedGroupNames = []
            settledExpandedGroupNames = []
            return
        }
        expandedGroupNames.formIntersection(availableNames)
        settledExpandedGroupNames.formIntersection(availableNames)
    }
}

private enum ProxyListItemID: Hashable {
    case groupCard(String)
    case nodeRow(String, Int)
}

private struct ProxyListItem: Identifiable {
    enum Kind {
        case groupCard(group: MihomoProxyGroup, isExpanded: Bool, isTesting: Bool, showOverflow: Bool)
        case nodeRow(group: MihomoProxyGroup, rowIndex: Int, nodes: [String], isLastRow: Bool)
    }

    let id: ProxyListItemID
    let kind: Kind

    static func groupCard(
        group: MihomoProxyGroup,
        isExpanded: Bool,
        isTesting: Bool,
        showOverflow: Bool,
        delaySortRevision: UInt64
    ) -> Self {
        _ = delaySortRevision
        return Self(
            id: .groupCard(group.id),
            kind: .groupCard(group: group, isExpanded: isExpanded, isTesting: isTesting, showOverflow: showOverflow)
        )
    }

    static func nodeRow(
        group: MihomoProxyGroup,
        rowIndex: Int,
        nodes: [String],
        isLastRow: Bool,
        delaySortRevision: UInt64
    ) -> Self {
        _ = delaySortRevision
        return Self(
            id: .nodeRow(group.id, rowIndex),
            kind: .nodeRow(group: group, rowIndex: rowIndex, nodes: nodes, isLastRow: isLastRow)
        )
    }
}

private extension View {
    @ViewBuilder
    func measureProxyColumnCount(isCompact: Bool, into columnCount: Binding<Int>) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            onGeometryChange(for: Int.self) { proxy in
                Self.computeProxyColumnCount(containerWidth: proxy.size.width, isCompact: isCompact)
            } action: { newCount in
                if columnCount.wrappedValue != newCount {
                    columnCount.wrappedValue = newCount
                }
            }
        } else {
            background {
                GeometryReader { proxy in
                    Color.clear
                        .onAppear {
                            let count = Self.computeProxyColumnCount(containerWidth: proxy.size.width, isCompact: isCompact)
                            if columnCount.wrappedValue != count {
                                columnCount.wrappedValue = count
                            }
                        }
                        .onChange(of: proxy.size.width) { _, newWidth in
                            let count = Self.computeProxyColumnCount(containerWidth: newWidth, isCompact: isCompact)
                            if columnCount.wrappedValue != count {
                                columnCount.wrappedValue = count
                            }
                        }
                }
            }
        }
    }

    private static func computeProxyColumnCount(containerWidth: CGFloat, isCompact: Bool) -> Int {
        let contentWidth = min(containerWidth, 920) - SurfaceMetrics.pageHorizontalPadding * 2 - 28
        let minItemWidth: CGFloat = isCompact ? 120 : 180
        let spacing: CGFloat = isCompact ? 10 : 12
        guard contentWidth > minItemWidth else { return isCompact ? 2 : 1 }
        return max(1, Int((contentWidth + spacing) / (minItemWidth + spacing)))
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

private enum CardSegment: Equatable {
    case single
    case top
    case middle
    case bottom

    static func fillColor(for colorScheme: ColorScheme) -> Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        colorScheme == .dark ? SurfaceMetrics.opaqueDarkCardFill : Color.white
        #endif
    }
}

private struct SegmentedCardBorderShape: Shape {
    let segment: CardSegment
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        let r = min(cornerRadius, min(rect.width, rect.height) * 0.5)
        var path = Path()
        switch segment {
        case .single:
            path.addRoundedRect(in: rect, cornerSize: CGSize(width: r, height: r), style: .continuous)
        case .top:
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
            path.addArc(
                center: CGPoint(x: rect.minX + r, y: rect.minY + r),
                radius: r,
                startAngle: .degrees(180),
                endAngle: .degrees(270),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
            path.addArc(
                center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
                radius: r,
                startAngle: .degrees(270),
                endAngle: .degrees(0),
                clockwise: false
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .middle:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        case .bottom:
            path.move(to: CGPoint(x: rect.minX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - r))
            path.addArc(
                center: CGPoint(x: rect.minX + r, y: rect.maxY - r),
                radius: r,
                startAngle: .degrees(180),
                endAngle: .degrees(90),
                clockwise: true
            )
            path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.maxY))
            path.addArc(
                center: CGPoint(x: rect.maxX - r, y: rect.maxY - r),
                radius: r,
                startAngle: .degrees(90),
                endAngle: .degrees(0),
                clockwise: true
            )
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        }
        return path
    }
}

private struct SegmentedShadowClipShape: Shape {
    let extendTop: CGFloat
    let extendBottom: CGFloat
    let extendHorizontal: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(
            CGRect(
                x: rect.minX - extendHorizontal,
                y: rect.minY - extendTop,
                width: rect.width + extendHorizontal * 2,
                height: rect.height + extendTop + extendBottom
            )
        )
    }
}

private struct OptionalClipShape<S: Shape>: ViewModifier {
    let shape: S
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.clipShape(shape)
        } else {
            content
        }
    }
}

private struct SegmentedCardModifier: ViewModifier {
    let segment: CardSegment
    let colorScheme: ColorScheme
    var clipContent: Bool = false

    private var fillColor: Color {
        CardSegment.fillColor(for: colorScheme)
    }

    private var borderColor: Color {
        colorScheme == .dark ? Color.white.opacity(0.11) : Color.black.opacity(0.095)
    }

    private var borderWidth: CGFloat {
        colorScheme == .dark ? 1.0 : 0.9
    }

    private var cornerRadius: CGFloat {
        CGFloat(SurfaceMetrics.sectionCornerRadius)
    }

    private var fillShape: UnevenRoundedRectangle {
        let r = cornerRadius
        let radii: RectangleCornerRadii = switch segment {
        case .single:
            RectangleCornerRadii(topLeading: r, bottomLeading: r, bottomTrailing: r, topTrailing: r)
        case .top:
            RectangleCornerRadii(topLeading: r, bottomLeading: 0, bottomTrailing: 0, topTrailing: r)
        case .middle:
            RectangleCornerRadii(topLeading: 0, bottomLeading: 0, bottomTrailing: 0, topTrailing: 0)
        case .bottom:
            RectangleCornerRadii(topLeading: 0, bottomLeading: r, bottomTrailing: r, topTrailing: 0)
        }
        return UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
    }

    private var overlapTop: CGFloat {
        segment == .middle || segment == .bottom ? -0.5 : 0
    }

    private var overlapBottom: CGFloat {
        segment == .top || segment == .middle ? -0.5 : 0
    }

    func body(content: Content) -> some View {
        let shape = fillShape
        let halfBorder = borderWidth * 0.5
        content
            .modifier(OptionalClipShape(shape: shape, enabled: clipContent))
            .background {
                shape
                    .fill(fillColor)
                    .padding(.top, overlapTop)
                    .padding(.bottom, overlapBottom)
            }
            .overlay {
                SegmentedCardBorderShape(segment: segment, cornerRadius: max(0, cornerRadius - halfBorder))
                    .stroke(borderColor, lineWidth: borderWidth)
                    .padding(.horizontal, halfBorder)
                    .padding(.top, segment == .single || segment == .top ? halfBorder : overlapTop)
                    .padding(.bottom, segment == .single || segment == .bottom ? halfBorder : overlapBottom)
            }
            .background {
                if colorScheme == .light {
                    let bleed: CGFloat = 28
                    let padTop: CGFloat = (segment == .middle || segment == .bottom) ? -bleed : 0
                    let padBottom: CGFloat = (segment == .top || segment == .middle) ? -bleed : 0
                    let clipTop: CGFloat = (segment == .single || segment == .top) ? bleed : 0
                    let clipBottom: CGFloat = (segment == .single || segment == .bottom) ? bleed : 0
                    shape
                        .fill(fillColor)
                        .padding(.top, padTop)
                        .padding(.bottom, padBottom)
                        .shadow(color: Color.black.opacity(0.055), radius: 11, x: 0, y: 3)
                        .clipShape(SegmentedShadowClipShape(extendTop: clipTop, extendBottom: clipBottom, extendHorizontal: bleed))
                }
            }
    }
}

private struct ProxyDrawerModifier<DrawerContent: View>: ViewModifier, Animatable {
    var progress: CGFloat
    let naturalHeight: CGFloat
    let isInteractive: Bool
    let fadeColor: Color
    @ViewBuilder let drawerContent: () -> DrawerContent

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let clamped = min(max(progress, 0), 1)
        let currentHeight = naturalHeight * clamped
        let isAnimatingReveal = clamped > 0.001 && clamped < 0.999
        let fadeHeight = min(currentHeight, 44)
        let edgeOpacity = 1.0 - Double(min(1, max(0, (clamped - 0.86) / 0.14)))

        ZStack(alignment: .top) {
            if clamped > 0.001, naturalHeight > 0 {
                drawerContent()
                    .frame(height: naturalHeight, alignment: .top)
                    .opacity(Double(min(1, clamped * 1.15)))
                    .allowsHitTesting(isInteractive)
                    .transition(.identity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: currentHeight, maxHeight: currentHeight, alignment: .top)
        .clipped()
        .overlay(alignment: .bottom) {
            if isAnimatingReveal, fadeHeight > 0, edgeOpacity > 0.001 {
                LinearGradient(
                    colors: [fadeColor.opacity(0), fadeColor.opacity(edgeOpacity)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: fadeHeight)
                .allowsHitTesting(false)
            }
        }
    }
}

private struct ProxyDrawerRowsView: View, Equatable {
    @Environment(AppModel.self) private var model
    let group: MihomoProxyGroup
    let drawerRowCount: Int
    let columnCount: Int
    let usesCompactLayout: Bool
    let gridSpacing: CGFloat
    let colorScheme: ColorScheme
    let nodeSortCriterion: ProxyNodeSortCriterion
    let nodeSortDirection: ProxySortDirection
    let delaySortRevision: UInt64

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.group.name == rhs.group.name
            && lhs.group.selected == rhs.group.selected
            && lhs.group.candidates == rhs.group.candidates
            && lhs.drawerRowCount == rhs.drawerRowCount
            && lhs.columnCount == rhs.columnCount
            && lhs.usesCompactLayout == rhs.usesCompactLayout
            && lhs.gridSpacing == rhs.gridSpacing
            && lhs.colorScheme == rhs.colorScheme
            && lhs.nodeSortCriterion == rhs.nodeSortCriterion
            && lhs.nodeSortDirection == rhs.nodeSortDirection
            && lhs.delaySortRevision == rhs.delaySortRevision
    }

    var body: some View {
        let candidates = model.sortedCandidates(
            in: group,
            by: nodeSortCriterion,
            direction: nodeSortDirection
        )
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<drawerRowCount, id: \.self) { rowIndex in
                let start = rowIndex * columnCount
                let end = min(start + columnCount, candidates.count)
                if start < end {
                    let bottomPadding = rowIndex == drawerRowCount - 1 ? 0 : gridSpacing
                    ProxyNodeRowContent(
                        group: group,
                        nodes: Array(candidates[start..<end]),
                        columnCount: columnCount,
                        usesCompactLayout: usesCompactLayout,
                        gridSpacing: gridSpacing,
                        bottomPadding: bottomPadding,
                        colorScheme: colorScheme
                    )
                    .equatable()
                }
            }
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct ProxyGroupCard: View, Equatable {
    let group: MihomoProxyGroup
    let isExpanded: Bool
    let isTesting: Bool
    let showOverflow: Bool
    let maxDrawerRows: Int
    let columnCount: Int
    let usesCompactLayout: Bool
    let gridSpacing: CGFloat
    let colorScheme: ColorScheme
    let nodeSortCriterion: ProxyNodeSortCriterion
    let nodeSortDirection: ProxySortDirection
    let delaySortRevision: UInt64
    let toggleExpansion: () -> Void
    let testGroup: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        guard lhs.group == rhs.group,
              lhs.isExpanded == rhs.isExpanded,
              lhs.isTesting == rhs.isTesting,
              lhs.showOverflow == rhs.showOverflow,
              lhs.maxDrawerRows == rhs.maxDrawerRows,
              lhs.columnCount == rhs.columnCount,
              lhs.usesCompactLayout == rhs.usesCompactLayout,
              lhs.gridSpacing == rhs.gridSpacing,
              lhs.colorScheme == rhs.colorScheme else {
            return false
        }
        if lhs.isExpanded {
            return lhs.nodeSortCriterion == rhs.nodeSortCriterion
                && lhs.nodeSortDirection == rhs.nodeSortDirection
                && lhs.delaySortRevision == rhs.delaySortRevision
        }
        return true
    }

    private var segment: CardSegment {
        showOverflow ? .top : .single
    }

    private var tileHeight: CGFloat {
        usesCompactLayout ? 76 : 84
    }

    private var totalRowCount: Int {
        (group.candidates.count + columnCount - 1) / columnCount
    }

    private var drawerRowCount: Int {
        min(totalRowCount, maxDrawerRows)
    }

    private var drawerNaturalHeight: CGFloat {
        guard drawerRowCount > 0 else { return 0 }
        return 14 + CGFloat(drawerRowCount) * tileHeight + CGFloat(drawerRowCount - 1) * gridSpacing
    }

    var body: some View {
        let rows = drawerRowCount
        let height = drawerNaturalHeight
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
            .padding(.top, 14)
            .padding(.horizontal, 14)

            Color.clear
                .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 0)
                .modifier(ProxyDrawerModifier(
                    progress: isExpanded && rows > 0 ? 1 : 0,
                    naturalHeight: height,
                    isInteractive: isExpanded,
                    fadeColor: CardSegment.fillColor(for: colorScheme)
                ) {
                    ProxyDrawerRowsView(
                        group: group,
                        drawerRowCount: rows,
                        columnCount: columnCount,
                        usesCompactLayout: usesCompactLayout,
                        gridSpacing: gridSpacing,
                        colorScheme: colorScheme,
                        nodeSortCriterion: nodeSortCriterion,
                        nodeSortDirection: nodeSortDirection,
                        delaySortRevision: delaySortRevision
                    )
                    .equatable()
                })
        }
        .padding(.bottom, showOverflow ? gridSpacing : 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .modifier(SegmentedCardModifier(segment: segment, colorScheme: colorScheme, clipContent: true))
        .padding(.bottom, showOverflow ? 0 : 16)
    }
}

private struct ProxyNodeRowContent: View, Equatable {
    @Environment(AppModel.self) private var model
    let group: MihomoProxyGroup
    let nodes: [String]
    let columnCount: Int
    let usesCompactLayout: Bool
    let gridSpacing: CGFloat
    let bottomPadding: CGFloat
    let colorScheme: ColorScheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.group.name == rhs.group.name
            && lhs.group.selected == rhs.group.selected
            && lhs.nodes == rhs.nodes
            && lhs.columnCount == rhs.columnCount
            && lhs.usesCompactLayout == rhs.usesCompactLayout
            && lhs.gridSpacing == rhs.gridSpacing
            && lhs.bottomPadding == rhs.bottomPadding
            && lhs.colorScheme == rhs.colorScheme
    }

    private var tileHeight: CGFloat {
        usesCompactLayout ? 76 : 84
    }

    var body: some View {
        let rowHeight = tileHeight
        let selectedName = group.selected

        HStack(spacing: gridSpacing) {
            ForEach(0..<columnCount, id: \.self) { slot in
                if slot < nodes.count {
                    let node = nodes[slot]
                    let isSelected = selectedName == node
                    let nodeState = model.proxyNodeState(for: node)
                    ProxyNodeTile(
                        node: node,
                        isSelected: isSelected,
                        usesCompactLayout: usesCompactLayout,
                        colorScheme: colorScheme,
                        nodeState: nodeState,
                        onSelect: {
                            guard !isSelected else { return }
                            Task { await model.select(node: node, in: group) }
                        },
                        onTestDelay: {
                            Task { await model.testDelay(for: node) }
                        }
                    )
                    .equatable()
                } else {
                    Color.clear
                        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, bottomPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ProxyNodeGridRow: View, Equatable {
    let group: MihomoProxyGroup
    let rowIndex: Int
    let nodes: [String]
    let columnCount: Int
    let usesCompactLayout: Bool
    let gridSpacing: CGFloat
    let isLastRow: Bool
    let colorScheme: ColorScheme

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.group.name == rhs.group.name
            && lhs.group.selected == rhs.group.selected
            && lhs.rowIndex == rhs.rowIndex
            && lhs.nodes == rhs.nodes
            && lhs.columnCount == rhs.columnCount
            && lhs.usesCompactLayout == rhs.usesCompactLayout
            && lhs.gridSpacing == rhs.gridSpacing
            && lhs.isLastRow == rhs.isLastRow
            && lhs.colorScheme == rhs.colorScheme
    }

    var body: some View {
        let segment: CardSegment = isLastRow ? .bottom : .middle
        ProxyNodeRowContent(
            group: group,
            nodes: nodes,
            columnCount: columnCount,
            usesCompactLayout: usesCompactLayout,
            gridSpacing: gridSpacing,
            bottomPadding: isLastRow ? 14 : gridSpacing,
            colorScheme: colorScheme
        )
        .equatable()
        .modifier(SegmentedCardModifier(segment: segment, colorScheme: colorScheme, clipContent: false))
        .padding(.bottom, isLastRow ? 16 : 0)
    }
}

private struct ProxyNodeTile: View, Equatable {
    #if os(macOS)
    @State private var isHovered = false
    #endif
    let node: String
    let isSelected: Bool
    let usesCompactLayout: Bool
    let colorScheme: ColorScheme
    let nodeState: ProxyNodeState
    let onSelect: () -> Void
    let onTestDelay: () -> Void

    private var hovered: Bool {
        #if os(macOS)
        isHovered
        #else
        false
        #endif
    }

    private var tileHeight: CGFloat {
        usesCompactLayout ? 76 : 84
    }

    private var fillColor: Color {
        if isSelected {
            return Color.green.opacity(colorScheme == .dark ? 0.18 : 0.11)
        }
        if hovered {
            return colorScheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.055)
        }
        return colorScheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.032)
    }

    private var strokeColor: Color {
        if isSelected {
            return Color.green.opacity(colorScheme == .dark ? 0.58 : 0.50)
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.09 : 0.065)
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.node == rhs.node
            && lhs.isSelected == rhs.isSelected
            && lhs.usesCompactLayout == rhs.usesCompactLayout
            && lhs.colorScheme == rhs.colorScheme
            && lhs.nodeState === rhs.nodeState
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(SurfaceMetrics.rowCornerRadius), style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: usesCompactLayout ? 5 : 8) {
                Text(node)
                    .font(usesCompactLayout ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(usesCompactLayout ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            Spacer(minLength: 2)

            ProxyNodeDelayFooter(
                usesCompactLayout: usesCompactLayout,
                colorScheme: colorScheme,
                nodeState: nodeState,
                onTestDelay: onTestDelay
            )
        }
        .padding(usesCompactLayout ? 8 : 10)
        .frame(maxWidth: .infinity, minHeight: tileHeight, maxHeight: tileHeight, alignment: .topLeading)
        .background(fillColor, in: shape)
        .overlay {
            shape.strokeBorder(strokeColor, lineWidth: isSelected ? 1.15 : 0.75)
        }
        .contentShape(shape)
        .onTapGesture(perform: onSelect)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(LocalizedStringKey(isSelected ? "accessibility.currentlySelected" : "accessibility.selectNode"))
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
    }
}

/// Narrow observable leaf for a single node's delay and testing state (zero @Environment reads).
private struct ProxyNodeDelayFooter: View {
    let usesCompactLayout: Bool
    let colorScheme: ColorScheme
    let nodeState: ProxyNodeState
    let onTestDelay: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 6) {
            Group {
                if let delay = nodeState.delay {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(delay < 300 ? Color.green : Color.orange)
                            .frame(width: 6, height: 6)
                        Text("\(delay) ms")
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(delay < 300 ? .green : .orange)
                            .lineLimit(1)
                    }
                } else if let failure = nodeState.failure {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 6, height: 6)
                        Text(failure == .timeout ? "proxies.testTimeout" : "proxies.testFailed")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                } else {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.secondary.opacity(0.4))
                            .frame(width: 6, height: 6)
                        Text(LocalizedStringKey(usesCompactLayout ? "proxies.noResult" : "proxies.noDelayResult"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onTestDelay) {
                Group {
                    if nodeState.isTesting {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                }
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.065))
                )
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(nodeState.isTesting)
            .accessibilityLabel(Text("proxies.testDelay"))
        }
    }
}
