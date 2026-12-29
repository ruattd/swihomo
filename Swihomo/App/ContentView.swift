import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @AppSetting(\.appTheme) private var selectedTheme
    @AppSetting(\.showsMenuBar) private var showsMenuBar
    #if os(macOS)
    @AppSetting(\.hidesDockIcon) private var hidesDockIcon
    #endif

    private var preferredColorScheme: ColorScheme? {
        selectedTheme.colorScheme
    }

    #if os(macOS)
    @State private var macNav = MacNavigationState()
    #endif
    #if os(iOS)
    /// Per-tab navigation paths for the compact layout (sections, connection
    /// drill-in, and editor routes). One typed path and one `for:` destination
    /// per stack — mixing destination styles crashes SwiftUI with
    /// AnyNavigationPath.comparisonTypeMismatch.
    @State private var homePath: [CompactRoute] = []
    @State private var preferencesPath: [CompactRoute] = []
    /// Selected tab in the compact layout.
    @State private var compactTab = CompactTab.home
    /// Sidebar-column path on regular width (iPad): the tools drill-in and editor
    /// routes push INSIDE the sidebar column (mirroring macOS) onto its own typed
    /// stack. Unused by the compact tab layout, which has its own outer stack.
    @State private var sidebarPath: [CompactRoute] = []
    /// Selected detail-column section on regular width (iPad); the compact
    /// layout pushes sections onto the outer stack instead.
    @State private var selectedSection: HomeSection = .connection
    /// Selected tool on regular width (iPad); drives the detail column while
    /// the tools drill-in owns the sidebar stack. The compact layout pushes
    /// tool pages onto its outer stack instead.
    @State private var selectedTool: Tool?
    #endif

    var body: some View {
        rootContent
            .preferredColorScheme(preferredColorScheme)
            #if os(macOS)
            .background(WindowToolbarBaselineHider())
            .background(InitialFocusClearer())
            #endif
            .overlay(alignment: .bottom) {
                ErrorBannerOverlay()
            }
            .background(ProcessDetectionNoticeHost())
            #if os(macOS)
            .onAppear {
                DockIconVisibility.update(showsMenuBar: showsMenuBar, hidesDockIcon: hidesDockIcon)
                DockIconVisibility.activateWindowIfNeeded(showsMenuBar: showsMenuBar, hidesDockIcon: hidesDockIcon)
            }
            .onChange(of: showsMenuBar) { _, _ in
                DockIconVisibility.update(showsMenuBar: showsMenuBar, hidesDockIcon: hidesDockIcon)
            }
            .onChange(of: hidesDockIcon) { _, _ in
                DockIconVisibility.update(showsMenuBar: showsMenuBar, hidesDockIcon: hidesDockIcon)
            }
            #endif
    }

    @ViewBuilder
    private var rootContent: some View {
        #if os(macOS)
        splitContent
        #else
        // Bottom tabs are compact-width only and iOS 18+; older iOS keeps the
        // traditional split layout even on narrow screens.
        if horizontalSizeClass == .compact, #available(iOS 18.0, *) {
            compactTabs
        } else {
            splitContent
        }
        #endif
    }

    #if os(iOS)
    /// Compact-width layout: bottom tabs instead of the sidebar. Home drops the
    /// proxies card (it becomes a tab) and preferences/about (tab 3 + its icon).
    private enum CompactTab: Hashable {
        case home, proxies, preferences
    }

    /// Standard iOS tab architecture: each tab owns its own NavigationStack so
    /// large-title collapse, Liquid Glass scroll-edge effects, and per-tab
    /// toolbars work natively from the first visit without cross-tab state bleed.
    @available(iOS 18.0, *)
    private var compactTabs: some View {
        TabView(selection: $compactTab) {
            Tab("navigation.home", systemImage: "house", value: .home) {
                NavigationStack(path: $homePath) {
                    HomeView()
                        .navigationDestination(for: CompactRoute.self) { route in
                            routeDestination(
                                route,
                                push: { homePath.append($0) },
                                pop: { if !homePath.isEmpty { homePath.removeLast() } },
                                onSelectTool: { homePath.append(.tool($0.id)) }
                            )
                            .toolbar(.hidden, for: .tabBar)
                        }
                }
                // Attached ABOVE the stack: custom environment values set inside
                // never reach navigationDestination content (probed).
                .environment(\.pushCompactRoute) { homePath.append($0) }
            }

            Tab(HomeSection.proxies.titleKey, systemImage: HomeSection.proxies.icon, value: .proxies) {
                // ProxiesView roots in PageNavigationStack, which creates this tab's
                // own NavigationStack when pushCompactRoute is nil.
                ProxiesView()
            }

            Tab(HomeSection.preference.titleKey, systemImage: HomeSection.preference.icon, value: .preferences) {
                NavigationStack(path: $preferencesPath) {
                    PreferencesView()
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button {
                                    preferencesPath.append(.section(.about))
                                } label: {
                                    Image(systemName: HomeSection.about.icon)
                                }
                            }
                        }
                        .navigationDestination(for: CompactRoute.self) { route in
                            routeDestination(
                                route,
                                push: { preferencesPath.append($0) },
                                pop: { if !preferencesPath.isEmpty { preferencesPath.removeLast() } },
                                onSelectTool: { preferencesPath.append(.tool($0.id)) }
                            )
                            .toolbar(.hidden, for: .tabBar)
                        }
                }
                .environment(\.pushCompactRoute) { preferencesPath.append($0) }
            }
        }
        .liquidGlassTabBarBehavior()
        .environment(\.compactTabLayout, true)
    }

    /// Single destination builder shared by both typed stacks (the compact
    /// layout's outer stack and the iPad sidebar column's stack): section,
    /// tool, and editor routes all ride their stack's single `for:` destination.
    /// The closures are threaded EXPLICITLY — custom environment values do not
    /// reliably reach navigationDestination content (probed). Tool taps leave
    /// the stack entirely on iPad (they drive the detail column), so the tool
    /// handler is a separate closure from push/pop.
    @ViewBuilder
    private func routeDestination(
        _ route: CompactRoute,
        selectedTool: Binding<Tool?>? = nil,
        push: @escaping (CompactRoute) -> Void,
        pop: @escaping () -> Void,
        onSelectTool: @escaping (Tool) -> Void
    ) -> some View {
        switch route {
        case .section(.tools):
            ToolsView(selectedTool: selectedTool, onSelectTool: onSelectTool)
        case .section(let section):
            FeatureDetailView(section: section)
        case .connection(let activity):
            ConnectionDetailView(activity: activity)
        case .tool(let id):
            // Compact layout only: iPad tool taps never push (see above).
            Tool.detailView(id: id)
        case .remoteProfileAdd, .remoteProfileEdit, .profileContentEditor,
             .profileOverrideEditor, .qrCodeScanner:
            ProfilesView.editorDestination(route, model: model, push: push, pop: pop)
        case .packetTunnelEditor:
            PreferencesView.editorDestination(route, push: push, pop: pop)
        case .externalResourceEditor:
            ExternalResourcesView.editorDestination(route, model: model, push: push, pop: pop)
        }
    }

    #endif

    private var splitContent: some View {
        NavigationSplitView {
            #if os(macOS)
            MacSidebarColumn(nav: macNav)
            #else
            // iPad mirrors macOS: section taps drive the detail column's
            // selection, while tools pushes INSIDE the sidebar column's own
            // typed stack — a plain link would land in the detail column (and
            // mixing destination styles desyncs pop state).
            NavigationStack(path: $sidebarPath) {
                HomeView(activeSection: $selectedSection, openTools: { sidebarPath.append(.section(.tools)) })
                    .navigationDestination(for: CompactRoute.self) { route in
                        routeDestination(
                            route,
                            selectedTool: $selectedTool,
                            push: { sidebarPath.append($0) },
                            pop: { sidebarPath.removeLast() },
                            onSelectTool: { selectedTool = $0 }
                        )
                    }
            }
            .navigationSplitViewColumnWidth(min: 268, ideal: 288, max: 350)
            #endif
        } detail: {
            #if os(macOS)
            MacDetailColumn(nav: macNav)
            #else
            // Regular width: a selected tool owns the detail column until the
            // sidebar pops out of the tools drill-in or the section changes.
            if let tool = selectedTool {
                Tool.detailView(id: tool.id)
            } else {
                FeatureDetailView(section: selectedSection)
            }
            #endif
        }
        .navigationSplitViewStyle(.balanced)
        #if os(iOS)
        .onChange(of: sidebarPath) { _, newPath in
            if !newPath.contains(.section(.tools)) { selectedTool = nil }
        }
        .onChange(of: selectedSection) { _, _ in
            selectedTool = nil
        }
        #endif
    }
}

