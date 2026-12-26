import SwiftUI
#if os(macOS)
import AppKit
#endif

// Shell only: monitoring lifecycle, selection, and the destination. The list lives in
// ConnectionListView so unrelated AppModel updates never touch it.
struct DashboardView: View {
    @Environment(AppModel.self) private var model
    #if os(macOS)
    // Container-level drill-in: the selection becomes a DetailPage swap so the
    // window chrome (title, menu, search) leaves with the list.
    @Environment(ConnectionDrill.self) private var connectionDrill
    #endif
    #if os(iOS)
    @Environment(\.pushCompactRoute) private var pushCompactRoute
    @State private var selectedConnection: MihomoConnectionActivity?
    #endif
    @AppSetting(\.connectionSortCriterion) private var connectionSortCriterion
    @AppSetting(\.connectionSortDirection) private var connectionSortDirection

    private var showsConnections: Bool {
        model.tunnelStatus == .connected
    }

    var body: some View {
        connectionList
        #if os(iOS)
        // Registered only when no outer compact stack is live: a path-based
        // stack must not contain item-based destinations (AnyNavigationPath
        // comparisonTypeMismatch crash). The compact layout pushes
        // CompactRoute.connection through its own path instead.
        .modifier(ConnectionDetailDestination(selected: $selectedConnection, enabled: connectionDetailDestinationEnabled))
        // Monitoring is view-local on iOS; on macOS the detail-column container
        // owns it (the drill-in hides this view but updates must keep flowing).
        .onAppear {
            model.setConnectionMonitoringEnabled(true)
        }
        .task(id: showsConnections) {
            guard showsConnections else { return }
            model.setConnectionMonitoringEnabled(true)
        }
        .onDisappear {
            model.setConnectionMonitoringEnabled(false)
        }
        #endif
    }

    private var connectionList: some View {
        ConnectionListView(
            activities: connections,
            showsConnections: showsConnections,
            isClosingAll: model.isClosingAllConnections,
            onCloseAll: { await model.closeAllConnections() },
            onSelect: { activity in
                #if os(macOS)
                connectionDrill.activity = activity
                #else
                if let pushCompactRoute {
                    pushCompactRoute(.connection(activity))
                    return
                }
                selectedConnection = activity
                #endif
            }
        )
    }

    #if os(iOS)
    /// False in the iOS compact tab layout, where the outer stack routes
    /// connection drill-ins through CompactRoute instead.
    private var connectionDetailDestinationEnabled: Bool {
        pushCompactRoute == nil
    }
    #endif

    private var connections: [MihomoConnectionActivity] {
        model.sortedConnectionActivities(by: connectionSortCriterion, direction: connectionSortDirection)
    }
}

#if os(iOS)
/// Applies the connection-detail destination unless an outer compact stack owns
/// connection routing (then DashboardView forwards taps to that stack's path).
private struct ConnectionDetailDestination: ViewModifier {
    @Binding var selected: MihomoConnectionActivity?
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.navigationDestination(item: $selected) { activity in
                ConnectionDetailView(activity: activity)
            }
        } else {
            content
        }
    }
}
#endif

private struct ConnectionCloseAllButton: View {
    @Environment(AppModel.self) private var model
    @Binding var showingCloseAllConfirmation: Bool

    var body: some View {
        Button(role: .destructive) {
            showingCloseAllConfirmation = true
        } label: {
            Label("connection.closeAll", systemImage: "xmark.circle")
        }
        .disabled(model.connectionActivities.isEmpty || model.isClosingAllConnections)
    }
}

private struct ConnectionSortMenu: View {
    @AppSetting(\.connectionSortCriterion) private var sortCriterion
    @AppSetting(\.connectionSortDirection) private var sortDirection

