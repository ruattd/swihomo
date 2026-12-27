import SwiftUI

private enum RuleFilter: String, CaseIterable, Identifiable {
    case all
    case hit
    case disabled

    var id: Self { self }

    var localizationKey: String {
        switch self {
        case .all: "rules.filter.all"
        case .hit: "rules.filter.hit"
        case .disabled: "rules.filter.disabled"
        }
    }
}

private enum RuleSort: String, CaseIterable, Identifiable {
    case index
    case hits

    var id: Self { self }

    var localizationKey: String {
        switch self {
        case .index: "rules.sort.order"
        case .hits: "rules.sort.hits"
        }
    }
}

struct RulesInspectorView: View {
    @Environment(AppModel.self) private var model
    @State private var rules: [MihomoRule] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var filter: RuleFilter = .all
    @State private var sort: RuleSort = .index
    @State private var togglingIndices: Set<Int> = []
    @State private var loadTask: Task<Void, Never>?

    private var hitRulesCount: Int {
        rules.filter { ($0.extra?.hitCount ?? 0) > 0 }.count
    }

    private var disabledRulesCount: Int {
        rules.filter { $0.extra?.disabled == true }.count
    }

    private var filteredRules: [MihomoRule] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = rules.filter { rule in
            switch filter {
            case .all:
                break
            case .hit:
                if (rule.extra?.hitCount ?? 0) == 0 { return false }
            case .disabled:
                if rule.extra?.disabled != true { return false }
            }
            if !query.isEmpty {
                return rule.payload.lowercased().contains(query)
                    || rule.type.lowercased().contains(query)
                    || rule.proxy.lowercased().contains(query)
            }
            return true
        }
        switch sort {
        case .index:
            return filtered
        case .hits:
            return filtered.sorted { lhs, rhs in
                let lHits = lhs.extra?.hitCount ?? 0
                let rHits = rhs.extra?.hitCount ?? 0
                if lHits != rHits { return lHits > rHits }
                return lhs.index < rhs.index
            }
        }
    }

    var body: some View {
        Group {
            if model.tunnelStatus != .connected {
                ContentUnavailableView {
                    Label {
                        Text("rules.connectToView")
                    } icon: {
                        Image(systemName: "list.bullet.rectangle")
                            .frame(height: 40)
                    }
                } description: {
                    Text("rules.connectToView.description")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(PageCanvasBackground())
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        headerSection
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
                        let displayed = filteredRules
                        if isLoading && rules.isEmpty {
                            ProgressView()
                                .padding(.vertical, 32)
                        } else if displayed.isEmpty {
                            ContentUnavailableView(
                                LocalizedStringKey(rules.isEmpty ? "rules.empty" : "rules.noMatch"),
                                systemImage: "list.bullet.rectangle"
                            )
                            .padding(.vertical, 32)
                        } else {
                            ForEach(displayed) { rule in
                                RuleCardRow(
                                    rule: rule,
                                    isToggling: togglingIndices.contains(rule.index),
                                    onToggleDisabled: { disabled in
                                        toggleRule(rule, disabled: disabled)
                                    }
                                )
                            }
                        }
                    }
                    .frame(maxWidth: SurfaceMetrics.pageMaxWidth, alignment: .leading)
                    .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
                    .padding(.vertical, 18)
                    .frame(maxWidth: .infinity)
                }
                .uniformTopScrollEdge()
                .background(PageCanvasBackground())
            }
        }
        .detailPageTitle("tools.rules")
        .task(id: model.tunnelStatus == .connected) {
            guard model.tunnelStatus == .connected else {
                rules = []
                return
            }
            await loadRules()
        }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
        }
    }

    private var headerSection: some View {
        SurfaceSection {
            SectionHeaderLabel("rules.summary", systemImage: "list.bullet.rectangle", tint: .indigo)
        } content: {
            HStack(spacing: 12) {
                DiagnosticMetricTile(title: "rules.total", value: "\(rules.count)")
                DiagnosticMetricTile(title: "rules.matched", value: "\(hitRulesCount)", tint: .green)
                DiagnosticMetricTile(title: "rules.disabled", value: "\(disabledRulesCount)", tint: disabledRulesCount > 0 ? .orange : .primary)
                Button {
                    loadTask?.cancel()
                    loadTask = Task { await loadRules() }
                } label: {
                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("common.refresh", systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly)
                    }
                }
                .contentActionButton()
                .disabled(isLoading)
                .accessibilityLabel(Text("common.refresh"))
            }
            .surfaceRow()

            SurfaceDivider()
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                TextField("rules.searchPlaceholder", text: $searchText)
                    .textFieldStyle(.plain)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .surfaceRow()

            SurfaceDivider()
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(RuleFilter.allCases) { item in
                            DiagnosticPresetChip(
                                label: String(localized: String.LocalizationValue(item.localizationKey)),
                                isSelected: filter == item
                            ) {
                                filter = item
                            }
                        }
                    }
                }
                Spacer(minLength: 6)
                SettingsMenuPicker(
                    "common.sortBy",
                    selection: $sort,
                    options: RuleSort.allCases.map { ($0, Text(LocalizedStringKey($0.localizationKey))) }
                )
            }
            .surfaceRow()
        }
    }

    private func loadRules() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let loaded = try await model.fetchRules()
            guard !Task.isCancelled else { return }
            rules = loaded
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func toggleRule(_ rule: MihomoRule, disabled: Bool) {
        guard !togglingIndices.contains(rule.index) else { return }
        togglingIndices.insert(rule.index)
        errorMessage = nil
        Task {
            defer { togglingIndices.remove(rule.index) }
            do {
                try await model.setRuleDisabled(index: rule.index, disabled: disabled)
                if let pos = rules.firstIndex(where: { $0.index == rule.index }),
                   let extra = rules[pos].extra {
                    rules[pos] = MihomoRule(
                        index: rule.index,
                        type: rule.type,
                        payload: rule.payload,
                        proxy: rule.proxy,
                        size: rule.size,
                        extra: MihomoRuleExtra(
                            disabled: disabled,
                            hitCount: extra.hitCount,
                            hitAt: extra.hitAt,
                            missCount: extra.missCount,
                            missAt: extra.missAt
                        )
                    )
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct RuleCardRow: View {
    let rule: MihomoRule
    let isToggling: Bool
    let onToggleDisabled: (Bool) -> Void

    private var proxyTint: Color {
        let upper = rule.proxy.uppercased()
        if upper == "DIRECT" { return .green }
        if upper == "REJECT" || upper == "REJECT-DROP" { return .red }
        return .indigo
    }

    private var isDisabled: Bool {
        rule.extra?.disabled == true
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(verbatim: "#\(rule.index)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.tertiary)
                    StatusPill(verbatim: rule.type, tint: .secondary)
                        .equatable()
                    StatusPill(verbatim: rule.proxy, tint: proxyTint)
                        .equatable()
                    if let hitCount = rule.extra?.hitCount, hitCount > 0 {
                        StatusPill(verbatim: "\(hitCount) hits", tint: .green)
                            .equatable()
                    }
                    if rule.size >= 0 {
                        StatusPill(verbatim: "\(rule.size)", tint: .cyan)
                            .equatable()
                    }
                }
                if !rule.payload.isEmpty {
                    Text(verbatim: rule.payload)
                        .font(.callout.monospaced())
                        .foregroundStyle(isDisabled ? .secondary : .primary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            if rule.extra != nil {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { !isDisabled },
                        set: { enabled in onToggleDisabled(!enabled) }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(isToggling)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentCard(cornerRadius: SurfaceMetrics.rowCornerRadius)
        .opacity(isDisabled ? 0.62 : 1.0)
    }
}