/// Isolated overlay so error updates never invalidate `ContentView.body`.
private struct ErrorBannerOverlay: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let error = model.errorMessage {
                ErrorBanner(message: error, dismiss: { model.dismissError() })
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .snappy, value: model.errorMessage)
    }
}

/// Isolated alert host so presenting the one-time process detection notice
/// never invalidates `ContentView.body`.
private struct ProcessDetectionNoticeHost: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Color.clear
            .alert(
                Text("processDetection.unavailable.title"),
                isPresented: Binding(
                    get: { model.processDetectionNotice != nil },
                    set: { if !$0 { model.dismissProcessDetectionNotice() } }
                ),
                presenting: model.processDetectionNotice
            ) { _ in
                Button("common.ok", role: .cancel) {
                    model.dismissProcessDetectionNotice()
                }
            } message: { notice in
                Text(String(format: String(localized: "processDetection.unavailable.message"), notice.profileName))
            }
    }
}

#if os(macOS)
/// Shared macOS split-view navigation state isolating sidebar and detail updates.
@Observable
@MainActor
final class MacNavigationState {
    // Section switches drive the detail column; tools drills into the sidebar.
    var activeSection: HomeSection = .connection
    var toolsPresented = false
    var selectedTool: Tool?
    let detailChrome = DetailChrome()
    let connectionDrill = ConnectionDrill()

