import SwiftUI

enum HomeSection: String, CaseIterable, Hashable, Identifiable {
    case connection
    case profiles
    case proxies
    case overrides
    case externalResources
    case logs
    case tools
    case preference
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .externalResources: "Resources"
        case .preference: "Preferences"
        case .about: "About"
        default: rawValue.capitalized
        }
    }

    var titleKey: LocalizedStringKey {
        switch self {
        case .connection: "navigation.connections"
        case .profiles: "navigation.profiles"
        case .proxies: "navigation.proxies"
        case .overrides: "navigation.overrides"
        case .externalResources: "navigation.resources"
        case .logs: "navigation.logs"
        case .tools: "navigation.tools"
        case .preference: "navigation.preferences"
        case .about: "navigation.about"
        }
    }

    var icon: String {
        switch self {
        case .connection: "network"
        case .profiles: "doc.on.doc"
        case .proxies: "point.3.connected.trianglepath.dotted"
        case .overrides: "slider.horizontal.3"
        case .externalResources: "externaldrive.connected.to.line.below"
        case .logs: "doc.text.magnifyingglass"
        case .tools: "wrench.and.screwdriver"
        case .preference: "gearshape"
        case .about: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .connection: .cyan
        case .profiles: .indigo
        case .proxies: .orange
        case .overrides: .mint
        case .externalResources: .purple
        case .logs: .teal
        case .tools: .pink
        case .preference: .gray
        case .about: .blue
        }
    }

    var selectionTint: Color {
        switch self {
        case .preference: .accentColor
        default: tint
        }
    }
}

/// Routes pushed onto the app's typed navigation stacks: the compact layout's
/// outer stack, and the iPad sidebar column's own stack (the tools drill-in).
/// One typed path + one `navigationDestination(for:)` per stack — mixing in
/// `navigationDestination(item:)` or plain links inside a path-based stack
/// desyncs pop state (`item:` outright crashes SwiftUI with
/// AnyNavigationPath.comparisonTypeMismatch).
enum CompactRoute: Hashable {
    case section(HomeSection)
    case connection(MihomoConnectionActivity)
    /// A tool sub-page, by Tool.id (Tool itself is not Hashable —
    /// LocalizedStringKey isn't).
    case tool(String)
    case externalResourceEditor(ExternalResource)
    case packetTunnelEditor(PacketTunnelTextField)
    case remoteProfileAdd(prefilledURL: URL?)
    case remoteProfileEdit(Profile)
    case profileContentEditor(Profile)
    case profileOverrideEditor(Profile)
    case qrCodeScanner
}
#if os(iOS)

/// Injected above a typed navigation stack: pushes a route onto it. Set by the
/// compact tab layout (outer stack) and by the iPad sidebar column (its own
/// stack); nil elsewhere, where plain NavigationLinks / nested stacks handle
/// navigation.
private struct PushCompactRouteKey: EnvironmentKey {
    static let defaultValue: ((CompactRoute) -> Void)? = nil
}

extension EnvironmentValues {
    var pushCompactRoute: ((CompactRoute) -> Void)? {
        get { self[PushCompactRouteKey.self] }
        set { self[PushCompactRouteKey.self] = newValue }
    }
}
/// Set by the compact tab layout at the root. Views must NOT infer the layout
/// from their own horizontalSizeClass: a split view's sidebar column reports
/// compact even on wide screens (iPad).
private struct CompactTabLayoutKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var compactTabLayout: Bool {
        get { self[CompactTabLayoutKey.self] }
        set { self[CompactTabLayoutKey.self] = newValue }
    }
}
#endif

struct HomeView: View {
    #if os(iOS)
    @Environment(\.pushCompactRoute) private var pushCompactRoute
    @Environment(\.compactTabLayout) private var compactTabLayout
    // Regular width (iPad) mirrors macOS: section taps drive the detail
    // column's selection, and tools drills into the sidebar column's own
    // stack. Both are nil in the compact tab layout, where everything pushes
    // onto the outer stack instead.
    let activeSection: Binding<HomeSection>?
    let openTools: (() -> Void)?

    init(activeSection: Binding<HomeSection>? = nil, openTools: (() -> Void)? = nil) {
        self.activeSection = activeSection
        self.openTools = openTools
    }
    #endif
    #if os(macOS)
    // macOS navigates by driving the detail column's selection: pushing links
    // inside the sidebar column would tear down this whole grid on every switch.
    @Binding var activeSection: HomeSection
    // Tools is the exception: it drills into the sidebar column itself (the
    // grid is replaced by the tools list), leaving the detail column alone.
    let openTools: () -> Void

