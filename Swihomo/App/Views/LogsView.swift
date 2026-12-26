import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

private enum LogFilter: String, CaseIterable, Identifiable, Equatable {
    case all
    case app
    case core

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .app: "App"
        case .core: "Core"
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .all: "common.all"
        case .app: "common.app"
        case .core: "common.core"
        }
    }
}

private enum LogLevelFilter: String, CaseIterable, Identifiable, Equatable {
    case all
    case debug
    case info
    case warning
    case error

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All levels"
        case .debug: "Debug"
        case .info: "Info"
        case .warning: "Warning"
        case .error: "Error"
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .all: "logs.allLevels"
        case .debug: "common.debug"
        case .info: "common.info"
        case .warning: "common.warning"
        case .error: "common.error"
        }
    }

    var level: LogLevel? {
        LogLevel(rawValue: rawValue)
    }
}

struct LogsView: View {
    #if os(macOS)
    private static let bottomAnchorID = "logs-bottom-anchor"
    #endif

    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.compactTabLayout) private var compactTabLayout
    #endif
    @State private var filter = LogFilter.all
    @State private var levelFilter = LogLevelFilter.all
    @State private var searchText = ""
    @State private var visibleEntries: [LogEntry] = []
    @State private var showingClearLogsConfirmation = false

    /// Increment to force the list back to the latest entries (the toolbar's
    /// return-to-bottom button); the follower re-arms on the new value.
    @State private var followRequest = 0

    // Body re-evaluates only when local filter state changes; model.logEntries is
    // already chronological (PersistentLogStore maintains ascending order).
    // With no filters active the array assigns directly (O(1) COW).
    private func recomputeEntries() {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetSource = filter == .all ? nil : LogSource(rawValue: filter.rawValue)
        let targetLevel = levelFilter.level
        let hasQuery = !query.isEmpty
        guard targetSource != nil || targetLevel != nil || hasQuery else {
            visibleEntries = model.logEntries
            return
        }
        var filtered: [LogEntry] = []
        filtered.reserveCapacity(min(model.logEntries.count, 256))
        for entry in model.logEntries {
            if let targetSource, entry.source != targetSource { continue }
            if let targetLevel, entry.level != targetLevel { continue }
            if hasQuery {
                let matches = entry.module.localizedCaseInsensitiveContains(query)
                    || entry.message.localizedCaseInsensitiveContains(query)
                    || entry.source.displayName.localizedCaseInsensitiveContains(query)
                    || entry.level.displayName.localizedCaseInsensitiveContains(query)
                if !matches { continue }
            }
            filtered.append(entry)
        }
        visibleEntries = filtered
    }
    #if os(macOS)
    private var tailToken: LogTailToken {
        LogTailToken(count: visibleEntries.count, lastEntryID: visibleEntries.last?.id)
    }
    #endif

    var body: some View {
        PageNavigationStack {
            logsScrollContainer
            .overlay {
                if visibleEntries.isEmpty {
                    ContentUnavailableView(
                        LocalizedStringKey("logs.empty"),
                        systemImage: "doc.text.magnifyingglass",
                        description: Text(LocalizedStringKey("logs.empty.description"))
                    )
                }
            }
            .detailPageTitle("navigation.logs")
            #if os(macOS)
            // Chrome is hoisted to the detail container; per-page .toolbar/.searchable
            // inside nested hosting controllers collide in the shared window toolbar.
            .background(ChromeProvider(
                section: .logs,
                toolbar: {
                    AnyView(LogsFilterMenu(filter: $filter, levelFilter: $levelFilter))
                },
                secondaryToolbar: {
                    AnyView(LogsActionsMenu(
                        showingClearLogsConfirmation: $showingClearLogsConfirmation,
                        onReturnToBottom: { followRequest += 1 }
                    ))
                },
                searchText: $searchText,
                searchPrompt: "logs.search"
            ))
            #else
            .searchable(text: $searchText, prompt: "logs.search")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    LogsFilterMenu(filter: $filter, levelFilter: $levelFilter)
                }
                ToolbarGroupSpacer(placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    LogsActionsMenu(
                        showingClearLogsConfirmation: $showingClearLogsConfirmation,
                        onReturnToBottom: { followRequest += 1 }
                    )
                }
                if #available(iOS 26.0, *), compactTabLayout {
                    DefaultToolbarItem(kind: .search, placement: .bottomBar)
                }
            }
            #endif
            .confirmationDialog(
                Text(LocalizedStringKey("logs.clearLogs.confirmationTitle")),
                isPresented: $showingClearLogsConfirmation,
                titleVisibility: .visible
            ) {
                Button("logs.clearApp", role: .destructive) {
                    Task { await model.clearLogs(source: .app) }
                }
                Button("logs.clearCore", role: .destructive) {
                    Task { await model.clearLogs(source: .core) }
                }
                Button("logs.clearAll", role: .destructive) {
                    Task { await model.clearLogs() }
                }
                Button("common.cancel", role: .cancel) {}
            } message: {
                Text(LocalizedStringKey("logs.clearLogs.description"))
            }
            .onAppear {
                recomputeEntries()
                // Entering the page always lands on the latest entries;
                // the follower re-arms and jumps even if a previous visit
                // left the list scrolled up.
                followRequest += 1
            }
            .onChange(of: model.logRevision) { _, _ in recomputeEntries() }
            .onChange(of: filter) { _, _ in recomputeEntries() }
            .onChange(of: levelFilter) { _, _ in recomputeEntries() }
            .onChange(of: searchText) { _, _ in recomputeEntries() }
        }
    }

    @ViewBuilder
    private var logsScrollContainer: some View {
        #if os(macOS)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(visibleEntries) { entry in
                        LogEntryRow(entry: entry)
                            .equatable()
                    }
                    if !visibleEntries.isEmpty {
                        Text("logs.endOfLog")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.top, 8)
                            .padding(.bottom, 18)
                            .id(Self.bottomAnchorID)
                    }
                }
                .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
                .padding(.top, 10)
                .frame(maxWidth: .infinity)
            }
            .modifier(MacDefaultBottomInitialAnchor())
            .background(PageCanvasBackground())
            .uniformTopScrollEdge()
            // Instant inserts: bursts of appended rows must not animate — a frame
            // animation moves content under the reader and fights the tail follow.
            .transaction { $0.animation = nil }
            .overlay(alignment: .top) {
                LogTailFollower(
                    followRequest: followRequest,
                    tailToken: tailToken,
                    onJumpToBottomAnchor: {
                        guard !visibleEntries.isEmpty else { return }
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) {
                            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
                        }
                    }
                )
                .frame(width: 0, height: 0)
            }
        }
        #else
        List {
            ForEach(visibleEntries) { entry in
                LogEntryRow(entry: entry)
                    .equatable()
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: SurfaceMetrics.pageHorizontalPadding, bottom: 4, trailing: SurfaceMetrics.pageHorizontalPadding))
            }
            if !visibleEntries.isEmpty {
                Text("logs.endOfLog")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(PageCanvasBackground())
        .uniformTopScrollEdge()
        // Instant inserts: bursts of appended rows must not animate — a frame
        // animation moves content under the reader and fights the tail follow.
        .transaction { $0.animation = nil }
        // Rows append at the bottom, so the reading position is preserved by
        // construction; the follower only jumps to the bottom when the view
        // already rests there or a jump is explicitly requested. Overlay, not
        // background: List drops background representables entirely.
        .overlay(alignment: .top) {
            LogTailFollower(followRequest: followRequest)
                .allowsHitTesting(false)
        }
        #endif
    }

}

