#if os(macOS)
import AppKit
import SwiftUI

/// Enter/leave direction of a layer swap; neutral is the plain cross-fade.
enum LayerSwapDirection {
    case neutral, push, pop
}

/// Generic page host with a GPU-composited swap: each page lives in its own
/// NSHostingController (its own view graph) and switching pages animates the
/// backing LAYERS only — transform and opacity — so there is no SwiftUI
/// re-layout and no bitmap rasterization. Glass-heavy pages swap without
/// dropping frames, unlike SwiftUI .transition which re-renders both trees
/// every frame.
///
/// Push/pop replicate the iOS navigation stack: the incoming page slides in
/// over the outgoing one on a near-critically-damped spring (springy velocity
/// curve, no visible overshoot), while the outgoing page parallax-slides a
/// quarter width underneath. Neutral cross-fades with a slight rise, like the
/// detail column's switches.
///
/// Pages stay transparent: the split view column's own glass background shows
/// through exactly as it does without this host. Because glass pages are
/// see-through, the UNDERNEATH page wears a mask that tracks the top page's
/// leading edge — the mask springs with the same parameters, so it stays in
/// perfect sync — and the bottom page never bleeds through the top one.
///
/// Usage:
///     LayerSwapHost(selection: drilled, direction: drilled ? .push : .pop) { isDrilled in
///         if isDrilled { DetailView() } else { ListView() }
///     }
struct LayerSwapHost<Selection: Hashable, Content: View>: NSViewControllerRepresentable {
    let selection: Selection
    let direction: LayerSwapDirection
    var shouldCache: (Selection) -> Bool = { _ in true }
    var usesOpaquePages: Bool = false
    @ViewBuilder let content: (Selection) -> Content

    // Hosting controllers do NOT inherit the SwiftUI environment on their own;
    // capture it whole and re-apply per page.
    @Environment(\.self) private var environment

    func makeNSViewController(context: Context) -> LayerSwapViewController<Selection, Content> {
        let controller = LayerSwapViewController(
            selection: selection,
            shouldCache: shouldCache,
            usesOpaquePages: usesOpaquePages,
            content: content
        )
        controller.environment = environment
        return controller
    }

    func updateNSViewController(_ controller: LayerSwapViewController<Selection, Content>, context: Context) {
        // Hosting controllers do not track the SwiftUI environment on their
        // own, and pages are CACHED — without this, a theme/appearance change
        // never reaches an already-built page (stale glass rendering until the
        // page is destroyed). Re-applying the root view is diffed by SwiftUI,
        // so state survives; it is skipped entirely when none of the consumed
        // environment values changed.
        controller.environment = environment
        controller.reapplyEnvironment()
        controller.show(selection, direction: direction)
    }
}

/// The environment inputs cached pages actually consume. `EnvironmentValues`
/// is not Equatable, so the controller snapshots the concrete values whose
/// change must reach an already-built page — appearance (theme/system dark
/// mode), localization, and the accessibility/layout values the pages read.
private struct LayerSwapEnvironmentSnapshot: Equatable {
    let colorScheme: ColorScheme
    let colorSchemeContrast: ColorSchemeContrast
    let locale: Locale
    let calendar: Calendar
    let timeZone: TimeZone
    let layoutDirection: LayoutDirection
    let horizontalSizeClass: UserInterfaceSizeClass?
    let verticalSizeClass: UserInterfaceSizeClass?
    let displayScale: CGFloat
    let pixelLength: CGFloat
    let dynamicTypeSize: DynamicTypeSize
    let legibilityWeight: LegibilityWeight?
    let accessibilityReduceMotion: Bool
    let accessibilityReduceTransparency: Bool
    let accessibilityDifferentiateWithoutColor: Bool

    init(_ environment: EnvironmentValues) {
        colorScheme = environment.colorScheme
        colorSchemeContrast = environment.colorSchemeContrast
        locale = environment.locale
        calendar = environment.calendar
        timeZone = environment.timeZone
        layoutDirection = environment.layoutDirection
        horizontalSizeClass = environment.horizontalSizeClass
        verticalSizeClass = environment.verticalSizeClass
        displayScale = environment.displayScale
        pixelLength = environment.pixelLength
        dynamicTypeSize = environment.dynamicTypeSize
        legibilityWeight = environment.legibilityWeight
        accessibilityReduceMotion = environment.accessibilityReduceMotion
        accessibilityReduceTransparency = environment.accessibilityReduceTransparency
        accessibilityDifferentiateWithoutColor = environment.accessibilityDifferentiateWithoutColor
    }
}