    var body: some View {
        Menu {
            Section("common.sortBy") {
                ForEach(ConnectionSortCriterion.allCases) { criterion in
                    // macOS 27 hides menu item symbol images by default; the
                    // checkmark/direction glyphs carry selection state, so opt
                    // every item in this menu back into icons.
                    Button {
                        sortCriterion = criterion
                        sortDirection = criterion == .speed ? .descending : .ascending
                    } label: {
                        Label(
                            LocalizedStringKey(criterion.localizationKey),
                            systemImage: sortCriterion == criterion ? "checkmark" : "circle"
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            Section("common.direction") {
                ForEach(ProxySortDirection.allCases) { direction in
                    Button {
                        sortDirection = direction
                    } label: {
                        Label(
                            LocalizedStringKey(direction.localizationKey),
                            systemImage: sortDirection == direction ? "checkmark" : direction.systemImage
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        } label: {
            Label(LocalizedStringKey(sortCriterion.localizationKey), systemImage: sortDirection.systemImage)
                .font(.subheadline.weight(.medium))
        }
    }
}

// Equatable shell around the live list: identical inputs skip the whole subtree — the
// Form and its per-section rows never diff against a refresh that changed nothing.
// Actions are compared by identity of intent, so == ignores the closures.
private struct ConnectionListView: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.compactTabLayout) private var compactTabLayout
    #endif
    @State private var showingCloseAllConfirmation = false
    @State private var connectionSearchText = ""
    // While the user is scrolling, the list renders this frozen snapshot instead of the
    // live activities — a mid-scroll update otherwise invalidates cells mid-frame and
    // drops scroll frames.
    @State private var frozenActivities: [MihomoConnectionActivity]?

    let activities: [MihomoConnectionActivity]
    let showsConnections: Bool
    let isClosingAll: Bool
    let onCloseAll: () async -> Void
    let onSelect: (MihomoConnectionActivity) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activities == rhs.activities
            && lhs.showsConnections == rhs.showsConnections
            && lhs.isClosingAll == rhs.isClosingAll
    }

    private var displayedActivities: [MihomoConnectionActivity] {
        frozenActivities ?? activities
    }

    var body: some View {
        let filtered = filteredConnections
        let totals: (download: Int64, upload: Int64) = {
            var down: Int64 = 0
            var up: Int64 = 0
            for item in filtered {
                down += item.downloadSpeed
                up += item.uploadSpeed
            }
            return (down, up)
        }()

        connectionScrollContent(filtered: filtered, totalDownload: totals.download, totalUpload: totals.upload)
        .overlay {
            if !showsConnections {
                ContentUnavailableView(
                    LocalizedStringKey("connections.connectToView"),
                    systemImage: "network.slash",
                    description: Text(LocalizedStringKey("connections.connectToView.description"))
                )
                .transition(.opacity)
            } else if activities.isEmpty {
                ContentUnavailableView(
                    LocalizedStringKey("connections.empty"),
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(LocalizedStringKey("connections.empty.description"))
                )
                .transition(.opacity)
            } else if filtered.isEmpty {
                ContentUnavailableView(
                    LocalizedStringKey("connections.noMatch"),
                    systemImage: "point.3.connected.trianglepath.dotted",
                    description: Text(LocalizedStringKey("connections.noMatch.description"))
                )
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: showsConnections)
        .animation(reduceMotion ? nil : .snappy, value: activities.isEmpty)
        #if os(macOS)
        // Chrome is hoisted to the detail container; per-page .toolbar/.searchable
        // inside nested hosting controllers collide in the shared window toolbar.
        .background(ChromeProvider(
            section: .connection,
            toolbar: { AnyView(ConnectionCloseAllButton(showingCloseAllConfirmation: $showingCloseAllConfirmation)) },
            secondaryToolbar: { AnyView(ConnectionSortMenu()) },
            searchText: $connectionSearchText,
            searchPrompt: "connections.search"
        ))
        #else
        .searchable(text: $connectionSearchText, prompt: "connections.search")
        #endif
        .confirmationDialog(
            Text(LocalizedStringKey("connection.closeAll.confirmationTitle")),
            isPresented: $showingCloseAllConfirmation,
            titleVisibility: .visible
        ) {
            Button("connection.closeAll", role: .destructive) {
                Task { await onCloseAll() }
            }
        } message: {
            Text(LocalizedStringKey("connection.closeAll.confirmationMessage"))
        }
        #if !os(macOS)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ConnectionCloseAllButton(showingCloseAllConfirmation: $showingCloseAllConfirmation)
            }
            ToolbarGroupSpacer(placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                ConnectionSortMenu()
            }
            if #available(iOS 26.0, *), compactTabLayout {
                DefaultToolbarItem(kind: .search, placement: .bottomBar)
            }
        }
        #endif
    }

    @ViewBuilder
    private func connectionScrollContent(
        filtered: [MihomoConnectionActivity],
        totalDownload: Int64,
        totalUpload: Int64
    ) -> some View {
        // Unified ScrollView + LazyVStack avoids NSTableView height-estimation jank
        // on macOS and UICollectionViewCell shadow clipping on iOS while keeping
        // .searchable native inside NavigationStack.
        ScrollView {
            LazyVStack(spacing: 10) {
                if showsConnections && !filtered.isEmpty {
                    ConnectionsSummaryHeader(
                        count: filtered.count,
                        totalDownload: totalDownload,
                        totalUpload: totalUpload
                    )
                    .equatable()
                    .padding(.bottom, 2)
                }

                ForEach(filtered) { activity in
                    ConnectionActivityCard(activity: activity, onSelect: onSelect)
                        .equatable()
                }
            }
            .frame(maxWidth: 920)
            .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .uniformTopScrollEdge()
        .background(PageCanvasBackground())
        .freezeWhileScrolling(activities, into: $frozenActivities)
    }

    private var filteredConnections: [MihomoConnectionActivity] {
        let query = connectionSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return displayedActivities }
        return displayedActivities.filter { activity in
            let metadata = activity.connection.metadata
            if activity.connection.processName.localizedCaseInsensitiveContains(query) { return true }
            if activity.connection.destination.localizedCaseInsensitiveContains(query) { return true }
            if metadata.destinationIP.localizedCaseInsensitiveContains(query) { return true }
            if metadata.remoteDestination.localizedCaseInsensitiveContains(query) { return true }
            if !metadata.destinationIP.isEmpty,
               !metadata.destinationPort.isEmpty,
               "\(metadata.destinationIP):\(metadata.destinationPort)".localizedCaseInsensitiveContains(query) {
                return true
            }
            return false
        }
    }
}

/// Equatable per-row card wrapper so unchanged connections skip rate formatting and diffing.
private struct ConnectionActivityCard: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @State private var isHovered = false
    #endif
    let activity: MihomoConnectionActivity
    let onSelect: (MihomoConnectionActivity) -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.activity == rhs.activity
    }

    private var hovered: Bool {
        #if os(macOS)
        isHovered
        #else
        false
        #endif
    }

    private static var cardCornerRadius: Double {
        #if os(macOS)
        SurfaceMetrics.boxCornerRadius
        #else
        16
        #endif
    }

    var body: some View {
        Button {
            onSelect(activity)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    ConnectionRow(
                        metadata: activity.connection.metadata,
                        processName: activity.connection.processName,
                        destination: activity.connection.destination
                    )
                    .equatable()

                    HStack(alignment: .center, spacing: 6) {
                        Text(verbatim: byteRate(activity.totalSpeed))
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .fixedSize()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .offset(x: hovered && !reduceMotion ? 2 : 0)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
                    }
                }

                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 0.5)

                HStack(alignment: .center, spacing: 8) {
                    ConnectionRoutingTag(routingDescription: activity.connection.routingDescription)
                        .equatable()
                    Spacer(minLength: 6)
                    ConnectionSpeeds(
                        uploadSpeed: activity.uploadSpeed,
                        downloadSpeed: activity.downloadSpeed
                    )
                    .equatable()
                    .fixedSize()
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentCard(cornerRadius: Self.cardCornerRadius)
            // Plain buttons only hit-test covered pixels without an explicit shape.
            .contentShape(RoundedRectangle(cornerRadius: CGFloat(Self.cardCornerRadius), style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(activity.connection.processName), \(byteRate(activity.totalSpeed)), \(activity.connection.routingDescription)")
            .accessibilityHint("accessibility.connectionDetails")
        }
        .buttonStyle(InteractivePressButtonStyle(pressedScale: 0.99))
        #if os(macOS)
        .onHover { isHovered = $0 }
        #endif
    }
}

/// Compact aggregate metric strip at the top of the live connections list.
private struct ConnectionsSummaryHeader: View, Equatable {
    let count: Int
    let totalDownload: Int64
    let totalUpload: Int64

    private static var cardCornerRadius: Double {
        #if os(macOS)
        SurfaceMetrics.boxCornerRadius
        #else
        16
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            metricCell(
                title: "navigation.connections",
                value: "\(count)",
                systemImage: "network",
                tint: .secondary
            )
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 0.5, height: 28)
            metricCell(
                title: "traffic.download",
                value: byteRate(totalDownload),
                systemImage: "arrow.down",
                tint: .cyan
            )
            Rectangle()
                .fill(Color.primary.opacity(0.10))
                .frame(width: 0.5, height: 28)
            metricCell(
                title: "traffic.upload",
                value: byteRate(totalUpload),
                systemImage: "arrow.up",
                tint: .indigo
            )
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 8)
        .contentCard(cornerRadius: Self.cardCornerRadius)
    }

