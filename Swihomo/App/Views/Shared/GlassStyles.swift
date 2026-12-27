/// Shared surfaces follow the HIG layering rule: glass is the functional layer for controls, floating overlays, and Home/Tools navigation tiles; `contentCard` / `SurfaceSection` is the content layer.

import SwiftUI

/// Settings row: title + control on one line, description on its own line below.
/// Shared by Preferences, Overrides, and iCloud Sync so settings surfaces stay identical.
struct PreferenceRow<Control: View>: View {
    let title: Text
    let description: Text?
    let descriptionColor: Color
    @ViewBuilder var control: Control

    init(
        title: Text,
        description: Text? = nil,
        descriptionColor: Color = .secondary,
        @ViewBuilder control: () -> Control
    ) {
        self.title = title
        self.description = description
        self.descriptionColor = descriptionColor
        self.control = control()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 12) {
                title
                Spacer(minLength: 8)
                control
            }
            if let description {
                description
                    .font(.caption)
                    .foregroundStyle(descriptionColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Section header: icon + title with tight, fixed spacing — Label's
/// icon-to-text gap renders too wide inside section headers.
struct SectionHeaderLabel: View {
    let title: Text
    let systemImage: String
    let tint: Color

    init(_ titleKey: LocalizedStringKey, systemImage: String, tint: Color = .secondary) {
        self.title = Text(titleKey)
        self.systemImage = systemImage
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 7) {
            // Fixed slot: SF Symbol widths vary, so icons would otherwise push the
            // titles out of vertical alignment across sections.
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 20)
            title
                .font(.headline.weight(.semibold))
        }
    }
}

/// Single-line menu picker used across settings rows so iOS renders multi-word values
/// like "System Default" cleanly on one line without UIKit baseline drift.
struct SettingsMenuPicker<Selection: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Selection
    let options: [(value: Selection, label: Text)]

    init(_ title: LocalizedStringKey, selection: Binding<Selection>, options: [(Selection, Text)]) {
        self.title = title
        self._selection = selection
        self.options = options.map { (value: $0.0, label: $0.1) }
    }

    private var selectedLabel: Text {
        options.first(where: { $0.value == selection })?.label ?? Text(verbatim: "")
    }

