import Foundation
import NetworkExtension
import Observation
import Yams

struct ProcessDetectionNotice: Identifiable, Equatable {
    let id = UUID()
    let profileName: String
}

/// Fine-grained observable state for a single proxy node card so updating one
/// node's delay or testing flag never invalidates sibling cards or the group list.
@Observable
@MainActor
final class ProxyNodeState {
    var delay: Int?
    var failure: DelayTestFailure?
    var isTesting = false
}

@Observable
@MainActor
final class AppModel {
    private(set) var snapshot = ClientSnapshot.empty()
    private(set) var tunnelStatus: NEVPNStatus = .invalid
    private(set) var proxyGroups: [MihomoProxyGroup] = []
    private(set) var proxyGroupNames: [String] = []
    private(set) var proxyGroupRevision: UInt64 = 0
    private(set) var delaySortRevision: UInt64 = 0
    private(set) var testingProxyGroupIDs: Set<String> = []
    private(set) var logEntries: [LogEntry] = []
    private(set) var logRevision: UInt64 = 0
    private(set) var logCount: Int = 0
    private(set) var externalResources: [ExternalResource] = []
    private(set) var externalResourcesByKind: [(kind: ExternalResourceKind, resources: [ExternalResource])] = []
    private(set) var updatingExternalResourceIDs: Set<String> = []
    private(set) var connectionActivities: [MihomoConnectionActivity] = []
    private(set) var connectionRevision: UInt64 = 0
    private(set) var closingConnectionIDs: Set<String> = []
    private(set) var isClosingAllConnections = false
    private(set) var isLoading = false
    private(set) var processDetectionNotice: ProcessDetectionNotice?
    var errorMessage: String?

    @ObservationIgnored let menuBarStatus = MenuBarStatus()

    @ObservationIgnored private var delays: [String: Int] = [:]
    @ObservationIgnored private var failedDelayTests: [String: DelayTestFailure] = [:]
    @ObservationIgnored private var testingProxyNodeNames: Set<String> = []
    @ObservationIgnored private var proxyNodeStates: [String: ProxyNodeState] = [:]
    @ObservationIgnored private var connectionActivitiesByID: [String: MihomoConnectionActivity] = [:]
    @ObservationIgnored private var lastCoreLogCount = 0
    @ObservationIgnored private var lastCoreLogID: UUID?
    @ObservationIgnored private var lastDelaySortBump: ContinuousClock.Instant?
    @ObservationIgnored private var pendingDelaySortBumpTask: Task<Void, Never>?

    private struct ProxyGroupSortKey: Hashable {
        let revision: UInt64
        let criterion: ProxyGroupSortCriterion
        let direction: ProxySortDirection
    }

    private struct CachedCandidates {
        let groupRevision: UInt64
        let candidates: [String]
        let delayRevision: UInt64
        let criterion: ProxyNodeSortCriterion
        let direction: ProxySortDirection
        let sorted: [String]
    }

    private struct ConnectionSortKey: Hashable {
        let revision: UInt64
        let criterion: ConnectionSortCriterion
        let direction: ProxySortDirection
    }

    @ObservationIgnored private var sortedProxyGroupsCache: [ProxyGroupSortKey: [MihomoProxyGroup]] = [:]
    @ObservationIgnored private var sortedCandidatesCache: [String: CachedCandidates] = [:]
    @ObservationIgnored private var sortedConnectionsCache: [ConnectionSortKey: [MihomoConnectionActivity]] = [:]

    @ObservationIgnored private let profiles = SharedProfileRepository()
    @ObservationIgnored private var profileSyncObserver: NSObjectProtocol?
    @ObservationIgnored private let tunnel = TunnelController()
    @ObservationIgnored private lazy var controller = MihomoControllerClient(tunnel: tunnel)
    @ObservationIgnored private let screenshotDemoMode: Bool
    @ObservationIgnored private var logStore: PersistentLogStore?
    @ObservationIgnored private var demoProfileContents: [UUID: String] = [:]
    @ObservationIgnored private var demoResourceContents: [String: Data] = [:]
    @ObservationIgnored private var demoDisabledRuleIndices: Set<Int> = []
    @ObservationIgnored private var coreLogPollingTask: Task<Void, Never>?
    /// Demo-mode fake tunnel: drips random logs while "connected".
    @ObservationIgnored private var demoLogTask: Task<Void, Never>?
    @ObservationIgnored private var connectionPollingTask: Task<Void, Never>?
    @ObservationIgnored private var trafficStreamTask: Task<Void, Never>?
    // ContentView opens the Connection detail by default until the user navigates away.
    @ObservationIgnored private var isConnectionMonitoringEnabled = true
    @ObservationIgnored private var errorDismissalTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectProfile: Profile?
    @ObservationIgnored private var proxyRefreshGeneration = 0
    @ObservationIgnored private var coreLogRefreshGeneration = 0
    @ObservationIgnored private var connectionRefreshGeneration = 0
    @ObservationIgnored private var originalProxyGroupIndices: [String: Int] = [:]
    @ObservationIgnored private var originalProxyCandidateIndices: [String: [String: Int]] = [:]
    @ObservationIgnored private var connectionTransferSamples: [String: ConnectionTransferSample] = [:]

    init(demoMode: Bool = ScreenshotDemoMode.isEnabled) {
        screenshotDemoMode = demoMode

        if demoMode {
            let demo = ScreenshotDemoFixtures.make()
            snapshot = demo.snapshot
            setProxyGroups(demo.proxyGroups)
            delays = demo.delays
            for (node, delay) in demo.delays {
                proxyNodeState(for: node).delay = delay
            }
            setLogEntries(demo.logEntries)
            setExternalResources(demo.externalResources)
            setConnectionActivities(demo.connectionActivities)
            menuBarStatus.update(traffic: MenuBarTraffic(
                uploadSpeed: demo.trafficUploadSpeed,
                downloadSpeed: demo.trafficDownloadSpeed,
                uploadTotal: demo.trafficUploadTotal,
                downloadTotal: demo.trafficDownloadTotal
            ))
            demoProfileContents = demo.profileContents
            demoResourceContents = demo.resourceContents
            recordOriginalProxyOrder(demo.proxyGroups)
            // Starts connected, with the fake log stream running.
            setDemoConnected(true)
        }

        tunnel.onStartFailed = { [weak self] error in
            guard self?.screenshotDemoMode != true else { return }
            self?.reconnectProfile = nil
            self?.present(error, module: "Mihomo")
        }
        tunnel.onStatusChanged = { [weak self] status in
            guard self?.screenshotDemoMode != true else { return }
            self?.tunnelStatus = status
            self?.record(.info, module: "Tunnel", "Status changed to \(status.rawValue).")
            if status == .connected {
                Task {
                    #if os(macOS)
                    self?.startTrafficStream()
                    #endif
                    self?.startCoreLogPolling()
                    if self?.isConnectionMonitoringEnabled == true {
                        self?.startConnectionPolling()
                    }
                    if self?.hasPendingCoreLogClear == true {
                        await self?.flushPendingCoreLogClear()
                    }
                    await self?.reloadProxyGroupOrder(showErrors: false)
                    await self?.reloadProxyGroups(showErrors: false)
                    await self?.reloadCoreLogs(showErrors: false)
                    await self?.reloadExternalResources(showErrors: false)
                }
            } else {
                self?.coreLogPollingTask?.cancel()
                self?.coreLogPollingTask = nil
                #if os(macOS)
                self?.stopTrafficStream()
                #endif
                self?.connectionPollingTask?.cancel()
                self?.connectionPollingTask = nil
                self?.proxyRefreshGeneration += 1
                self?.connectionRefreshGeneration += 1
                self?.resetProxyAndConnectionState()

                if (status == .disconnected || status == .invalid), let profile = self?.reconnectProfile {
                    self?.reconnectProfile = nil
                    Task { await self?.connect(profile: profile) }
                }
            }
        }
    }

    deinit {
        coreLogPollingTask?.cancel()
        connectionPollingTask?.cancel()
        trafficStreamTask?.cancel()
        pendingDelaySortBumpTask?.cancel()
    }

    var isConnected: Bool { tunnelStatus == .connected || tunnelStatus == .connecting }

    var connectionStatusTitle: String {
        switch tunnelStatus {
        case .connected: "Connected"
        case .connecting, .reasserting: "Connecting"
        case .disconnecting: "Disconnecting"
        default: "Not connected"
        }
    }

    var connectionStatusLocalizationKey: String {
        switch tunnelStatus {
        case .connected: "status.connected"
        case .connecting, .reasserting: "status.connecting"
        case .disconnecting: "status.disconnecting"
        default: "status.notConnected"
        }
    }