    private func metricCell(
        title: LocalizedStringKey,
        value: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(verbatim: value)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// Static per-connection header, keyed on exactly the fields it displays.
private struct ConnectionRow: View, Equatable {
    let metadata: MihomoConnectionMetadata
    let processName: String
    let destination: String

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            #if os(macOS)
            ConnectionProcessIcon(metadata: metadata, size: 36)
            #endif

            VStack(alignment: .leading, spacing: 3) {
                Text(processName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(destination)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if !metadata.network.isEmpty {
                        Text(verbatim: metadata.network.uppercased())
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                            )
                            .fixedSize()
                    }
                }
            }

            Spacer(minLength: 4)
        }
    }
}

private struct ConnectionRoutingTag: View, Equatable {
    let routingDescription: String

    private var routeIconTint: Color {
        if routingDescription.isEmpty { return .secondary }
        if routingDescription.localizedCaseInsensitiveContains("DIRECT") { return .green }
        if routingDescription.localizedCaseInsensitiveContains("REJECT") { return .red }
        return .cyan
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(routeIconTint)
            if routingDescription.isEmpty {
                Text("connection.noMatchingRule")
            } else {
                Text(routingDescription)
            }
        }
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
    }
}

// The only part of a row that changes every refresh — isolated and Equatable so
// unchanged speeds skip redraws entirely.
private struct ConnectionSpeeds: View, Equatable {
    let uploadSpeed: Int64
    let downloadSpeed: Int64

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                Image(systemName: "arrow.down")
                    .foregroundStyle(.cyan)
                Text(verbatim: byteRate(downloadSpeed))
            }
            HStack(spacing: 2) {
                Image(systemName: "arrow.up")
                    .foregroundStyle(.indigo)
                Text(verbatim: byteRate(uploadSpeed))
            }
        }
        .font(.caption2.monospacedDigit().weight(.medium))
        .foregroundStyle(.secondary)
    }
}

