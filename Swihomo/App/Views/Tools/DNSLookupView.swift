import SwiftUI

private enum DNSResolverMode: String, CaseIterable, Identifiable {
    case mihomoCore
    case doh
    case system

    var id: Self { self }

    var localizationKey: String {
        switch self {
        case .mihomoCore: "dns.resolver.core"
        case .doh: "dns.resolver.doh"
        case .system: "dns.resolver.system"
        }
    }
}

struct DNSLookupView: View {
    @Environment(AppModel.self) private var model
    @State private var resolverMode: DNSResolverMode = .doh
    @State private var didSelectInitialResolver = false
    @State private var domainInput = "apple.com"
    @State private var recordType: DNSRecordType = .a
    @State private var dohProvider: DoHProvider = .cloudflare
    @State private var isQuerying = false
    @State private var result: DNSLookupResult?
    @State private var errorMessage: String?
    @State private var recentQueries: [String] = []
    @State private var showExtraSections = false
    @State private var queryTask: Task<Void, Never>?

    private static let presets = ["apple.com", "google.com", "github.com", "cloudflare.com", "bilibili.com"]

    private var normalizedHost: String {
        NetworkDiagnostics.normalizeHost(domainInput)
    }

    var body: some View {
        PageScrollContainer {
            querySection
            if let errorMessage {
                SurfaceSection {
                    Label {
                        Text(verbatim: errorMessage)
                            .font(.callout)
                            .foregroundStyle(.red)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    .surfaceRow()
                }
            }
            if let result {
                summarySection(result)
                recordsSection(titleKey: "dns.answers", records: result.answers, icon: "list.bullet.rectangle", tint: .purple)
                if !result.authority.isEmpty || !result.additional.isEmpty {
                    extraRecordsSection(result)
                }
            }
        }
        .detailPageTitle("tools.dnsLookup")
        .onAppear {
            if !didSelectInitialResolver {
                didSelectInitialResolver = true
                resolverMode = model.tunnelStatus == .connected ? .mihomoCore : .doh
            }
        }
        .onDisappear {
            queryTask?.cancel()
            queryTask = nil
        }
    }

    private var querySection: some View {
        SurfaceSection {
            SectionHeaderLabel("dns.query", systemImage: "magnifyingglass", tint: .purple)
        } content: {
            Picker("dns.resolver", selection: $resolverMode) {
                ForEach(DNSResolverMode.allCases) { mode in
                    Text(LocalizedStringKey(mode.localizationKey)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .surfaceRow()

            SurfaceDivider()

            VStack(alignment: .leading, spacing: 10) {
                TextField("apple.com", text: $domainInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .onSubmit { runQuery() }
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    #endif

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.presets, id: \.self) { host in
                            DiagnosticPresetChip(label: host, isSelected: normalizedHost == host) {
                                domainInput = host
                                runQuery()
                            }
                        }
                    }
                }
            }
            .surfaceRow()

            if resolverMode != .system {
                SurfaceDivider()
                SettingsPickerRow(
                    "dns.recordType",
                    selection: $recordType,
                    options: DNSRecordType.allCases.map { ($0, Text(verbatim: $0.rawValue)) }
                )
                .surfaceRow()
            }

            if resolverMode == .doh {
                SurfaceDivider()
                SettingsPickerRow(
                    "dns.dohProvider",
                    selection: $dohProvider,
                    options: DoHProvider.allCases.map { ($0, Text(verbatim: $0.displayName)) }
                )
                .surfaceRow()
            }

            if resolverMode == .mihomoCore && model.tunnelStatus != .connected {
                SurfaceDivider()
                Label {
                    Text("dns.core.disconnected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
                .surfaceRow()
            }

            SurfaceDivider()
            HStack {
                if !recentQueries.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(recentQueries, id: \.self) { item in
                                DiagnosticPresetChip(label: item) {
                                    domainInput = item
                                    runQuery()
                                }
                            }
                        }
                    }
                } else {
                    Spacer()
                }

                Button {
                    runQuery()
                } label: {
                    if isQuerying {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("dns.lookupAction", systemImage: "magnifyingglass")
                    }
                }
                .contentActionButton(prominent: true)
                .disabled(isQuerying || normalizedHost.isEmpty || (resolverMode == .mihomoCore && model.tunnelStatus != .connected))
            }
            .surfaceRow()
        }
    }

    private func summarySection(_ lookup: DNSLookupResult) -> some View {
        SurfaceSection {
            SectionHeaderLabel("dns.summary", systemImage: "info.circle", tint: .purple)
        } content: {
            HStack(spacing: 12) {
                DiagnosticMetricTile(
                    title: "dns.status",
                    value: lookup.statusName,
                    tint: lookup.statusName == "NOERROR" ? .green : .orange
                )
                DiagnosticMetricTile(
                    title: "dns.latency",
                    value: formattedMs(lookup.elapsedMs),
                    tint: latencyTint(for: lookup.elapsedMs)
                )
                DiagnosticMetricTile(
                    title: "dns.count",
                    value: "\(lookup.answers.count)"
                )
            }
            .surfaceRow()

            SurfaceDivider()
            DiagnosticKeyValueRow(title: "dns.resolver", value: lookup.resolverLabel)
            SurfaceDivider()
            DiagnosticKeyValueRow(title: "dns.flags", value: lookup.flags, monospaced: true)
        }
    }

    private func recordsSection(
        titleKey: LocalizedStringKey,
        records: [MihomoDNSRecord],
        icon: String,
        tint: Color
    ) -> some View {
        SurfaceSection {
            SectionHeaderLabel(titleKey, systemImage: icon, tint: tint)
        } content: {
            if records.isEmpty {
                Text("dns.noRecords")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .surfaceRow()
            } else {
                ForEach(Array(records.enumerated()), id: \.offset) { index, record in
                    if index > 0 {
                        SurfaceDivider()
                    }
                    recordRow(record)
                }
            }
        }
    }

    private func recordRow(_ record: MihomoDNSRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                StatusPill(verbatim: record.typeName, tint: .purple)
                    .equatable()
                if record.isFakeIP {
                    StatusPill(verbatim: "FakeIP", tint: .orange)
                        .equatable()
                }
                Text(verbatim: record.name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                if record.ttl > 0 {
                    Text(verbatim: "TTL \(record.ttl)s")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                DiagnosticCopyButton(text: record.data, compact: true)
            }

            Text(verbatim: record.data)
                .font(.callout.monospaced().weight(.medium))
                .textSelection(.enabled)
        }
        .surfaceRow()
    }

    private func extraRecordsSection(_ lookup: DNSLookupResult) -> some View {
        SurfaceSection {
            DisclosureGroup(isExpanded: $showExtraSections) {
                VStack(alignment: .leading, spacing: 0) {
                    if !lookup.authority.isEmpty {
                        SurfaceDivider(leadingInset: 0)
                        Text("dns.authority")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                        ForEach(Array(lookup.authority.enumerated()), id: \.offset) { index, record in
                            if index > 0 { SurfaceDivider(leadingInset: 0) }
                            recordRow(record)
                        }
                    }
                    if !lookup.additional.isEmpty {
                        SurfaceDivider(leadingInset: 0)
                        Text("dns.additional")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 8)
                        ForEach(Array(lookup.additional.enumerated()), id: \.offset) { index, record in
                            if index > 0 { SurfaceDivider(leadingInset: 0) }
                            recordRow(record)
                        }
                    }
                }
            } label: {
                Text("dns.extraSections")
                    .font(.subheadline.weight(.semibold))
            }
            .surfaceRow()
        }
    }

