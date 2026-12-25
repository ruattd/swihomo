import SwiftUI

/// Dedicated iCloud sync management page, reachable from the Tools list. The
/// master switch gates everything; syncable categories are grouped by the
/// area they come from, each row's description stating exactly what it
/// covers. Chrome (title, back) is owned by the hosting container on every
/// platform: the macOS detail column and the iOS navigation stacks.
struct ICloudSyncSettingsView: View {
    @AppSetting(\.iCloudSyncEnabled) private var iCloudSyncEnabled
    @AppSetting(\.iCloudSyncGeneral) private var syncGeneral
    @AppSetting(\.iCloudSyncSorting) private var syncSorting
    @AppSetting(\.iCloudSyncNetwork) private var syncNetwork
    @AppSetting(\.iCloudSyncExperimental) private var syncExperimental
    @AppSetting(\.iCloudSyncProfiles) private var syncProfiles
    @AppSetting(\.iCloudSyncOverrides) private var syncOverrides
    @State private var showingDeleteConfirmation = false
    private let syncController = SettingsSyncController.shared

    var body: some View {
        formContent
            .detailPageTitle("tools.iCloudSync")
    }

    private var formContent: some View {
        PageScrollContainer {
            SurfaceSection {
                PreferenceRow(
                    title: Text("tools.iCloudSync"),
                    description: Text("icloudSync.master.description")
                ) {
                    Toggle("tools.iCloudSync", isOn: $iCloudSyncEnabled)
                        .labelsHidden()
                }
                .surfaceRow()
            }

            ICloudSyncStatusSection(iCloudSyncEnabled: iCloudSyncEnabled)

            if iCloudSyncEnabled {
                SurfaceSection {
                    SectionHeaderLabel("icloudSync.area.preferences", systemImage: "gearshape", tint: .blue)
                } content: {
                    categoryRow(
                        titleKey: "icloudSync.category.general",
                        descriptionKey: "icloudSync.category.general.description",
                        isOn: $syncGeneral
                    )
                    SurfaceDivider()
                    categoryRow(
                        titleKey: "icloudSync.category.sorting",
                        descriptionKey: "icloudSync.category.sorting.description",
                        isOn: $syncSorting
                    )
                    SurfaceDivider()
                    categoryRow(
                        titleKey: "icloudSync.category.network",
                        descriptionKey: "icloudSync.category.network.description",
                        isOn: $syncNetwork
                    )
                    SurfaceDivider()
                    categoryRow(
                        titleKey: "icloudSync.category.experimental",
                        descriptionKey: "icloudSync.category.experimental.description",
                        isOn: $syncExperimental
                    )
                }

                SurfaceSection {
                    SectionHeaderLabel("icloudSync.area.profiles", systemImage: "doc.text", tint: .indigo)
                } content: {
                    categoryRow(
                        titleKey: "icloudSync.category.profiles",
                        descriptionKey: "icloudSync.category.profiles.description",
                        isOn: $syncProfiles
                    )
                    SurfaceDivider()
                    categoryRow(
                        titleKey: "icloudSync.category.overrides",
                        descriptionKey: "icloudSync.category.overrides.description",
                        isOn: $syncOverrides
                    )
                }

                SurfaceSection {
                    SectionHeaderLabel("icloudSync.dangerZone", systemImage: "exclamationmark.triangle", tint: .red)
                } content: {
                    PreferenceRow(
                        title: Text("icloudSync.deleteData"),
                        description: Text("icloudSync.deleteData.description")
                    ) {
                        Button("icloudSync.deleteData", role: .destructive) {
                            showingDeleteConfirmation = true
                        }
                        .contentActionButton()
                    }
                    .surfaceRow()
                }
            }
        }
        .confirmationDialog(
            Text("icloudSync.deleteData.confirmationTitle"),
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button("icloudSync.deleteData", role: .destructive) {
                SettingsSyncController.shared.deleteAllSyncedData()
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("icloudSync.deleteData.confirmationMessage")
        }
        // Enable-time conflict: the cloud already holds synced settings and
        // the controller is holding all sync activity until this resolves.
        // Dismissing without a choice counts as cancel.
        .confirmationDialog(
            Text("icloudSync.enableConflict.title"),
            isPresented: Binding(
                get: { syncController.pendingEnableConflict },
                set: { if !$0 { syncController.resolveEnableConflict(.cancel) } }
            ),
            titleVisibility: .visible
        ) {
            Button("icloudSync.enableConflict.useRemote") {
                syncController.resolveEnableConflict(.useRemote)
            }
            Button("icloudSync.enableConflict.useLocal") {
                syncController.resolveEnableConflict(.useLocal)
            }
            Button("common.cancel", role: .cancel) {
                syncController.resolveEnableConflict(.cancel)
            }
        } message: {
            Text("icloudSync.enableConflict.message")
        }
    }

    private func categoryRow(
        titleKey: LocalizedStringKey,
        descriptionKey: LocalizedStringKey,
        isOn: Binding<Bool>
    ) -> some View {
        PreferenceRow(
            title: Text(titleKey),
            description: Text(descriptionKey)
        ) {
            Toggle(titleKey, isOn: isOn)
                .labelsHidden()
        }
        .surfaceRow()
    }
}

/// Isolated status section so sync event timestamps never invalidate toggle rows.
private struct ICloudSyncStatusSection: View {
    let iCloudSyncEnabled: Bool
    private let statusStore = SyncStatusStore.shared

    var body: some View {
        SurfaceSection {
            SectionHeaderLabel("icloudSync.status", systemImage: "clock.arrow.circlepath", tint: .teal)
        } content: {
            statusRow(title: "icloudSync.status.preferences", event: statusStore.preferencesEvent)
            SurfaceDivider()
            statusRow(title: "icloudSync.status.profiles", event: statusStore.profilesEvent)
            SurfaceDivider()
            HStack {
                Spacer()
                Button {
                    SettingsSyncController.shared.syncNow()
                } label: {
                    Label("icloudSync.syncNow", systemImage: "arrow.triangle.2.circlepath")
                }
                .contentActionButton(prominent: true)
                .disabled(!iCloudSyncEnabled)
            }
            .surfaceRow()
        }
    }

    /// One pipeline's latest event: source label, status dot, message (red on failure),
    /// and its timestamp.
    private func statusRow(title: LocalizedStringKey, event: SyncStatusStore.Event?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(event == nil ? Color.secondary.opacity(0.4) : (event?.isError == true ? Color.red : Color.green))
                    .frame(width: 6, height: 6)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            if let event {
                Text(event.message)
                    .foregroundStyle(event.isError ? Color.red : Color.primary)
                Text(event.date.formatted(date: .numeric, time: .standard))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            } else {
                Text("icloudSync.status.none")
                    .foregroundStyle(.secondary)
            }
        }
        .surfaceRow()
    }
}