struct ConnectionDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let activity: MihomoConnectionActivity
    @Environment(AppModel.self) private var model

    private var connection: MihomoConnection { activity.connection }
    private var metadata: MihomoConnectionMetadata { connection.metadata }

    private var protocolDescription: String {
        [metadata.network, metadata.type]
            .filter { !$0.isEmpty }
            .joined(separator: " / ")
            .uppercased()
    }

    var body: some View {
        PageScrollContainer {
            HStack(spacing: 14) {
                ConnectionProcessIcon(metadata: metadata, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(connection.processName)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    Text(connection.destination)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if !protocolDescription.isEmpty {
                    StatusPill(verbatim: protocolDescription, tint: .cyan)
                        .equatable()
                }
            }
            .padding(16)
            .contentCard(cornerRadius: SurfaceMetrics.sectionCornerRadius)

            ConnectionLiveMetricsSections(activityID: activity.id, fallback: activity)

            SurfaceSection {
                SectionHeaderLabel("routing.title", systemImage: "arrow.triangle.branch", tint: .cyan)
            } content: {
                DetailValueRow(label: "routing.rule", value: connection.rule)
                SurfaceDivider()
                DetailValueRow(label: "routing.rulePayload", value: connection.rulePayload)
                if !connection.proxyChainDescription.isEmpty {
                    SurfaceDivider()
                    DetailValueRow(label: "routing.proxyChain", value: connection.proxyChainDescription)
                }
                if !connection.providerChainDescription.isEmpty {
                    SurfaceDivider()
                    DetailValueRow(label: "routing.providerChain", value: connection.providerChainDescription)
                }
            }

            SurfaceSection {
                SectionHeaderLabel("navigation.connection", systemImage: "network", tint: .indigo)
            } content: {
                DetailValueRow(label: "connection.protocol", value: [metadata.network, metadata.type].filter { !$0.isEmpty }.joined(separator: " / "))
                SurfaceDivider()
                DetailValueRow(label: "common.source", value: address(metadata.sourceIP, port: metadata.sourcePort))
                SurfaceDivider()
                DetailValueRow(label: "connection.destination", value: address(metadata.destinationIP, port: metadata.destinationPort))
                if !metadata.host.isEmpty {
                    SurfaceDivider()
                    DetailValueRow(label: "connection.host", value: metadata.host)
                }
                if !metadata.remoteDestination.isEmpty {
                    SurfaceDivider()
                    DetailValueRow(label: "connection.remoteDestination", value: metadata.remoteDestination)
                }
                if !metadata.processPath.isEmpty {
                    SurfaceDivider()
                    DetailValueRow(label: "connection.processPath", value: metadata.processPath)
                }
            }
        }
        .detailPageTitle("connection.details")
        // macOS declares the drill-in chrome (back + close) in the detail-column
        // container, so only iOS carries page-level toolbar items.
        #if !os(macOS)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(role: .destructive) {
                    Task {
                        if await model.closeConnection(id: activity.id) {
                            dismiss()
                        }
                    }
                } label: {
                    Label("common.close", systemImage: "xmark.circle")
                }
                .disabled(model.closingConnectionIDs.contains(activity.id))
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("common.done") { dismiss() }
            }
        }
        #endif
    }
}