    var body: some View {
        #if os(iOS)
        Menu {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { option in
                    option.label.tag(option.value)
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 5) {
                selectedLabel
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
            .fixedSize(horizontal: true, vertical: true)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(title))
        .accessibilityValue(selectedLabel)
        #else
        Picker(title, selection: $selection) {
            ForEach(options, id: \.value) { option in
                option.label.tag(option.value)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
        #endif
    }
}

/// Settings-row picker laid out cleanly inside `SurfaceSection` with an explicit menu style
/// so press-and-hold stays native on both platforms.
struct SettingsPickerRow<Selection: Hashable>: View {
    let title: LocalizedStringKey
    @Binding var selection: Selection
    let options: [(value: Selection, label: Text)]

    init(_ title: LocalizedStringKey, selection: Binding<Selection>, options: [(Selection, Text)]) {
        self.title = title
        self._selection = selection
        self.options = options.map { (value: $0.0, label: $0.1) }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            SettingsMenuPicker(
                title,
                selection: $selection,
                options: options.map { ($0.value, $0.label) }
            )
        }
    }
}

/// Full-width clickable link row for `SurfaceSection` cards.
struct SurfaceLinkRow: View {
    let titleKey: LocalizedStringKey
    let destination: URL

    var body: some View {
        Link(destination: destination) {
            HStack(spacing: 10) {
                Text(titleKey)
                    .foregroundStyle(Color.accentColor)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .surfaceRow()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// Tighter than the roomy grouped-Form section defaults. Kept for any remaining list callers.
    func compactSectionSpacing() -> some View {
        #if os(iOS)
        self.listSectionSpacing(14)
        #else
        self
        #endif
    }

    /// Standard row padding inside a `SurfaceSection`.
    func surfaceRow() -> some View {
        #if os(macOS)
        self.padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
        #else
        self.padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
        #endif
    }
}

enum SurfaceMetrics {
    // Platform-tuned concentric radii: macOS pointer surfaces stay tighter; iOS touch surfaces are rounder.
    #if os(macOS)
    static let panelCornerRadius: Double = 18
    static let sectionCornerRadius: Double = 16
    static let boxCornerRadius: Double = 14
    static let rowCornerRadius: Double = 11
    static let pageHorizontalPadding: CGFloat = 20
    static let darkCanvasRGB: (red: Double, green: Double, blue: Double) = (0.115, 0.118, 0.130)
    static let lightCanvasRGB: (red: Double, green: Double, blue: Double) = (0.935, 0.940, 0.952)
    static let darkCardOverlayAlpha: Double = 0.075

    /// Opaque dark card fill pre-composited from `white.opacity(darkCardOverlayAlpha)` over
    /// `PageCanvasBackground` (`darkCanvasRGB`), preventing double-blended seams between
    /// overlapping card segments on macOS Dark Mode.
    static var opaqueDarkCardFill: Color {
        let a = darkCardOverlayAlpha
        return Color(
            red: darkCanvasRGB.red * (1 - a) + a,
            green: darkCanvasRGB.green * (1 - a) + a,
            blue: darkCanvasRGB.blue * (1 - a) + a
        )
    }
    #else
    static let panelCornerRadius: Double = 22
    static let sectionCornerRadius: Double = 22
    static let boxCornerRadius: Double = 20
    static let rowCornerRadius: Double = 15
    static let pageHorizontalPadding: CGFloat = 16
    #endif

    static let pageMaxWidth: CGFloat = 820

    /// Computes a nested corner radius concentric with its enclosing container.
    static func concentricRadius(outer: Double, inset: Double) -> Double {
        max(8, outer - inset)
    }

    /// Semantic content-surface fill fallback.
    static var contentCardFill: Color {
        #if os(macOS)
        Color(nsColor: .quaternarySystemFill)
        #else
        Color(uiColor: .secondarySystemGroupedBackground)
        #endif
    }

    static var contentCardStroke: Color {
        Color.primary.opacity(0.07)
    }
}

extension EdgeInsets {
    /// Standard content insets for a settings row inside a grouped section.
    static var settingsRow: EdgeInsets { EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12) }
}

/// Adaptive window canvas providing clean tonal contrast behind elevated cards and
/// Liquid Glass toolbars / scroll-edge blur with zero GPU blur cost.
struct PageCanvasBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        #else
        (colorScheme == .dark
            ? Color(red: SurfaceMetrics.darkCanvasRGB.red, green: SurfaceMetrics.darkCanvasRGB.green, blue: SurfaceMetrics.darkCanvasRGB.blue)
            : Color(red: SurfaceMetrics.lightCanvasRGB.red, green: SurfaceMetrics.lightCanvasRGB.green, blue: SurfaceMetrics.lightCanvasRGB.blue))
            .ignoresSafeArea()
            .allowsHitTesting(false)
        #endif
    }
}

/// Scrollable detail-page container replacing macOS's flaky NSTableView-backed grouped `Form`.
/// Every child `SurfaceSection` renders explicitly clipped continuous-rounded cards.
struct PageScrollContainer<Content: View>: View {
    let maxWidth: CGFloat
    let spacing: CGFloat
    @ViewBuilder let content: Content

    init(
        maxWidth: CGFloat = SurfaceMetrics.pageMaxWidth,
        spacing: CGFloat = 20,
        @ViewBuilder content: () -> Content
    ) {
        self.maxWidth = maxWidth
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .uniformTopScrollEdge()
        .background(PageCanvasBackground())
    }
}

/// Explicitly rounded grouped section card that never loses its corner radius on macOS.
struct SurfaceSection<Header: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content
    private let hasHeader: Bool

    init(
        @ViewBuilder header: () -> Header,
        @ViewBuilder content: () -> Content
    ) {
        self.header = header()
        self.content = content()
        self.hasHeader = true
    }

    init(@ViewBuilder content: () -> Content) where Header == EmptyView {
        self.header = EmptyView()
        self.content = content()
        self.hasHeader = false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasHeader {
                header
                    .padding(.horizontal, 6)
            }

            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .toggleStyle(.switch)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentCard(cornerRadius: SurfaceMetrics.sectionCornerRadius)
        }
    }
}