    private func runQuery() {
        let host = normalizedHost
        guard !host.isEmpty else { return }
        queryTask?.cancel()
        isQuerying = true
        errorMessage = nil

        let mode = resolverMode
        let type = recordType
        let provider = dohProvider

        queryTask = Task {
            defer {
                isQuerying = false
                queryTask = nil
            }
            do {
                let lookup: DNSLookupResult
                switch mode {
                case .mihomoCore:
                    let clock = ContinuousClock()
                    let start = clock.now
                    let response = try await model.queryCoreDNS(name: host, type: type.rawValue)
                    let duration = start.duration(to: clock.now)
                    let elapsedMs = (Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18) * 1000.0
                    lookup = DNSLookupResult(
                        queryHost: host,
                        recordType: type.rawValue,
                        resolverLabel: String(localized: "dns.resolver.core"),
                        statusName: response.statusName,
                        flags: NetworkDiagnostics.flagsDescription(for: response),
                        elapsedMs: max(0, elapsedMs),
                        answers: response.answer,
                        authority: response.authority,
                        additional: response.additional
                    )
                case .doh:
                    lookup = try await NetworkDiagnostics.dohLookup(host: host, type: type, provider: provider)
                case .system:
                    lookup = try await NetworkDiagnostics.systemDNSLookup(host: host)
                }
                guard !Task.isCancelled else { return }
                result = lookup
                recentQueries.removeAll { $0 == host }
                recentQueries.insert(host, at: 0)
                if recentQueries.count > 5 {
                    recentQueries.removeLast(recentQueries.count - 5)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}