/// Isolated live-speed Bento cards and transfer section reading O(1) lookup by ID so
/// static routing and connection metadata sections never re-render every second.
private struct ConnectionLiveMetricsSections: View {
    @Environment(AppModel.self) private var model
    let activityID: String
    let fallback: MihomoConnectionActivity

    private var currentActivity: MihomoConnectionActivity {
        model.liveConnectionActivity(id: activityID) ?? fallback
    }

    private var connection: MihomoConnection { currentActivity.connection }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeaderLabel("connections.liveSpeed", systemImage: "speedometer", tint: .cyan)
                .padding(.horizontal, 6)

            Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    bentoMetricCard(
                        title: "traffic.download",
                        value: byteRate(currentActivity.downloadSpeed),
                        systemImage: "arrow.down.circle.fill",
                        tint: .cyan
                    )
                    bentoMetricCard(
                        title: "traffic.upload",
                        value: byteRate(currentActivity.uploadSpeed),
                        systemImage: "arrow.up.circle.fill",
                        tint: .indigo
                    )
                    bentoMetricCard(
                        title: "traffic.total",
                        value: byteRate(currentActivity.totalSpeed),
                        systemImage: "arrow.up.arrow.down.circle.fill",
                        tint: .teal
                    )
                }
            }
        }

        SurfaceSection {
            SectionHeaderLabel("connections.traffic", systemImage: "chart.bar", tint: .blue)
        } content: {
            DetailValueRow(label: "traffic.downloaded", value: byteCount(connection.download))
            SurfaceDivider()
            DetailValueRow(label: "traffic.uploaded", value: byteCount(connection.upload))
            if let startedAt = connection.startedAt {
                SurfaceDivider()
                DetailValueRow(label: "traffic.started", value: startedAt)
            }
        }
    }

    private func bentoMetricCard(
        title: LocalizedStringKey,
        value: String,
        systemImage: String,
        tint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(verbatim: value)
                .font(.headline.monospacedDigit().weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentCard(cornerRadius: SurfaceMetrics.sectionCornerRadius)
    }
}

private struct DetailValueRow: View {
    let label: LocalizedStringKey
    let value: String

    var body: some View {
        LabeledContent(label) {
            if value.isEmpty {
                Text("common.notReported")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            } else {
                Text(value)
                    .font(.body.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
            }
        }
        .surfaceRow()
    }
}

private struct ConnectionProcessIcon: View {
    let metadata: MihomoConnectionMetadata
    var size: CGFloat = 36
    #if os(macOS)
    @State private var loadedIcon: NSImage?

