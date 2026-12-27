import SwiftUI

private enum PingMode: String, CaseIterable, Identifiable {
    case http
    case tcp
    case proxy

    var id: Self { self }

    var localizationKey: String {
        switch self {
        case .http: "ping.mode.http"
        case .tcp: "ping.mode.tcp"
        case .proxy: "ping.mode.proxy"
        }
    }
}

private enum PingCountOption: Int, CaseIterable, Identifiable {
    case four = 4
    case ten = 10
    case twenty = 20
    case continuous = 0

    var id: Self { self }

    var label: Text {
        switch self {
        case .four: Text(verbatim: "4")
        case .ten: Text(verbatim: "10")
        case .twenty: Text(verbatim: "20")
        case .continuous: Text("ping.count.continuous")
        }
    }
}

struct PingToolView: View {
    @Environment(AppModel.self) private var model
    @State private var mode: PingMode = .http
    @State private var targetInput = "https://www.google.com/generate_204"
    @State private var tcpHost = "1.1.1.1"
    @State private var tcpPort = 443
    @State private var selectedGroupName = ""
    @State private var selectedNodeName = ""
    @State private var proxyTestURLText = "https://www.gstatic.com/generate_204"
    @State private var countOption: PingCountOption = .four
    @State private var results: [PingProbeResult] = []
    @State private var isRunning = false
    @State private var probeTask: Task<Void, Never>?

    private static let httpPresets = [
        "https://www.google.com/generate_204",
        "https://www.apple.com/library/test/success.html",
        "https://1.1.1.1/cdn-cgi/trace",
        "https://github.com/robots.txt"
    ]

    private static let tcpPresets = [
        "1.1.1.1",
        "www.google.com",
        "github.com",
        "www.apple.com",
        "www.cloudflare.com"
    ]

    private var selectedGroup: MihomoProxyGroup? {
        model.proxyGroups.first(where: { $0.name == selectedGroupName }) ?? model.proxyGroups.first
    }

    private var availableNodes: [String] {
        selectedGroup?.candidates ?? []
    }

    private var canStart: Bool {
        switch mode {
        case .http:
            NetworkDiagnostics.normalizeURL(targetInput) != nil
        case .tcp:
            !NetworkDiagnostics.normalizeHost(tcpHost).isEmpty && (1...65535).contains(tcpPort)
        case .proxy:
            model.tunnelStatus == .connected
                && !selectedNodeName.isEmpty
                && NetworkDiagnostics.normalizeURL(proxyTestURLText) != nil
        }
    }

    private var successfulLatencies: [Double] {
        results.compactMap(\.latencyMs)
    }

    private var lossRate: Double {
        guard !results.isEmpty else { return 0 }
        let lost = results.count - successfulLatencies.count
        return Double(lost) / Double(results.count) * 100.0
    }

    private var jitterMs: Double? {
        let vals = successfulLatencies
        guard vals.count >= 2 else { return nil }
        var total = 0.0
        for i in 1..<vals.count {
            total += abs(vals[i] - vals[i - 1])
        }
        return total / Double(vals.count - 1)
    }

    var body: some View {
        PageScrollContainer {
            controlsSection
            if !results.isEmpty {
                summarySection
                resultsSection
            }
        }
        .detailPageTitle("tools.ping")
        .onAppear {
            syncProxySelection()
        }
        .onChange(of: model.proxyGroups) { _, _ in
            syncProxySelection()
        }
        .onDisappear {
            stopPing()
        }
    }