private struct LogsFilterMenu: View {
    @Binding var filter: LogFilter
    @Binding var levelFilter: LogLevelFilter

    var body: some View {
        Menu {
            Section("common.source") {
                ForEach(LogFilter.allCases) { source in
                    // macOS 27 hides menu item symbol images by default; the checkmark
                    // glyphs carry selection state, so opt the items back into icons.
                    Button {
                        filter = source
                    } label: {
                        Label(
                            source.titleKey,
                            systemImage: filter == source ? "checkmark" : "circle"
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
            Section("common.level") {
                ForEach(LogLevelFilter.allCases) { level in
                    Button {
                        levelFilter = level
                    } label: {
                        Label(
                            level.titleKey,
                            systemImage: levelFilter == level ? "checkmark" : "circle"
                        )
                    }
                    .labelStyle(.titleAndIcon)
                }
            }
        } label: {
            Label(filter.titleKey, systemImage: "line.3.horizontal.decrease")
                .font(.subheadline.weight(.medium))
        }
    }
}

private struct LogsActionsMenu: View {
    @Binding var showingClearLogsConfirmation: Bool
    let onReturnToBottom: () -> Void

    var body: some View {
        Menu {
            Button {
                onReturnToBottom()
            } label: {
                Label("logs.returnToBottom", systemImage: "arrow.down.to.line")
            }
            Button(role: .destructive) {
                showingClearLogsConfirmation = true
            } label: {
                Label("logs.clearLogs", systemImage: "trash")
            }
        } label: {
            Label("common.more", systemImage: "ellipsis.circle")
        }
        .labelStyle(.titleAndIcon)
    }
}

/// Caches formatted HH:mm:ss timestamps keyed by integer Unix second so scrolling
/// through 1,000 log rows avoids creating Date.FormatStyle formatters per cell.
@MainActor
private enum LogTimestampFormatter {
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()
    private static var cache: [Int64: String] = [:]

    static func string(for date: Date) -> String {
        let second = Int64(date.timeIntervalSince1970)
        if let cached = cache[second] {
            return cached
        }
        if cache.count > 1024 {
            cache.removeAll(keepingCapacity: true)
        }
        let formatted = formatter.string(from: date)
        cache[second] = formatted
        return formatted
    }
}

private struct LogEntryRow: View, Equatable {
    let entry: LogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(verbatim: LogTimestampFormatter.string(for: entry.timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                StatusPill(
                    localizedKey: entry.source.localizationKey,
                    tint: entry.source == .app ? .blue : .teal
                )
                .equatable()
                Text(verbatim: "[\(entry.module)]")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                StatusPill(
                    localizedKey: entry.level.localizationKey,
                    tint: levelColor
                )
                .equatable()
            }
            Text(entry.message)
                .font(messageFont)
                .textSelection(.enabled)
        }
        .padding(.leading, 15)
        .padding(.trailing, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            levelColor
                .opacity(entry.level == .debug ? 0.35 : 0.85)
                .frame(width: 3)
        }
        .contentCard(cornerRadius: SurfaceMetrics.rowCornerRadius)
    }

    // callout (16pt) reads oversized for dense console lines on a phone; caption (12pt)
    // matches the timestamp line above it.
    private var messageFont: Font {
        #if os(macOS)
        .callout.monospaced()
        #else
        .caption.monospaced()
        #endif
    }

    private var levelColor: Color {
        switch entry.level {
        case .debug: .secondary
        case .info: .blue
        case .warning: .orange
        case .error: .red
        }
    }
}

#if os(macOS)
private struct LogTailToken: Equatable {
    let count: Int
    let lastEntryID: UUID?
}

private struct MacDefaultBottomInitialAnchor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            content
        }
    }
}
#endif

