import SwiftUI

/// Smooth Canvas sparkline with subtle gradient fill and baseline for live throughput, RTT, and memory.
struct DiagnosticSparkline: View {
    let values: [Double]
    let tint: Color
    var height: CGFloat = 58
    var minimumPeak: Double = 1

    var body: some View {
        Canvas { context, size in
            let baselineY = size.height - 2
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: baselineY))
            baseline.addLine(to: CGPoint(x: size.width, y: baselineY))
            context.stroke(baseline, with: .color(Color.primary.opacity(0.08)), lineWidth: 1)

            guard !values.isEmpty else { return }
            let peak = max(values.max() ?? minimumPeak, minimumPeak)
            let drawableHeight = max(size.height - 8, 4)

            let points: [CGPoint]
            if values.count == 1 {
                let y = baselineY - CGFloat(values[0] / peak) * drawableHeight
                points = [CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y)]
            } else {
                let stepX = size.width / CGFloat(values.count - 1)
                points = values.enumerated().map { index, value in
                    let clamped = max(0, min(value / peak, 1))
                    let x = CGFloat(index) * stepX
                    let y = baselineY - CGFloat(clamped) * drawableHeight
                    return CGPoint(x: x, y: y)
                }
            }

            var linePath = Path()
            linePath.move(to: points[0])
            for point in points.dropFirst() {
                linePath.addLine(to: point)
            }

            var areaPath = linePath
            areaPath.addLine(to: CGPoint(x: points.last!.x, y: baselineY))
            areaPath.addLine(to: CGPoint(x: points[0].x, y: baselineY))
            areaPath.closeSubpath()

            context.fill(
                areaPath,
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.28), tint.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: baselineY)
                )
            )
            context.stroke(
                linePath,
                with: .color(tint),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )

            if let last = points.last {
                let dotRect = CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)
                context.fill(Path(ellipseIn: dotRect), with: .color(tint))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Compact summary metric tile used in Speed Test, Ping, and Rules headers.
struct DiagnosticMetricTile: View {
    let title: LocalizedStringKey
    let value: String
    var subtitle: String? = nil
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(verbatim: value)
                .font(.headline.monospacedDigit().weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Copy button with a brief green checkmark confirmation state.
struct DiagnosticCopyButton: View {
    let text: String
    var compact: Bool = false
    var labelKey: LocalizedStringKey = "tools.common.copy"
    @State private var copied = false
    @State private var resetTask: Task<Void, Never>?

    var body: some View {
        Button {
            DiagnosticClipboard.copy(text)
            copied = true
            resetTask?.cancel()
            resetTask = Task {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if !Task.isCancelled {
                    copied = false
                }
            }
        } label: {
            if compact {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(copied ? Color.green : Color.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            } else {
                Label(
                    copied ? "tools.common.copied" : labelKey,
                    systemImage: copied ? "checkmark" : "doc.on.doc"
                )
            }
        }
        .modifier(CopyButtonStyleModifier(compact: compact))
        .accessibilityLabel(Text(copied ? "tools.common.copied" : labelKey))
        .onDisappear { resetTask?.cancel() }
    }
}

private struct CopyButtonStyleModifier: ViewModifier {
    let compact: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if compact {
            content.buttonStyle(.plain)
        } else {
            content.contentActionButton()
        }
    }
}

/// Standard key/value row inside a diagnostic `SurfaceSection`.
struct DiagnosticKeyValueRow: View {
    let title: LocalizedStringKey
    let value: String
    var monospaced: Bool = false
    var badge: String? = nil
    var badgeTint: Color = .orange
    var copyable: Bool = false

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                if let badge {
                    StatusPill(verbatim: badge, tint: badgeTint)
                        .equatable()
                }
                Text(verbatim: value)
                    .font(monospaced ? .callout.monospaced() : .callout)
                    .fontWeight(.medium)
                    .multilineTextAlignment(.trailing)
                    .textSelection(.enabled)
                    .lineLimit(2)
                if copyable && !value.isEmpty && value != "—" {
                    DiagnosticCopyButton(text: value, compact: true)
                }
            }
        }
        .surfaceRow()
    }
}

/// Small pill chip for quick target presets or filter toggles.
struct DiagnosticPresetChip: View {
    @Environment(\.colorScheme) private var colorScheme
    let label: String
    var isSelected: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: label)
                .font(.caption.weight(.medium))
                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    isSelected
                        ? Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.14)
                        : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
    }
}

/// Proportional waterfall bar visualization for HTTP request timing phases.
struct DiagnosticTimingWaterfall: View {
    let timing: HTTPTimingBreakdown

    private struct PhaseItem: Identifiable {
        let id: String
        let titleKey: LocalizedStringKey
        let valueMs: Double
        let offsetMs: Double
        let color: Color
    }

    private var phases: [PhaseItem] {
        var result: [PhaseItem] = []
        var cursor: Double = 0
        if let dns = timing.dnsMs {
            result.append(PhaseItem(id: "dns", titleKey: "httpProbe.phase.dns", valueMs: dns, offsetMs: cursor, color: .purple))
            cursor += dns
        }
        if let tcp = timing.tcpMs {
            result.append(PhaseItem(id: "tcp", titleKey: "httpProbe.phase.tcp", valueMs: tcp, offsetMs: cursor, color: .blue))
            cursor += tcp
        }
        if let tls = timing.tlsMs {
            result.append(PhaseItem(id: "tls", titleKey: "httpProbe.phase.tls", valueMs: tls, offsetMs: cursor, color: .teal))
            cursor += tls
        }
        if let ttfb = timing.ttfbMs {
            result.append(PhaseItem(id: "ttfb", titleKey: "httpProbe.phase.ttfb", valueMs: ttfb, offsetMs: cursor, color: .orange))
            cursor += ttfb
        }
        if let download = timing.downloadMs {
            result.append(PhaseItem(id: "download", titleKey: "httpProbe.phase.download", valueMs: download, offsetMs: cursor, color: .green))
        }
        return result
    }

    private var totalDuration: Double {
        if let total = timing.totalMs, total > 0 { return total }
        let sum = phases.reduce(0.0) { $0 + $1.valueMs }
        return max(sum, 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(phases) { phase in
                HStack(spacing: 10) {
                    Text(phase.titleKey)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)

                    GeometryReader { proxy in
                        let width = proxy.size.width
                        let startX = min(CGFloat(phase.offsetMs / totalDuration) * width, max(0, width - 4))
                        let barWidth = max(4, CGFloat(phase.valueMs / totalDuration) * width)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 8)
                            Capsule()
                                .fill(phase.color)
                                .frame(width: min(barWidth, max(4, width - startX)), height: 8)
                                .offset(x: startX)
                        }
                        .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 14)

                    Text(verbatim: formattedMs(phase.valueMs))
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.primary)
                        .frame(width: 64, alignment: .trailing)
                }
            }

            if let total = timing.totalMs {
                SurfaceDivider(leadingInset: 0)
                HStack {
                    Text("httpProbe.phase.total")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(verbatim: formattedMs(total))
                        .font(.callout.monospacedDigit().weight(.semibold))
                }
            }
        }
        .surfaceRow()
    }
}

func formattedMs(_ ms: Double) -> String {
    if ms >= 100 {
        return String(format: "%.0f ms", ms)
    }
    return String(format: "%.1f ms", ms)
}

func latencyTint(for ms: Double) -> Color {
    if ms < 150 { return .green }
    if ms < 350 { return .orange }
    return .red
}
