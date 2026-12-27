import SwiftUI

private enum HTTPProbeMethod: String, CaseIterable, Identifiable {
    case get = "GET"
    case head = "HEAD"

    var id: Self { self }
}

struct HTTPProbeView: View {
    @State private var urlInput = "https://www.apple.com"
    @State private var method: HTTPProbeMethod = .head
    @State private var followRedirects = true
    @State private var isProbing = false
    @State private var result: HTTPProbeResult?
    @State private var errorMessage: String?
    @State private var showHeaders = true
    @State private var showBody = false
    @State private var probeTask: Task<Void, Never>?

    private static let presets = [
        "https://www.apple.com",
        "https://www.google.com/generate_204",
        "https://api.github.com",
        "https://1.1.1.1/cdn-cgi/trace"
    ]

    private var normalizedURL: URL? {
        NetworkDiagnostics.normalizeURL(urlInput)
    }

    var body: some View {
        PageScrollContainer {
            requestSection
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
                responseSection(result)
                connectionSection(result)
                if !result.headers.isEmpty {
                    headersSection(result)
                }
                if let bodyPreview = result.bodyPreview, !bodyPreview.isEmpty {
                    bodySection(result, preview: bodyPreview)
                }
            }
        }
        .detailPageTitle("tools.httpProbe")
        .onDisappear {
            probeTask?.cancel()
            probeTask = nil
        }
    }

    private var requestSection: some View {
        SurfaceSection {
            SectionHeaderLabel("httpProbe.request", systemImage: "bolt.horizontal.circle", tint: .teal)
        } content: {
            VStack(alignment: .leading, spacing: 10) {
                TextField("https://www.apple.com", text: $urlInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.callout.monospaced())
                    .onSubmit { runProbe() }
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    #endif

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.presets, id: \.self) { preset in
                            DiagnosticPresetChip(
                                label: URL(string: preset)?.host ?? preset,
                                isSelected: urlInput == preset
                            ) {
                                urlInput = preset
                            }
                        }
                    }
                }
            }
            .surfaceRow()

            SurfaceDivider()
            HStack(spacing: 12) {
                Text("httpProbe.method")
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("httpProbe.method", selection: $method) {
                    ForEach(HTTPProbeMethod.allCases) { item in
                        Text(verbatim: item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 160)
            }
            .surfaceRow()

            SurfaceDivider()
            PreferenceRow(
                title: Text("httpProbe.followRedirects")
            ) {
                Toggle("httpProbe.followRedirects", isOn: $followRedirects)
                    .labelsHidden()
            }
            .surfaceRow()

            SurfaceDivider()
            HStack {
                Spacer()
                Button {
                    runProbe()
                } label: {
                    if isProbing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("httpProbe.send", systemImage: "paperplane.fill")
                    }
                }
                .contentActionButton(prominent: true)
                .disabled(isProbing || normalizedURL == nil)
            }
            .surfaceRow()
        }
    }

    private func responseSection(_ probe: HTTPProbeResult) -> some View {
        let statusTint: Color = {
            if (200..<300).contains(probe.statusCode) { return .green }
            if (300..<400).contains(probe.statusCode) { return .orange }
            return .red
        }()

        return SurfaceSection {
            SectionHeaderLabel("httpProbe.response", systemImage: "chart.bar.xaxis", tint: .teal)
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    StatusPill(verbatim: "\(probe.method) \(probe.statusCode)", tint: statusTint)
                        .equatable()
                    if !probe.redirectChain.isEmpty {
                        StatusPill(verbatim: "\(probe.redirectChain.count) ↪", tint: .secondary)
                            .equatable()
                    }
                    Spacer()
                    Text(verbatim: byteCount(Int64(probe.bodySize)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(verbatim: probe.finalURL)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .lineLimit(2)
            }
            .surfaceRow()

            SurfaceDivider()
            DiagnosticTimingWaterfall(timing: probe.timing)
        }
    }

    private func connectionSection(_ probe: HTTPProbeResult) -> some View {
        let remoteText: String = {
            guard let ip = probe.remoteAddress, !ip.isEmpty else { return "—" }
            if let port = probe.remotePort {
                return "\(ip):\(port)"
            }
            return ip
        }()
        let localText: String = {
            guard let ip = probe.localAddress, !ip.isEmpty else { return "—" }
            if let port = probe.localPort {
                return "\(ip):\(port)"
            }
            return ip
        }()
        let remoteIsFakeIP = probe.remoteAddress.map(NetworkDiagnostics.isFakeIP) ?? false

        return SurfaceSection {
            SectionHeaderLabel("httpProbe.connectionTLS", systemImage: "lock.shield", tint: .teal)
        } content: {
            DiagnosticKeyValueRow(
                title: "httpProbe.remoteAddress",
                value: remoteText,
                monospaced: true,
                badge: remoteIsFakeIP ? "FakeIP" : nil,
                badgeTint: .orange,
                copyable: probe.remoteAddress != nil
            )
            SurfaceDivider()
            DiagnosticKeyValueRow(title: "httpProbe.localAddress", value: localText, monospaced: true)
            SurfaceDivider()
            DiagnosticKeyValueRow(title: "httpProbe.protocol", value: probe.networkProtocol ?? "—", monospaced: true)
            SurfaceDivider()
            DiagnosticKeyValueRow(title: "httpProbe.tlsVersion", value: probe.tlsVersion ?? "—", monospaced: true)
            SurfaceDivider()
            DiagnosticKeyValueRow(title: "httpProbe.cipherSuite", value: probe.tlsCipherSuite ?? "—", monospaced: true)
            SurfaceDivider()
            DiagnosticKeyValueRow(
                title: "httpProbe.reused",
                value: String(localized: probe.isReusedConnection ? "tools.common.yes" : "tools.common.no")
            )
            SurfaceDivider()
            DiagnosticKeyValueRow(
                title: "httpProbe.proxied",
                value: String(localized: probe.isProxyConnection ? "tools.common.yes" : "tools.common.no")
            )
        }
    }

    private func headersSection(_ probe: HTTPProbeResult) -> some View {
        let copyText = probe.headers.map { "\($0.name): \($0.value)" }.joined(separator: "\n")
        return SurfaceSection {
            DisclosureGroup(isExpanded: $showHeaders) {
                VStack(alignment: .leading, spacing: 0) {
                    SurfaceDivider(leadingInset: 0)
                    HStack {
                        Spacer()
                        DiagnosticCopyButton(text: copyText, compact: true)
                    }
                    .padding(.vertical, 4)

                    ForEach(Array(probe.headers.enumerated()), id: \.element.id) { index, header in
                        if index > 0 { SurfaceDivider(leadingInset: 0) }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: header.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(verbatim: header.value)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                        .padding(.vertical, 6)
                    }
                }
            } label: {
                Text("httpProbe.headers")
                    .font(.subheadline.weight(.semibold))
            }
            .surfaceRow()
        }
    }

    private func bodySection(_ probe: HTTPProbeResult, preview: String) -> some View {
        SurfaceSection {
            DisclosureGroup(isExpanded: $showBody) {
                VStack(alignment: .leading, spacing: 8) {
                    SurfaceDivider(leadingInset: 0)
                    HStack {
                        if probe.isBodyTruncated {
                            Text("httpProbe.bodyTruncated")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        DiagnosticCopyButton(text: preview, compact: true)
                    }
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(verbatim: preview)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } label: {
                Text("httpProbe.bodyPreview")
                    .font(.subheadline.weight(.semibold))
            }
            .surfaceRow()
        }
    }

    private func runProbe() {
        guard let targetURL = normalizedURL else { return }
        probeTask?.cancel()
        isProbing = true
        errorMessage = nil

        let selectedMethod = method.rawValue
        let redirects = followRedirects

        probeTask = Task {
            defer {
                isProbing = false
                probeTask = nil
            }
            do {
                let output = try await NetworkDiagnostics.httpProbe(
                    url: targetURL,
                    method: selectedMethod,
                    followRedirects: redirects
                )
                guard !Task.isCancelled else { return }
                result = output
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                errorMessage = error.localizedDescription
            }
        }
    }
}
