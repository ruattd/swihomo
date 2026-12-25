import SwiftUI

struct OverridesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    @State private var draft = ProxyOverrides.default()
    @State private var isControllerSecretVisible = false
    @State private var showingReconnectConfirmation = false
    @State private var isSaving = false

    private var hasUnsavedChanges: Bool {
        draft != model.snapshot.overrides
    }

    private var changesRequireReconnect: Bool {
        let saved = model.snapshot.overrides
        // Basic settings hot-update via PATCH /configs; only these still need a reconnect.
        return draft.externalControllerEnabled != saved.externalControllerEnabled
            || draft.dnsEnabled != saved.dnsEnabled
            || draft.controllerPort != saved.controllerPort
            || draft.controllerSecret != saved.controllerSecret
            || draft.customYAML != saved.customYAML
    }

    private func saveDraft() {
        guard !isSaving else { return }
        let overrides = draft
        let requiresReconnect = changesRequireReconnect
        isSaving = true
        Task {
            defer { isSaving = false }
            guard await model.saveOverrides(overrides), requiresReconnect, model.tunnelStatus == .connected else { return }
            showingReconnectConfirmation = true
        }
    }

    private func portField(_ title: LocalizedStringKey, value: Binding<Int>) -> some View {
        HStack(spacing: 6) {
            TextField(title, value: value, format: .number.grouping(.never))
                .labelsHidden()
                .font(.body.monospacedDigit())
                .multilineTextAlignment(.trailing)
                .textFieldStyle(.roundedBorder)
                .frame(width: 76)
#if os(iOS)
                .keyboardType(.numberPad)
#endif
                .onChange(of: value.wrappedValue) { _, port in
                    value.wrappedValue = min(max(port, 1), 65535)
                }
            Stepper(title, value: value, in: 1...65535)
                .labelsHidden()
        }
    }

    private func controllerSecretField(maxWidth: CGFloat?) -> some View {
        HStack(spacing: 6) {
            Group {
                if isControllerSecretVisible {
                    TextField("overrides.controllerSecret", text: $draft.controllerSecret)
                } else {
                    SecureField("overrides.controllerSecret", text: $draft.controllerSecret)
                }
            }
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: maxWidth, alignment: .trailing)

            Button { isControllerSecretVisible.toggle() } label: {
                Image(systemName: isControllerSecretVisible ? "eye.slash" : "eye")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(LocalizedStringKey(isControllerSecretVisible ? "accessibility.hideControllerSecret" : "accessibility.showControllerSecret")))
            .help(Text(LocalizedStringKey(isControllerSecretVisible ? "accessibility.hideControllerSecret" : "accessibility.showControllerSecret")))
            .frame(width: 20)
            .contentShape(Rectangle())
            .padding(4)
        }
    }

    private var sparxieInstallURL: URL {
        var allowedCharacters = CharacterSet.urlQueryAllowed
        allowedCharacters.remove(charactersIn: "&=+?#")
        let secret = draft.controllerSecret.addingPercentEncoding(withAllowedCharacters: allowedCharacters)
            ?? draft.controllerSecret

        return URL(string: "sparxie://install-target?url=http%3A%2F%2F127.0.0.1%3A\(draft.controllerPort)&name=Swihomo&type=mihomo&secret=\(secret)")!
    }

    private var controllerPortField: some View {
        HStack(spacing: 8) {
            Menu {
                Section("common.exportTo") {
                    Button {
                        openURL(sparxieInstallURL)
                    } label: {
                        Label {
                            Text(verbatim: SharedText.sparxie)
                        } icon: {
                            Image(systemName: "arrow.up.right.square")
                        }
                    }
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.plain)
            .accessibilityLabel("accessibility.exportControllerConfiguration")
            .help("accessibility.exportControllerConfiguration")
            portField("overrides.controllerPort", value: $draft.controllerPort)
        }
    }

    var body: some View {
        PageNavigationStack {
            PageScrollContainer {
                basicSection
                controllerSection
                OverridesYAMLSection(customYAML: $draft.customYAML)
            }
            .liquidGlassSafeAreaBar(edge: .bottom) {
                OverridesSaveBar(
                    hasUnsavedChanges: hasUnsavedChanges,
                    isSaving: isSaving,
                    onSave: saveDraft
                )
                .equatable()
                .frame(maxWidth: SurfaceMetrics.pageMaxWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, SurfaceMetrics.pageHorizontalPadding)
                .padding(.vertical, 10)
            }
            .detailPageTitle("navigation.overrides")
            .onAppear { draft = model.snapshot.overrides }
            .onChange(of: model.snapshot.overrides) { _, overrides in
                draft = overrides
            }
            .confirmationDialog(
                Text(LocalizedStringKey("overrides.reconnect.confirmationTitle")),
                isPresented: $showingReconnectConfirmation,
                titleVisibility: .visible
            ) {
                Button("common.reconnect") {
                    model.reconnect()
                }
                Button("common.notNow", role: .cancel) {}
            } message: {
                Text(LocalizedStringKey("overrides.reconnect.description"))
            }
        }
    }

    private var basicSection: some View {
        SurfaceSection {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeaderLabel("overrides.basicSettings", systemImage: "slider.horizontal.3", tint: .pink)
                Text("overrides.basicSettings.description")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } content: {
            SettingsPickerRow(
                "overrides.routingMode",
                selection: $draft.mode,
                options: ProxyMode.allCases.map { ($0, Text(LocalizedStringKey($0.localizationKey))) }
            )
            .surfaceRow()
            SurfaceDivider()
            SettingsPickerRow(
                "overrides.mihomoLogLevel",
                selection: $draft.logLevel,
                options: MihomoLogLevel.allCases.map { ($0, Text(LocalizedStringKey($0.localizationKey))) }
            )
            .surfaceRow()
            SurfaceDivider()
            PreferenceRow(title: Text("overrides.allowLAN")) {
                Toggle("overrides.allowLAN", isOn: $draft.allowLAN)
                    .labelsHidden()
            }
            .surfaceRow()
            SurfaceDivider()
            PreferenceRow(title: Text("overrides.enableIPv6")) {
                Toggle("overrides.enableIPv6", isOn: $draft.ipv6Enabled)
                    .labelsHidden()
            }
            .surfaceRow()
            SurfaceDivider()
            PreferenceRow(title: Text("overrides.enableDNS")) {
                Toggle("overrides.enableDNS", isOn: $draft.dnsEnabled)
                    .labelsHidden()
            }
            .surfaceRow()
            SurfaceDivider()
            PreferenceRow(title: Text("overrides.mixedPort")) {
                portField("overrides.mixedPort", value: $draft.mixedPort)
            }
            .surfaceRow()
        }
    }

    private var controllerSection: some View {
        SurfaceSection {
            SectionHeaderLabel("overrides.externalController", systemImage: "network", tint: .cyan)
        } content: {
            PreferenceRow(
                title: Text("overrides.externalController.enable"),
                description: Text("overrides.externalController.description")
            ) {
                Toggle("overrides.externalController.enable", isOn: $draft.externalControllerEnabled)
                    .labelsHidden()
            }
            .surfaceRow()

            SurfaceDivider()

            PreferenceRow(title: Text("overrides.controllerPort")) {
                controllerPortField
            }
            .surfaceRow()
            .disabled(!draft.externalControllerEnabled)

            SurfaceDivider()

            ViewThatFits(in: .horizontal) {
                PreferenceRow(title: Text("overrides.controllerSecret")) {
                    controllerSecretField(maxWidth: 200)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("overrides.controllerSecret")
                    controllerSecretField(maxWidth: nil)
                }
            }
            .surfaceRow()
            .disabled(!draft.externalControllerEnabled)
        }
    }
}

