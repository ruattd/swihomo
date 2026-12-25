import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct ExternalResourcesView: View {
    @Environment(AppModel.self) private var model
    @AppSetting(\.subscriptionInfoDisplay) private var subscriptionInfoDisplay
#if os(macOS)
    @State private var editingResource: ExternalResource?
#endif
    @State private var editorPath: [CompactRoute] = []
#if os(iOS)
    @Environment(\.pushCompactRoute) private var pushCompactRoute
#endif
    @State private var importedResource: ExternalResource?
    @State private var showingImporter = false

    var body: some View {
        let groups = model.externalResourcesByKind
        let updatingIDs = model.updatingExternalResourceIDs
        let isConnected = model.isConnected

        EditorPageHost(path: $editorPath) {
            PageScrollContainer(spacing: 18) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("resources.description")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentCard(cornerRadius: SurfaceMetrics.boxCornerRadius)

                // Group by kind from precomputed buckets (zero filtering in body).
                ForEach(groups, id: \.kind) { group in
                    SurfaceSection {
                        HStack(spacing: 8) {
                            SectionHeaderLabel(
                                LocalizedStringKey(group.kind.localizationKey),
                                systemImage: Self.sectionIcon(for: group.kind),
                                tint: Self.sectionTint(for: group.kind)
                            )
                            Spacer()
                            StatusPill(verbatim: "\(group.resources.count)", tint: .secondary)
                                .equatable()
                        }
                    } content: {
                        ForEach(Array(group.resources.enumerated()), id: \.element.id) { index, resource in
                            if index > 0 {
                                SurfaceDivider()
                            }
                            ExternalResourceCard(
                                resource: resource,
                                isUpdating: updatingIDs.contains(resource.id),
                                isConnected: isConnected,
                                subscriptionDisplay: subscriptionInfoDisplay,
                                edit: {
#if os(iOS)
                                    openEditor(.externalResourceEditor(resource))
#else
                                    editingResource = resource
#endif
                                },
                                replace: {
                                    importedResource = resource
                                    showingImporter = true
                                }
                            )
                            .equatable()
                        }
                    }
                }
            }
            .overlay {
                if groups.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text(LocalizedStringKey(isConnected ? "resources.empty" : "resources.connectToView"))
                        } icon: {
                            Image(systemName: "externaldrive.connected.to.line.below")
                                .frame(height: 40)
                        }
                    } description: {
                        Text(LocalizedStringKey(isConnected ? "resources.empty.description" : "resources.connectToView.description"))
                    }
                }
            }
            .detailPageTitle("navigation.resources")
            .task { await model.reloadExternalResources() }
#if os(macOS)
            .sheet(item: $editingResource) { resource in
                ExternalResourceEditor(resource: resource)
            }
#endif
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.text, .data],
                allowsMultipleSelection: false
            ) { result in
                defer { importedResource = nil }
                guard case let .success(urls) = result,
                      let url = urls.first,
                      let resource = importedResource else { return }
                let hasAccess = url.startAccessingSecurityScopedResource()
                defer {
                    if hasAccess { url.stopAccessingSecurityScopedResource() }
                }
                do {
                    let contents = try Data(contentsOf: url)
                    Task { _ = await model.saveExternalResource(resource, contents: contents) }
                } catch {
                    model.errorMessage = error.localizedDescription
                }
            }
        } destination: { route in
            Self.editorDestination(
                route,
                model: model,
                push: { editorPath.append($0) },
                pop: { editorPath.removeLast() }
            )
        }
    }

    @MainActor @ViewBuilder
    static func editorDestination(
        _ route: CompactRoute,
        model: AppModel,
        push: @escaping (CompactRoute) -> Void,
        pop: @escaping () -> Void
    ) -> some View {
        switch route {
        case let .externalResourceEditor(resource):
            ExternalResourceEditor(resource: resource)
        default:
            EmptyView()
        }
    }

    private func openEditor(_ route: CompactRoute) {
#if os(iOS)
        if let pushCompactRoute {
            pushCompactRoute(route)
            return
        }
#endif
        editorPath.append(route)
    }
}


private extension ExternalResourcesView {
    static func sectionIcon(for kind: ExternalResourceKind) -> String {
        switch kind {
        case .proxyProvider: "point.3.connected.trianglepath.dotted"
        case .ruleProvider: "list.bullet.rectangle"
        case .geoData: "globe.americas.fill"
        }
    }

    static func sectionTint(for kind: ExternalResourceKind) -> Color {
        switch kind {
        case .proxyProvider: .orange
        case .ruleProvider: .purple
        case .geoData: .teal
        }
    }
}

