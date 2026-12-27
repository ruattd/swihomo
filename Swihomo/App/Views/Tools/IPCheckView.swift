import SwiftUI

struct IPCheckView: View {
    @State private var didAutoRun = false
    @State private var isCheckingIP = false
    @State private var isCheckingConnectivity = false
    @State private var ipv4: String?
    @State private var ipv6: String?
    @State private var geoInfo: IPGeoInfo?
    @State private var trace: CloudflareTraceInfo?
    @State private var connectivityResults: [String: ConnectivityCheckResult] = [:]
    @State private var checkTask: Task<Void, Never>?
    @State private var matrixTask: Task<Void, Never>?

    var body: some View {
        PageScrollContainer {
            exitIPSection
            connectivitySection
        }
        .detailPageTitle("tools.ipCheck")
        .onAppear {
            if !didAutoRun {
                didAutoRun = true
                runAll()
            }
        }
        .onDisappear {
            checkTask?.cancel()
            matrixTask?.cancel()
            checkTask = nil
            matrixTask = nil
        }
    }

    private var exitIPSection: some View {
        SurfaceSection {
            SectionHeaderLabel("ipCheck.exitIP", systemImage: "globe", tint: .cyan)
        } content: {
            HStack {
                if isCheckingIP {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("ipCheck.checking")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(verbatim: ipv4 ?? trace?.ip ?? geoInfo?.ip ?? "—")
                        .font(.title3.monospaced().weight(.semibold))
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                Spacer(minLength: 8)
                if let ip = ipv4 ?? trace?.ip ?? geoInfo?.ip, !ip.isEmpty {
                    DiagnosticCopyButton(text: ip, compact: true)
                }
                Button {
                    runIPCheck()
                } label: {
                    Label("common.refresh", systemImage: "arrow.clockwise")
                }
                .contentActionButton()
                .disabled(isCheckingIP)
            }
            .surfaceRow()

            SurfaceDivider()
            DiagnosticKeyValueRow(title: "ipCheck.ipv4", value: ipv4 ?? "—", monospaced: true, copyable: ipv4 != nil)
            SurfaceDivider()
            DiagnosticKeyValueRow(
                title: "ipCheck.ipv6",
                value: ipv6 ?? String(localized: "common.unavailable"),
                monospaced: ipv6 != nil,
                copyable: ipv6 != nil
            )
            SurfaceDivider()
            DiagnosticKeyValueRow(title: "ipCheck.location", value: locationText)
            SurfaceDivider()
            DiagnosticKeyValueRow(
                title: "ipCheck.isp",
                value: ispText
            )
            if let timezone = geoInfo?.timezone {
                SurfaceDivider()
                DiagnosticKeyValueRow(title: "ipCheck.timezone", value: timezone)
            }
            if let trace {
                SurfaceDivider()
                DiagnosticKeyValueRow(
                    title: "ipCheck.cloudflareTrace",
                    value: [trace.colo, trace.loc, trace.httpVersion, trace.tlsVersion]
                        .compactMap { $0 }
                        .joined(separator: " · "),
                    monospaced: true
                )
                if let sni = trace.sni, !sni.isEmpty {
                    SurfaceDivider()
                    DiagnosticKeyValueRow(title: "ipCheck.sni", value: sni, monospaced: true)
                }
            }
        }
    }

    private var connectivitySection: some View {
        let targets = ConnectivityCheckTarget.defaults
        let reachableCount = connectivityResults.values.filter(\.isReachable).count
        return SurfaceSection {
            SectionHeaderLabel("ipCheck.connectivity", systemImage: "network", tint: .green)
        } content: {
            HStack {
                Text(verbatim: "\(reachableCount) / \(targets.count)")
                    .font(.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    runConnectivityMatrix()
                } label: {
                    if isCheckingConnectivity {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("ipCheck.testAll", systemImage: "arrow.clockwise")
                    }
                }
                .contentActionButton()
                .disabled(isCheckingConnectivity)
            }
            .surfaceRow()

            SurfaceDivider()

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 155), spacing: 10)],
                spacing: 10
            ) {
                ForEach(targets) { target in
                    connectivityTile(target)
                }
            }
            .surfaceRow()
        }
    }

    private func connectivityTile(_ target: ConnectivityCheckTarget) -> some View {
        let entry = connectivityResults[target.id]
        let dotColor: Color = {
            guard let entry else { return .secondary.opacity(0.4) }
            if !entry.isReachable { return .red }
            return entry.latencyMs.map(latencyTint(for:)) ?? .green
        }()

        return Button {
            checkSingleTarget(target)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                    Text(verbatim: target.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let status = entry?.statusCode {
                        Text(verbatim: "\(status)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                if let entry {
                    if entry.isReachable, let ms = entry.latencyMs {
                        Text(verbatim: formattedMs(ms))
                            .font(.caption.monospacedDigit().weight(.semibold))
                            .foregroundStyle(latencyTint(for: ms))
                    } else {
                        Text(verbatim: entry.errorMessage ?? String(localized: "proxies.testFailed"))
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    }
                } else {
                    Text(isCheckingConnectivity ? "common.loading" : "—")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(0.045),
                in: RoundedRectangle(cornerRadius: CGFloat(SurfaceMetrics.rowCornerRadius), style: .continuous)
            )
        }
        .buttonStyle(.plain)
    }

    private var locationText: String {
        let parts = [geoInfo?.country, geoInfo?.region, geoInfo?.city]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !parts.isEmpty {
            return parts.joined(separator: " · ")
        }
        return trace?.loc ?? "—"
    }

    private var ispText: String {
        let parts = [geoInfo?.isp, geoInfo?.asn]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func runAll() {
        runIPCheck()
        runConnectivityMatrix()
    }

    private func runIPCheck() {
        checkTask?.cancel()
        isCheckingIP = true
        checkTask = Task {
            async let v4Task = NetworkDiagnostics.fetchPublicIP(ipv6: false)
            async let v6Task = NetworkDiagnostics.fetchPublicIP(ipv6: true)
            async let geoTask = NetworkDiagnostics.fetchIPGeoInfo()
            async let traceTask = try? NetworkDiagnostics.fetchCloudflareTrace()

            let (v4, v6, geo, cfTrace) = await (v4Task, v6Task, geoTask, traceTask)
            guard !Task.isCancelled else { return }
            ipv4 = v4
            ipv6 = v6
            geoInfo = geo
            trace = cfTrace
            isCheckingIP = false
            checkTask = nil
        }
    }

    private func runConnectivityMatrix() {
        matrixTask?.cancel()
        isCheckingConnectivity = true
        connectivityResults = [:]
        matrixTask = Task {
            await withTaskGroup(of: ConnectivityCheckResult.self) { group in
                for target in ConnectivityCheckTarget.defaults {
                    group.addTask {
                        await NetworkDiagnostics.checkEndpoint(target)
                    }
                }
                for await entry in group {
                    if Task.isCancelled { break }
                    connectivityResults[entry.targetID] = entry
                }
            }
            isCheckingConnectivity = false
            matrixTask = nil
        }
    }

    private func checkSingleTarget(_ target: ConnectivityCheckTarget) {
        connectivityResults.removeValue(forKey: target.id)
        Task {
            let entry = await NetworkDiagnostics.checkEndpoint(target)
            connectivityResults[entry.targetID] = entry
        }
    }
}