/// Pins the log list to the latest entries while it rests at the bottom.
/// Rows append at the bottom, so growth never moves what the user is reading
/// and no offset compensation is needed — the follower only re-asserts the
/// bottom edge when the view is already there. Programmatic offset changes
/// cancel UIScrollView deceleration, which is exactly why this MUST NOT fire
/// mid-fling: it never touches the offset unless the view is at rest at the
/// bottom, so scroll momentum survives.
private struct LogTailFollower: View {
    /// Increment to force a jump to the bottom (return-to-bottom button);
    /// also re-arms following.
    let followRequest: Int
    #if os(macOS)
    let tailToken: LogTailToken
    let onJumpToBottomAnchor: () -> Void
    #endif

    var body: some View {
        #if os(iOS)
        UIKitFollower(followRequest: followRequest)
        #else
        AppKitFollower(
            followRequest: followRequest,
            tailToken: tailToken,
            onJumpToBottomAnchor: onJumpToBottomAnchor
        )
        #endif
    }

    #if os(iOS)
    private struct UIKitFollower: UIViewRepresentable {
        let followRequest: Int

        func makeUIView(context: Context) -> FollowerView {
            FollowerView()
        }

        func updateUIView(_ uiView: FollowerView, context: Context) {
            // Retry attachment: didMoveToWindow can fire before the list's
            // scroll view is in the hierarchy, and giving up there used to
            // disable following for the page's whole lifetime.
            uiView.attachIfNeeded()
            uiView.handleFollowRequest(followRequest)
            uiView.jumpIfPossible()
        }

