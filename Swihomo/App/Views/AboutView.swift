import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct AboutView: View {
    private static let appVersion: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }()

    private static let buildNumber: String = {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }()

    var body: some View {
        PageScrollContainer(maxWidth: 680) {
            VStack(spacing: 12) {
                appIcon
                    .frame(width: 96, height: 96)
                    .shadow(color: .black.opacity(0.14), radius: 14, y: 6)

                VStack(spacing: 5) {
                    Text("Swihomo")
                        .font(.largeTitle.bold())
                    Text("about.subtitle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                StatusPill(
                    verbatim: "v\(Self.appVersion) (\(Self.buildNumber))",
                    tint: .accentColor
                )
                .equatable()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)

            SurfaceSection {
                AboutDetailRow(title: "about.version", value: Self.appVersion)
                SurfaceDivider()
                AboutDetailRow(title: "about.build", value: Self.buildNumber)
                SurfaceDivider()
                AboutDetailRow(title: "about.mihomoCore", value: MihomoCoreVersion.version)
                SurfaceDivider()
                AboutDetailRow(title: "about.license", value: "AGPL-3.0")
            }

            SurfaceSection {
                SectionHeaderLabel("about.openSource", systemImage: "chevron.left.forwardslash.chevron.right", tint: .blue)
            } content: {
                Text("about.openSource.description")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .surfaceRow()
                SurfaceDivider()
                SurfaceLinkRow(
                    titleKey: "about.openSource.viewSwihomo",
                    destination: URL(string: "https://github.com/ruattd/swihomo")!
                )
                SurfaceDivider()
                SurfaceLinkRow(
                    titleKey: "about.openSource.viewMihomo",
                    destination: URL(string: "https://github.com/MetaCubeX/mihomo")!
                )
            }
        }
        .detailPageTitle("navigation.about")
    }

    @ViewBuilder
    private var appIcon: some View {
        #if os(macOS)
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
        #else
        Image(uiImage: UIImage(named: "AboutIcon") ?? UIImage())
            .resizable()
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        #endif
    }
}

private struct AboutDetailRow: View {
    let title: LocalizedStringKey
    let value: String

    var body: some View {
        LabeledContent(title) {
            Text(value)
                .fontWeight(.medium)
                .textSelection(.enabled)
        }
        .surfaceRow()
    }
}