final class LayerSwapViewController<Selection: Hashable, Content: View>: NSViewController {
    var environment: EnvironmentValues? {
        didSet {
            // No page has been built yet, so none can hold a stale environment:
            // start the snapshot in sync instead of re-applying once for nothing.
            if pages.isEmpty, let environment {
                latestEnvironmentSnapshot = LayerSwapEnvironmentSnapshot(environment)
            }
        }
    }

    private let content: (Selection) -> Content
    private let shouldCache: (Selection) -> Bool
    private let usesOpaquePages: Bool
    private(set) var selection: Selection
    private var pages: [Selection: NSHostingController<AnyView>] = [:]
    /// Latest environment snapshot received from the enclosing SwiftUI graph.
    private var latestEnvironmentSnapshot: LayerSwapEnvironmentSnapshot?
    /// Per-page environment snapshot so off-screen cached pages update lazily when revisited.
    private var appliedEnvironments: [Selection: LayerSwapEnvironmentSnapshot] = [:]
    private weak var currentView: NSView?
    private weak var currentPage: NSHostingController<AnyView>?

    init(
        selection: Selection,
        shouldCache: @escaping (Selection) -> Bool = { _ in true },
        usesOpaquePages: Bool = false,
        content: @escaping (Selection) -> Content
    ) {
        self.selection = selection
        self.shouldCache = shouldCache
        self.usesOpaquePages = usesOpaquePages
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        view = NSView()
        // Sliding pages travel past the container edge; clip so they never
        // paint over the neighbouring column.
        view.wantsLayer = true
        view.layer?.masksToBounds = true
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(hostingController(for: selection))
        currentPage = pages[selection]
        show(selection, direction: .neutral)
    }

