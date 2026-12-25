import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ProfilesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppSetting(\.subscriptionInfoDisplay) private var subscriptionInfoDisplay
#if os(iOS)
    @Environment(\.pushCompactRoute) private var pushCompactRoute
#endif
    @State private var editorPath: [CompactRoute] = []
    @State private var showingImporter = false
#if os(macOS)
    @State private var showingRemoteSheet = false
#endif

    private func openEditor(_ route: CompactRoute) {
#if os(iOS)
        if let pushCompactRoute {
            pushCompactRoute(route)
            return
        }
#endif
        editorPath.append(route)
    }

    var body: some View {
        let profiles = model.snapshot.profiles
        let activeProfileID = model.snapshot.activeProfileID
        let isConnected = model.isConnected
        let profileCount = profiles.count
        let profileIDs = profiles.map(\.id)

        EditorPageHost(path: $editorPath, content: {
            PageScrollContainer(spacing: 14) {
                LazyVStack(spacing: 14) {
                    ForEach(Array(profiles.enumerated()), id: \.element.id) { index, profile in
                        ProfileCard(
                            profile: profile,
                            position: index,
                            profileCount: profileCount,
                            isActive: activeProfileID == profile.id,
                            isConnected: isConnected,
                            subscriptionDisplay: subscriptionInfoDisplay,
                            openEditor: openEditor
                        )
                        .equatable()
                    }
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: profileIDs)
            .overlay {
                if profiles.isEmpty {
                    ContentUnavailableView(
                        LocalizedStringKey("profiles.empty"),
                        systemImage: "doc.badge.plus",
                        description: Text(LocalizedStringKey("profiles.empty.description"))
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .detailPageTitle("navigation.profiles")
            #if os(macOS)
            // Chrome is hoisted to the detail container; per-page .toolbar inside
            // nested hosting controllers collides in the shared window toolbar.
            .background(ChromeProvider(
                section: .profiles,
                toolbar: {
                    AnyView(ProfilesAddButton(showingRemoteSheet: $showingRemoteSheet))
                },
                secondaryToolbar: {
                    AnyView(ProfilesMoreMenu(showingImporter: $showingImporter))
                }
            ))
            #else
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    ProfilesAddButton(openEditor: openEditor)
                }
                ToolbarGroupSpacer(placement: .primaryAction)
                ToolbarItem(placement: .primaryAction) {
                    ProfilesMoreMenu(openEditor: openEditor, showingImporter: $showingImporter)
                }
            }
            #endif
        }, destination: { route in
            Self.editorDestination(
                route,
                model: model,
                push: { editorPath.append($0) },
                pop: { editorPath.removeLast() }
            )
        })
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.text, .data],
            allowsMultipleSelection: false
        ) { result in
            guard case let .success(urls) = result,
                  let url = urls.first else { return }
            let hasAccess = url.startAccessingSecurityScopedResource()
            defer {
                if hasAccess { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let contents = try String(contentsOf: url, encoding: .utf8)
                Task { await model.addLocalProfile(name: url.deletingPathExtension().lastPathComponent, contents: contents) }
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
#if os(macOS)
        .sheet(isPresented: $showingRemoteSheet) {
            RemoteProfileSheet(prefilledURL: nil) { name, url, customUserAgent in
                Task { await model.addRemoteProfile(name: name, url: url, customUserAgent: customUserAgent) }
                showingRemoteSheet = false
            }
        }
#endif
    }

    @MainActor @ViewBuilder
    static func editorDestination(
        _ route: CompactRoute,
        model: AppModel,
        push: @escaping (CompactRoute) -> Void,
        pop: @escaping () -> Void
    ) -> some View {
        switch route {
        case let .remoteProfileAdd(prefilledURL):
            RemoteProfileSheet(profile: nil, prefilledURL: prefilledURL) { name, url, customUserAgent in
                Task { await model.addRemoteProfile(name: name, url: url, customUserAgent: customUserAgent) }
            }
        case let .remoteProfileEdit(profile):
            RemoteProfileSheet(profile: profile) { name, url, customUserAgent in
                Task { await model.updateRemoteProfile(profile, name: name, url: url, customUserAgent: customUserAgent) }
            }
        case let .profileContentEditor(profile):
            ProfileContentEditor(profile: profile)
        case let .profileOverrideEditor(profile):
            ProfileOverrideSheet(profile: profile) { contents, globalOverridesEnabled in
                Task {
                    if globalOverridesEnabled != profile.customOverridesEnabled {
                        await model.setCustomOverridesEnabled(globalOverridesEnabled, for: profile)
                    }
                    if contents != profile.customOverrideYAML {
                        await model.setProfileCustomOverride(contents, for: profile)
                    }
                }
            }
#if os(iOS)
        case .qrCodeScanner:
            QRCodeScannerSheet(
                onCodeScanned: { payload in
                    Self.subscriptionURL(from: payload) != nil
                },
                onAccept: { url in
                    pop()
                    push(.remoteProfileAdd(prefilledURL: url))
                }
            )
#endif
        default:
            EmptyView()
        }
    }

#if os(iOS)
    private static func subscriptionURL(from payload: String) -> URL? {
        let trimmedPayload = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmedPayload),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
    }
#endif
}

private struct ProfilesAddButton: View {
#if os(macOS)
    @Binding var showingRemoteSheet: Bool
#else
    let openEditor: (CompactRoute) -> Void
#endif

    var body: some View {
        Button {
#if os(iOS)
            openEditor(.remoteProfileAdd(prefilledURL: nil))
#else
            showingRemoteSheet = true
#endif
        } label: {
            Label("profiles.networkSource", systemImage: "link.badge.plus")
        }
    }
}

private struct ProfilesMoreMenu: View {
#if os(iOS)
    let openEditor: (CompactRoute) -> Void
#endif
    @Binding var showingImporter: Bool

    var body: some View {
        Menu {
            Button { showingImporter = true } label: {
                Label("profiles.import", systemImage: "doc.badge.plus")
            }
#if os(iOS)
            Button { openEditor(.qrCodeScanner) } label: {
                Label("profiles.import.qr", systemImage: "qrcode.viewfinder")
            }
#endif
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .labelStyle(.titleAndIcon)
        .accessibilityLabel(Text("common.more"))
    }
}

private struct ProfileCard: View, Equatable {
    @Environment(AppModel.self) private var model
    @Environment(\.locale) private var locale
    let profile: Profile
    let position: Int
    let profileCount: Int
    let isActive: Bool
    let isConnected: Bool
    let subscriptionDisplay: SubscriptionInfoDisplay
    let openEditor: (CompactRoute) -> Void
#if os(macOS)
    @State private var showingRemoteEditor = false
    @State private var showingContentEditor = false
    @State private var showingProfileOverrideEditor = false
#endif
    @State private var showingDeleteConfirmation = false
    @State private var isRefreshing = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.profile == rhs.profile
            && lhs.position == rhs.position
            && lhs.profileCount == rhs.profileCount
            && lhs.isActive == rhs.isActive
            && lhs.isConnected == rhs.isConnected
            && lhs.subscriptionDisplay == rhs.subscriptionDisplay
    }

    private var deletionConfirmationTitle: Text {
        let localizedFormat = String(localized: "profiles.delete.confirmationTitle", locale: locale)
        return Text(verbatim: String(format: localizedFormat, locale: locale, arguments: [profile.name]))
    }

    var body: some View {
        cardContent
            .padding(16)
            .contentCard(
                cornerRadius: SurfaceMetrics.sectionCornerRadius,
                tint: .green,
                isSelected: isActive
            )
            .animation(.snappy, value: isActive)
#if os(macOS)
            .sheet(isPresented: $showingRemoteEditor) {
                RemoteProfileSheet(profile: profile) { name, url, customUserAgent in
                    Task { await model.updateRemoteProfile(profile, name: name, url: url, customUserAgent: customUserAgent) }
                    showingRemoteEditor = false
                }
            }
            .sheet(isPresented: $showingContentEditor) {
                ProfileContentEditor(profile: profile)
            }
            .sheet(isPresented: $showingProfileOverrideEditor) {
                ProfileOverrideSheet(profile: profile) { contents, globalOverridesEnabled in
                    Task {
                        if globalOverridesEnabled != profile.customOverridesEnabled {
                            await model.setCustomOverridesEnabled(globalOverridesEnabled, for: profile)
                        }
                        if contents != profile.customOverrideYAML {
                            await model.setProfileCustomOverride(contents, for: profile)
                        }
                    }
                    showingProfileOverrideEditor = false
                }
            }
#endif
        .confirmationDialog(
            deletionConfirmationTitle,
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("common.delete", role: .destructive) {
                Task { await model.deleteProfile(profile) }
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text(LocalizedStringKey("profiles.delete.description"))
        }
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                IconBadge(
                    systemName: profile.source == .remote ? "link" : "doc.text",
                    tint: profile.source == .remote ? .indigo : .orange,
                    size: 42,
                    iconSize: 19,
                    cornerRadius: SurfaceMetrics.concentricRadius(outer: SurfaceMetrics.sectionCornerRadius, inset: 4)
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name)
                        .font(.headline)
                        .lineLimit(1)
                    if profile.source == .local || profile.remoteURL?.host == nil {
                        Text(LocalizedStringKey(profile.source.detailLocalizationKey))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(profile.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)

                if isActive {
                    StatusPill(localizedKey: "profiles.active", tint: .green)
                        .equatable()
                }

                Menu {
                    Button {
#if os(iOS)
                        openEditor(.profileOverrideEditor(profile))
#else
                        showingProfileOverrideEditor = true
#endif
                    } label: {
                        Label("profiles.overrides", systemImage: "curlybraces.square")
                    }

                    if profile.source == .remote {
                        Button {
#if os(iOS)
                            openEditor(.remoteProfileEdit(profile))
#else
                            showingRemoteEditor = true
#endif
                        } label: {
                            Label("profiles.edit", systemImage: "pencil")
                        }
                    }

                    Button {
#if os(iOS)
                        openEditor(.profileContentEditor(profile))
#else
                        showingContentEditor = true
#endif
                    } label: {
                        Label("profiles.editContent", systemImage: "doc.text")
                    }
                    Menu {
                        Button {
                            Task { await model.moveProfile(profile, to: 0) }
                        } label: {
                            Label("profiles.reorderTop", systemImage: "arrow.up.to.line")
                        }
                        .disabled(position == 0)
                        Button {
                            Task { await model.moveProfile(profile, to: position - 1) }
                        } label: {
                            Label("profiles.reorderUp", systemImage: "chevron.up")
                        }
                        .disabled(position == 0)
                        Button {
                            Task { await model.moveProfile(profile, to: position + 1) }
                        } label: {
                            Label("profiles.reorderDown", systemImage: "chevron.down")
                        }
                        .disabled(position >= profileCount - 1)
                        Button {
                            Task { await model.moveProfile(profile, to: profileCount - 1) }
                        } label: {
                            Label("profiles.reorderBottom", systemImage: "arrow.down.to.line")
                        }
                        .disabled(position >= profileCount - 1)
                    } label: {
                        Label("profiles.reorder", systemImage: "arrow.up.arrow.down")
                    }
                    Button(role: .destructive) {
                        showingDeleteConfirmation = true
                    } label: {
                        Label("profiles.delete", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.06), in: Circle())
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.plain)
                .accessibilityLabel(Text("accessibility.profileActions") + Text(verbatim: " \(profile.name)"))
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    StatusPill(
                        localizedKey: profile.source.localizationKey,
                        tint: profile.source == .remote ? .indigo : .orange
                    )
                    .equatable()
                    Spacer(minLength: 4)
                    if profile.updatedAt == .distantPast {
                        Text("profiles.updatedUnknown")
                    } else {
                        Text("profiles.updated") + Text(profile.updatedAt, format: .dateTime.month().day().hour().minute())
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

                // Hidden mode suppresses the expiration row along with the usage row.
                if let subscriptionInfo = profile.subscriptionInfo,
                   subscriptionDisplay != .hidden {
                    Divider().opacity(0.45)

                    HStack(spacing: 7) {
                        Label("common.subscription", systemImage: "chart.pie.fill")
                        Spacer()
                        subscriptionSummary(subscriptionInfo, display: subscriptionDisplay)
                            .font(.caption.monospacedDigit().weight(.medium))
                            .lineLimit(1)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                    if let usageFraction = subscriptionInfo.usageFraction {
                        SubscriptionUsageBar(
                            fraction: subscriptionDisplay == .remaining ? 1 - usageFraction : usageFraction
                        )
                        .equatable()
                    }

                    if let expirationDate = subscriptionInfo.expirationDate {
                        HStack(spacing: 7) {
                            Label("resources.expires", systemImage: "calendar")
                            Spacer()
                            Text(expirationDate, format: .dateTime.year().month().day())
                                .monospacedDigit()
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(12)
            .background(
                Color.primary.opacity(0.035),
                in: RoundedRectangle(
                    cornerRadius: CGFloat(SurfaceMetrics.concentricRadius(outer: SurfaceMetrics.sectionCornerRadius, inset: 4)),
                    style: .continuous
                )
            )

            Divider().opacity(0.45)

            HStack(spacing: 10) {
                if profile.source == .remote {
                    Button {
                        guard !isRefreshing else { return }
                        isRefreshing = true
                        Task {
                            defer { isRefreshing = false }
                            await model.refreshProfile(profile)
                        }
                    } label: {
                        if isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("common.refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .contentActionButton()
                    .disabled(isRefreshing)
                    .accessibilityLabel(Text(LocalizedStringKey(isRefreshing ? "common.loading" : "common.refresh")))
                }

                Spacer()

                Button(LocalizedStringKey(isActive && isConnected ? "status.connected" : "common.connect")) {
                    Task { await model.connect(profile: profile) }
                }
                .contentActionButton(prominent: !isActive || !isConnected)
                .disabled(isActive && isConnected)
            }
        }
    }
}

struct ProfileContentEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let profile: Profile
    @State private var contents = ""
    @State private var originalContents = ""
    @State private var isLoading = true

    var body: some View {
#if os(macOS)
        NavigationStack { editorContent }
            .frame(minWidth: 520, minHeight: 420)
#else
        editorContent
#endif
    }

    @ViewBuilder
    private var editorContent: some View {
        Group {
            if isLoading {
                ProgressView {
                    Text("common.loading") + Text(verbatim: " \(profile.name)")
                }
            } else {
                MultilineCodeEditor(
                    text: $contents,
                    language: .yaml,
                    minHeight: 360,
                    releasesResourcesOnDisappear: true
                )
            }
        }
        .navigationTitle(Text(verbatim: profile.name))
        .toolbar {
#if os(macOS)
            ToolbarItem(placement: .cancellationAction) {
                Button("common.cancel") { dismiss() }
            }
#endif
            ToolbarItem(placement: .confirmationAction) {
                Button("common.save") {
                    Task {
                        if await model.saveProfileContents(contents, for: profile) {
                            dismiss()
                        }
                    }
                }
                .disabled(isLoading || contents == originalContents)
            }
        }
        .task {
            guard let text = await model.profileContents(profile) else {
                isLoading = false
                return
            }
            contents = text
            originalContents = text
            isLoading = false
        }
        .onDisappear {
            contents.removeAll(keepingCapacity: false)
            originalContents.removeAll(keepingCapacity: false)
        }
    }
}

struct ProfileOverrideSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var contents: String
    @State private var globalOverridesEnabled: Bool
    let profile: Profile
    let save: (String, Bool) -> Void

    init(profile: Profile, save: @escaping (String, Bool) -> Void) {
        self.profile = profile
        self.save = save
        _contents = State(initialValue: profile.customOverrideYAML)
        _globalOverridesEnabled = State(initialValue: profile.customOverridesEnabled)
    }

    private var pagePadding: CGFloat {
        horizontalSizeClass == .compact ? 16 : 24
    }

    var body: some View {
#if os(macOS)
        NavigationStack { editorContent }
            .frame(minWidth: 520, minHeight: 500)
#else
        editorContent
#endif
    }

    @ViewBuilder
    private var editorContent: some View {
        PageScrollContainer(maxWidth: 720, spacing: 18) {
            HStack(spacing: 14) {
                IconBadge(systemName: "curlybraces.square", tint: .purple, size: 54, iconSize: 28, cornerRadius: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text("profiles.customOverride.title")
                        .font(.title3.weight(.semibold))
                    Text("profiles.customOverride.description")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            SurfaceSection {
                PreferenceRow(
                    title: Text("profiles.customOverride.enableGlobal"),
                    description: Text("profiles.customOverride.enableGlobal.description")
                ) {
                    Toggle("profiles.customOverride.enableGlobal", isOn: $globalOverridesEnabled)
                        .labelsHidden()
                }
                .surfaceRow()
            }

            SurfaceSection {
                MultilineCodeEditor(
                    text: $contents,
                    language: .yaml,
                    minHeight: 320,
                    releasesResourcesOnDisappear: true
                )
                .padding(12)

                SurfaceDivider()

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text("key!")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.purple)
                        Text("overrides.replaceObject")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    GridRow {
                        Text("+key / key+")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.purple)
                        Text("overrides.arrayItems")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    GridRow {
                        Text("<key>")
                            .font(.caption.monospaced().weight(.semibold))
                            .foregroundStyle(.purple)
                        Text("overrides.escapeKey")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .surfaceRow()
            }
        }
        .navigationTitle(Text(verbatim: profile.name))
        .toolbar {
#if os(macOS)
            ToolbarItem(placement: .cancellationAction) {
                Button("common.cancel") { dismiss() }
            }
#endif
            ToolbarItem(placement: .confirmationAction) {
                Button("common.save") {
                    save(contents, globalOverridesEnabled)
                    dismiss()
                }
            }
        }
        .onDisappear {
            contents.removeAll(keepingCapacity: false)
        }
    }
}

struct RemoteProfileSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var name: String
    @State private var address: String
    @State private var customUserAgent: String
    @FocusState private var focusedField: Field?
    private let profile: Profile?
    let save: (String, URL, String?) -> Void

    init(profile: Profile? = nil, prefilledURL: URL? = nil, save: @escaping (String, URL, String?) -> Void) {
        self.profile = profile
        self.save = save
        _name = State(initialValue: profile?.name ?? "")
        _address = State(initialValue: profile?.remoteURL?.absoluteString ?? prefilledURL?.absoluteString ?? "")
        _customUserAgent = State(initialValue: profile?.customUserAgent ?? "")
    }

    private enum Field {
        case name
        case address
        case customUserAgent
    }

    private var subscriptionURL: URL? {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else {
            return nil
        }
        return url
    }

    private var pagePadding: CGFloat {
        horizontalSizeClass == .compact ? 16 : 24
    }

    private var isEditing: Bool { profile != nil }

    var body: some View {
#if os(macOS)
        NavigationStack { editorContent }
            .frame(minWidth: 460, minHeight: 430)
#else
        editorContent
#endif
    }

    @ViewBuilder
    private var editorContent: some View {
        PageScrollContainer(maxWidth: 640, spacing: 18) {
            HStack(spacing: 14) {
                IconBadge(systemName: "link.badge.plus", tint: .indigo, size: 54, iconSize: 26, cornerRadius: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(isEditing ? "profiles.editOnline" : "profiles.addOnline"))
                        .font(.title3.weight(.semibold))
                    Text(LocalizedStringKey(isEditing ? "profiles.editOnline.description" : "profiles.addOnline.description"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            SurfaceSection {
                VStack(alignment: .leading, spacing: 8) {
                    Label("profiles.subscriptionURL", systemImage: "link")
                        .font(.subheadline.weight(.semibold))
                    TextField(text: $address, prompt: Text(verbatim: SharedText.subscriptionURLPlaceholder)) {
                        Text(verbatim: SharedText.subscriptionURLPlaceholder)
                    }
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .address)
                #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                #endif
                    if let subscriptionURL {
                        Label(subscriptionURL.host ?? subscriptionURL.absoluteString, systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    } else {
                        Label("profiles.subscriptionURL.invalid", systemImage: "info.circle")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .surfaceRow()

                SurfaceDivider()

                VStack(alignment: .leading, spacing: 8) {
                    Label("profiles.name", systemImage: "text.cursor")
                        .font(.subheadline.weight(.semibold))
                    TextField("profiles.name.placeholder", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .name)
                    Text("profiles.name.description")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .surfaceRow()

                SurfaceDivider()

                VStack(alignment: .leading, spacing: 8) {
                    Label("profiles.userAgent", systemImage: "network")
                        .font(.subheadline.weight(.semibold))
                    TextField(
                        "profiles.userAgent",
                        text: $customUserAgent,
                        prompt: Text("profiles.userAgent.placeholder") + Text(verbatim: " \(MihomoCoreVersion.userAgent)")
                    )
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .customUserAgent)
                    (Text(LocalizedStringKey(isEditing ? "profiles.userAgent.editDescription" : "profiles.userAgent.addDescription"))
                        + Text(verbatim: " \(MihomoCoreVersion.userAgent)."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .surfaceRow()
            }
        }
        .navigationTitle(Text(LocalizedStringKey(isEditing ? "profiles.editOnline" : "profiles.online")))
        .toolbar {
#if os(macOS)
            ToolbarItem(placement: .cancellationAction) {
                Button("common.cancel") { dismiss() }
            }
#endif
            ToolbarItem(placement: .confirmationAction) {
                Button(LocalizedStringKey(isEditing ? "profiles.saveChanges" : "profiles.add")) {
                    guard let subscriptionURL else { return }
                    let profileName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let userAgent = customUserAgent.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(
                        profileName.isEmpty ? subscriptionURL.host ?? "Online Profile" : profileName,
                        subscriptionURL,
                        userAgent.isEmpty ? nil : userAgent
                    )
                    dismiss()
                }
                .disabled(subscriptionURL == nil)
            }
        }
        .onAppear { focusedField = .address }
    }
}