    init(activeSection: Binding<HomeSection>, openTools: @escaping () -> Void) {
        _activeSection = activeSection
        self.openTools = openTools
    }
    #endif

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedSection: HomeSection? {
        #if os(macOS)
        activeSection
        #else
        activeSection?.wrappedValue
        #endif
    }

    var body: some View {
        #if os(iOS)
        if compactHome {
            compactHomeContent
        } else {
            sidebarContent
        }
        #else
        sidebarContent
        #endif
    }

    private var sidebarContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                #if os(macOS)
                Text("Swihomo")
                    .font(.title2.bold())
                    .padding(.horizontal, 8)
                    .padding(.top, 2)
                #endif

                SidebarConnectionCard {
                    navigate(to: .profiles)
                }

                VStack(alignment: .leading, spacing: 10) {
                    sidebarGroup([.connection, .proxies, .profiles])
                    sidebarDivider
                    sidebarGroup([.overrides, .externalResources, .logs, .tools])
                    sidebarDivider
                    sidebarGroup([.preference, .about])
                }
                .backgroundPreferenceValue(SidebarRowBoundsKey<HomeSection>.self) { anchors in
                    GeometryReader { proxy in
                        if let selectedSection, let anchor = anchors[selectedSection] {
                            let rect = proxy[anchor]
                            SidebarSelectionPill(tint: selectedSection.selectionTint)
                                .frame(width: rect.width, height: rect.height)
                                .offset(x: rect.minX, y: rect.minY)
                        }
                    }
                    .allowsHitTesting(false)
                    .animation(
                        reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.80),
                        value: selectedSection
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            // macOS scroll indicators overlay rows; reserve their lane.
            #if os(macOS)
            .padding(.trailing, 4)
            #endif
        }
        .uniformTopScrollEdge()
        #if os(macOS)
        .navigationTitle(Text(LocalizedStringKey("navigation.home")))
        #else
        .navigationTitle("Swihomo")
        #endif
    }

    private func sidebarGroup(_ sections: [HomeSection]) -> some View {
        VStack(spacing: 2) {
            ForEach(sections) { section in
                SidebarNavRow(
                    section: section,
                    isSelected: selectedSection == section,
                    action: { navigate(to: section) }
                )
            }
        }
    }

    private var sidebarDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
            .padding(.horizontal, 10)
    }

    #if os(iOS)
    private var compactHomeContent: some View {
        PageScrollContainer(spacing: 16) {
            CompactConnectionHeroCard {
                navigate(to: .profiles)
            }

            compactSectionGroup([.connection, .profiles])
            compactSectionGroup([.overrides, .externalResources, .logs, .tools])
        }
        .navigationTitle("Swihomo")
    }

    private func compactSectionGroup(_ sections: [HomeSection]) -> some View {
        SurfaceSection {
            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                if index > 0 {
                    SurfaceDivider(leadingInset: 62)
                }
                CompactNavRow(section: section) {
                    navigate(to: section)
                }
            }
        }
    }
    #endif

    /// iPhone compact layout (iOS 18+) uses bottom tabs: proxies becomes a tab,
    /// connections a banner row, and preferences/about leave the home screen.
    private var compactHome: Bool {
        #if os(iOS)
        // The root layout decides: this view's own size class is compact inside
        // a split view's sidebar even on wide screens.
        return compactTabLayout
        #else
        false
        #endif
    }

    private func navigate(to section: HomeSection) {
        #if os(macOS)
        if section == .tools {
            openTools()
        } else {
            activeSection = section
        }
        #else
        if section == .tools, let openTools {
            // iPad: drills into the sidebar column itself (mirrors macOS).
            openTools()
        } else if let activeSection {
            // iPad: drive the detail column's selection.
            activeSection.wrappedValue = section
        } else if let pushCompactRoute {
            // Compact tab layout: push onto the outer stack covering the TabView.
            pushCompactRoute(.section(section))
        }
        #endif
    }
}

