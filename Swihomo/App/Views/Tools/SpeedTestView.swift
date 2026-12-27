import SwiftUI

struct SpeedTestView: View {
    @Environment(AppModel.self) private var model
    @State private var preset: SpeedTestPreset = .cloudflare10MB
    @State private var customURLText = ""
    @State private var includeUpload = true
    @State private var progress = SpeedTestProgress()
    @State private var runTask: Task<Void, Never>?

    private var isRunning: Bool {
        progress.phase.isRunning
    }

    private var resolvedCustomURL: URL? {
        NetworkDiagnostics.normalizeURL(customURLText)
    }

    private var canStart: Bool {
        preset != .custom || resolvedCustomURL != nil
    }

    private var phaseLabelKey: String {
        switch progress.phase {
        case .idle: "speedTest.phase.idle"
        case .latency: "speedTest.phase.latency"
        case .download: "speedTest.phase.download"
        case .upload: "speedTest.phase.upload"
        case .completed: "speedTest.phase.completed"
        case .failed: "speedTest.phase.failed"
        }
    }

    private var phaseTint: Color {
        switch progress.phase {
        case .idle: .secondary
        case .latency: .purple
        case .download: .orange
        case .upload: .blue
        case .completed: .green
        case .failed: .red
        }
    }

    var body: some View {
        PageScrollContainer {
            contextSection
            controlsSection
            metricsSection
        }
        .detailPageTitle("tools.speedTest")
        .onDisappear {
            stopTest()
        }
    }