    private var controlsSection: some View {
        SurfaceSection {
            SectionHeaderLabel("ping.target", systemImage: "dot.radiowaves.right", tint: .green)
        } content: {
            Picker("ping.mode", selection: $mode) {
                ForEach(PingMode.allCases) { item in
                    Text(LocalizedStringKey(item.localizationKey)).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .disabled(isRunning)
            .surfaceRow()

            SurfaceDivider()

            switch mode {
            case .http:
                httpControls
            case .tcp:
                tcpControls
            case .proxy:
                proxyControls
            }

            SurfaceDivider()
            SettingsPickerRow(
                "ping.count",
                selection: $countOption,
                options: PingCountOption.allCases.map { ($0, $0.label) }
            )
            .disabled(isRunning)
            .surfaceRow()

            SurfaceDivider()
            HStack(spacing: 10) {
                if !results.isEmpty && !isRunning {
                    Button("tools.common.clear") {
                        results = []
                    }
                    .contentActionButton()
                }
                Spacer(minLength: 8)
                if isRunning {
                    Button(role: .destructive) {
                        stopPing()
                    } label: {
                        Label("tools.common.stop", systemImage: "stop.fill")
                    }
                    .contentActionButton()
                } else {
                    Button {
                        startPing()
                    } label: {
                        Label("ping.start", systemImage: "play.fill")
                    }
                    .contentActionButton(prominent: true)
                    .disabled(!canStart)
                }
            }
            .surfaceRow()

            if mode == .tcp && model.tunnelStatus == .connected {
                SurfaceDivider()
                Label {
                    Text("ping.tunNotice")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "info.circle")
                        .foregroundStyle(.secondary)
                }
                .surfaceRow()
            }
        }
    }

    private var httpControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("https://www.google.com/generate_204", text: $targetInput)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .disabled(isRunning)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                #endif

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.httpPresets, id: \.self) { preset in
                        DiagnosticPresetChip(
                            label: URL(string: preset)?.host ?? preset,
                            isSelected: targetInput == preset
                        ) {
                            targetInput = preset
                        }
                    }
                }
            }
        }
        .surfaceRow()
    }

    private var tcpControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField("1.1.1.1", text: $tcpHost)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .disabled(isRunning)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif

                TextField("ping.port", value: $tcpPort, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 78)
                    .disabled(isRunning)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                    .onChange(of: tcpPort) { _, value in
                        tcpPort = min(max(value, 1), 65535)
                    }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.tcpPresets, id: \.self) { preset in
                        DiagnosticPresetChip(
                            label: preset,
                            isSelected: tcpHost == preset
                        ) {
                            tcpHost = preset
                        }
                    }
                }
            }
        }
        .surfaceRow()
    }

    @ViewBuilder
    private var proxyControls: some View {
        if model.tunnelStatus != .connected {
            Label {
                Text("ping.proxy.disconnected")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .foregroundStyle(.secondary)
            }
            .surfaceRow()
        } else if model.proxyGroups.isEmpty {
            Text("proxies.empty")
                .font(.callout)
                .foregroundStyle(.secondary)
                .surfaceRow()
        } else {
            SettingsPickerRow(
                "ping.proxy.group",
                selection: $selectedGroupName,
                options: model.proxyGroups.map { ($0.name, Text(verbatim: $0.name)) }
            )
            .disabled(isRunning)
            .surfaceRow()
            .onChange(of: selectedGroupName) { _, _ in
                selectedNodeName = selectedGroup?.selected ?? availableNodes.first ?? ""
            }

            SurfaceDivider()
            SettingsPickerRow(
                "ping.proxy.node",
                selection: $selectedNodeName,
                options: availableNodes.map { ($0, Text(verbatim: $0)) }
            )
            .disabled(isRunning)
            .surfaceRow()

            SurfaceDivider()
            TextField("https://www.gstatic.com/generate_204", text: $proxyTestURLText)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
                .disabled(isRunning)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                #endif
                .surfaceRow()
        }
    }

    private var summarySection: some View {
        let latencies = successfulLatencies
        let avg = latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count)
        let minVal = latencies.min()
        let maxVal = latencies.max()
        return SurfaceSection {
            SectionHeaderLabel("ping.summary", systemImage: "chart.xyaxis.line", tint: .green)
        } content: {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    DiagnosticMetricTile(title: "ping.sent", value: "\(results.count)")
                    DiagnosticMetricTile(title: "ping.received", value: "\(latencies.count)", tint: .green)
                    DiagnosticMetricTile(
                        title: "ping.loss",
                        value: String(format: "%.0f%%", lossRate),
                        tint: lossRate > 0 ? .red : .primary
                    )
                }
                HStack(spacing: 12) {
                    DiagnosticMetricTile(title: "ping.min", value: minVal.map(formattedMs) ?? "—")
                    DiagnosticMetricTile(
                        title: "ping.avg",
                        value: avg.map(formattedMs) ?? "—",
                        tint: avg.map(latencyTint(for:)) ?? .primary
                    )
                    DiagnosticMetricTile(title: "ping.max", value: maxVal.map(formattedMs) ?? "—")
                    DiagnosticMetricTile(title: "speedTest.jitter", value: jitterMs.map(formattedMs) ?? "—")
                }
                if !latencies.isEmpty {
                    DiagnosticSparkline(values: latencies, tint: .green, height: 56)
                }
            }
            .surfaceRow()
        }
    }

    private var resultsSection: some View {
        SurfaceSection {
            SectionHeaderLabel("ping.history", systemImage: "list.bullet", tint: .green)
        } content: {
            ForEach(Array(results.reversed().enumerated()), id: \.element.id) { index, entry in
                if index > 0 {
                    SurfaceDivider(leadingInset: 50)
                }
                HStack(spacing: 10) {
                    Text(verbatim: "#\(entry.sequence)")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .leading)

                    Circle()
                        .fill(entry.latencyMs.map(latencyTint(for:)) ?? .red)
                        .frame(width: 7, height: 7)

                    VStack(alignment: .leading, spacing: 2) {
                        if let error = entry.errorMessage {
                            Text(verbatim: error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        } else {
                            let details = [entry.detail, entry.remoteAddress].compactMap { $0 }.joined(separator: " · ")
                            Text(verbatim: details.isEmpty ? "OK" : details)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    Text(verbatim: entry.latencyMs.map(formattedMs) ?? String(localized: "proxies.testFailed"))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(entry.latencyMs.map(latencyTint(for:)) ?? .red)
                }
                .surfaceRow()
            }
        }
    }

    private func syncProxySelection() {
        guard !model.proxyGroups.isEmpty else { return }
        if !model.proxyGroups.contains(where: { $0.name == selectedGroupName }) {
            selectedGroupName = model.proxyGroups[0].name
        }
        if !availableNodes.contains(selectedNodeName) {
            selectedNodeName = selectedGroup?.selected ?? availableNodes.first ?? ""
        }
    }

    private func startPing() {
        stopPing()
        results = []
        isRunning = true

        let activeMode = mode
        let targetURL = NetworkDiagnostics.normalizeURL(targetInput)
        let host = NetworkDiagnostics.normalizeHost(tcpHost)
        let port = UInt16(tcpPort)
        let node = selectedNodeName
        let proxyURL = NetworkDiagnostics.normalizeURL(proxyTestURLText)
        let maxCount = countOption.rawValue

        probeTask = Task {
            var sequence = 0
            probeLoop: while !Task.isCancelled && (maxCount == 0 || sequence < maxCount) {
                sequence += 1
                let entry: PingProbeResult
                switch activeMode {
                case .http:
                    guard let targetURL else { break probeLoop }
                    let probe = await NetworkDiagnostics.httpPing(url: targetURL)
                    entry = PingProbeResult(
                        sequence: sequence,
                        latencyMs: probe.latencyMs,
                        detail: probe.detail,
                        remoteAddress: probe.remoteAddress,
                        errorMessage: probe.errorMessage,
                        timestamp: .now
                    )
                case .tcp:
                    let probe = await NetworkDiagnostics.tcpPing(host: host, port: port)
                    entry = PingProbeResult(
                        sequence: sequence,
                        latencyMs: probe.latencyMs,
                        detail: "\(host):\(port)",
                        remoteAddress: probe.remoteAddress,
                        errorMessage: probe.errorMessage,
                        timestamp: .now
                    )
                case .proxy:
                    guard let proxyURL else { break probeLoop }
                    do {
                        if let delay = try await model.probeProxyDelay(for: node, testURL: proxyURL) {
                            entry = PingProbeResult(
                                sequence: sequence,
                                latencyMs: Double(delay),
                                detail: node,
                                remoteAddress: nil,
                                errorMessage: nil,
                                timestamp: .now
                            )
                        } else {
                            entry = PingProbeResult(
                                sequence: sequence,
                                latencyMs: nil,
                                detail: node,
                                remoteAddress: nil,
                                errorMessage: String(localized: "proxies.testFailed"),
                                timestamp: .now
                            )
                        }
                    } catch {
                        entry = PingProbeResult(
                            sequence: sequence,
                            latencyMs: nil,
                            detail: node,
                            remoteAddress: nil,
                            errorMessage: error.localizedDescription,
                            timestamp: .now
                        )
                    }
                }
                if Task.isCancelled { break }
                results.append(entry)
                if results.count > 200 {
                    results.removeFirst(results.count - 200)
                }
                if maxCount == 0 || sequence < maxCount {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
            }
            isRunning = false
            probeTask = nil
        }
    }

    private func stopPing() {
        probeTask?.cancel()
        probeTask = nil
        isRunning = false
    }
}