/// Isolated YAML editor section so typing YAML does not re-evaluate basic/controller sections.
private struct OverridesYAMLSection: View {
    @Binding var customYAML: String

    var body: some View {
        SurfaceSection {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeaderLabel("overrides.customYAML", systemImage: "curlybraces.square", tint: .purple)
                Text("overrides.customYAML.description")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                    GridRow {
                        syntaxToken("key!")
                        Text("overrides.replaceObject")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    GridRow {
                        syntaxToken("+key / key+")
                        Text("overrides.arrayItems")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    GridRow {
                        syntaxToken("<key>")
                        Text("overrides.escapeKey")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        } content: {
            MultilineCodeEditor(
                text: $customYAML,
                language: .yaml,
                minHeight: 320
            )
            .padding(12)

            SurfaceDivider()

            SurfaceLinkRow(
                titleKey: "accessibility.openOverrideReference",
                destination: URL(string: "https://clashparty.org/docs/guide/override/yaml")!
            )
            .help("accessibility.openOverrideReference")
        }
    }

    private func syntaxToken(_ token: String) -> some View {
        Text(verbatim: token)
            .font(.caption2.monospaced().weight(.semibold))
            .foregroundStyle(.purple)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.purple.opacity(0.11), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
    }
}

/// Floating Liquid Glass save bar; uses a solid capsule prominent button to avoid glass-on-glass.
private struct OverridesSaveBar: View, Equatable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let hasUnsavedChanges: Bool
    let isSaving: Bool
    let onSave: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.hasUnsavedChanges == rhs.hasUnsavedChanges && lhs.isSaving == rhs.isSaving
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Group {
                if hasUnsavedChanges {
                    Circle()
                        .fill(Color.orange)
                        .frame(width: 8, height: 8)
                } else {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.green)
                }
            }
            .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(hasUnsavedChanges ? "overrides.unsavedChanges" : "overrides.allSaved"))
                    .font(.subheadline.weight(.semibold))
                Text("overrides.saveDescription")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: onSave) {
                if isSaving {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("overrides.save", systemImage: "checkmark")
                }
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(!hasUnsavedChanges || isSaving)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .liquidGlassFloatingBar()
        .animation(reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.82), value: hasUnsavedChanges)
    }
}