/// Clean neutral sidebar connection switch card (no glass-on-glass, no green glow).
private struct SidebarConnectionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @State private var isHovered = false
    #endif
    @State private var shieldBounceTrigger = 0
    let openProfiles: () -> Void

    private var isConnected: Bool { model.isConnected }
    private var activeProfile: Profile? { model.snapshot.activeProfile }

    private var connectionBinding: Binding<Bool> {
        Binding(
            get: { model.isConnected },
            set: { on in
                if on {
                    guard let profile = model.snapshot.activeProfile else { return }
                    Task { await model.connect(profile: profile) }
                } else {
                    model.disconnect()
                }
            }
        )
    }

    private var connectionToggleDisabled: Bool {
        activeProfile == nil
            || model.tunnelStatus == .connecting
            || model.tunnelStatus == .disconnecting
            || model.tunnelStatus == .reasserting
    }

    private var hovered: Bool {
        #if os(macOS)
        isHovered
        #else
        false
        #endif
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let fillColor = colorScheme == .dark
            ? Color.white.opacity(hovered ? 0.115 : 0.08)
            : Color.white.opacity(hovered ? 0.92 : 0.78)
        let strokeColor = colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.11)

        Button(action: openProfiles) {
            HStack(spacing: 10) {
                Image(systemName: isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 16, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(isConnected ? .green : .secondary)
                    .frame(width: 34, height: 34)
                    .background(
                        isConnected ? Color.green.opacity(0.14) : Color.primary.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: shieldBounceTrigger)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(model.connectionStatusLocalizationKey))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(activeProfile?.name ?? String(localized: "home.chooseProfile"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }
            .padding(.leading, 12)
            .padding(.vertical, 10)
            .padding(.trailing, 56)
            .contentShape(shape)
            .background {
                shape
                    .fill(fillColor)
                    .shadow(
                        color: colorScheme == .light ? Color.black.opacity(0.055) : .clear,
                        radius: 8,
                        x: 0,
                        y: 2
                    )
            }
            .overlay {
                shape.strokeBorder(strokeColor, lineWidth: 0.85)
            }
        }
        .buttonStyle(InteractivePressButtonStyle(pressedScale: 0.985))
        .onChange(of: isConnected) { _, _ in
            if !reduceMotion {
                shieldBounceTrigger += 1
            }
        }
        #if os(macOS)
        .onHover { isHovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
        #endif
        .overlay(alignment: .trailing) {
            Toggle("common.connect", isOn: connectionBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                #if os(macOS)
                .controlSize(.small)
                #endif
                .disabled(connectionToggleDisabled)
                .padding(.trailing, 12)
        }
        .animation(reduceMotion ? nil : .snappy, value: isConnected)
    }
}

/// Sleek Apple Tahoe single-column sidebar navigation row with sliding tinted gradient pill and icon motion.
private struct SidebarNavRow: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @State private var isHovered = false
    #endif
    @State private var iconBounceTrigger = 0
    let section: HomeSection
    let isSelected: Bool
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

    private var selectionTint: Color {
        section.selectionTint
    }

    private var badgeActiveFill: LinearGradient {
        LinearGradient(
            colors: [selectionTint.opacity(0.90), selectionTint],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var helpKey: String {
        switch section {
        case .connection: "home.connectionsHint"
        case .profiles: "home.profilesSubtitle"
        case .proxies: "home.proxies.connectedSubtitle"
        case .overrides: "home.overridesSubtitle"
        case .externalResources: "home.resources.connectedSubtitle"
        case .logs: "home.logsSubtitle"
        case .tools: "home.toolsSubtitle"
        case .preference: "home.preferencesSubtitle"
        case .about: "home.aboutSubtitle"
        }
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
                Image(systemName: section.icon)
                    .font(.system(size: iconSize, weight: .semibold))
                    .foregroundStyle(isSelected ? Color.white : section.tint)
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
                                    color: selectionTint.opacity(colorScheme == .dark ? 0.38 : 0.26),
                                    radius: 5,
                                    x: 0,
                                    y: 2
                                )
                        } else {
                            badgeShape.fill(section.tint.opacity(colorScheme == .dark ? 0.22 : 0.14))
                        }
                    }
                    .scaleEffect(hovered && !isSelected && !reduceMotion ? 1.08 : 1.0)
                    .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: isSelected)
                    .animation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.72), value: hovered)
                    .accessibilityHidden(true)

                Text(section.titleKey)
                    .font(.subheadline.weight(isSelected ? .semibold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                SidebarSectionTrailing(section: section, isSelected: isSelected, isHovered: hovered)
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .contentShape(rowShape)
            .background {
                rowShape
                    .fill(hovered && !isSelected ? Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.055) : Color.clear)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
            }
        }
        .buttonStyle(InteractivePressButtonStyle(pressedScale: 0.98))
        .anchorPreference(key: SidebarRowBoundsKey<HomeSection>.self, value: .bounds) { [section: $0] }
        .onChange(of: isSelected) { _, selected in
            if selected && !reduceMotion {
                iconBounceTrigger += 1
            }
        }
        #if os(macOS)
        .onHover { isHovered = $0 }
        .help(LocalizedStringKey(helpKey))
        #endif
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityHint(LocalizedStringKey(helpKey))
    }
}