    func show(_ new: Selection, direction: LayerSwapDirection) {
        guard isViewLoaded else { return }
        guard new != selection || currentView == nil else { return }
        let isInitial = currentView == nil
        let previousSelection = selection
        selection = new

        let page = hostingController(for: new)
        let newView = page.view
        newView.frame = view.bounds
        newView.autoresizingMask = [.width, .height]

        let oldView = currentView
        let oldPage = currentPage

        // Containment follows visibility: more than one child hosting controller
        // makes every cached page bridge its title/toolbar into the shared
        // window chrome at once (wrong titles, duplicate items).
        if oldPage !== page {
            oldPage?.removeFromParent()
            if page.parent !== self {
                addChild(page)
            }
        }

        // iOS stacking: on push the incoming page covers the outgoing one; on
        // pop the incoming page slides back in UNDER the departing page.
        if newView.superview !== view {
            if direction == .pop, let oldView {
                view.addSubview(newView, positioned: .below, relativeTo: oldView)
            } else {
                view.addSubview(newView)
            }
        }
        currentView = newView
        currentPage = page

        // Reset model values first without implicit AppKit actions so cached
        // pages never snap back or fight the incoming spring animation.
        if let layer = newView.layer {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeAnimation(forKey: "pageTransition")
            layer.removeAnimation(forKey: "pageTransitionTransform")
            layer.removeAnimation(forKey: "pageTransitionOpacity")
            layer.opacity = 1
            layer.transform = CATransform3DIdentity
            layer.mask = nil
            CATransaction.commit()
        }

        // Complete initial SwiftUI layout before attaching CAAnimations so
        // frame 0 of the transition does not hitch on first-visit layout work.
        newView.layoutSubtreeIfNeeded()

        let animate = !isInitial && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let width = view.bounds.width
        // iOS push geometry: the incoming page travels the full width over the
        // old one; the outgoing page parallax-slides only a quarter width.
        let newFromX: CGFloat = direction == .push ? width : (direction == .pop ? -width / 4 : 0)
        let oldToX: CGFloat = direction == .push ? -width / 4 : (direction == .pop ? width : 0)

        var duration: CFTimeInterval = 0.24
        if animate, let layer = newView.layer {
            if direction == .neutral {
                // Separate transform spring and opacity ease-out so spring physics stay pure.
                let spring = Self.neutralSpring(keyPath: "transform")
                spring.fromValue = NSValue(caTransform3D: Self.centeredTransform(bounds: view.bounds, scale: 0.985, translateY: -14))
                spring.toValue = NSValue(caTransform3D: CATransform3DIdentity)
                layer.add(spring, forKey: "pageTransitionTransform")

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0
                fade.toValue = 1
                fade.duration = 0.24
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fade.isRemovedOnCompletion = true
                layer.add(fade, forKey: "pageTransitionOpacity")

                duration = max(spring.settlingDuration, 0.24)
            } else {
                let slide = Self.flightSpring(keyPath: "transform.translation.x")
                slide.fromValue = newFromX
                slide.toValue = CGFloat.zero
                layer.add(slide, forKey: "pageTransitionTransform")
                duration = slide.settlingDuration

                if direction == .pop {
                    let brighten = CABasicAnimation(keyPath: "opacity")
                    brighten.fromValue = 0.72
                    brighten.toValue = 1
                    brighten.duration = 0.26
                    brighten.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    brighten.isRemovedOnCompletion = true
                    layer.add(brighten, forKey: "pageTransitionOpacity")
                }
            }
        }
        if animate, let oldView, oldView !== newView, let oldLayer = oldView.layer {
            // Model value goes to the END state up front without implicit actions:
            // prevents a one-frame snap-back flash before removal.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            oldLayer.removeAnimation(forKey: "pageTransition")
            oldLayer.removeAnimation(forKey: "pageTransitionTransform")
            oldLayer.removeAnimation(forKey: "pageTransitionOpacity")
            if direction == .neutral {
                let recede = Self.centeredTransform(bounds: oldView.bounds, scale: 0.988, translateY: 0)
                oldLayer.opacity = 0
                oldLayer.transform = recede
                CATransaction.commit()

                let fadeOut = CABasicAnimation(keyPath: "opacity")
                fadeOut.fromValue = 1
                fadeOut.toValue = 0
                fadeOut.duration = 0.20
                fadeOut.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fadeOut.isRemovedOnCompletion = true
                oldLayer.add(fadeOut, forKey: "pageTransitionOpacity")

                let scaleOut = CABasicAnimation(keyPath: "transform")
                scaleOut.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
                scaleOut.toValue = NSValue(caTransform3D: recede)
                scaleOut.duration = 0.22
                scaleOut.timingFunction = CAMediaTimingFunction(name: .easeOut)
                scaleOut.isRemovedOnCompletion = true
                oldLayer.add(scaleOut, forKey: "pageTransitionTransform")
                duration = max(duration, 0.22)
            } else {
                oldLayer.transform = CATransform3DMakeTranslation(oldToX, 0, 0)
                if direction == .push {
                    oldLayer.opacity = 0.72
                }
                CATransaction.commit()

                let slideOut = Self.flightSpring(keyPath: "transform.translation.x")
                slideOut.fromValue = CGFloat.zero
                slideOut.toValue = oldToX
                oldLayer.add(slideOut, forKey: "pageTransitionTransform")

                if direction == .push {
                    let dim = CABasicAnimation(keyPath: "opacity")
                    dim.fromValue = 1
                    dim.toValue = 0.72
                    dim.duration = 0.24
                    dim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    dim.isRemovedOnCompletion = true
                    oldLayer.add(dim, forKey: "pageTransitionOpacity")
                }

                duration = max(duration, slideOut.settlingDuration)
            }
        }

        // Mask the UNDERNEATH page to the region the top page has not covered
        // yet: transparent glass pages would bleed through mid-flight without
        // it. Opaque detail pages skip masking to avoid offscreen alpha passes.
        if animate, !usesOpaquePages, direction == .push, let oldView, let oldLayer = oldView.layer {
            Self.applyFlightMask(
                to: oldLayer, height: oldView.bounds.height,
                fromPosition: 0, fromWidth: width,
                toPosition: width / 4, toWidth: 0
            )
        }
        if animate, !usesOpaquePages, direction == .pop, let layer = newView.layer {
            Self.applyFlightMask(
                to: layer, height: newView.bounds.height,
                fromPosition: width / 4, fromWidth: 0,
                toPosition: 0, toWidth: width
            )
            // The reveal ends at the full rect; drop the mask afterwards so a
            // column resize later cannot be clipped by a stale mask.
            let appliedMask = layer.mask
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                if layer.mask === appliedMask {
                    layer.mask = nil
                }
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            // Only remove if it hasn't become visible again meanwhile.
            if let oldView, oldView !== newView, oldView !== self.currentView {
                oldView.removeFromSuperview()
                if !self.shouldCache(previousSelection),
                   previousSelection != self.selection,
                   self.pages[previousSelection]?.view === oldView {
                    self.pages.removeValue(forKey: previousSelection)
                    self.appliedEnvironments.removeValue(forKey: previousSelection)
                }
            }
        }
    }