    private var contextSection: some View {
        SurfaceSection {
            HStack(spacing: 10) {
                Circle()
                    .fill(model.tunnelStatus == .connected ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    if model.tunnelStatus == .connected {
                        Text(model.snapshot.activeProfile?.name ?? String(localized: "status.connected"))
                            .font(.subheadline.weight(.semibold))
                        Text("speedTest.context.tunnel")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("speedTest.context.directTitle")
                            .font(.subheadline.weight(.semibold))
                        Text("speedTest.context.directDescription")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                if model.tunnelStatus == .connected {
                    StatusPill(localizedKey: model.snapshot.overrides.mode.localizationKey, tint: .mint)
                        .equatable()
                }
            }
            .surfaceRow()
        }
    }

    private var controlsSection: some View {
        SurfaceSection {
            SectionHeaderLabel("speedTest.settings", systemImage: "slider.horizontal.3", tint: .orange)
        } content: {
            SettingsPickerRow(
                "speedTest.preset",
                selection: $preset,
                options: SpeedTestPreset.allCases.map { ($0, Text(LocalizedStringKey($0.localizationKey))) }
            )
            .disabled(isRunning)
            .surfaceRow()

            if preset == .custom {
                SurfaceDivider()
                VStack(alignment: .leading, spacing: 6) {
                    Text("speedTest.customURL")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("https://speed.cloudflare.com/__down?bytes=10000000", text: $customURLText)
                        .textFieldStyle(.roundedBorder)
                        .font(.callout.monospaced())
                        .disabled(isRunning)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        #endif
                }
                .surfaceRow()
            }

            if preset.supportsUpload {
                SurfaceDivider()
                PreferenceRow(
                    title: Text("speedTest.includeUpload"),
                    description: Text("speedTest.includeUpload.description")
                ) {
                    Toggle("speedTest.includeUpload", isOn: $includeUpload)
                        .labelsHidden()
                        .disabled(isRunning)
                }
                .surfaceRow()
            }

            SurfaceDivider()
            HStack(spacing: 10) {
                StatusPill(localizedKey: phaseLabelKey, tint: phaseTint)
                    .equatable()
                Spacer(minLength: 8)
                if isRunning {
                    Button(role: .destructive) {
                        stopTest()
                    } label: {
                        Label("tools.common.stop", systemImage: "stop.fill")
                    }
                    .contentActionButton()
                } else {
                    Button {
                        startTest()
                    } label: {
                        Label("speedTest.start", systemImage: "play.fill")
                    }
                    .contentActionButton(prominent: true)
                    .disabled(!canStart)
                }
            }
            .surfaceRow()

            if case let .failed(message) = progress.phase {
                SurfaceDivider()
                Label {
                    Text(verbatim: message)
                        .font(.caption)
                        .foregroundStyle(.red)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                }
                .surfaceRow()
            }
        }
    }

    private var metricsSection: some View {
        SurfaceSection {
            SectionHeaderLabel("speedTest.results", systemImage: "speedometer", tint: .orange)
        } content: {
            VStack(spacing: 12) {
                HStack(spacing: 16) {
                    speedReadout(
                        title: "traffic.download",
                        mbps: progress.downloadMbps,
                        peakMbps: progress.peakDownloadMbps,
                        bytes: progress.downloadedBytes,
                        tint: .orange
                    )
                    Divider()
                        .frame(height: 54)
                        .opacity(0.6)
                    speedReadout(
                        title: "traffic.upload",
                        mbps: progress.uploadMbps,
                        peakMbps: progress.peakUploadMbps,
                        bytes: progress.uploadedBytes,
                        tint: .blue
                    )
                }

                ProgressView(value: min(max(progress.progress, 0), 1))
                    .tint(phaseTint)
            }
            .surfaceRow()

            SurfaceDivider()
            HStack(spacing: 12) {
                DiagnosticMetricTile(
                    title: "speedTest.idleLatency",
                    value: progress.idleLatencyMs.map(formattedMs) ?? "—",
                    tint: progress.idleLatencyMs.map(latencyTint(for:)) ?? .primary
                )
                DiagnosticMetricTile(
                    title: "speedTest.jitter",
                    value: progress.jitterMs.map(formattedMs) ?? "—"
                )
                DiagnosticMetricTile(
                    title: "speedTest.transferred",
                    value: byteCount(progress.downloadedBytes + progress.uploadedBytes)
                )
            }
            .surfaceRow()

            if !progress.downloadSamples.isEmpty || !progress.uploadSamples.isEmpty {
                SurfaceDivider()
                VStack(alignment: .leading, spacing: 10) {
                    if !progress.downloadSamples.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("traffic.download")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(verbatim: String(format: "%.1f Mbps peak", progress.peakDownloadMbps))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            DiagnosticSparkline(values: progress.downloadSamples, tint: .orange, height: 60)
                        }
                    }

                    if !progress.uploadSamples.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("traffic.upload")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text(verbatim: String(format: "%.1f Mbps peak", progress.peakUploadMbps))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            DiagnosticSparkline(values: progress.uploadSamples, tint: .blue, height: 60)
                        }
                    }
                }
                .surfaceRow()
            }
        }
    }

    private func speedReadout(
        title: LocalizedStringKey,
        mbps: Double,
        peakMbps: Double,
        bytes: Int64,
        tint: Color
    ) -> some View {
        let mbPerSec = mbps / 8.0
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(verbatim: mbps > 0 ? String(format: "%.1f", mbps) : "—")
                    .font(.system(size: 28, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(mbps > 0 ? tint : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(verbatim: "Mbps")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Text(verbatim: bytes > 0 ? String(format: "%.2f MB/s · %@", mbPerSec, byteCount(bytes)) : (peakMbps > 0 ? String(format: "%.1f Mbps", peakMbps) : "—"))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func startTest() {
        stopTest()
        let selectedPreset = preset
        let customURL = resolvedCustomURL
        let withUpload = includeUpload
        progress = SpeedTestProgress(phase: .latency)

        runTask = Task {
            await SpeedTestRunner.run(
                preset: selectedPreset,
                customURL: customURL,
                includeUpload: withUpload
            ) { updated in
                progress = updated
            }
            runTask = nil
        }
    }

    private func stopTest() {
        runTask?.cancel()
        runTask = nil
        if progress.phase.isRunning {
            progress.phase = .idle
        }
    }
}