/// Narrow observable leaf for sidebar trailing counts/labels so live traffic or
/// log updates never re-render the row icon, title, or hover state.
private struct SidebarSectionTrailing: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let section: HomeSection
    let isSelected: Bool
    let isHovered: Bool

    private static let shortVersion: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }()

    var body: some View {
        switch section {
        case .connection:
            if model.isConnected, !model.connectionActivities.isEmpty {
                pill(Text(verbatim: "\(model.connectionActivities.count)"))
            }
        case .proxies:
            if model.isConnected, !model.proxyGroups.isEmpty {
                pill(Text(verbatim: "\(model.proxyGroups.count)"))
            }
        case .profiles:
            if !model.snapshot.profiles.isEmpty {
                pill(Text(verbatim: "\(model.snapshot.profiles.count)"))
            }
        case .overrides:
            pill(Text(LocalizedStringKey(model.snapshot.overrides.mode.localizationKey)))
        case .externalResources:
            if !model.externalResources.isEmpty {
                pill(Text(verbatim: "\(model.externalResources.count)"))
            }
        case .logs:
            if model.logCount > 0 {
                pill(Text(verbatim: "\(model.logCount)"))
            }
        case .tools:
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(isSelected ? AnyShapeStyle(section.selectionTint) : AnyShapeStyle(.tertiary))
                .offset(x: isHovered && !reduceMotion ? 2 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
        case .preference:
            EmptyView()
        case .about:
            Text(verbatim: Self.shortVersion)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func pill(_ text: Text) -> some View {
        text
            .font(.caption2.monospacedDigit().weight(isSelected ? .semibold : .medium))
            .foregroundStyle(isSelected ? AnyShapeStyle(section.selectionTint) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                isSelected
                    ? section.selectionTint.opacity(colorScheme == .dark ? 0.24 : 0.15)
                    : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
                in: Capsule()
            )
    }
}

#if os(iOS)
/// Compact iPhone Home connection hero card (neutral elevated content card, no green card glow).
private struct CompactConnectionHeroCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shieldBounceTrigger = 0
    let openProfiles: () -> Void

    private var isConnected: Bool { model.isConnected }
    private var activeProfile: Profile? { model.snapshot.activeProfile }

    private var connectionBinding: Binding<Bool> {
        Binding(
            get: { model.isConnected },
            set: { on in
                if on {
                    guard let profile = model.snapshot.activeProfile else { return }
                    Task { await model.connect(profile: profile) }
                } else {
                    model.disconnect()
                }
            }
        )
    }

    private var connectionToggleDisabled: Bool {
        activeProfile == nil
            || model.tunnelStatus == .connecting
            || model.tunnelStatus == .disconnecting
            || model.tunnelStatus == .reasserting
    }

    private var badgeShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
    }

    private var activeBadgeFill: LinearGradient {
        LinearGradient(
            colors: [Color.green.opacity(0.90), Color.green],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var body: some View {
        Button(action: openProfiles) {
            HStack(spacing: 14) {
                Image(systemName: isConnected ? "checkmark.shield.fill" : "shield.lefthalf.filled")
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(isConnected ? Color.white : .secondary)
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: shieldBounceTrigger)
                    .frame(width: 46, height: 46)
                    .background {
                        if isConnected {
                            badgeShape
                                .fill(activeBadgeFill)
                                .overlay {
                                    badgeShape.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
                                }
                                .shadow(color: Color.green.opacity(0.28), radius: 6, x: 0, y: 2)
                        } else {
                            badgeShape.fill(Color.primary.opacity(0.08))
                        }
                    }

                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(model.connectionStatusLocalizationKey))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(activeProfile?.name ?? String(localized: "home.chooseProfile"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }
            .padding(.leading, 16)
            .padding(.vertical, 14)
            .padding(.trailing, 66)
            .contentShape(RoundedRectangle(cornerRadius: CGFloat(SurfaceMetrics.panelCornerRadius), style: .continuous))
            .contentCard(cornerRadius: SurfaceMetrics.panelCornerRadius)
        }
        .buttonStyle(InteractivePressButtonStyle(pressedScale: 0.985))
        .onChange(of: isConnected) { _, _ in
            if !reduceMotion {
                shieldBounceTrigger += 1
            }
        }
        .overlay(alignment: .trailing) {
            Toggle("common.connect", isOn: connectionBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(connectionToggleDisabled)
                .padding(.trailing, 16)
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.82), value: isConnected)
    }
}

private struct CompactNavRow: View {
    let section: HomeSection
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconBadge(
                    systemName: section.icon,
                    tint: section.tint,
                    size: 34,
                    iconSize: section == .tools ? 15 : 16,
                    cornerRadius: 10
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(section.titleKey)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    CompactSectionSubtitle(section: section)
                }

                Spacer(minLength: 8)

                CompactSectionTrailing(section: section)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .surfaceRow()
            .contentShape(Rectangle())
        }
        .buttonStyle(SurfaceRowButtonStyle())
    }
}