    func load() async {
        guard !screenshotDemoMode else { return }
        if logStore == nil {
            let store = await Task.detached(priority: .utility) {
                PersistentLogStore(directoryName: "AppLogs")
            }.value
            logStore = store
            let entries = store.entries()
            updateCoreLogCursor(from: entries)
            setLogEntries(entries)
        }
        isLoading = true
        defer { isLoading = false }
        do {
            snapshot = try await profiles.loadSnapshot()
            await ProfileSyncEngine.shared.start(repository: profiles)
            if profileSyncObserver == nil {
                profileSyncObserver = NotificationCenter.default.addObserver(
                    forName: .profileSyncDidApplyRemoteChanges,
                    object: nil,
                    queue: nil
                ) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, !self.screenshotDemoMode,
                              let updated = try? await self.profiles.loadSnapshot() else { return }
                        if self.snapshot != updated {
                            self.snapshot = updated
                        }
                    }
                }
            }
            try await tunnel.prepare()
            tunnelStatus = tunnel.status
            if tunnelStatus == .connected, isConnectionMonitoringEnabled {
                startConnectionPolling()
            }
            #if os(macOS)
            if tunnelStatus == .connected {
                startTrafficStream()
            }
            #endif
            record(.info, module: "Lifecycle", "Loaded profile store and Packet Tunnel configuration.")
        } catch {
            present(error, module: "Lifecycle")
        }
    }

    func addLocalProfile(name: String, contents: String) async {
        if screenshotDemoMode {
            let profile = Profile(
                id: UUID(),
                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Demo Local Profile" : name,
                source: .local,
                remoteURL: nil,
                customUserAgent: nil,
                createdAt: .now,
                updatedAt: .now,
                lastFetchedAt: nil,
                subscriptionInfo: nil
            )
            snapshot.profiles.append(profile)
            demoProfileContents[profile.id] = contents
            return
        }
        await perform(module: "Profiles", "Imported local profile \(name).") { [self] in
            snapshot = try await profiles.createLocalProfile(name: name, contents: contents)
        }
    }

    func addRemoteProfile(name: String, url: URL, customUserAgent: String?) async {
        if screenshotDemoMode {
            let profile = Profile(
                id: UUID(),
                name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? (url.host ?? "Demo Online Profile") : name,
                source: .remote,
                remoteURL: url,
                customUserAgent: customUserAgent,
                createdAt: .now,
                updatedAt: .now,
                lastFetchedAt: .now,
                subscriptionInfo: MihomoSubscriptionInfo(
                    upload: 1_000_000_000,
                    download: 4_000_000_000,
                    total: 20_000_000_000,
                    expire: 1_800_000_000
                )
            )
            snapshot.profiles.append(profile)
            demoProfileContents[profile.id] = "proxies:\n  - name: Demo Node\n    type: http\n    server: demo.example.test\n    port: 443\n"
            return
        }
        await perform(module: "Profiles", "Added online profile \(name).") { [self] in
            snapshot = try await profiles.createRemoteProfile(
                name: name,
                remoteURL: url,
                customUserAgent: customUserAgent
            )
        }
    }

    func refreshProfile(_ profile: Profile) async {
        if screenshotDemoMode { return }
        await perform(module: "Profiles", "Refreshed profile \(profile.name).") { [self] in
            snapshot = try await profiles.refreshProfile(profile.id)
        }
    }

    func updateRemoteProfile(_ profile: Profile, name: String, url: URL, customUserAgent: String?) async {
        if screenshotDemoMode {
            guard let index = snapshot.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            snapshot.profiles[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? (url.host ?? "Demo Online Profile")
                : name
            snapshot.profiles[index].remoteURL = url
            snapshot.profiles[index].customUserAgent = customUserAgent
            snapshot.profiles[index].updatedAt = .now
            return
        }
        await perform(module: "Profiles", "Updated online profile \(name).") { [self] in
            snapshot = try await profiles.updateRemoteProfile(
                profile.id,
                name: name,
                remoteURL: url,
                customUserAgent: customUserAgent
            )
        }
    }

    func profileContents(_ profile: Profile) async -> String? {
        if screenshotDemoMode {
            return demoProfileContents[profile.id]
        }
        do {
            return try await profiles.profileContents(for: profile.id)
        } catch {
            present(error, module: "Profiles")
            return nil
        }
    }

    func saveProfileContents(_ contents: String, for profile: Profile) async -> Bool {
        if screenshotDemoMode {
            guard snapshot.profiles.contains(where: { $0.id == profile.id }) else { return false }
            demoProfileContents[profile.id] = contents
            if let index = snapshot.profiles.firstIndex(where: { $0.id == profile.id }) {
                snapshot.profiles[index].updatedAt = .now
            }
            return true
        }
        do {
            snapshot = try await profiles.updateProfileContents(contents, for: profile.id)
            record(.info, module: "Profiles", "Saved profile contents for \(profile.name).")
            return true
        } catch {
            present(error, module: "Profiles")
            return false
        }
    }

    func setCustomOverridesEnabled(_ isEnabled: Bool, for profile: Profile) async {
        if screenshotDemoMode {
            guard let index = snapshot.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            snapshot.profiles[index].customOverridesEnabled = isEnabled
            return
        }
        let action = isEnabled ? "Enabled" : "Disabled"
        await perform(module: "Profiles", "\(action) custom overrides for \(profile.name).") { [self] in
            snapshot = try await profiles.setCustomOverridesEnabled(isEnabled, for: profile.id)
        }
    }

    func setProfileCustomOverride(_ contents: String, for profile: Profile) async {
        if screenshotDemoMode {
            guard let index = snapshot.profiles.firstIndex(where: { $0.id == profile.id }) else { return }
            snapshot.profiles[index].customOverrideYAML = contents
            return
        }
        await perform(module: "Profiles", "Saved custom override for \(profile.name).") { [self] in
            snapshot = try await profiles.setCustomOverrideYAML(contents, for: profile.id)
        }
    }

    func deleteProfile(_ profile: Profile) async {
        if screenshotDemoMode {
            snapshot.profiles.removeAll { $0.id == profile.id }
            if snapshot.activeProfileID == profile.id {
                snapshot.activeProfileID = snapshot.profiles.first?.id
            }
            demoProfileContents[profile.id] = nil
            return
        }
        await perform(module: "Profiles", "Deleted profile \(profile.name).") { [self] in
            snapshot = try await profiles.deleteProfile(profile.id)
            var warned = SettingsStore.shared.settings.processDetectionWarnedProfileIDs
            if let index = warned.firstIndex(of: profile.id) {
                warned.remove(at: index)
                SettingsStore.shared.settings.processDetectionWarnedProfileIDs = warned
            }
        }
    }

    /// Manual reordering from the profile list's move submenu.
    func moveProfile(_ profile: Profile, to newIndex: Int) async {
        if screenshotDemoMode {
            guard let from = snapshot.profiles.firstIndex(where: { $0.id == profile.id }),
                  !snapshot.profiles.isEmpty else { return }
            let bounded = max(0, min(newIndex, snapshot.profiles.count - 1))
            guard from != bounded else { return }
            snapshot.profiles.insert(snapshot.profiles.remove(at: from), at: bounded)
            return
        }
        await perform(module: "Profiles", "Reordered profile \(profile.name).") { [self] in
            snapshot = try await profiles.moveProfile(profile.id, to: newIndex)
        }
    }

    func connect(profile: Profile) async {
        if screenshotDemoMode {
            guard snapshot.profiles.contains(where: { $0.id == profile.id }) else { return }
            snapshot.activeProfileID = profile.id
            setDemoConnected(true)
            return
        }
        if tunnelStatus != .disconnected && tunnelStatus != .invalid {
            reconnectProfile = profile
            record(.info, module: "Tunnel", "Switching Packet Tunnel to \(profile.name).")
            if tunnelStatus != .disconnecting {
                tunnel.disconnect()
            }
            return
        }

        await perform(module: "Tunnel", "Requested Packet Tunnel start for \(profile.name).") { [self] in
            snapshot = try await profiles.activateProfile(profile.id)
            let runtime = try await profiles.runtimeConfiguration(for: profile.id)
            let (profileContents, rulesetWarnings, usesProcessDetection) = try ProfileOverrideComposer.profileContents(
                baseContents: runtime.contents,
                globalOverrides: runtime.profile.customOverridesEnabled ? runtime.overrides.customYAML : "",
                profileOverrides: runtime.profile.customOverrideYAML,
                standardOverrides: MihomoConfigurationBuilder.standardOverridesYAML(runtime.overrides),
                replacingGeoDatabasesWithRulesets: SettingsStore.shared.settings.replaceGeoDatabasesWithRulesets
            )
            for warning in rulesetWarnings {
                record(.warning, module: "Configuration", warning)
            }
            if usesProcessDetection {
                record(
                    .warning,
                    module: "Configuration",
                    "Profile \"\(profile.name)\" enables process detection, which has been overridden to off because it is unavailable due to Apple's system restrictions."
                )
            }
            let configuration = try MihomoConfigurationBuilder.makeRuntimeConfiguration(
                profileContents: profileContents
            )
            try await tunnel.connect(
                profileID: profile.id,
                configuration: configuration,
                dnsEnabled: runtime.overrides.dnsEnabled
            )
            if usesProcessDetection,
               !SettingsStore.shared.settings.processDetectionWarnedProfileIDs.contains(profile.id) {
                var warned = SettingsStore.shared.settings.processDetectionWarnedProfileIDs
                warned.append(profile.id)
                SettingsStore.shared.settings.processDetectionWarnedProfileIDs = warned
                processDetectionNotice = ProcessDetectionNotice(profileName: profile.name)
            }
        }
    }

    func disconnect() {
        if screenshotDemoMode {
            setDemoConnected(false)
            return
        }
        record(.info, module: "Tunnel", "Requested disconnect.")
        tunnel.disconnect()
    }

    func reconnect() {
        if screenshotDemoMode { return }
        guard tunnelStatus == .connected, let profile = snapshot.activeProfile else { return }
        reconnectProfile = profile
        record(.info, module: "Tunnel", "Requested reconnect.")
        tunnel.disconnect()
    }

    func dismissError() {
        errorDismissalTask?.cancel()
        errorDismissalTask = nil
        errorMessage = nil
    }

    func dismissProcessDetectionNotice() {
        processDetectionNotice = nil
    }

    func saveOverrides(_ overrides: ProxyOverrides) async -> Bool {
        if screenshotDemoMode {
            snapshot.overrides = overrides
            return true
        }
        let previousOverrides = snapshot.overrides
        do {
            snapshot = try await profiles.saveOverrides(overrides)
            record(.info, module: "Configuration", "Saved runtime overrides.")
            guard tunnelStatus == .connected else { return true }

            // Hot-apply every basic setting mihomo's PATCH supports; dns, the external
            // controller, and custom YAML still apply on reconnect.
            let hotChanges = (
                mode: previousOverrides.mode != overrides.mode ? overrides.mode : nil,
                logLevel: previousOverrides.logLevel != overrides.logLevel ? overrides.logLevel : nil,
                mixedPort: previousOverrides.mixedPort != overrides.mixedPort ? overrides.mixedPort : nil,
                allowLAN: previousOverrides.allowLAN != overrides.allowLAN ? overrides.allowLAN : nil,
                ipv6Enabled: previousOverrides.ipv6Enabled != overrides.ipv6Enabled ? overrides.ipv6Enabled : nil
            )
            if hotChanges.mode != nil || hotChanges.logLevel != nil || hotChanges.mixedPort != nil
                || hotChanges.allowLAN != nil || hotChanges.ipv6Enabled != nil {
                do {
                    try await controller.updateGeneral(
                        mode: hotChanges.mode,
                        logLevel: hotChanges.logLevel,
                        mixedPort: hotChanges.mixedPort,
                        allowLAN: hotChanges.allowLAN,
                        ipv6Enabled: hotChanges.ipv6Enabled
                    )
                    record(.info, module: "Configuration", "Applied basic settings to the running core.")
                } catch {
                    record(.warning, module: "Configuration", "Saved basic settings. Reconnect to apply them to the running core.")
                }
            }
            return true
        } catch {
            present(error, module: "Configuration")
            return false
        }
    }

    func proxyNodeState(for node: String) -> ProxyNodeState {
        if let state = proxyNodeStates[node] {
            return state
        }
        let state = ProxyNodeState()
        state.delay = delays[node]
        state.failure = failedDelayTests[node]
        state.isTesting = testingProxyNodeNames.contains(node)
        proxyNodeStates[node] = state
        return state
    }

    func liveConnectionActivity(id: String) -> MihomoConnectionActivity? {
        _ = connectionRevision
        return connectionActivitiesByID[id]
    }

    func reloadProxyGroups(showErrors: Bool = true) async {
        guard !screenshotDemoMode else { return }
        guard tunnelStatus == .connected else {
            if !proxyGroups.isEmpty {
                setProxyGroups([])
            }
            if !delays.isEmpty || !failedDelayTests.isEmpty || !proxyNodeStates.isEmpty {
                clearDelayState()
            }
            return
        }

        proxyRefreshGeneration += 1
        let generation = proxyRefreshGeneration
        do {
            let groups = try await controller.proxyGroups()
            guard generation == proxyRefreshGeneration else { return }
            let groupsChanged = groups != proxyGroups
            if groupsChanged || originalProxyGroupIndices.isEmpty {
                recordOriginalProxyOrder(groups)
            }
            if groupsChanged {
                setProxyGroups(groups)
                let candidates = Set(groups.flatMap(\.candidates))
                var removedAnyDelay = false
                let prunedDelays = delays.filter { candidates.contains($0.key) }
                if prunedDelays.count != delays.count {
                    delays = prunedDelays
                    removedAnyDelay = true
                }
                let prunedFailures = failedDelayTests.filter { candidates.contains($0.key) }
                if prunedFailures.count != failedDelayTests.count {
                    failedDelayTests = prunedFailures
                }
                proxyNodeStates = proxyNodeStates.filter { candidates.contains($0.key) }
                if removedAnyDelay {
                    scheduleDelaySortBump(immediate: true)
                }
            }
            if showErrors {
                record(.info, module: "Proxies", "Loaded \(groups.count) proxy groups.")
            }
        } catch where showErrors && generation == proxyRefreshGeneration {
            present(error, module: "Proxies")
        } catch {
            // The visible Proxies page polls silently while the controller is unavailable.
        }
    }

    func select(node: String, in group: MihomoProxyGroup) async {
        if screenshotDemoMode {
            guard let index = proxyGroups.firstIndex(where: { $0.id == group.id }) else { return }
            let current = proxyGroups[index]
            guard current.candidates.contains(node) else { return }
            var updated = proxyGroups
            updated[index] = MihomoProxyGroup(
                name: current.name,
                selected: node,
                candidates: current.candidates
            )
            setProxyGroups(updated)
            return
        }
        await perform(module: "Proxies", "Selected \(node) for \(group.name).") { [self] in
            try await controller.select(node: node, in: group.name)
            await reloadProxyGroups(showErrors: false)
        }
    }

    func testDelay(for node: String) async {
        await testDelay(for: node, immediateSortBump: true)
    }

    private func testDelay(for node: String, immediateSortBump: Bool) async {
        if screenshotDemoMode { return }
        guard testingProxyNodeNames.insert(node).inserted else { return }
        let state = proxyNodeState(for: node)
        if !state.isTesting { state.isTesting = true }
        defer {
            testingProxyNodeNames.remove(node)
            if state.isTesting { state.isTesting = false }
        }
        failedDelayTests[node] = nil
        if state.failure != nil { state.failure = nil }
        do {
            // mihomo answers a failed test with 504 (timeout) or 503 (test error) and an
            // optional JSON message; both surface as an in-place failure marker, not a banner.
            if let delay = try await controller.delay(for: node) {
                delays[node] = delay
                if state.delay != delay { state.delay = delay }
                scheduleDelaySortBump(immediate: immediateSortBump)
                record(.debug, module: "Proxies", "Delay test for \(node): \(delay) ms.")
            } else {
                let hadDelay = delays.removeValue(forKey: node) != nil
                if state.delay != nil { state.delay = nil }
                failedDelayTests[node] = .error
                if state.failure != .error { state.failure = .error }
                if hadDelay { scheduleDelaySortBump(immediate: immediateSortBump) }
            }
        } catch ClientError.httpFailure(let code) where code == 503 || code == 504 {
            let hadDelay = delays.removeValue(forKey: node) != nil
            if state.delay != nil { state.delay = nil }
            let failure: DelayTestFailure = code == 504 ? .timeout : .error
            failedDelayTests[node] = failure
            if state.failure != failure { state.failure = failure }
            if hadDelay { scheduleDelaySortBump(immediate: immediateSortBump) }
            record(.debug, module: "Proxies", "Delay test for \(node) failed (HTTP \(code)).")
        } catch {
            present(error, module: "Proxies")
        }
    }

    func testDelays(in group: MihomoProxyGroup) async {
        if screenshotDemoMode { return }
        guard tunnelStatus == .connected else {
            present(ClientError.tunnelUnavailable, module: "Proxies")
            return
        }
        guard testingProxyGroupIDs.insert(group.id).inserted else { return }
        defer { testingProxyGroupIDs.remove(group.id) }

        if SettingsStore.shared.settings.realtimeDelayTest {
            // Per-node requests instead of the group endpoint: the group endpoint omits failures
            // without a reason, while single-node calls distinguish timeout (504) from test
            // errors (503) — and each card updates as soon as its own result lands.
            // In-flight tests are capped: every test allocates connection/test buffers in
            // mihomo, so large groups run in a sliding window instead of unbounded fan-out.
            let configuredLimit = SettingsStore.shared.settings.delayTestMaxConcurrency
            let maxConcurrentTests = max(1, configuredLimit == 0 ? 4 : configuredLimit)
            var pending = group.candidates.makeIterator()
            await withTaskGroup(of: Void.self) { taskGroup in
                var running = 0
                while let node = pending.next() {
                    if running >= maxConcurrentTests {
                        await taskGroup.next()
                        running -= 1
                    }
                    taskGroup.addTask { [self] in
                        await testDelay(for: node, immediateSortBump: false)
                    }
                    running += 1
                }
            }
            scheduleDelaySortBump(immediate: true)
        } else {
            await testGroupDelay(group)
        }
        await reloadProxyGroups(showErrors: false)
        record(.debug, module: "Proxies", "Delay test for \(group.name): \(group.candidates.count) nodes.")
    }

    /// Group-API test: one request for the whole group. mihomo omits failed nodes from
    /// the result map, so every missing candidate — timeout or test error alike — is
    /// surfaced as a uniform error.
    private func testGroupDelay(_ group: MihomoProxyGroup) async {
        testingProxyNodeNames.formUnion(group.candidates)
        for node in group.candidates {
            let state = proxyNodeState(for: node)
            if !state.isTesting { state.isTesting = true }
        }
        defer {
            testingProxyNodeNames.subtract(group.candidates)
            for node in group.candidates {
                if let state = proxyNodeStates[node], state.isTesting {
                    state.isTesting = false
                }
            }
        }
        do {
            let results = try await controller.groupDelay(for: group.name)
            for node in group.candidates {
                let state = proxyNodeState(for: node)
                if let delay = results[node] {
                    delays[node] = delay
                    failedDelayTests[node] = nil
                    if state.delay != delay { state.delay = delay }
                    if state.failure != nil { state.failure = nil }
                } else {
                    delays[node] = nil
                    failedDelayTests[node] = .error
                    if state.delay != nil { state.delay = nil }
                    if state.failure != .error { state.failure = .error }
                }
            }
            scheduleDelaySortBump(immediate: true)
        } catch ClientError.httpFailure(let code) where code == 503 || code == 504 {
            for node in group.candidates {
                let state = proxyNodeState(for: node)
                delays[node] = nil
                failedDelayTests[node] = .error
                if state.delay != nil { state.delay = nil }
                if state.failure != .error { state.failure = .error }
            }
            scheduleDelaySortBump(immediate: true)
            record(.debug, module: "Proxies", "Group delay test for \(group.name) failed (HTTP \(code)).")
        } catch {
            present(error, module: "Proxies")
        }
    }

    func sortedProxyGroups(
        by criterion: ProxyGroupSortCriterion,
        direction: ProxySortDirection
    ) -> [MihomoProxyGroup] {
        let key = ProxyGroupSortKey(
            revision: proxyGroupRevision,
            criterion: criterion,
            direction: direction
        )
        if let cached = sortedProxyGroupsCache[key] {
            return cached
        }
        let sorted = proxyGroups.sorted { left, right in
            let comparison: ComparisonResult
            switch criterion {
            case .original:
                comparison = integerComparison(originalGroupIndex(for: left), originalGroupIndex(for: right))
            case .name:
                comparison = left.name.localizedCaseInsensitiveCompare(right.name)
            }
            return isOrdered(comparison, direction: direction, fallback: {
                originalGroupIndex(for: left) < originalGroupIndex(for: right)
            })
        }
        sortedProxyGroupsCache[key] = sorted
        return sorted
    }

    func sortedCandidates(
        in group: MihomoProxyGroup,
        by criterion: ProxyNodeSortCriterion,
        direction: ProxySortDirection
    ) -> [String] {
        let effectiveDelayRevision = criterion == .delay ? delaySortRevision : 0
        if let cached = sortedCandidatesCache[group.id],
           cached.delayRevision == effectiveDelayRevision,
           cached.criterion == criterion,
           cached.direction == direction,
           cached.groupRevision == proxyGroupRevision || cached.candidates == group.candidates {
            return cached.sorted
        }
        let sorted = group.candidates.sorted { left, right in
            let fallback = {
                self.originalCandidateIndex(for: left, in: group) < self.originalCandidateIndex(for: right, in: group)
            }
            switch criterion {
            case .original:
                return isOrdered(
                    integerComparison(
                        originalCandidateIndex(for: left, in: group),
                        originalCandidateIndex(for: right, in: group)
                    ),
                    direction: direction,
                    fallback: fallback
                )
            case .name:
                return isOrdered(
                    left.localizedCaseInsensitiveCompare(right),
                    direction: direction,
                    fallback: fallback
                )
            case .delay:
                switch (delays[left], delays[right]) {
                case let (leftDelay?, rightDelay?):
                    return isOrdered(integerComparison(leftDelay, rightDelay), direction: direction, fallback: fallback)
                case (nil, nil):
                    return fallback()
                case (nil, _):
                    return false
                case (_, nil):
                    return true
                }
            }
        }
        sortedCandidatesCache[group.id] = CachedCandidates(
            groupRevision: proxyGroupRevision,
            candidates: group.candidates,
            delayRevision: effectiveDelayRevision,
            criterion: criterion,
            direction: direction,
            sorted: sorted
        )
        return sorted
    }

    func sortedConnectionActivities(
        by criterion: ConnectionSortCriterion,
        direction: ProxySortDirection
    ) -> [MihomoConnectionActivity] {
        let key = ConnectionSortKey(
            revision: connectionRevision,
            criterion: criterion,
            direction: direction
        )
        if let cached = sortedConnectionsCache[key] {
            return cached
        }
        let sorted = connectionActivities.sorted { left, right in
            let comparison: ComparisonResult
            switch criterion {
            case .destination:
                comparison = left.connection.destination.localizedCaseInsensitiveCompare(right.connection.destination)
            case .speed:
                // Sort by speed TIER, not the raw value: live speeds change every poll,
                // and re-sorting on every fluctuation makes the whole list reorder each
                // second. Rows only move when they cross a tier boundary.
                let leftTier = connectionSpeedTier(left.totalSpeed)
                let rightTier = connectionSpeedTier(right.totalSpeed)
                if leftTier == rightTier {
                    comparison = .orderedSame
                } else {
                    comparison = leftTier < rightTier ? .orderedAscending : .orderedDescending
                }
            case .rule:
                comparison = left.connection.ruleDescription.localizedCaseInsensitiveCompare(right.connection.ruleDescription)
            }
            return isOrdered(comparison, direction: direction, fallback: { left.id < right.id })
        }
        sortedConnectionsCache[key] = sorted
        return sorted
    }

    private func connectionSpeedTier(_ speed: Int64) -> Int {
        switch speed {
        case ..<1_024: return 0
        case ..<65_536: return 1
        case ..<1_048_576: return 2
        default: return 3
        }
    }

    func reloadLogs() async {
        await reloadCoreLogs(showErrors: true)
    }

    func clearLogs(source: LogSource? = nil) async {
        if screenshotDemoMode {
            if let source {
                setLogEntries(logEntries.filter { $0.source != source })
            } else {
                setLogEntries([])
            }
            return
        }
        guard let logStore else { return }

        if source != .app {
            coreLogRefreshGeneration += 1
            if tunnelStatus == .connected {
                do {
                    try await tunnel.clearCoreLogs()
                } catch {
                    present(error, module: "Logs")
                    return
                }
                hasPendingCoreLogClear = false
            } else {
                // Core is not running: the cached copy is dropped below; arm a marker so the
                // real core-side clear runs when the core next starts.
                hasPendingCoreLogClear = true
            }
            lastCoreLogCount = 0
            lastCoreLogID = nil
        }

        let updated = await logStore.clearAsync(source: source)
        setLogEntries(updated)
    }


    private var hasPendingCoreLogClear: Bool {
        get { SettingsStore.shared.settings.pendingCoreLogClear }
        set { SettingsStore.shared.settings.pendingCoreLogClear = newValue }
    }

    private func flushPendingCoreLogClear() async {
        do {
            try await tunnel.clearCoreLogs()
            hasPendingCoreLogClear = false
            coreLogRefreshGeneration += 1
            record(.info, module: "Logs", "Executed deferred core log clear after core startup.")
        } catch {
            // Keep the marker so the next core startup retries the deferred clear.
            record(.warning, module: "Logs", "Deferred core log clear failed; will retry on next core startup.")
        }
    }

    func reloadConnections(showErrors: Bool = true) async {
        guard !screenshotDemoMode else { return }
        guard isConnectionMonitoringEnabled, tunnelStatus == .connected else { return }

        connectionRefreshGeneration += 1
        let generation = connectionRefreshGeneration
        do {
            let connections = try await controller.connections()
            guard generation == connectionRefreshGeneration else { return }
            updateConnectionActivities(connections, at: Date())
        } catch where showErrors && generation == connectionRefreshGeneration {
            present(error, module: "Connections")
        } catch {
            // The connection dashboard keeps polling while the controller is temporarily unavailable.
        }
    }

    func setConnectionMonitoringEnabled(_ isEnabled: Bool) {
        if isConnectionMonitoringEnabled == isEnabled {
            if isEnabled, tunnelStatus == .connected, connectionPollingTask == nil {
                startConnectionPolling()
            }
            return
        }
        isConnectionMonitoringEnabled = isEnabled

        guard isEnabled, tunnelStatus == .connected else {
            connectionPollingTask?.cancel()
            connectionPollingTask = nil
            connectionRefreshGeneration += 1
            return
        }

        startConnectionPolling()
    }

    func closeConnection(id: String) async -> Bool {
        if screenshotDemoMode {
            guard connectionActivitiesByID[id] != nil else { return false }
            setConnectionActivities(connectionActivities.filter { $0.id != id })
            return true
        }
        guard tunnelStatus == .connected else {
            present(ClientError.tunnelUnavailable, module: "Connections")
            return false
        }
        guard closingConnectionIDs.insert(id).inserted else { return false }
        defer { closingConnectionIDs.remove(id) }

        do {
            try await controller.closeConnection(id: id)
            setConnectionActivities(connectionActivities.filter { $0.id != id })
            connectionTransferSamples[id] = nil
            record(.info, module: "Connections", "Closed connection \(id).")
            return true
        } catch {
            present(error, module: "Connections")
            return false
        }
    }

    func closeAllConnections() async {
        if screenshotDemoMode {
            setConnectionActivities([])
            return
        }
        guard tunnelStatus == .connected else {
            present(ClientError.tunnelUnavailable, module: "Connections")
            return
        }
        guard !isClosingAllConnections else { return }
        isClosingAllConnections = true
        defer { isClosingAllConnections = false }

        do {
            try await controller.closeAllConnections()
            setConnectionActivities([])
            connectionTransferSamples = [:]
            record(.info, module: "Connections", "Closed all connections.")
        } catch {
            present(error, module: "Connections")
        }
    }

    func reloadExternalResources() async {
        await reloadExternalResources(showErrors: true)
    }

    func externalResourceContents(_ resource: ExternalResource) async -> Data? {
        if screenshotDemoMode {
            return demoResourceContents[resource.id]
        }
        guard tunnelStatus == .connected else {
            present(ClientError.tunnelUnavailable, module: "Resources")
            return nil
        }
        do {
            return try await tunnel.readExternalResource(identifier: resource.id)
        } catch {
            present(error, module: "Resources")
            return nil
        }
    }

    func saveExternalResource(_ resource: ExternalResource, contents: Data) async -> Bool {
        if screenshotDemoMode {
            demoResourceContents[resource.id] = contents
            return true
        }
        guard tunnelStatus == .connected else {
            present(ClientError.tunnelUnavailable, module: "Resources")
            return false
        }
        isLoading = true
        defer { isLoading = false }
        do {
            try await tunnel.writeExternalResource(identifier: resource.id, contents: contents)
            await reloadExternalResources(showErrors: false)
            let nextStep = resource.kind == .geoData
                ? "Reconnect to load the changes."
                : "Use Update to load the changes."
            record(.info, module: "Resources", "Saved external resource \(resource.name). \(nextStep)")
            return true
        } catch {
            present(error, module: "Resources")
            return false
        }
    }

    func updateExternalResource(_ resource: ExternalResource) async {
        if screenshotDemoMode { return }
        guard tunnelStatus == .connected else {
            present(ClientError.tunnelUnavailable, module: "Resources")
            return
        }
        guard updatingExternalResourceIDs.insert(resource.id).inserted else { return }
        defer { updatingExternalResourceIDs.remove(resource.id) }

        do {
            if resource.kind == .geoData {
                try await controller.updateGeoData()
                recordGeoDataUpdate(at: .now)
                record(.info, module: "Resources", "Updated enabled geodata databases.")
            } else {
                try await controller.updateExternalResource(resource)
                await reloadProxyGroups(showErrors: false)
                record(.info, module: "Resources", "Updated external resource \(resource.name).")
            }
            await reloadExternalResources(showErrors: false)
        } catch {
            present(error, module: "Resources")
        }
    }

    // MARK: - Diagnostic Tool APIs

    func queryCoreDNS(name: String, type: String) async throws -> MihomoDNSQueryResponse {
        if screenshotDemoMode {
            let fqdn = name.hasSuffix(".") ? name : "\(name)."
            let upperType = type.uppercased()
            let answers: [MihomoDNSRecord]
            switch upperType {
            case "AAAA":
                answers = [MihomoDNSRecord(name: fqdn, type: 28, ttl: 120, data: "2606:2800:220:1:248:1893:25c8:1946")]
            case "CNAME":
                answers = [MihomoDNSRecord(name: fqdn, type: 5, ttl: 300, data: "edge.example.net.")]
            case "TXT":
                answers = [MihomoDNSRecord(name: fqdn, type: 16, ttl: 300, data: "\"v=spf1 include:_spf.example.net ~all\"")]
            case "MX":
                answers = [MihomoDNSRecord(name: fqdn, type: 15, ttl: 300, data: "10 mail.example.net.")]
            case "NS":
                answers = [MihomoDNSRecord(name: fqdn, type: 2, ttl: 3600, data: "ns1.example.net.")]
            default:
                answers = [MihomoDNSRecord(name: fqdn, type: 1, ttl: 1, data: "198.18.0.42")]
            }
            return MihomoDNSQueryResponse(
                status: 0,
                rd: true,
                ra: true,
                question: [MihomoDNSQuestion(name: fqdn, qtype: upperType == "AAAA" ? 28 : 1)],
                answer: answers
            )
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        return try await controller.queryDNS(name: name, type: type)
    }

    func fetchRules() async throws -> [MihomoRule] {
        if screenshotDemoMode {
            let seed: [(String, String, String, Int, UInt64)] = [
                ("DOMAIN-SUFFIX", "apple.com", "DIRECT", -1, 142),
                ("DOMAIN-SUFFIX", "google.com", "Auto Select", -1, 89),
                ("DOMAIN-KEYWORD", "github", "Auto Select", -1, 34),
                ("RULE-SET", "privacy", "REJECT", 12840, 27),
                ("DOMAIN-SUFFIX", "netflix.com", "Streaming", -1, 18),
                ("GEOIP", "CN", "DIRECT", 8642, 315),
                ("IP-CIDR", "192.168.0.0/16", "DIRECT", -1, 56),
                ("DOMAIN-SUFFIX", "openai.com", "Privacy Route", -1, 11),
                ("MATCH", "", "Fallback", -1, 64)
            ]
            return seed.enumerated().map { index, item in
                MihomoRule(
                    index: index,
                    type: item.0,
                    payload: item.1,
                    proxy: item.2,
                    size: item.3,
                    extra: MihomoRuleExtra(
                        disabled: demoDisabledRuleIndices.contains(index),
                        hitCount: item.4
                    )
                )
            }
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        return try await controller.rules()
    }

    func setRuleDisabled(index: Int, disabled: Bool) async throws {
        if screenshotDemoMode {
            if disabled {
                demoDisabledRuleIndices.insert(index)
            } else {
                demoDisabledRuleIndices.remove(index)
            }
            return
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        try await controller.setRuleDisabled(index: index, disabled: disabled)
    }

    func flushDNSCache() async throws {
        if screenshotDemoMode {
            record(.info, module: "Tools", "Flushed mihomo DNS cache.")
            return
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        try await controller.flushDNSCache()
        record(.info, module: "Tools", "Flushed mihomo DNS cache.")
    }

    func flushFakeIPPool() async throws {
        if screenshotDemoMode {
            record(.info, module: "Tools", "Flushed mihomo FakeIP pool.")
            return
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        try await controller.flushFakeIPPool()
        record(.info, module: "Tools", "Flushed mihomo FakeIP pool.")
    }

    func fetchRuntimeConfig() async throws -> MihomoRuntimeConfig {
        if screenshotDemoMode {
            return MihomoRuntimeConfig(
                mode: snapshot.overrides.mode.rawValue,
                logLevel: snapshot.overrides.logLevel.rawValue,
                mixedPort: snapshot.overrides.mixedPort,
                allowLan: snapshot.overrides.allowLAN,
                ipv6: snapshot.overrides.ipv6Enabled,
                bindAddress: "*",
                unifiedDelay: true,
                sniffing: true,
                tcpConcurrent: true,
                interfaceName: "en0",
                tun: MihomoRuntimeTunConfig(
                    enable: true,
                    device: "utun4",
                    stack: SettingsStore.shared.settings.packetTunnelIPStack.rawValue,
                    dnsMode: "fake-ip",
                    mtu: SettingsStore.shared.settings.packetTunnelMTU
                )
            )
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        return try await controller.runtimeConfig()
    }

    func fetchCoreVersion() async throws -> MihomoVersionInfo {
        if screenshotDemoMode {
            return MihomoVersionInfo(meta: true, version: MihomoCoreVersion.version)
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        return try await controller.coreVersion()
    }

    func memoryFrames() -> AsyncThrowingStream<MihomoMemoryFrame, Error> {
        if screenshotDemoMode {
            return AsyncThrowingStream { continuation in
                let task = Task {
                    var step: UInt64 = 0
                    while !Task.isCancelled {
                        let base: UInt64 = 30_408_704
                        let wave = (step % 6) * 524_288
                        continuation.yield(MihomoMemoryFrame(inuse: base + wave, oslimit: 0))
                        step += 1
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
        guard tunnelStatus == .connected else {
            return AsyncThrowingStream { continuation in
                continuation.finish(throwing: ClientError.tunnelUnavailable)
            }
        }
        return controller.memoryFrames()
    }

    func probeProxyDelay(for node: String, testURL: URL) async throws -> Int? {
        if screenshotDemoMode {
            try await Task.sleep(nanoseconds: 120_000_000)
            let base = delays[node] ?? 120
            return max(10, base + Int.random(in: -15...25))
        }
        guard tunnelStatus == .connected else {
            throw ClientError.tunnelUnavailable
        }
        return try await controller.delay(for: node, testURL: testURL)
    }

    private func reloadCoreLogs(showErrors: Bool) async {
        guard !screenshotDemoMode else { return }
        guard tunnelStatus == .connected, let logStore else { return }
        coreLogRefreshGeneration += 1
        let generation = coreLogRefreshGeneration
        do {
            let coreLogs = try await tunnel.coreLogs()
            guard generation == coreLogRefreshGeneration else { return }
            // Skip unchanged polls in O(1) without scanning all log entries.
            if coreLogs.count == lastCoreLogCount && coreLogs.last?.id == lastCoreLogID {
                return
            }
            lastCoreLogCount = coreLogs.count
            lastCoreLogID = coreLogs.last?.id
            let updated = await logStore.replaceAsync(source: .core, with: coreLogs)
            guard generation == coreLogRefreshGeneration else { return }
            setLogEntries(updated)
        } catch where showErrors {
            present(error, module: "Logs")
        } catch {
            // A pre-IPC extension cannot return core logs until it is reconnected.
        }
    }

    private func updateConnectionActivities(_ connections: [MihomoConnection], at timestamp: Date) {
        var latestSamples: [String: ConnectionTransferSample] = [:]
        latestSamples.reserveCapacity(connections.count)
        let activities = connections.map { connection in
            let previous = connectionTransferSamples[connection.id]
            let elapsed = timestamp.timeIntervalSince(previous?.timestamp ?? timestamp)
            let uploadSpeed: Int64
            let downloadSpeed: Int64

            if let previous,
               elapsed > 0,
               connection.upload >= previous.upload,
               connection.download >= previous.download {
                uploadSpeed = Int64(Double(connection.upload - previous.upload) / elapsed)
                downloadSpeed = Int64(Double(connection.download - previous.download) / elapsed)
            } else {
                uploadSpeed = 0
                downloadSpeed = 0
            }

            latestSamples[connection.id] = ConnectionTransferSample(
                upload: connection.upload,
                download: connection.download,
                timestamp: timestamp
            )
            return MihomoConnectionActivity(
                connection: connection,
                uploadSpeed: uploadSpeed,
                downloadSpeed: downloadSpeed
            )
        }
        connectionTransferSamples = latestSamples
        // Skip the update when nothing moved — idle connections produce identical snapshots.
        guard activities != connectionActivities else { return }
        setConnectionActivities(activities)
    }

    private func reloadProxyGroupOrder(showErrors: Bool) async {
        guard !screenshotDemoMode else { return }
        guard tunnelStatus == .connected else { return }
        do {
            let groupOrder = try await tunnel.proxyGroupOrder()
            originalProxyGroupIndices = Dictionary(
                uniqueKeysWithValues: groupOrder.enumerated().map { ($0.element, $0.offset) }
            )
        } catch where showErrors {
            present(error, module: "Proxies")
        } catch {
            // A pre-IPC extension cannot return the profile order until it is reconnected.
        }
    }

    private func reloadExternalResources(showErrors: Bool) async {
        guard !screenshotDemoMode else { return }
        guard tunnelStatus == .connected else {
            if !externalResources.isEmpty {
                setExternalResources([])
            }
            return
        }
        do {
            let resources = try await tunnel.externalResources()
            let providerDetails = (try? await controller.externalResourceDetails()) ?? [:]
            let updated = resources.map { resource in
                var resource = resource
                if let details = providerDetails[resource.id] {
                    resource.updatedAt = details.updatedAt
                    resource.subscriptionInfo = details.subscriptionInfo
                    resource.ruleCount = details.ruleCount
                    resource.format = details.format
                }
                if resource.kind == .geoData,
                   let lastUpdated = SettingsStore.shared.settings.geoDataLastUpdated[resource.id],
                   lastUpdated > (resource.updatedAt ?? .distantPast) {
                    resource.updatedAt = lastUpdated
                }
                return resource
            }
            if updated != externalResources {
                setExternalResources(updated)
            }
            record(.debug, module: "Resources", "Loaded \(externalResources.count) external resources.")
        } catch where showErrors {
            present(error, module: "Resources")
        } catch {
            // A pre-IPC extension cannot return external resources until it is reconnected.
        }
    }

    private func setProxyGroups(_ groups: [MihomoProxyGroup]) {
        proxyGroups = groups
        let names = groups.map(\.name)
        if names != proxyGroupNames {
            proxyGroupNames = names
        }
        proxyGroupRevision &+= 1
        sortedProxyGroupsCache.removeAll(keepingCapacity: true)
    }

    private func setExternalResources(_ resources: [ExternalResource]) {
        externalResources = resources
        externalResourcesByKind = ExternalResourceKind.allCases.compactMap { kind in
            let items = resources.filter { $0.kind == kind }
            return items.isEmpty ? nil : (kind: kind, resources: items)
        }
    }

    private func setConnectionActivities(_ activities: [MihomoConnectionActivity]) {
        connectionActivities = activities
        var map: [String: MihomoConnectionActivity] = [:]
        map.reserveCapacity(activities.count)
        for activity in activities {
            map[activity.id] = activity
        }
        connectionActivitiesByID = map
        connectionRevision &+= 1
        sortedConnectionsCache.removeAll(keepingCapacity: true)
    }

    private func setLogEntries(_ entries: [LogEntry]) {
        logEntries = entries
        logCount = entries.count
        logRevision &+= 1
    }

    private func updateCoreLogCursor(from entries: [LogEntry]) {
        var count = 0
        var lastID: UUID?
        for entry in entries where entry.source == .core {
            count += 1
            lastID = entry.id
        }
        lastCoreLogCount = count
        lastCoreLogID = lastID
    }

    private func clearDelayState() {
        delays = [:]
        failedDelayTests = [:]
        testingProxyNodeNames = []
        proxyNodeStates = [:]
        sortedCandidatesCache.removeAll(keepingCapacity: true)
        scheduleDelaySortBump(immediate: true)
    }

    private func resetProxyAndConnectionState() {
        setProxyGroups([])
        clearDelayState()
        testingProxyGroupIDs = []
        originalProxyGroupIndices = [:]
        originalProxyCandidateIndices = [:]
        setExternalResources([])
        setConnectionActivities([])
        connectionTransferSamples = [:]
        closingConnectionIDs = []
        isClosingAllConnections = false
    }

    private func scheduleDelaySortBump(immediate: Bool) {
        if immediate {
            pendingDelaySortBumpTask?.cancel()
            pendingDelaySortBumpTask = nil
            delaySortRevision &+= 1
            lastDelaySortBump = .now
            return
        }
        let now = ContinuousClock.now
        if let last = lastDelaySortBump, now - last < .milliseconds(250) {
            guard pendingDelaySortBumpTask == nil else { return }
            pendingDelaySortBumpTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.pendingDelaySortBumpTask = nil
                self.delaySortRevision &+= 1
                self.lastDelaySortBump = .now
            }
            return
        }
        delaySortRevision &+= 1
        lastDelaySortBump = now
    }

    private func startCoreLogPolling() {
        guard !screenshotDemoMode else { return }
        coreLogPollingTask?.cancel()
        coreLogPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                await self?.reloadCoreLogs(showErrors: false)
            }
        }
    }

    private func startConnectionPolling() {
        guard !screenshotDemoMode else { return }
        connectionPollingTask?.cancel()
        connectionPollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.reloadConnections(showErrors: false)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    #if os(macOS)
    private func startTrafficStream() {
        guard !screenshotDemoMode else { return }
        trafficStreamTask?.cancel()
        trafficStreamTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.tunnelStatus == .connected else { return }
                await self.consumeTrafficStream()
                guard !Task.isCancelled else { return }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func stopTrafficStream() {
        trafficStreamTask?.cancel()
        trafficStreamTask = nil
        menuBarStatus.reset()
    }

    // The /traffic stream rides the IPC stream channel — no external controller.
    private func consumeTrafficStream() async {
        guard !screenshotDemoMode else { return }
        do {
            for try await frame in controller.trafficFrames() {
                if Task.isCancelled { break }
                menuBarStatus.update(traffic: MenuBarTraffic(
                    uploadSpeed: frame.up,
                    downloadSpeed: frame.down,
                    uploadTotal: frame.upTotal,
                    downloadTotal: frame.downTotal
                ))
            }
        } catch {
            // The stream drops when the core restarts; the outer loop reconnects.
        }
    }
    #endif

    private func recordOriginalProxyOrder(_ groups: [MihomoProxyGroup]) {
        for group in groups {
            if originalProxyGroupIndices[group.id] == nil {
                originalProxyGroupIndices[group.id] = originalProxyGroupIndices.count
            }

            var candidateIndices = originalProxyCandidateIndices[group.id] ?? [:]
            for candidate in group.candidates where candidateIndices[candidate] == nil {
                candidateIndices[candidate] = candidateIndices.count
            }
            originalProxyCandidateIndices[group.id] = candidateIndices
        }
    }

    private func recordGeoDataUpdate(at date: Date) {
        for resource in externalResources where resource.kind == .geoData {
            SettingsStore.shared.settings.geoDataLastUpdated[resource.id] = date
        }
    }

    private func originalGroupIndex(for group: MihomoProxyGroup) -> Int {
        originalProxyGroupIndices[group.id] ?? .max
    }

    private func originalCandidateIndex(for candidate: String, in group: MihomoProxyGroup) -> Int {
        originalProxyCandidateIndices[group.id]?[candidate] ?? .max
    }

    private func isOrdered(
        _ comparison: ComparisonResult,
        direction: ProxySortDirection,
        fallback: () -> Bool
    ) -> Bool {
        switch comparison {
        case .orderedAscending:
            direction == .ascending
        case .orderedDescending:
            direction == .descending
        case .orderedSame:
            fallback()
        }
    }

    private func integerComparison(_ left: Int, _ right: Int) -> ComparisonResult {
        if left == right { return .orderedSame }
        return left < right ? .orderedAscending : .orderedDescending
    }

    private func perform(
        module: String,
        _ successMessage: String,
        _ operation: @escaping () async throws -> Void
    ) async {
        isLoading = true
        defer { isLoading = false }
        do {
            try await operation()
            record(.info, module: module, successMessage)
        } catch {
            present(error, module: module)
        }
    }

    private func present(_ error: Error, module: String) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorDismissalTask?.cancel()
        errorMessage = message
        record(.error, module: module, detailedError(error, message: message))
        guard !(error is ProfileOverrideError) else { return }
        errorDismissalTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            self?.errorMessage = nil
            self?.errorDismissalTask = nil
        }
    }

    private func record(_ level: LogLevel, module: String, _ message: String) {
        let appLogLevel = SettingsStore.shared.settings.appLogLevel
        guard appLogLevel.includes(level) else { return }
        guard let logStore else { return }
        setLogEntries(logStore.append(source: .app, module: module, level: level, message: message))
    }

    // MARK: - Screenshot demo tunnel

    /// Demo-mode fake tunnel: the toggle flips the status directly and a
    /// generator drips random logs while "connected".
    private func setDemoConnected(_ connected: Bool) {
        tunnelStatus = connected ? .connected : .disconnected
        demoLogTask?.cancel()
        demoLogTask = nil
        recordDemo(.info, module: "Tunnel", connected ? "Status changed to connected." : "Status changed to disconnected.")
        if connected {
            demoLogTask = Task { [weak self] in
                await self?.runDemoLogGenerator()
            }
        }
    }

    private func runDemoLogGenerator() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(Int.random(in: 300...2200)))
            guard !Task.isCancelled else { return }
            let line = ScreenshotDemoFixtures.randomLogLine()
            recordDemo(line.level, module: line.module, line.message)
        }
    }

    /// Demo-mode record: no persistent store and no level gate — the stream
    /// should show every level — just an in-memory cap.
    private func recordDemo(_ level: LogLevel, module: String, _ message: String) {
        logEntries.append(LogEntry(source: .app, module: module, level: level, message: message))
        if logEntries.count > 500 {
            logEntries.removeFirst(logEntries.count - 500)
        }
        logCount = logEntries.count
        logRevision &+= 1
    }

    private func detailedError(_ error: Error, message: String) -> String {
        var details = [
            "message=\(message)",
            verboseErrorDescription(error)
        ]
        if let decodingError = error as? DecodingError {
            details.append(decodingDescription(decodingError))
        }
        if let overrideError = error as? ProfileOverrideError,
           let yamlSource = overrideError.yamlSource,
           let yamlDiagnostic = overrideError.yamlDiagnostic {
            details.append("yamlSource=\(yamlSource)")
            details.append("yamlDiagnostic=\(yamlDiagnostic)")
        }
        return details.joined(separator: " | ")
    }

    private func decodingDescription(_ error: DecodingError) -> String {
        let context: DecodingError.Context
        let kind: String
        switch error {
        case let .dataCorrupted(value):
            context = value
            kind = "dataCorrupted"
        case let .keyNotFound(key, value):
            context = value
            kind = "keyNotFound(\(key.stringValue))"
        case let .typeMismatch(type, value):
            context = value
            kind = "typeMismatch(\(String(reflecting: type)))"
        case let .valueNotFound(type, value):
            context = value
            kind = "valueNotFound(\(String(reflecting: type)))"
        @unknown default:
            return "decoding=unknown"
        }

        let path = context.codingPath
            .map { $0.intValue.map(String.init) ?? $0.stringValue }
            .joined(separator: ".")
        return "decoding=\(kind) path=\(path.isEmpty ? "<root>" : path) debug=\(context.debugDescription)"
    }
}

private struct ConnectionTransferSample {
    let upload: Int64
    let download: Int64
    let timestamp: Date
}

private enum ProfileOverrideComposer {
    private enum MergeMode: Equatable {
        case deepMerge
        case forceReplace
        case prepend
        case append
    }

    static func profileContents(
        baseContents: String,
        globalOverrides: String,
        profileOverrides: String,
        standardOverrides: String,
        replacingGeoDatabasesWithRulesets: Bool = false
    ) throws -> (contents: String, warnings: [String], usesProcessDetection: Bool) {
        var profile = try mapping(from: baseContents, description: "profile configuration")
        try merge(contents: globalOverrides, into: &profile, description: "global custom overrides")
        try merge(contents: profileOverrides, into: &profile, description: "profile custom overrides")
        let usesProcessDetection = ProcessDetectionInspector.isEnabled(in: profile)
        try merge(contents: standardOverrides, into: &profile, description: "standard overrides")
        // Assign a Swift String directly so Yams.dump never emits YAML 1.1 boolean false.
        profile["find-process-mode"] = "off"
        var warnings: [String] = []
        if replacingGeoDatabasesWithRulesets {
            warnings = GeoDatabaseRulesetReplacer.apply(to: &profile)
        }
        return (try dump(object: profile), warnings, usesProcessDetection)
    }

    private static func merge(contents: String, into base: inout [String: Any], description: String) throws {
        guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        merge(try mapping(from: contents, description: description), into: &base)
    }

    private static func mapping(from contents: String, description: String) throws -> [String: Any] {
        let document: Any?
        do {
            document = try load(yaml: contents)
        } catch {
            throw ProfileOverrideError(yamlSource: description, underlyingError: error)
        }
        guard let mapping = document as? [String: Any] else {
            throw ProfileOverrideError(message: "The \(description) must contain a YAML mapping.")
        }
        return mapping
    }

    // This mirrors mihomo's override merge behavior before standard fields are applied.
    private static func merge(_ overlay: [String: Any], into base: inout [String: Any]) {
        for (rawKey, overlayValue) in overlay {
            let (key, mode) = mergeKey(rawKey)
            if mode == .deepMerge,
               var baseMapping = base[key] as? [String: Any],
               let overlayMapping = overlayValue as? [String: Any] {
                merge(overlayMapping, into: &baseMapping)
                base[key] = baseMapping
                continue
            }
            if (mode == .prepend || mode == .append),
               let baseItems = base[key] as? [Any],
               let overlayItems = overlayValue as? [Any] {
                base[key] = mode == .prepend ? overlayItems + baseItems : baseItems + overlayItems
                continue
            }
            base[key] = overlayValue
        }
    }

    private static func mergeKey(_ rawKey: String) -> (String, MergeMode) {
        if rawKey.hasPrefix("+") {
            return (unescapedKey(String(rawKey.dropFirst())), .prepend)
        }
        if rawKey.hasSuffix("+") {
            return (unescapedKey(String(rawKey.dropLast())), .append)
        }
        if rawKey.hasSuffix("!") {
            return (unescapedKey(String(rawKey.dropLast())), .forceReplace)
        }
        return (unescapedKey(rawKey), .deepMerge)
    }

    private static func unescapedKey(_ key: String) -> String {
        guard key.count > 2, key.hasPrefix("<"), key.hasSuffix(">") else { return key }
        return String(key.dropFirst().dropLast())
    }
}

private enum ProcessDetectionInspector {
    private static let processRuleTypes: Set<String> = [
        "PROCESS-NAME",
        "PROCESS-PATH",
        "PROCESS-NAME-REGEX",
        "PROCESS-PATH-REGEX",
        "PROCESS-NAME-WILDCARD",
        "PROCESS-PATH-WILDCARD"
    ]

    static func isEnabled(in profile: [String: Any]) -> Bool {
        if let rawMode = profile["find-process-mode"] {
            if let mode = rawMode as? String {
                switch mode.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "off":
                    return false
                case "always", "strict":
                    return true
                default:
                    break
                }
            } else if let flag = rawMode as? Bool, !flag {
                // Yams parses unquoted YAML 1.1 `off` as Bool(false).
                return false
            }
        }

        if let rules = profile["rules"] as? [Any], containsProcessRule(in: rules) {
            return true
        }
        if let subRules = profile["sub-rules"] as? [String: Any] {
            for value in subRules.values {
                if let rules = value as? [Any], containsProcessRule(in: rules) {
                    return true
                }
            }
        }
        return false
    }

    private static func containsProcessRule(in rules: [Any]) -> Bool {
        rules.contains { entry in
            guard let line = entry as? String else { return false }
            return isProcessRule(line)
        }
    }

    private static func isProcessRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let firstComma = trimmed.firstIndex(of: ",") else { return false }
        let type = trimmed[..<firstComma].trimmingCharacters(in: .whitespaces).uppercased()
        if processRuleTypes.contains(type) {
            return true
        }
        guard ["AND", "OR", "NOT"].contains(type) else { return false }
        let segments = splitTopLevel(String(trimmed[trimmed.index(after: firstComma)...]))
        guard var group = segments.first, group.hasPrefix("("), group.hasSuffix(")") else {
            return false
        }
        group = String(group.dropFirst().dropLast())
        return splitTopLevel(group).contains { member in
            var rule = member.trimmingCharacters(in: .whitespaces)
            if rule.hasPrefix("("), rule.hasSuffix(")") {
                rule = String(rule.dropFirst().dropLast())
            }
            return isProcessRule(rule)
        }
    }

    private static func splitTopLevel(_ text: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            if character == ",", depth == 0 {
                segments.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        segments.append(current)
        return segments.map { $0.trimmingCharacters(in: .whitespaces) }
    }
}

/// Rewrites geo database usage in a merged profile to MetaCubeX mrs rulesets so the
/// core never loads GeoIP/GeoSite databases. Verified against the vendored alpha core:
/// RULE-SET accepts src/no-resolve params, nameserver-policy accepts rule-set: keys,
/// and fallback-filter.geosite has no ruleset equivalent (deprecated upstream).
private enum GeoDatabaseRulesetReplacer {
    private static let rulesetBaseURL = "https://fastly.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@meta/geo"
    private static let geoDatabaseKeys: Set<String> = [
        "geodata-mode",
        "geodata-loader",
        "geo-auto-update",
        "geo-update-interval",
        "geox-url",
        "geosite-matcher"
    ]

    static func apply(to profile: inout [String: Any]) -> [String] {
        for key in geoDatabaseKeys {
            profile.removeValue(forKey: key)
        }

        var providers: [String: String] = [:]
        if let rules = profile["rules"] as? [Any] {
            profile["rules"] = rewrite(rules: rules, providers: &providers)
        }
        if let subRules = profile["sub-rules"] as? [String: Any] {
            var rewrittenSubRules = subRules
            for (name, value) in subRules {
                if let rules = value as? [Any] {
                    rewrittenSubRules[name] = rewrite(rules: rules, providers: &providers)
                }
            }
            profile["sub-rules"] = rewrittenSubRules
        }

        var warnings = rewriteDNSPolicies(in: &profile, providers: &providers)
        injectProviders(providers, into: &profile)
        if !providers.isEmpty {
            warnings.insert("Replaced \(providers.count) geo database \(providers.count == 1 ? "reference" : "references") with rulesets.", at: 0)
        }
        return warnings
    }

    private static func rewrite(rules: [Any], providers: inout [String: String]) -> [Any] {
        rules.map { rule in
            guard let line = rule as? String else { return rule }
            return rewriteRuleLine(line, providers: &providers)
        }
    }

    private static func rewriteRuleLine(_ line: String, providers: inout [String: String]) -> String {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let firstComma = trimmed.firstIndex(of: ",") else { return line }
        let type = trimmed[..<firstComma].trimmingCharacters(in: .whitespaces).uppercased()

        if ["AND", "OR", "NOT"].contains(type) {
            let segments = splitTopLevel(String(trimmed[trimmed.index(after: firstComma)...]))
            guard var group = segments.first, group.hasPrefix("("), group.hasSuffix(")") else { return line }
            group = String(group.dropFirst().dropLast())
            let members = splitTopLevel(group).map { member -> String in
                var rule = member.trimmingCharacters(in: .whitespaces)
                if rule.hasPrefix("(") && rule.hasSuffix(")") {
                    rule = String(rule.dropFirst().dropLast())
                }
                return "(\(rewriteRuleLine(rule, providers: &providers)))"
            }
            let target = segments.count > 1 ? "," + segments[1...].joined(separator: ",") : ""
            return "\(type),(\(members.joined(separator: ",")))\(target)"
        }

        let parts = trimmed
            .split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2 else { return line }
        switch type {
        case "GEOSITE":
            let name = registerProvider(category: parts[1], kind: "geosite", behavior: "domain", providers: &providers)
            return (["RULE-SET", name] + parts[2...]).joined(separator: ",")
        case "GEOIP":
            let name = registerProvider(category: parts[1], kind: "geoip", behavior: "ipcidr", providers: &providers)
            return (["RULE-SET", name] + parts[2...]).joined(separator: ",")
        case "SRC-GEOIP":
            let name = registerProvider(category: parts[1], kind: "geoip", behavior: "ipcidr", providers: &providers)
            return (["RULE-SET", name] + parts[2...] + ["src"]).joined(separator: ",")
        default:
            return line
        }
    }

    private static func splitTopLevel(_ text: String) -> [String] {
        var segments: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            if character == ",", depth == 0 {
                segments.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        segments.append(current)
        return segments.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func rewriteDNSPolicies(
        in profile: inout [String: Any],
        providers: inout [String: String]
    ) -> [String] {
        guard let dns = profile["dns"] as? [String: Any] else { return [] }
        var rewrittenDNS = dns
        for policyKey in ["nameserver-policy", "proxy-server-nameserver-policy"] {
            guard let policy = dns[policyKey] as? [String: Any] else { continue }
            var rewrittenPolicy: [String: Any] = [:]
            for (domain, servers) in policy {
                rewrittenPolicy[rewritePolicyKey(domain, providers: &providers)] = servers
            }
            rewrittenDNS[policyKey] = rewrittenPolicy
        }
        profile["dns"] = rewrittenDNS

        guard let fallbackFilter = dns["fallback-filter"] as? [String: Any],
              let geosite = fallbackFilter["geosite"] as? [Any],
              !geosite.isEmpty else {
            return []
        }
        return [
            "dns.fallback-filter.geosite cannot use rulesets and still loads the GeoSite database; migrate it to nameserver-policy rule-set entries."
        ]
    }

    private static func rewritePolicyKey(_ key: String, providers: inout [String: String]) -> String {
        guard let colonIndex = key.firstIndex(of: ":"),
              key[..<colonIndex].lowercased() == "geosite" else {
            return key
        }
        let names = key[key.index(after: colonIndex)...]
            .split(separator: ",")
            .map { registerProvider(category: String($0), kind: "geosite", behavior: "domain", providers: &providers) }
        return "rule-set:" + names.joined(separator: ",")
    }

    private static func registerProvider(
        category: String,
        kind: String,
        behavior: String,
        providers: inout [String: String]
    ) -> String {
        let name = "swihomo-\(kind)-\(category.trimmingCharacters(in: .whitespaces).lowercased())"
        providers[name] = behavior
        return name
    }

    private static func injectProviders(_ providers: [String: String], into profile: inout [String: Any]) {
        guard !providers.isEmpty else { return }
        var ruleProviders = profile["rule-providers"] as? [String: Any] ?? [:]
        for (name, behavior) in providers where ruleProviders[name] == nil {
            let kind = name.hasPrefix("swihomo-geoip-") ? "geoip" : "geosite"
            let code = String(name.dropFirst("swihomo-\(kind)-".count))
            ruleProviders[name] = [
                "type": "http",
                "behavior": behavior,
                "format": "mrs",
                "url": "\(rulesetBaseURL)/\(kind)/\(code).mrs",
                "interval": 86400
            ]
        }
        profile["rule-providers"] = ruleProviders
    }
}

private struct ProfileOverrideError: LocalizedError {
    let message: String
    let yamlSource: String?
    let yamlDiagnostic: String?

    init(message: String) {
        self.message = message
        yamlSource = nil
        yamlDiagnostic = nil
    }

    init(yamlSource: String, underlyingError: Error) {
        let diagnostic = String(describing: underlyingError)
        message = "Invalid YAML in \(yamlSource).\n\(diagnostic)"
        self.yamlSource = yamlSource
        yamlDiagnostic = diagnostic
    }

    var errorDescription: String? { message }
}

struct MenuBarTraffic: Equatable {
    var uploadSpeed: Int64 = 0
    var downloadSpeed: Int64 = 0
    var uploadTotal: Int64 = 0
    var downloadTotal: Int64 = 0
}

/// Holds only the traffic values the menu bar shows, so its label and menu
/// content do not re-render on unrelated `AppModel` changes.
@Observable
@MainActor
final class MenuBarStatus {
    private(set) var traffic = MenuBarTraffic()

    func update(traffic: MenuBarTraffic) {
        guard self.traffic != traffic else { return }
        self.traffic = traffic
    }

    func reset() {
        update(traffic: MenuBarTraffic())
    }
}