    private static func centeredTransform(bounds: CGRect, scale: CGFloat, translateY: CGFloat) -> CATransform3D {
        let cx = bounds.width * 0.5
        let cy = bounds.height * 0.5
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, cx, cy + translateY, 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        transform = CATransform3DTranslate(transform, -cx, -cy, 0)
        return transform
    }

    private static func neutralSpring(keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = 240
        spring.damping = 27
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        spring.isRemovedOnCompletion = true
        return spring
    }

    // Smooth near-critically damped push/pop spring without visible overshoot.
    private static func flightSpring(keyPath: String) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: keyPath)
        spring.mass = 1
        spring.stiffness = 270
        spring.damping = 30
        spring.initialVelocity = 0
        spring.duration = spring.settlingDuration
        spring.isRemovedOnCompletion = true
        return spring
    }

    /// Masks `layer` to a rect whose left edge and width spring from/to the
    /// given values, in the layer's own coordinate space. Model values are set
    /// to the end state up front (no snap-back when the animations complete).
    private static func applyFlightMask(
        to layer: CALayer, height: CGFloat,
        fromPosition: CGFloat, fromWidth: CGFloat,
        toPosition: CGFloat, toWidth: CGFloat
    ) {
        let mask = CALayer()
        // The mask clips by ALPHA: a bare CALayer is fully transparent and
        // would hide the page entirely, so give it an opaque fill.
        mask.backgroundColor = NSColor.black.cgColor
        mask.anchorPoint = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        mask.frame = CGRect(x: toPosition, y: 0, width: toWidth, height: height)
        CATransaction.commit()
        layer.mask = mask

        let slide = flightSpring(keyPath: "position.x")
        slide.fromValue = fromPosition
        slide.toValue = toPosition
        mask.add(slide, forKey: "maskSlide")

        let shrink = flightSpring(keyPath: "bounds.size.width")
        shrink.fromValue = fromWidth
        shrink.toValue = toWidth
        mask.add(shrink, forKey: "maskShrink")
    }

    /// Re-applies the current environment lazily: updates the visible page immediately
    /// when relevant values changed, and brings off-screen cached pages up to date when
    /// they are revisited.
    func reapplyEnvironment() {
        guard let environment else { return }
        let snapshot = LayerSwapEnvironmentSnapshot(environment)
        guard snapshot != latestEnvironmentSnapshot else { return }
        latestEnvironmentSnapshot = snapshot
        if let currentPage {
            applyEnvironmentIfNeeded(for: selection, host: currentPage)
        }
    }

    private func applyEnvironmentIfNeeded(for selection: Selection, host: NSHostingController<AnyView>) {
        guard let environment else { return }
        let snapshot = latestEnvironmentSnapshot ?? LayerSwapEnvironmentSnapshot(environment)
        guard appliedEnvironments[selection] != snapshot else { return }
        appliedEnvironments[selection] = snapshot
        host.rootView = AnyView(content(selection).environment(\.self, environment))
    }

    // Pages are cached after their first build: revisiting re-attaches the
    // existing view (keeping scroll position and state) instead of rebuilding.
    private func hostingController(for selection: Selection) -> NSHostingController<AnyView> {
        if let cached = pages[selection] {
            applyEnvironmentIfNeeded(for: selection, host: cached)
            return cached
        }
        var root = AnyView(content(selection))
        if let environment {
            root = AnyView(root.environment(\.self, environment))
        }
        let host = NSHostingController(rootView: root)
        host.sizingOptions = []
        // Layer backing enables GPU-composited transition animations.
        host.view.wantsLayer = true

        pages[selection] = host
        appliedEnvironments[selection] = latestEnvironmentSnapshot ?? environment.map(LayerSwapEnvironmentSnapshot.init)
        return host
    }
}
#endif