/// Narrow observable subtitle leaf for compact Home rows.
private struct CompactSectionSubtitle: View {
    @Environment(AppModel.self) private var model
    let section: HomeSection

    var body: some View {
        subtitleText
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private var subtitleText: Text {
        switch section {
        case .connection:
            Text("home.connectionsHint")
        case .profiles:
            if let activeName = model.snapshot.activeProfile?.name {
                Text(activeName)
            } else {
                Text("home.profilesSubtitle")
            }
        case .overrides:
            Text("home.overridesSubtitle")
        case .externalResources:
            Text(LocalizedStringKey(model.isConnected ? "home.resources.connectedSubtitle" : "home.resources.disconnectedSubtitle"))
        case .logs:
            Text("home.logsSubtitle")
        case .tools:
            Text("home.toolsSubtitle")
        default:
            Text(verbatim: "")
        }
    }
}

/// Narrow observable trailing pill for compact Home rows so live updates only redraw one badge.
private struct CompactSectionTrailing: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var colorScheme
    let section: HomeSection

    var body: some View {
        switch section {
        case .connection:
            if model.isConnected, !model.connectionActivities.isEmpty {
                StatusPill(verbatim: "\(model.connectionActivities.count)", tint: section.tint)
                    .equatable()
            }
        case .profiles:
            if !model.snapshot.profiles.isEmpty {
                mutedPill("\(model.snapshot.profiles.count)")
            }
        case .overrides:
            StatusPill(localizedKey: model.snapshot.overrides.mode.localizationKey, tint: section.tint)
                .equatable()
        case .externalResources:
            if !model.externalResources.isEmpty {
                mutedPill("\(model.externalResources.count)")
            }
        case .logs:
            if model.logCount > 0 {
                mutedPill("\(model.logCount)")
            }
        case .tools:
            mutedPill("\(Tool.placeholderTools.count)")
        default:
            EmptyView()
        }
    }

    private func mutedPill(_ value: String) -> some View {
        Text(verbatim: value)
            .font(.caption2.monospacedDigit().weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2)
            .background(
                Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
                in: Capsule()
            )
    }
}
#endif

struct FeatureDetailView: View {
    let section: HomeSection
    #if os(iOS)
    @Environment(\.pushCompactRoute) private var pushCompactRoute
    #endif

    var body: some View {
        Group {
            switch section {
            case .connection:
                #if os(iOS)
                if pushCompactRoute != nil {
                    // Compact tab layout: the outer stack is live here, and a
                    // nested NavigationStack inside pushed content never becomes
                    // a real stack — drill-ins replace the page outright (no push
                    // animation, back pops straight past this page). Register the
                    // connection detail on the outer stack instead.
                    DashboardView()
                        .detailPageTitle("navigation.connections")
                } else {
                    NavigationStack {
                        DashboardView()
                            .detailPageTitle("navigation.connections")
                    }
                }
                #else
                NavigationStack {
                    DashboardView()
                        .detailPageTitle("navigation.connections")
                }
                #endif
            case .profiles:
                ProfilesView()
            case .proxies:
                ProxiesView()
            case .overrides:
                OverridesView()
            case .externalResources:
                ExternalResourcesView()
            case .logs:
                LogsView()
            case .tools:
                ToolsView()
            case .preference:
                PreferencesView()
            case .about:
                AboutView()
            }
        }
    }
}