    func selectSection(_ section: HomeSection) {
        activeSection = section
        connectionDrill.activity = nil
        selectedTool = nil
    }

    func openTools() {
        toolsPresented = true
    }

    func closeTools() {
        toolsPresented = false
        selectedTool = nil
    }
}

/// Isolated sidebar column: reads only `nav.toolsPresented` so section switches
/// never invoke `LayerSwapHost.updateNSViewController`.
private struct MacSidebarColumn: View {
    @Environment(AppModel.self) private var model
    let nav: MacNavigationState

    var body: some View {
        LayerSwapHost(selection: nav.toolsPresented, direction: nav.toolsPresented ? .push : .pop) { presented in
            Group {
                if presented {
                    ToolsView(
                        selectedTool: Binding(
                            get: { nav.selectedTool },
                            set: { nav.selectedTool = $0 }
                        ),
                        onClose: { nav.closeTools() },
                        onSelectTool: { nav.selectedTool = $0 }
                    )
                } else {
                    HomeView(
                        activeSection: Binding(
                            get: { nav.activeSection },
                            set: { nav.selectSection($0) }
                        ),
                        openTools: { nav.openTools() }
                    )
                }
            }
            .environment(model)
        }
        .navigationSplitViewColumnWidth(min: 248, ideal: 268, max: 340)
        .frame(minWidth: 248)
    }
}

/// Isolated detail column owning the stable window chrome and `DetailPageHost`.
private struct MacDetailColumn: View {
    @Environment(AppModel.self) private var model
    let nav: MacNavigationState

    var body: some View {
        let drilled = nav.connectionDrill.activity
        let entry = nav.detailChrome.entries[nav.activeSection]
        NavigationStack {
            DetailPageHost(
                page: drilled.map(DetailPage.connectionDetail)
                    ?? nav.selectedTool.map { DetailPage.tool($0.id) }
                    ?? .section(nav.activeSection),
                model: model,
                chrome: nav.detailChrome,
                drill: nav.connectionDrill
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(PageCanvasBackground())
            // Keep the page extending under the 52pt titlebar zone so the
            // detail column's NSScrollPocket liquid glass stays active.
            .ignoresSafeArea(.container, edges: .top)
            .navigationTitle(drilled != nil ? Text("connection.details") : Text(nav.selectedTool?.titleKey ?? nav.activeSection.titleKey))
            .toolbar {
                if let activity = drilled {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            nav.connectionDrill.activity = nil
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .help(Text("common.back"))
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ConnectionDetailCloseButton(activityID: activity.id) {
                            nav.connectionDrill.activity = nil
                        }
                    }
                } else if nav.selectedTool != nil {
                    ToolbarItem(placement: .navigation) {
                        Button {
                            nav.selectedTool = nil
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .help(Text("common.back"))
                    }
                } else {
                    if let toolbar = entry?.toolbar {
                        ToolbarItemGroup(placement: .primaryAction) {
                            toolbar()
                        }
                    }
                    if let secondaryToolbar = entry?.secondaryToolbar {
                        ToolbarGroupSpacer(placement: .primaryAction)
                        ToolbarItemGroup(placement: .primaryAction) {
                            secondaryToolbar()
                        }
                    }
                    if let searchText = entry?.searchText, let prompt = entry?.searchPrompt {
                        ToolbarGroupSpacer(placement: .primaryAction)
                        ToolbarItem(placement: .primaryAction) {
                            ToolbarSearchField(prompt: prompt, text: searchText)
                        }
                    }
                }
            }
        }
        // Monitoring follows the active section on macOS: the drill-in hides
        // the list view, yet updates must keep flowing.
        .task(id: nav.activeSection) {
            model.setConnectionMonitoringEnabled(nav.activeSection == .connection)
        }
    }
}

private struct ConnectionDetailCloseButton: View {
    @Environment(AppModel.self) private var model
    let activityID: String
    let onClosed: () -> Void

    var body: some View {
        Button(role: .destructive) {
            Task {
                if await model.closeConnection(id: activityID) {
                    onClosed()
                }
            }
        } label: {
            Label("common.close", systemImage: "xmark.circle")
        }
        .disabled(model.closingConnectionIDs.contains(activityID))
    }
}

/// Capsule toolbar search field harmonized with macOS 26/27 Liquid Glass chrome.
private struct ToolbarSearchField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String

    private var searchRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            // macOS 26+ ToolbarItem already wraps the field in a Liquid Glass capsule bezel;
            // drawing another capsule background/stroke inside creates double top/bottom lines.
            searchRow
                .padding(.horizontal, 8)
                .frame(width: 210)
        } else {
            searchRow
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 210)
                .background(Color.primary.opacity(0.055), in: Capsule())
                .overlay {
                    Capsule()
                        .stroke(Color.primary.opacity(0.09), lineWidth: 0.75)
                }
        }
    }
}
#endif