        fileprivate final class FollowerView: UIView {
            private static let bottomTolerance: CGFloat = 4

            private weak var attachedScrollView: UIScrollView?
            private var offsetObservation: NSKeyValueObservation?
            private var sizeObservation: NSKeyValueObservation?
            private var boundsObservation: NSKeyValueObservation?
            private var isAtBottom = true
            private var isAdjustingOffset = false
            private var pendingJump = false
            private var deferredPinScheduled = false
            private var handledFollowRequest = 0
            private var lastContentHeight: CGFloat = 0
            private var lastBoundsHeight: CGFloat = 0
            private var lastAdjustedInsetBottom: CGFloat = 0
            private var lastDeferredPinGeometry: (contentHeight: CGFloat, boundsHeight: CGFloat, insetBottom: CGFloat)?
            private var sameGeometryRetryCount = 0
            private var postTransitionSettleScheduled = false

            override init(frame: CGRect) {
                super.init(frame: .zero)
                backgroundColor = .clear
                isUserInteractionEnabled = false
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                nil
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                attachIfNeeded()
            }

            override func safeAreaInsetsDidChange() {
                super.safeAreaInsetsDidChange()
                handleEnvironmentGeometryChange()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                handleEnvironmentGeometryChange()
            }

            func attachIfNeeded() {
                guard sizeObservation == nil, let scrollView = resolveScrollView() else { return }
                attachedScrollView = scrollView
                recordGeometry(of: scrollView)
                isAtBottom = true
                pendingJump = true
                offsetObservation = scrollView.observe(\.contentOffset, options: [.new]) { [weak self] view, _ in
                    guard let self, !self.isAdjustingOffset else { return }
                    if view.isTracking || view.isDecelerating {
                        self.isAtBottom = view.contentOffset.y >= Self.bottomOffset(of: view).y - Self.bottomTolerance
                        self.recordGeometry(of: view)
                        return
                    }
                    if self.pendingJump {
                        self.recordGeometry(of: view)
                        self.jumpIfPossible()
                        return
                    }
                    let referenceBottom = Self.clampedBottomY(
                        contentHeight: min(self.lastContentHeight, view.contentSize.height),
                        boundsHeight: max(self.lastBoundsHeight, view.bounds.height),
                        insetTop: view.adjustedContentInset.top,
                        insetBottom: min(self.lastAdjustedInsetBottom, view.adjustedContentInset.bottom)
                    )
                    self.isAtBottom = view.contentOffset.y >= referenceBottom - Self.bottomTolerance
                    self.recordGeometry(of: view)
                    if self.isAtBottom, abs(view.contentOffset.y - Self.bottomOffset(of: view).y) > 0.5 {
                        self.scheduleDeferredPinIfNeeded()
                    }
                }
                sizeObservation = scrollView.observe(\.contentSize, options: [.new]) { [weak self, weak scrollView] _, _ in
                    guard let self, let scrollView, !self.isAdjustingOffset else { return }
                    self.recordGeometry(of: scrollView)
                    if self.pendingJump {
                        self.jumpIfPossible()
                    } else if self.isAtBottom, !scrollView.isTracking, !scrollView.isDecelerating {
                        self.pinToBottomIfNeeded(scrollView)
                    }
                }
                boundsObservation = scrollView.observe(\.bounds, options: [.old, .new]) { [weak self, weak scrollView] _, change in
                    guard let self, let scrollView, !self.isAdjustingOffset else { return }
                    guard change.oldValue?.size != change.newValue?.size else { return }
                    self.recordGeometry(of: scrollView)
                    if self.pendingJump {
                        self.jumpIfPossible()
                    } else if self.isAtBottom, !scrollView.isTracking, !scrollView.isDecelerating {
                        self.pinToBottomIfNeeded(scrollView)
                    }
                }
                jumpIfPossible()
            }

            func handleFollowRequest(_ request: Int) {
                guard request != handledFollowRequest else { return }
                handledFollowRequest = request
                isAtBottom = true
                pendingJump = true
                sameGeometryRetryCount = 0
                jumpIfPossible()
            }

            func jumpIfPossible() {
                guard pendingJump, let scrollView = attachedScrollView ?? resolveScrollView() else { return }
                attachedScrollView = scrollView
                guard scrollView.bounds.height > 0, scrollView.contentSize.height > 0 else { return }
                pendingJump = false
                scrollToActualBottom(scrollView, preferLastItem: true, allowLayoutPass: false)
                scheduleDeferredPinIfNeeded()
            }

            private func handleEnvironmentGeometryChange() {
                attachIfNeeded()
                guard let scrollView = attachedScrollView ?? resolveScrollView(), !isAdjustingOffset else { return }
                attachedScrollView = scrollView
                let insetChanged = abs(scrollView.adjustedContentInset.bottom - lastAdjustedInsetBottom) > 0.25
                let boundsChanged = abs(scrollView.bounds.height - lastBoundsHeight) > 0.25
                guard insetChanged || boundsChanged || pendingJump else { return }
                recordGeometry(of: scrollView)
                if pendingJump {
                    jumpIfPossible()
                } else if isAtBottom, !scrollView.isTracking, !scrollView.isDecelerating {
                    pinToBottomIfNeeded(scrollView)
                }
            }

            private func pinToBottomIfNeeded(_ scrollView: UIScrollView) {
                let target = Self.bottomOffset(of: scrollView)
                guard abs(scrollView.contentOffset.y - target.y) > 0.5 else { return }
                scrollToActualBottom(scrollView, preferLastItem: false, allowLayoutPass: false)
                scheduleDeferredPinIfNeeded()
            }

            private func scrollToActualBottom(_ scrollView: UIScrollView, preferLastItem: Bool, allowLayoutPass: Bool) {
                guard !isAdjustingOffset else { return }
                isAdjustingOffset = true
                defer {
                    recordGeometry(of: scrollView)
                    isAdjustingOffset = false
                }
                if preferLastItem, let collectionView = scrollView as? UICollectionView {
                    for section in stride(from: collectionView.numberOfSections - 1, through: 0, by: -1) {
                        let itemCount = collectionView.numberOfItems(inSection: section)
                        if itemCount > 0 {
                            collectionView.scrollToItem(
                                at: IndexPath(item: itemCount - 1, section: section),
                                at: .bottom,
                                animated: false
                            )
                            break
                        }
                    }
                    if allowLayoutPass {
                        collectionView.layoutIfNeeded()
                    }
                }
                if allowLayoutPass {
                    for _ in 0..<3 {
                        let target = Self.bottomOffset(of: scrollView)
                        if abs(scrollView.contentOffset.y - target.y) <= 0.5 {
                            break
                        }
                        scrollView.setContentOffset(target, animated: false)
                        scrollView.layoutIfNeeded()
                    }
                } else {
                    let target = Self.bottomOffset(of: scrollView)
                    scrollView.setContentOffset(target, animated: false)
                }
            }

            private func scheduleDeferredPinIfNeeded() {
                guard !deferredPinScheduled else { return }
                deferredPinScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.deferredPinScheduled = false
                    guard self.isAtBottom,
                          let scrollView = self.attachedScrollView ?? self.resolveScrollView(),
                          !scrollView.isTracking,
                          !scrollView.isDecelerating else { return }
                    self.attachedScrollView = scrollView
                    let target = Self.bottomOffset(of: scrollView)
                    guard abs(scrollView.contentOffset.y - target.y) > 0.5 else { return }
                    let geom = (
                        contentHeight: scrollView.contentSize.height,
                        boundsHeight: scrollView.bounds.height,
                        insetBottom: scrollView.adjustedContentInset.bottom
                    )
                    if let prev = self.lastDeferredPinGeometry, Self.geometryMatches(prev, geom) {
                        self.sameGeometryRetryCount += 1
                    } else {
                        self.lastDeferredPinGeometry = geom
                        self.sameGeometryRetryCount = 0
                    }
                    if self.sameGeometryRetryCount <= 1 {
                        self.scrollToActualBottom(scrollView, preferLastItem: false, allowLayoutPass: false)
                    } else if !self.postTransitionSettleScheduled {
                        self.postTransitionSettleScheduled = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self, weak scrollView] in
                            guard let self else { return }
                            self.postTransitionSettleScheduled = false
                            guard self.isAtBottom,
                                  let scrollView = scrollView ?? self.attachedScrollView ?? self.resolveScrollView(),
                                  !scrollView.isTracking,
                                  !scrollView.isDecelerating else { return }
                            let settledTarget = Self.bottomOffset(of: scrollView)
                            if abs(scrollView.contentOffset.y - settledTarget.y) > 0.5 {
                                self.scrollToActualBottom(scrollView, preferLastItem: false, allowLayoutPass: true)
                            }
                        }
                    }
                }
            }

            private static func geometryMatches(
                _ a: (contentHeight: CGFloat, boundsHeight: CGFloat, insetBottom: CGFloat),
                _ b: (contentHeight: CGFloat, boundsHeight: CGFloat, insetBottom: CGFloat)
            ) -> Bool {
                abs(a.contentHeight - b.contentHeight) <= 0.25
                    && abs(a.boundsHeight - b.boundsHeight) <= 0.25
                    && abs(a.insetBottom - b.insetBottom) <= 0.25
            }

            private func recordGeometry(of scrollView: UIScrollView) {
                lastContentHeight = scrollView.contentSize.height
                lastBoundsHeight = scrollView.bounds.height
                lastAdjustedInsetBottom = scrollView.adjustedContentInset.bottom
                if let prev = lastDeferredPinGeometry {
                    let current = (
                        contentHeight: lastContentHeight,
                        boundsHeight: lastBoundsHeight,
                        insetBottom: lastAdjustedInsetBottom
                    )
                    if !Self.geometryMatches(prev, current) {
                        sameGeometryRetryCount = 0
                    }
                }
            }

            private static func clampedBottomY(
                contentHeight: CGFloat,
                boundsHeight: CGFloat,
                insetTop: CGFloat,
                insetBottom: CGFloat
            ) -> CGFloat {
                max(-insetTop, contentHeight - boundsHeight + insetBottom)
            }

            private static func bottomOffset(of scrollView: UIScrollView) -> CGPoint {
                CGPoint(
                    x: scrollView.contentOffset.x,
                    y: clampedBottomY(
                        contentHeight: scrollView.contentSize.height,
                        boundsHeight: scrollView.bounds.height,
                        insetTop: scrollView.adjustedContentInset.top,
                        insetBottom: scrollView.adjustedContentInset.bottom
                    )
                )
            }

            /// The follower sits in an overlay next to the list's scroll view:
            /// walk up, then search the ancestor's subtree downwards.
            private func resolveScrollView() -> UIScrollView? {
                func search(_ view: UIView) -> UIScrollView? {
                    if let scrollView = view as? UIScrollView { return scrollView }
                    return view.subviews.lazy.compactMap(search).first
                }
                var anchor = superview
                while let current = anchor {
                    if let scrollView = current as? UIScrollView { return scrollView }
                    if let found = search(current) { return found }
                    anchor = current.superview
                }
                return nil
            }
        }
    }
    #else
    private struct ScrollMetrics {
        let isFlipped: Bool
        let docMinY: CGFloat
        let docMaxY: CGFloat
        let docHeight: CGFloat
        let clipHeight: CGFloat
        let topInset: CGFloat
        let bottomInset: CGFloat
        let originY: CGFloat
        let topOriginY: CGFloat
        let bottomOriginY: CGFloat
        let distanceFromBottom: CGFloat

        static func measure(_ scrollView: NSScrollView) -> ScrollMetrics? {
            guard let document = scrollView.documentView else { return nil }
            let clip = scrollView.contentView
            let docFrame = document.frame
            let clipBounds = clip.bounds
            let insets = clip.contentInsets
            let isFlipped = document.isFlipped
            let docMinY = docFrame.minY
            let docMaxY = docFrame.maxY
            let clipHeight = clipBounds.height
            let originY = clipBounds.origin.y
            let topOriginY: CGFloat
            let bottomOriginY: CGFloat
            let distanceFromBottom: CGFloat
            if isFlipped {
                topOriginY = docMinY - insets.top
                bottomOriginY = max(topOriginY, docMaxY - clipHeight + insets.bottom)
                distanceFromBottom = bottomOriginY - originY
            } else {
                topOriginY = docMaxY - clipHeight + insets.top
                bottomOriginY = min(topOriginY, docMinY - insets.bottom)
                distanceFromBottom = originY - bottomOriginY
            }
            return ScrollMetrics(
                isFlipped: isFlipped,
                docMinY: docMinY,
                docMaxY: docMaxY,
                docHeight: docFrame.height,
                clipHeight: clipHeight,
                topInset: insets.top,
                bottomInset: insets.bottom,
                originY: originY,
                topOriginY: topOriginY,
                bottomOriginY: bottomOriginY,
                distanceFromBottom: distanceFromBottom
            )
        }
    }

    private struct AppKitFollower: NSViewRepresentable {
        let followRequest: Int
        let tailToken: LogTailToken
        let onJumpToBottomAnchor: () -> Void

        func makeNSView(context: Context) -> FollowerView {
            let view = FollowerView()
            view.onJumpToBottomAnchor = onJumpToBottomAnchor
            return view
        }

        func updateNSView(_ nsView: FollowerView, context: Context) {
            nsView.onJumpToBottomAnchor = onJumpToBottomAnchor
            nsView.attachIfNeeded()
            nsView.handleFollowRequest(followRequest)
            nsView.handleTailToken(tailToken)
        }

        fileprivate final class FollowerView: NSView {
            private static let bottomTolerance: CGFloat = 8

            var onJumpToBottomAnchor: (() -> Void)?
            private weak var attachedScrollView: NSScrollView?
            private weak var attachedDocumentView: NSView?
            private var observers: [NSObjectProtocol] = []
            private var isFollowingTail = true
            private var isLiveScrolling = false
            private var isAdjustingOffset = false
            private var isProgrammaticAnchorJump = false
            private var pendingJump = false
            private var deferredPinScheduled = false
            private var handledFollowRequest = 0
            private var handledTailToken: LogTailToken?
            private var liveScrollStartBottomY: CGFloat?
            private var lastDocumentHeight: CGFloat = 0
            private var lastClipHeight: CGFloat = 0
            private var lastBottomInset: CGFloat = 0
            private var lastOriginY: CGFloat = 0
            private var lastDeferredPinGeometry: (docHeight: CGFloat, clipHeight: CGFloat, bottomInset: CGFloat)?
            private var sameGeometryRetryCount = 0

            override init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) is not supported")
            }

            deinit {
                removeObservers()
            }

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                attachIfNeeded()
                if window != nil, superview != nil, (pendingJump || isFollowingTail), !isLiveScrolling {
                    sameGeometryRetryCount = 0
                    scheduleDeferredPinIfNeeded()
                }
            }

            override func viewDidMoveToSuperview() {
                super.viewDidMoveToSuperview()
                attachIfNeeded()
                if window != nil, superview != nil, (pendingJump || isFollowingTail), !isLiveScrolling {
                    sameGeometryRetryCount = 0
                    scheduleDeferredPinIfNeeded()
                }
            }

            func attachIfNeeded() {
                guard let scrollView = resolveScrollView(),
                      let document = scrollView.documentView else { return }
                let isFirstAttach = attachedScrollView == nil
                guard scrollView !== attachedScrollView || document !== attachedDocumentView else { return }
                removeObservers()
                attachedScrollView = scrollView
                attachedDocumentView = document
                if let metrics = ScrollMetrics.measure(scrollView) {
                    recordGeometry(metrics)
                }
                if isFirstAttach {
                    isFollowingTail = true
                    pendingJump = true
                }
                let center = NotificationCenter.default
                let clip = scrollView.contentView
                clip.postsBoundsChangedNotifications = true
                clip.postsFrameChangedNotifications = true
                document.postsFrameChangedNotifications = true

                observers.append(center.addObserver(
                    forName: NSScrollView.willStartLiveScrollNotification, object: scrollView, queue: nil
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, let scrollView, let m = ScrollMetrics.measure(scrollView) else { return }
                        self.isLiveScrolling = true
                        self.isProgrammaticAnchorJump = false
                        self.pendingJump = false
                        self.liveScrollStartBottomY = m.bottomOriginY
                        self.recordGeometry(m)
                    }
                })

                observers.append(center.addObserver(
                    forName: NSScrollView.didLiveScrollNotification, object: scrollView, queue: nil
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isAdjustingOffset, let scrollView,
                              let m = ScrollMetrics.measure(scrollView) else { return }
                        if m.distanceFromBottom <= Self.bottomTolerance {
                            self.isFollowingTail = true
                            self.liveScrollStartBottomY = m.bottomOriginY
                        } else {
                            let startBottomY = self.liveScrollStartBottomY ?? m.bottomOriginY
                            let distFromStartBottom = m.isFlipped ? (startBottomY - m.originY) : (m.originY - startBottomY)
                            if distFromStartBottom > Self.bottomTolerance {
                                self.isFollowingTail = false
                            }
                        }
                        self.recordGeometry(m)
                    }
                })

                observers.append(center.addObserver(
                    forName: NSScrollView.didEndLiveScrollNotification, object: scrollView, queue: nil
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, let scrollView, let m = ScrollMetrics.measure(scrollView) else { return }
                        self.isLiveScrolling = false
                        let refBottomY = self.liveScrollStartBottomY ?? m.bottomOriginY
                        self.liveScrollStartBottomY = nil
                        if m.distanceFromBottom <= Self.bottomTolerance {
                            self.isFollowingTail = true
                        } else {
                            let distFromStartBottom = m.isFlipped ? (refBottomY - m.originY) : (m.originY - refBottomY)
                            if distFromStartBottom > Self.bottomTolerance {
                                self.isFollowingTail = false
                            }
                        }
                        self.recordGeometry(m)
                        if self.isFollowingTail, m.distanceFromBottom > 0.5 {
                            self.scheduleDeferredPinIfNeeded()
                        }
                    }
                })

                observers.append(center.addObserver(
                    forName: NSView.boundsDidChangeNotification, object: clip, queue: nil
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isAdjustingOffset, !self.isLiveScrolling,
                              let scrollView, let m = ScrollMetrics.measure(scrollView) else { return }
                        if self.pendingJump || self.isProgrammaticAnchorJump {
                            self.recordGeometry(m)
                            if self.pendingJump {
                                self.scheduleDeferredPinIfNeeded()
                            }
                            return
                        }
                        let refDocHeight = min(self.lastDocumentHeight, m.docHeight)
                        let refClipHeight = max(self.lastClipHeight, m.clipHeight)
                        let refBottomInset = min(self.lastBottomInset, m.bottomInset)
                        let refBottomY: CGFloat
                        let refDistance: CGFloat
                        if m.isFlipped {
                            let refTopY = m.docMinY - m.topInset
                            refBottomY = max(refTopY, (m.docMinY + refDocHeight) - refClipHeight + refBottomInset)
                            refDistance = refBottomY - m.originY
                        } else {
                            let refTopY = m.docMaxY - refClipHeight + m.topInset
                            refBottomY = min(refTopY, (m.docMaxY - refDocHeight) - refBottomInset)
                            refDistance = m.originY - refBottomY
                        }
                        let movedUpward = m.isFlipped ? (m.originY < self.lastOriginY - 0.5) : (m.originY > self.lastOriginY + 0.5)
                        if m.distanceFromBottom <= Self.bottomTolerance {
                            self.isFollowingTail = true
                        } else if movedUpward, refDistance > Self.bottomTolerance {
                            self.isFollowingTail = false
                        }
                        self.recordGeometry(m)
                        if self.isFollowingTail, m.distanceFromBottom > 0.5 {
                            self.scheduleDeferredPinIfNeeded()
                        }
                    }
                })

                observers.append(center.addObserver(
                    forName: NSView.frameDidChangeNotification, object: document, queue: nil
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isAdjustingOffset, let scrollView,
                              let m = ScrollMetrics.measure(scrollView) else { return }
                        self.recordGeometry(m)
                        guard !self.isLiveScrolling else { return }
                        if self.pendingJump || (self.isFollowingTail && m.distanceFromBottom > 0.5) {
                            self.scheduleDeferredPinIfNeeded()
                        }
                    }
                })

                observers.append(center.addObserver(
                    forName: NSView.frameDidChangeNotification, object: clip, queue: nil
                ) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let self, !self.isAdjustingOffset, let scrollView,
                              let m = ScrollMetrics.measure(scrollView) else { return }
                        self.recordGeometry(m)
                        guard !self.isLiveScrolling else { return }
                        if self.pendingJump || (self.isFollowingTail && m.distanceFromBottom > 0.5) {
                            self.scheduleDeferredPinIfNeeded()
                        }
                    }
                })

                scheduleDeferredPinIfNeeded()
            }

            func handleFollowRequest(_ request: Int) {
                guard request != handledFollowRequest else { return }
                handledFollowRequest = request
                isFollowingTail = true
                pendingJump = true
                sameGeometryRetryCount = 0
                scheduleDeferredPinIfNeeded()
            }

            func handleTailToken(_ token: LogTailToken) {
                guard token != handledTailToken else { return }
                handledTailToken = token
                guard isFollowingTail, !isLiveScrolling else { return }
                sameGeometryRetryCount = 0
                scheduleDeferredPinIfNeeded()
            }

            private func removeObservers() {
                let center = NotificationCenter.default
                for observer in observers {
                    center.removeObserver(observer)
                }
                observers.removeAll()
            }

            private func scheduleDeferredPinIfNeeded() {
                guard !deferredPinScheduled else { return }
                deferredPinScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.deferredPinScheduled = false
                    guard self.window != nil,
                          !self.isLiveScrolling,
                          self.isFollowingTail || self.pendingJump,
                          let scrollView = self.attachedScrollView ?? self.resolveScrollView(),
                          let _ = self.attachedDocumentView ?? scrollView.documentView,
                          let m = ScrollMetrics.measure(scrollView),
                          m.clipHeight > 0,
                          m.docHeight > 0 else { return }
                    if self.pendingJump {
                        self.pendingJump = false
                        self.sameGeometryRetryCount = 0
                        guard m.distanceFromBottom > 0.5 else { return }
                        self.isProgrammaticAnchorJump = true
                        self.onJumpToBottomAnchor?()
                        if let m2 = ScrollMetrics.measure(scrollView), m2.distanceFromBottom > 0.5 {
                            self.scrollToBottom(scrollView, metrics: m2)
                        }
                        DispatchQueue.main.async { [weak self, weak scrollView] in
                            guard let self else { return }
                            defer { self.isProgrammaticAnchorJump = false }
                            guard let scrollView,
                                  self.window != nil,
                                  self.isFollowingTail,
                                  !self.isLiveScrolling,
                                  let m3 = ScrollMetrics.measure(scrollView),
                                  m3.distanceFromBottom > 0.5 else { return }
                            self.scrollToBottom(scrollView, metrics: m3)
                        }
                        return
                    }
                    guard m.distanceFromBottom > 0.5 else { return }
                    let geom = (docHeight: m.docHeight, clipHeight: m.clipHeight, bottomInset: m.bottomInset)
                    if let prev = self.lastDeferredPinGeometry, Self.geometryMatches(prev, geom) {
                        self.sameGeometryRetryCount += 1
                    } else {
                        self.lastDeferredPinGeometry = geom
                        self.sameGeometryRetryCount = 0
                    }
                    guard self.sameGeometryRetryCount <= 2 else { return }
                    self.scrollToBottom(scrollView, metrics: m)
                }
            }

            private func scrollToBottom(_ scrollView: NSScrollView, metrics: ScrollMetrics) {
                guard !isAdjustingOffset, !isLiveScrolling else { return }
                isAdjustingOffset = true
                defer {
                    if let updated = ScrollMetrics.measure(scrollView) {
                        recordGeometry(updated)
                    }
                    isAdjustingOffset = false
                }
                let clip = scrollView.contentView
                clip.scroll(to: CGPoint(x: clip.bounds.origin.x, y: metrics.bottomOriginY))
                scrollView.reflectScrolledClipView(clip)
            }

            private func recordGeometry(_ metrics: ScrollMetrics) {
                lastDocumentHeight = metrics.docHeight
                lastClipHeight = metrics.clipHeight
                lastBottomInset = metrics.bottomInset
                lastOriginY = metrics.originY
                if let prev = lastDeferredPinGeometry {
                    let current = (docHeight: metrics.docHeight, clipHeight: metrics.clipHeight, bottomInset: metrics.bottomInset)
                    if !Self.geometryMatches(prev, current) {
                        sameGeometryRetryCount = 0
                    }
                }
            }

            private static func geometryMatches(
                _ a: (docHeight: CGFloat, clipHeight: CGFloat, bottomInset: CGFloat),
                _ b: (docHeight: CGFloat, clipHeight: CGFloat, bottomInset: CGFloat)
            ) -> Bool {
                abs(a.docHeight - b.docHeight) <= 0.25
                    && abs(a.clipHeight - b.clipHeight) <= 0.25
                    && abs(a.bottomInset - b.bottomInset) <= 0.25
            }

            /// The follower sits in an overlay next to the list's scroll view:
            /// walk up, then search each ancestor's subtree downwards (never
            /// the whole window — the sidebar has its own scroll view).
            private func resolveScrollView() -> NSScrollView? {
                func search(_ view: NSView) -> NSScrollView? {
                    if let scrollView = view as? NSScrollView { return scrollView }
                    return view.subviews.lazy.compactMap(search).first
                }
                var anchor = superview
                while let current = anchor {
                    if let scrollView = current as? NSScrollView { return scrollView }
                    if let found = search(current) { return found }
                    anchor = current.superview
                }
                return nil
            }
        }
    }
    #endif
}
