#if os(macOS)
import AppKit
import Observation
import SwiftUI

/// Hoisted window chrome for detail pages. Every page declaring its own
/// .toolbar/.searchable inside a nested hosting controller bridges into the SAME
/// window toolbar and collides (mixed items, duplicate search field crashes), so
/// pages register their chrome here and the container owns one stable toolbar.
@Observable
@MainActor
final class DetailChrome {
    struct Entry {
        var toolbar: (() -> AnyView)?
        var secondaryToolbar: (() -> AnyView)?
        var searchText: Binding<String>?
        var searchPrompt: LocalizedStringKey?
    }

    private(set) var entries: [HomeSection: Entry] = [:]

    func register(_ section: HomeSection, entry: Entry) {
        entries[section] = entry
    }
}

/// Zero-size registration point placed in a page's body (macOS only).
struct ChromeProvider: View {
    let section: HomeSection
    var toolbar: (() -> AnyView)?
    var secondaryToolbar: (() -> AnyView)?
    var searchText: Binding<String>?
    var searchPrompt: LocalizedStringKey?

    @Environment(DetailChrome.self) private var chrome

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear {
                chrome.register(
                    section,
                    entry: .init(
                        toolbar: toolbar,
                        secondaryToolbar: secondaryToolbar,
                        searchText: searchText,
                        searchPrompt: searchPrompt
                    )
                )
            }
    }
}

/// macOS connection drill-in state, shared between DashboardView (sets it on
/// selection) and the detail-column container (swaps page + chrome on it).
/// Drilling is a container-level page, so the window title/toolbar/search
/// switch too — an in-place swap inside the connections page cannot do that.
@Observable
@MainActor
final class ConnectionDrill {
    var activity: MihomoConnectionActivity?
}

/// Detail-column page identity: a home section, the connection drill-in, or
/// a tool page (by Tool.id — Tool itself is not Hashable).
enum DetailPage: Hashable {
    case section(HomeSection)
    case connectionDetail(MihomoConnectionActivity)
    case tool(String)
}

/// Detail-column page host on top of LayerSwapViewController: the container's
/// identity never changes and page swaps animate the backing layers only, so
/// the window chrome and the enclosing SwiftUI graph are not touched. The
/// connection drill-in uses the same iOS-style stack push/pop as the tools
/// sidebar swap and is evicted once popped so transient hosts never accumulate.
struct DetailPageHost: NSViewControllerRepresentable {
    let page: DetailPage
    let model: AppModel
    let chrome: DetailChrome
    let drill: ConnectionDrill
    // Hosting controllers do NOT inherit the SwiftUI environment on their own;
    // capture it whole and hand it to the controller, which re-applies it per
    // page when it changed — without this, a theme switch never reaches an
    // already-cached page.
    @Environment(\.self) private var environment

    func makeNSViewController(context: Context) -> LayerSwapViewController<DetailPage, AnyView> {
        let controller = LayerSwapViewController(
            selection: page,
            shouldCache: { page in
                if case .connectionDetail = page { return false }
                return true
            },
            usesOpaquePages: true,
            content: { page in
                AnyView(pageContent(for: page))
            }
        )
        controller.environment = environment
        return controller
    }

    func updateNSViewController(_ controller: LayerSwapViewController<DetailPage, AnyView>, context: Context) {
        controller.environment = environment
        controller.reapplyEnvironment()
        controller.show(page, direction: direction(to: page, from: controller.selection))
    }

    /// Push when drilling into a connection or a tool; pop when returning to
    /// the drill's own list or leaving a tool — jumping straight to another
    /// section is a plain page switch.
    private func direction(to newPage: DetailPage, from oldPage: DetailPage) -> LayerSwapDirection {
        switch (oldPage, newPage) {
        case (.section, .connectionDetail), (.section, .tool):
            .push
        case (.connectionDetail, .section(let section)):
            section == .connection ? .pop : .neutral
        case (.tool, .section):
            .pop
        default:
            .neutral
        }
    }

    private func pageContent(for page: DetailPage) -> some View {
        let content: AnyView
        switch page {
        case .section(let section):
            content = AnyView(FeatureDetailView(section: section))
        case .connectionDetail(let activity):
            content = AnyView(ConnectionDetailView(activity: activity))
        case .tool(let id):
            content = AnyView(Tool.detailView(id: id))
        }
        return content
            .environment(model)
            .environment(chrome)
            .environment(drill)
            // The column hosting view inherits the window's 52pt titlebar/
            // toolbar zone as top safe area, which stops page lists from
            // reaching under the toolbar — and no underlap means the
            // liquid-glass scroll pocket never activates. The page content
            // re-adds the same height as a plain inset (starting below the
            // glass), then the whole assembly ignores the inherited zone —
            // order matters: ignoresSafeArea would otherwise swallow the
            // inset too.
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear
                    .frame(height: 52)
                    .allowsHitTesting(false)
            }
            .ignoresSafeArea(.container, edges: .top)
    }
}
#endif
