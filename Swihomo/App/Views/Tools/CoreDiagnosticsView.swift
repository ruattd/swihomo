import SwiftUI

struct CoreDiagnosticsView: View {
    @Environment(AppModel.self) private var model
    @State private var coreVersion: MihomoVersionInfo?
    @State private var runtimeConfig: MihomoRuntimeConfig?
    @State private var memorySamples: [Double] = []
    @State private var currentMemoryBytes: UInt64?
    @State private var peakMemoryBytes: UInt64 = 0
    @State private var interfaces: [NetworkInterfaceSnapshot] = []
    @State private var isLoadingInfo = false
    @State private var isFlushingDNS = false
    @State private var isFlushingFakeIP = false
    @State private var dnsFeedback: (text: String, isError: Bool)?
    @State private var fakeIPFeedback: (text: String, isError: Bool)?
    @State private var memoryTask: Task<Void, Never>?

    var body: some View {
        PageScrollContainer {
            statusSection
            if model.tunnelStatus == .connected {
                maintenanceSection
                runtimeConfigSection
            }
            interfacesSection
            reportSection
        }
        .detailPageTitle("tools.coreDiagnostics")
        .onAppear {
            interfaces = NetworkDiagnostics.localNetworkInterfaces()
        }
        .task(id: model.tunnelStatus == .connected) {
            memoryTask?.cancel()
            guard model.tunnelStatus == .connected else {
                coreVersion = nil
                runtimeConfig = nil
                currentMemoryBytes = nil
                peakMemoryBytes = 0
                memorySamples = []
                return
            }
            await refreshCoreInfo()
            startMemoryStream()
        }
        .onDisappear {
            memoryTask?.cancel()
            memoryTask = nil
        }
    }