private struct ExternalResourceCard: View, Equatable {
    @Environment(AppModel.self) private var model
    let resource: ExternalResource
    let isUpdating: Bool
    let isConnected: Bool
    let subscriptionDisplay: SubscriptionInfoDisplay
    let edit: () -> Void
    let replace: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.resource == rhs.resource
            && lhs.isUpdating == rhs.isUpdating
            && lhs.isConnected == rhs.isConnected
            && lhs.subscriptionDisplay == rhs.subscriptionDisplay
    }

    private var tint: Color {
        switch resource.kind {
        case .proxyProvider: .orange
        case .ruleProvider: .purple
        case .geoData: .teal
        }
    }
    private var icon: String {
        switch resource.kind {
        case .proxyProvider: "point.3.connected.trianglepath.dotted"
        case .ruleProvider: "list.bullet.rectangle"
        case .geoData: "globe.americas.fill"
        }
    }
    private var subscriptionInfo: MihomoSubscriptionInfo? { resource.kind == .proxyProvider ? resource.subscriptionInfo : nil }

    var body: some View {
        cardContent
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    IconBadge(
                        systemName: icon,
                        tint: tint,
                        size: 40,
                        iconSize: 18,
                        cornerRadius: SurfaceMetrics.concentricRadius(outer: SurfaceMetrics.sectionCornerRadius, inset: 4)
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text(resource.name)
                            .font(.headline)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            metadataChip(resource.providerType.uppercased())
                            if let behavior = resource.behavior, !behavior.isEmpty {
                                metadataChip(behavior.uppercased())
                            }
                            if let format = resource.format, !format.isEmpty {
                                metadataChip(format.uppercased())
                            }
                        }
                    }
                    Spacer()
                    StatusPill(
                        localizedKey: resource.isPresent ? "resources.ready" : "resources.missing",
                        tint: resource.isPresent ? .green : .orange
                    )
                    .equatable()
                }

                VStack(alignment: .leading, spacing: 6) {
                    if resource.kind == .geoData {
                        Label(
                            LocalizedStringKey(resource.isPresent ? "resources.cached" : "resources.notCached"),
                            systemImage: resource.isPresent ? "internaldrive.fill" : "exclamationmark.triangle"
                        )
                    }

                    HStack(spacing: 8) {
                        Label("resources.lastUpdated", systemImage: "clock")
                        Spacer()
                        if let updatedAt = resource.updatedAt {
                            Text(updatedAt, format: .dateTime.year().month().day().hour().minute())
                        } else {
                            Text("common.unavailable")
                        }
                    }

                    // Hidden mode suppresses the expiration row along with the usage row.
                    if resource.kind != .geoData, let subscriptionInfo, subscriptionDisplay != .hidden {
                        HStack(spacing: 8) {
                            Label("common.subscription", systemImage: "chart.pie.fill")
                            Spacer()
                            subscriptionSummary(subscriptionInfo, display: subscriptionDisplay)
                                .lineLimit(1)
                        }
                        if let usageFraction = subscriptionInfo.usageFraction {
                            SubscriptionUsageBar(
                                fraction: subscriptionDisplay == .remaining ? 1 - usageFraction : usageFraction
                            )
                            .equatable()
                        }
                        if let expirationDate = subscriptionInfo.expirationDate {
                            HStack(spacing: 8) {
                                Label("resources.expires", systemImage: "calendar")
                                Spacer()
                                Text(expirationDate, format: .dateTime.year().month().day())
                            }
                        }
                    } else if resource.kind != .geoData, let ruleCount = resource.ruleCount {
                        HStack(spacing: 8) {
                            Label("resources.rules", systemImage: "list.number")
                            Spacer()
                            Text("\(ruleCount) ") + Text("resources.ruleCountSuffix")
                        }
                    }
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)

                HStack {
                    Button {
                        Task { await model.updateExternalResource(resource) }
                    } label: {
                        if isUpdating {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            // Explicit HStack: Label's icon spacing is too wide here, and on iOS
                            // Label's glyph drops out inside borderedProminent buttons.
                            HStack(spacing: 4) {
                                Image(systemName: "arrow.down.circle")
                                Text("common.update")
                            }
                        }
                    }
                    .contentActionButton(prominent: true)
                    .controlSize(.small)
                    .disabled(!isConnected || isUpdating)

                    if resource.kind != .geoData {
                        Button("common.edit", action: edit)
                            .contentActionButton()
                            .controlSize(.small)
                            .disabled(!resource.isPresent || isUpdating)
                    }
                    Button("common.replace", action: replace)
                        .contentActionButton()
                        .controlSize(.small)
                        .disabled(isUpdating)
                }
        }
    }

    private func metadataChip(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

struct ExternalResourceEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let resource: ExternalResource
    @State private var contents = ""
    @State private var originalContents = ""
    @State private var isLoading = true
    @State private var isText = true

    var body: some View {
#if os(macOS)
        NavigationStack {
            content
        }
        .frame(minWidth: 520, minHeight: 420)
#else
        content
#endif
    }

    @ViewBuilder
    private var content: some View {
        Group {
            if isLoading {
                ProgressView {
                    Text("common.loading") + Text(verbatim: " \(resource.name)")
                }
            } else if !isText {
                ContentUnavailableView(
                    LocalizedStringKey("resources.unsupportedEncoding"),
                    systemImage: "doc.questionmark",
                    description: Text(LocalizedStringKey("resources.unsupportedEncoding.description"))
                )
            } else {
                MultilineCodeEditor(
                    text: $contents,
                    language: .yaml,
                    minHeight: 360,
                    releasesResourcesOnDisappear: true
                )
            }
        }
        .navigationTitle(Text(verbatim: resource.name))
        .uniformTopScrollEdge()
        .toolbar {
#if os(macOS)
            ToolbarItem(placement: .cancellationAction) {
                Button("common.cancel") { dismiss() }
            }
#endif
            ToolbarItem(placement: .confirmationAction) {
                Button("common.save") {
                    Task {
                        if await model.saveExternalResource(resource, contents: Data(contents.utf8)) {
                            dismiss()
                        }
                    }
                }
                .disabled(isLoading || !isText || contents == originalContents)
            }
        }
        .task {
            guard let data = await model.externalResourceContents(resource) else {
                isLoading = false
                return
            }
            guard let text = String(data: data, encoding: .utf8) else {
                isText = false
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