/// Subtle leading-inset divider separating rows inside a `SurfaceSection`.
struct SurfaceDivider: View {
    var leadingInset: CGFloat = 16

    var body: some View {
        Divider()
            .opacity(0.6)
            .padding(.leading, leadingInset)
    }
}

/// Lightweight GPU-only spring press feedback for interactive rows and cards.
struct InteractivePressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var pressedScale: CGFloat = 0.98

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78),
                value: configuration.isPressed
            )
    }
}

/// Subtle native-feeling highlight and gentle spring press for clickable rows inside `SurfaceSection`.
struct SurfaceRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.primary.opacity(0.06) : Color.clear)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.992 : 1.0)
            .animation(
                reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80),
                value: configuration.isPressed
            )
    }
}

/// Collects sidebar row bounds anchors so one persistent selection pill can
/// animate symmetrically in both directions without `matchedGeometryEffect` tree-order glitches.
struct SidebarRowBoundsKey<ID: Hashable>: PreferenceKey {
    static var defaultValue: [ID: Anchor<CGRect>] { [:] }

    static func reduce(value: inout [ID: Anchor<CGRect>], nextValue: () -> [ID: Anchor<CGRect>]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Persistent gradient-masked sidebar selection pill whose solid tint color animates smoothly.
struct SidebarSelectionPill: View {
    @Environment(\.colorScheme) private var colorScheme
    let tint: Color

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
    }

    var body: some View {
        shape
            .fill(tint.opacity(colorScheme == .dark ? 0.34 : 0.22))
            .mask {
                LinearGradient(
                    colors: [.white, .white.opacity(0.42)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            }
            .overlay {
                shape
                    .strokeBorder(
                        tint.opacity(colorScheme == .dark ? 0.52 : 0.36),
                        lineWidth: 0.9
                    )
                    .mask {
                        LinearGradient(
                            colors: [.white, .white.opacity(0.32)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    }
            }
    }
}

/// Elevated content card with crisp edge definition, guaranteed continuous corner clipping
/// when requested, and a soft diffused Light Mode shadow cast only by the rounded-rect primitive.
private struct SurfaceCardStyle: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: Double
    let tint: Color?
    let isSelected: Bool
    let clipContent: Bool

    private var fillColor: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        if colorScheme == .dark {
            Color.white.opacity(SurfaceMetrics.darkCardOverlayAlpha)
        } else {
            Color.white
        }
        #endif
    }

    private var borderGradient: LinearGradient {
        if colorScheme == .dark {
            LinearGradient(
                colors: [
                    Color.white.opacity(0.18),
                    Color.white.opacity(0.10),
                    Color.white.opacity(0.07)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            LinearGradient(
                colors: [
                    Color.black.opacity(0.085),
                    Color.black.opacity(0.095),
                    Color.black.opacity(0.125)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(fillColor)
                    if let tint, isSelected {
                        shape.fill(tint.opacity(colorScheme == .dark ? 0.16 : 0.10))
                    }
                }
            }
            .modifier(CardContentClip(shape: shape, enabled: clipContent))
            .overlay {
                if isSelected {
                    shape.strokeBorder(
                        (tint ?? .accentColor).opacity(colorScheme == .dark ? 0.62 : 0.55),
                        lineWidth: 1.25
                    )
                } else {
                    shape.strokeBorder(borderGradient, lineWidth: colorScheme == .dark ? 1 : 0.9)
                }
            }
            .background {
                if colorScheme == .light {
                    // Soft diffused shadow cast only by the pure RoundedRectangle primitive
                    // (never the composite content subtree), avoiding hard shelf edges and
                    // preserving fast analytic rounded-rect shadows.
                    shape
                        .fill(fillColor)
                        .shadow(color: Color.black.opacity(0.055), radius: 11, x: 0, y: 3)
                }
            }
    }
}

private struct CardContentClip<S: Shape>: ViewModifier {
    let shape: S
    let enabled: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.clipShape(shape)
        } else {
            content
        }
    }
}

/// Concentric tinted SF Symbol badge shared across cards, headers, and rows.
struct IconBadge: View, Equatable {
    let systemName: String
    let tint: Color
    var size: CGFloat = 38
    var iconSize: CGFloat = 18
    var cornerRadius: Double = 11

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: iconSize, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                tint.opacity(0.14),
                in: RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// Compact capsule badge for statuses, counts, and routing tags.
struct StatusPill: View, Equatable {
    private let localizedKey: String?
    private let verbatimText: String?
    let tint: Color
    let systemImage: String?

    init(
        localizedKey: String,
        tint: Color,
        systemImage: String? = nil
    ) {
        self.localizedKey = localizedKey
        self.verbatimText = nil
        self.tint = tint
        self.systemImage = systemImage
    }

    init(
        verbatim: String,
        tint: Color,
        systemImage: String? = nil
    ) {
        self.localizedKey = nil
        self.verbatimText = verbatim
        self.tint = tint
        self.systemImage = systemImage
    }

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
            }
            if let localizedKey {
                Text(LocalizedStringKey(localizedKey))
            } else if let verbatimText {
                Text(verbatim: verbatimText)
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(tint)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(tint.opacity(0.13), in: Capsule())
    }
}

/// Lightweight single-pass capsule bar visualizing subscription usage without GeometryReader or gauges.
struct SubscriptionUsageBar: View, Equatable {
    @Environment(\.colorScheme) private var colorScheme
    let fraction: Double

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.fraction == rhs.fraction
    }

    private var clampedFraction: Double {
        min(max(fraction, 0), 1)
    }

    private var barTint: Color {
        if clampedFraction >= 0.95 { return .red }
        if clampedFraction >= 0.8 { return .orange }
        return .accentColor
    }

    var body: some View {
        let trackColor = colorScheme == .dark ? Color.white.opacity(0.12) : Color.black.opacity(0.09)
        let fraction = clampedFraction
        let fillTint = barTint

        Canvas { context, size in
            let radius = size.height / 2
            let trackRect = CGRect(origin: .zero, size: size)
            context.fill(
                Path(roundedRect: trackRect, cornerRadius: radius),
                with: .color(trackColor)
            )
            if fraction > 0 {
                let fillWidth = min(max(size.width * fraction, size.height), size.width)
                let fillRect = CGRect(x: 0, y: 0, width: fillWidth, height: size.height)
                context.fill(
                    Path(roundedRect: fillRect, cornerRadius: radius),
                    with: .color(fillTint)
                )
            }
        }
        .frame(height: 5)
        .accessibilityHidden(true)
    }
}

/// Emits a fixed toolbar spacer on iOS/macOS 26+ to separate distinct toolbar
/// actions into separate Liquid Glass capsules.
struct ToolbarGroupSpacer: ToolbarContent {
    let placement: ToolbarItemPlacement

    init(placement: ToolbarItemPlacement = .automatic) {
        self.placement = placement
    }

    var body: some ToolbarContent {
        if #available(iOS 26.0, macOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: placement)
        }
    }
}

extension View {
    /// Freezes `frozen` to `value` while a scroll is in flight and releases it back to nil
    /// on idle, so high-frequency updates never invalidate list cells mid-scroll.
    /// Requires iOS 18/macOS 15; older systems fall through to live updates.
    @ViewBuilder
    func freezeWhileScrolling<Value: Equatable>(_ value: Value, into frozen: Binding<Value?>) -> some View {
        if #available(iOS 18, macOS 15, *) {
            self.onScrollPhaseChange { _, phase in
                if phase == .idle {
                    frozen.wrappedValue = nil
                } else if frozen.wrappedValue == nil {
                    frozen.wrappedValue = value
                }
            }
        } else {
            self
        }
    }

    /// Pins the top scroll-edge effect to the soft style (progressive blur). Every page uses
    /// ScrollView/Form containers, so the window no longer latches the style of the last-visited page.
    /// macOS only: iOS must keep the default automatic style — pinning .soft leaves the
    /// navigation bar fully transparent on iOS 27.
    @ViewBuilder
    func uniformTopScrollEdge() -> some View {
#if os(macOS)
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
#else
        self
#endif
    }

    /// Elevated content-layer card with crisp edge definition and optional continuous clipping.
    /// Casts a soft Light Mode shadow only from the rounded-rect primitive (never composite content).
    func contentCard(
        cornerRadius: Double = SurfaceMetrics.boxCornerRadius,
        tint: Color? = nil,
        isSelected: Bool = false,
        clipContent: Bool = true
    ) -> some View {
        modifier(SurfaceCardStyle(cornerRadius: cornerRadius, tint: tint, isSelected: isSelected, clipContent: clipContent))
    }

    /// Functional-layer Liquid Glass tile for Home/Tools navigation cards.
    @ViewBuilder
    func liquidGlassTile(
        cornerRadius: Double = SurfaceMetrics.panelCornerRadius,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            let glass = interactive ? base.interactive() : base
            glassEffect(glass, in: .rect(cornerRadius: CGFloat(cornerRadius)))
        } else {
            let shape = RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
            background {
                ZStack {
                    shape.fill(.regularMaterial)
                    if let tint {
                        shape.fill(tint)
                    }
                }
            }
            .overlay {
                shape.stroke(SurfaceMetrics.contentCardStroke, lineWidth: 1)
            }
        }
    }