    private var statusSection: some View {
        let isConnected = model.tunnelStatus == .connected
        return SurfaceSection {
            SectionHeaderLabel("coreDiag.status", systemImage: "stethoscope", tint: .pink)
        } content: {
            HStack {
                StatusPill(
                    localizedKey: model.connectionStatusLocalizationKey,
                    tint: isConnected ? .green : .secondary
                )
                .equatable()
                Spacer()
                if isConnected {
                    Button {
                        Task { await refreshCoreInfo() }
                    } label: {
                        if isLoadingInfo {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("common.refresh", systemImage: "arrow.clockwise")
                        }
                    }
                    .contentActionButton()
                    .disabled(isLoadingInfo)
                }
            }
            .surfaceRow()

            SurfaceDivider()
            DiagnosticKeyValueRow(
                title: "about.mihomoCore",
                value: coreVersion?.version ?? MihomoCoreVersion.version,
                monospaced: true
            )

            if isConnected {
                SurfaceDivider()
                HStack(spacing: 12) {
                    DiagnosticMetricTile(
                        title: "coreDiag.memoryCurrent",
                        value: currentMemoryBytes.map { byteCount(Int64($0)) } ?? "—",
                        tint: .pink
                    )
                    DiagnosticMetricTile(
                        title: "coreDiag.memoryPeak",
                        value: peakMemoryBytes > 0 ? byteCount(Int64(peakMemoryBytes)) : "—"
                    )
                    DiagnosticMetricTile(
                        title: "navigation.connections",
                        value: "\(model.connectionActivities.count)"
                    )
                    DiagnosticMetricTile(
                        title: "navigation.proxies",
                        value: "\(model.proxyGroups.count)"
                    )
                }
                .surfaceRow()

                if !memorySamples.isEmpty {
                    SurfaceDivider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("coreDiag.memoryLive")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        DiagnosticSparkline(values: memorySamples, tint: .pink, height: 56, minimumPeak: 16)
                    }
                    .surfaceRow()
                }
            }
        }
    }

    private var maintenanceSection: some View {
        SurfaceSection {
            SectionHeaderLabel("coreDiag.maintenance", systemImage: "wrench.and.screwdriver", tint: .orange)
        } content: {
            PreferenceRow(
                title: Text("coreDiag.flushDNS"),
                description: Text(verbatim: dnsFeedback?.text ?? String(localized: "coreDiag.flushDNS.description")),
                descriptionColor: dnsFeedback?.isError == true ? .red : (dnsFeedback != nil ? .green : .secondary)
            ) {
                Button {
                    flushDNS()
                } label: {
                    if isFlushingDNS {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("coreDiag.flushAction")
                    }
                }
                .contentActionButton()
                .disabled(isFlushingDNS)
            }
            .surfaceRow()

            SurfaceDivider()
            PreferenceRow(
                title: Text("coreDiag.flushFakeIP"),
                description: Text(verbatim: fakeIPFeedback?.text ?? String(localized: "coreDiag.flushFakeIP.description")),
                descriptionColor: fakeIPFeedback?.isError == true ? .red : (fakeIPFeedback != nil ? .green : .secondary)
            ) {
                Button {
                    flushFakeIP()
                } label: {
                    if isFlushingFakeIP {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("coreDiag.flushAction")
                    }
                }
                .contentActionButton()
                .disabled(isFlushingFakeIP)
            }
            .surfaceRow()
        }
    }

    private var runtimeConfigSection: some View {
        SurfaceSection {
            SectionHeaderLabel("coreDiag.runtimeConfig", systemImage: "gearshape.2", tint: .blue)
        } content: {
            if let cfg = runtimeConfig {
                DiagnosticKeyValueRow(title: "overrides.routingMode", value: cfg.mode ?? "—", monospaced: true)
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "overrides.mihomoLogLevel", value: cfg.logLevel ?? "—", monospaced: true)
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "overrides.mixedPort", value: cfg.mixedPort.map(String.init) ?? "—", monospaced: true)
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "overrides.allowLAN", value: boolLabel(cfg.allowLan))
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "overrides.enableIPv6", value: boolLabel(cfg.ipv6))
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "coreDiag.unifiedDelay", value: boolLabel(cfg.unifiedDelay))
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "coreDiag.sniffing", value: boolLabel(cfg.sniffing))
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "coreDiag.tcpConcurrent", value: boolLabel(cfg.tcpConcurrent))
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "coreDiag.findProcessMode", value: cfg.findProcessMode ?? "—", monospaced: true)
                if let iface = cfg.interfaceName, !iface.isEmpty {
                    SurfaceDivider()
                    DiagnosticKeyValueRow(title: "coreDiag.defaultInterface", value: iface, monospaced: true)
                }
                if let tun = cfg.tun {
                    SurfaceDivider()
                    DiagnosticKeyValueRow(title: "coreDiag.tunStack", value: tun.stack ?? "—", monospaced: true)
                    if let dev = tun.device, !dev.isEmpty {
                        SurfaceDivider()
                        DiagnosticKeyValueRow(title: "coreDiag.tunDevice", value: dev, monospaced: true)
                    }
                    if let mtu = tun.mtu, mtu > 0 {
                        SurfaceDivider()
                        DiagnosticKeyValueRow(title: "coreDiag.tunMTU", value: "\(mtu)", monospaced: true)
                    }
                    if let dnsMode = tun.dnsMode, !dnsMode.isEmpty {
                        SurfaceDivider()
                        DiagnosticKeyValueRow(title: "coreDiag.tunDNSMode", value: dnsMode, monospaced: true)
                    }
                }
            } else {
                Text(isLoadingInfo ? "common.loading" : "common.unavailable")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .surfaceRow()
            }
        }
    }

    private var interfacesSection: some View {
        SurfaceSection {
            SectionHeaderLabel("coreDiag.interfaces", systemImage: "network", tint: .teal)
        } content: {
            HStack {
                Text(verbatim: "\(interfaces.count)")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    interfaces = NetworkDiagnostics.localNetworkInterfaces()
                } label: {
                    Label("common.refresh", systemImage: "arrow.clockwise")
                }
                .contentActionButton()
            }
            .surfaceRow()

            if interfaces.isEmpty {
                SurfaceDivider()
                Text("common.unavailable")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .surfaceRow()
            } else {
                ForEach(interfaces) { iface in
                    SurfaceDivider()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(verbatim: iface.name)
                                .font(.subheadline.monospaced().weight(.semibold))
                            if iface.isTunnel {
                                StatusPill(verbatim: "TUN", tint: .green)
                                    .equatable()
                            } else if iface.isLoopback {
                                StatusPill(verbatim: "Loopback", tint: .secondary)
                                    .equatable()
                            }
                        }
                        ForEach(iface.ipv4Addresses, id: \.self) { addr in
                            Text(verbatim: addr)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                        ForEach(iface.ipv6Addresses, id: \.self) { addr in
                            Text(verbatim: addr)
                                .font(.caption.monospaced())
                                .foregroundStyle(.tertiary)
                                .textSelection(.enabled)
                        }
                    }
                    .surfaceRow()
                }
            }
        }
    }

    private var reportSection: some View {
        SurfaceSection {
            SectionHeaderLabel("coreDiag.report", systemImage: "doc.text", tint: .secondary)
        } content: {
            PreferenceRow(
                title: Text("coreDiag.copyReport"),
                description: Text("coreDiag.copyReport.description")
            ) {
                DiagnosticCopyButton(
                    text: diagnosticReportText(),
                    labelKey: "tools.common.copy"
                )
            }
            .surfaceRow()
        }
    }

    private func boolLabel(_ value: Bool?) -> String {
        guard let value else { return "—" }
        return String(localized: value ? "tools.common.yes" : "tools.common.no")
    }

    private func refreshCoreInfo() async {
        isLoadingInfo = true
        defer { isLoadingInfo = false }
        async let versionTask = try? model.fetchCoreVersion()
        async let configTask = try? model.fetchRuntimeConfig()
        let (version, config) = await (versionTask, configTask)
        guard !Task.isCancelled else { return }
        if let version { coreVersion = version }
        if let config { runtimeConfig = config }
    }

    private func startMemoryStream() {
        memoryTask?.cancel()
        memoryTask = Task {
            do {
                var skippedInitialZero = false
                for try await frame in model.memoryFrames() {
                    if Task.isCancelled { break }
                    // mihomo intentionally emits 0 on its first /memory tick for legacy dashboards.
                    if frame.inuse == 0 && !skippedInitialZero {
                        skippedInitialZero = true
                        continue
                    }
                    skippedInitialZero = true
                    currentMemoryBytes = frame.inuse
                    peakMemoryBytes = max(peakMemoryBytes, frame.inuse)
                    let megabytes = Double(frame.inuse) / (1024.0 * 1024.0)
                    memorySamples.append(megabytes)
                    if memorySamples.count > 30 {
                        memorySamples.removeFirst(memorySamples.count - 30)
                    }
                }
            } catch {
                // Stream ends naturally when disconnecting or navigating away.
            }
        }
    }

    private func flushDNS() {
        isFlushingDNS = true
        dnsFeedback = nil
        Task {
            defer { isFlushingDNS = false }
            do {
                try await model.flushDNSCache()
                dnsFeedback = (String(localized: "coreDiag.flushSuccess"), false)
            } catch {
                dnsFeedback = (error.localizedDescription, true)
            }
        }
    }

    private func flushFakeIP() {
        isFlushingFakeIP = true
        fakeIPFeedback = nil
        Task {
            defer { isFlushingFakeIP = false }
            do {
                try await model.flushFakeIPPool()
                fakeIPFeedback = (String(localized: "coreDiag.flushSuccess"), false)
            } catch {
                fakeIPFeedback = (error.localizedDescription, true)
            }
        }
    }

    private func diagnosticReportText() -> String {
        let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        var lines = [
            "Swihomo Diagnostic Report",
            "Generated: \(ISO8601DateFormatter().string(from: .now))",
            "App: v\(appVersion) (\(buildNumber))",
            "OS: \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "Tunnel: \(model.connectionStatusTitle)",
            "Core: \(coreVersion?.version ?? MihomoCoreVersion.version)",
            "Connections: \(model.connectionActivities.count)",
            "Proxy Groups: \(model.proxyGroups.count)"
        ]
        if let mem = currentMemoryBytes {
            lines.append("Core Memory: \(byteCount(Int64(mem))) (peak \(byteCount(Int64(peakMemoryBytes))))")
        }
        if let cfg = runtimeConfig {
            lines.append("Mode: \(cfg.mode ?? "—") | Log: \(cfg.logLevel ?? "—") | MixedPort: \(cfg.mixedPort.map(String.init) ?? "—") | IPv6: \(cfg.ipv6.map(String.init) ?? "—")")
            if let tun = cfg.tun {
                lines.append("TUN: stack=\(tun.stack ?? "—") dev=\(tun.device ?? "—") mtu=\(tun.mtu.map(String.init) ?? "—") dnsMode=\(tun.dnsMode ?? "—")")
            }
        }
        if !interfaces.isEmpty {
            lines.append("Interfaces:")
            for iface in interfaces {
                let addrs = (iface.ipv4Addresses + iface.ipv6Addresses).joined(separator: ", ")
                lines.append("  \(iface.name): \(addrs)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