    private var cacheKey: String {
        metadata.processPath.isEmpty ? metadata.process : metadata.processPath
    }
    #endif

    var body: some View {
#if os(macOS)
        Group {
            if let icon = loadedIcon ?? ProcessIconCache.shared.cachedIcon(forKey: cacheKey) {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: max(8, size * 0.24), style: .continuous))
            } else {
                fallbackIcon
            }
        }
        .task(id: cacheKey) {
            guard !cacheKey.isEmpty else {
                loadedIcon = nil
                return
            }
            if let cached = ProcessIconCache.shared.cachedIcon(forKey: cacheKey) {
                loadedIcon = cached
                return
            }
            if ProcessIconCache.shared.isKnownMiss(forKey: cacheKey) {
                loadedIcon = nil
                return
            }
            loadedIcon = await ProcessIconCache.shared.resolveIcon(for: metadata)
        }
#else
        fallbackIcon
#endif
    }

    private var fallbackIcon: some View {
        #if os(macOS)
        Image(systemName: "app")
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: size, height: size)
            .background(
                Color.primary.opacity(0.07),
                in: RoundedRectangle(cornerRadius: max(8, size * 0.24), style: .continuous)
            )
            .accessibilityHidden(true)
        #else
        IconBadge(
            systemName: "network",
            tint: .cyan,
            size: size,
            iconSize: size * 0.46,
            cornerRadius: Double(max(10, size * 0.26))
        )
        #endif
    }
}

#if os(macOS)
// Resolves NSWorkspace process icons off the SwiftUI body pass and caches small
// 72x72px thumbnails (36pt @2x) so rows never block on disk-loading full .icns files.
private final class ProcessIconCache: @unchecked Sendable {
    static let shared = ProcessIconCache()

    private let lock = NSLock()
    private let icons = NSCache<NSString, NSImage>()
    private var misses = Set<String>()
    private var inFlight = Set<String>()

    func cachedIcon(forKey key: String) -> NSImage? {
        guard !key.isEmpty else { return nil }
        return icons.object(forKey: key as NSString)
    }

    func isKnownMiss(forKey key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return misses.contains(key)
    }

    func resolveIcon(for metadata: MihomoConnectionMetadata) async -> NSImage? {
        let key = metadata.processPath.isEmpty ? metadata.process : metadata.processPath
        guard !key.isEmpty else { return nil }
        if let cached = cachedIcon(forKey: key) { return cached }
        if isKnownMiss(forKey: key) { return nil }

        let shouldLookup: Bool = {
            lock.lock()
            defer { lock.unlock() }
            if inFlight.contains(key) { return false }
            inFlight.insert(key)
            return true
        }()
        guard shouldLookup else { return nil }

        let icon = await Task.detached(priority: .utility) { () -> NSImage? in
            Self.lookupThumbnail(metadata)
        }.value

        finishLookup(key: key, icon: icon)
        return icon
    }

    private func finishLookup(key: String, icon: NSImage?) {
        lock.lock()
        defer { lock.unlock() }
        inFlight.remove(key)
        if let icon {
            icons.setObject(icon, forKey: key as NSString)
        } else {
            if misses.count > 512 {
                misses.removeAll(keepingCapacity: true)
            }
            misses.insert(key)
        }
    }

    private static func lookupThumbnail(_ metadata: MihomoConnectionMetadata) -> NSImage? {
        guard let rawIcon = NSWorkspace.shared.runningApplications.first(where: { application in
            let matchesPath = !metadata.processPath.isEmpty && application.executableURL?.path == metadata.processPath
            let matchesBundleID = !metadata.process.isEmpty && application.bundleIdentifier == metadata.process
            let matchesName = !metadata.process.isEmpty && application.localizedName?.localizedCaseInsensitiveCompare(metadata.process) == .orderedSame
            return matchesPath || matchesBundleID || matchesName
        })?.icon else {
            return nil
        }

        let targetSize = NSSize(width: 72, height: 72)
        let thumbnail = NSImage(size: targetSize)
        thumbnail.lockFocus()
        rawIcon.draw(
            in: NSRect(origin: .zero, size: targetSize),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0
        )
        thumbnail.unlockFocus()
        return thumbnail
    }
}
#endif