    /// Functional-layer floating bar surface for overlays (`ErrorBanner`, `OverridesSaveBar`).
    /// Omits manual borders/drop shadows on 26+ so native Liquid Glass rim lighting stays crisp.
    @ViewBuilder
    func liquidGlassFloatingBar(
        tint: Color? = nil,
        cornerRadius: Double = SurfaceMetrics.panelCornerRadius
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            let glass: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            glassEffect(glass, in: .rect(cornerRadius: CGFloat(cornerRadius)))
        } else {
            let shape = RoundedRectangle(cornerRadius: CGFloat(cornerRadius), style: .continuous)
            background {
                ZStack {
                    shape.fill(.regularMaterial)
                    if let tint {
                        shape.fill(tint)
                    }
                }
            }
            .overlay {
                shape.stroke(SurfaceMetrics.contentCardStroke, lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.14), radius: 14, y: 5)
        }
    }

    /// Capsule Liquid Glass overlay badge (e.g. over live camera previews).
    @ViewBuilder
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            let base: Glass = tint.map { Glass.regular.tint($0) } ?? .regular
            let glass = interactive ? base.interactive() : base
            glassEffect(glass, in: .capsule)
        } else {
            background {
                ZStack {
                    Capsule().fill(.regularMaterial)
                    if let tint {
                        Capsule().fill(tint)
                    }
                }
            }
        }
    }

    /// Native Liquid Glass button for floating overlays and chrome actions ONLY.
    /// Never use inside scrolling list/grid rows (use `contentActionButton` instead).
    @ViewBuilder
    func liquidGlassActionButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// Lightweight capsule control button for scrolling content cards (zero offscreen glass shaders).
    @ViewBuilder
    func contentActionButton(prominent: Bool = false) -> some View {
        if prominent {
            buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
        } else {
            buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
    }

    /// Places a persistent floating bar in the system safe-area bar slot on 26+,
    /// falling back to `safeAreaInset` on older releases.
    @ViewBuilder
    func liquidGlassSafeAreaBar<Bar: View>(
        edge: VerticalEdge,
        @ViewBuilder content: () -> Bar
    ) -> some View {
        if #available(iOS 26.0, macOS 26.0, *) {
            safeAreaBar(edge: edge, content: content)
        } else {
            safeAreaInset(edge: edge, spacing: 0, content: content)
        }
    }

    /// Enables scroll-down tab bar minimization on iOS 26+ compact layouts.
    @ViewBuilder
    func liquidGlassTabBarBehavior() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
