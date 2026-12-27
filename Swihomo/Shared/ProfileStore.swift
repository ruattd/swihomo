import Foundation
import CryptoKit
import os.log
import Darwin

extension Date {
    /// Whole-second timestamp for sync-comparable modification times. CloudKit
    /// date fields keep roughly millisecond precision and the manifest's
    /// ISO8601 encoding keeps seconds, so finer values would compare unequal
    /// after a round trip and cause perpetual re-upload churn.
    static var syncComparableNow: Date {
        Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded())
    }
}

actor SharedProfileRepository {
    private let fileManager = FileManager.default
    private let logger: Logger
    private let storageRoot: URL?
    private let profilesRoot: URL?
    private let manifestFile: URL?
    private let backupManifestFile: URL?
    private let lockFile: URL?
    private var lockFileDescriptor: Int32?
    private(set) var isStorageReadOnly = false

    private var snapshot: ClientSnapshot = .empty()
    private var profileContentsByID: [UUID: String] = [:]
    private var profileFileURLs: [UUID: URL] = [:]
    private var pendingInitializationError: Error? = nil

    /// Fired synchronously after every successful manifest save, except saves
    /// originating from `applySyncedChanges` (which sets the suppress flag so
    /// remote-applied state never echoes back to the sync engine).
    private var snapshotSaveObserver: (@Sendable (ClientSnapshot) -> Void)?
    private var suppressSaveObserver = false

    func setSnapshotSaveObserver(_ observer: (@Sendable (ClientSnapshot) -> Void)?) {
        snapshotSaveObserver = observer
    }

    private struct DownloadedProfile {
        let contents: String
        let subscriptionInfo: MihomoSubscriptionInfo?
    }

    private struct StoragePaths {
        let root: URL
        let profiles: URL
        let manifest: URL
        let backupManifest: URL
        let lock: URL
    }

    private struct BootstrapResult {
        let lockFileDescriptor: Int32?
        let isStorageReadOnly: Bool
        let snapshot: ClientSnapshot
        let contentsByID: [UUID: String]
        let fileURLsByID: [UUID: URL]
        let pendingError: Error?
    }

    private struct LoadedStorage {
        let snapshot: ClientSnapshot
        let contentsByID: [UUID: String]
        let fileURLsByID: [UUID: URL]
        let rebuilt: Bool
    }

    private enum ProfileStorageError: LocalizedError {
        case readOnly
        case contentsUnavailable

        var errorDescription: String? {
            switch self {
            case .readOnly:
                "Profile storage is read-only because another Swihomo instance owns the storage lock."
            case .contentsUnavailable:
                "The profile contents are unavailable in the in-memory profile store."
            }
        }
    }

    init() {
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.swihomo.client", category: "ProfileStore")
        self.logger = logger

        if ScreenshotDemoMode.isEnabled {
            // Screenshot demo mode serves in-memory fixtures through AppModel and
            // never touches profile storage: leave storage unconfigured and
            // read-only — no directories, no lock, no disk IO.
            self.storageRoot = nil
            self.profilesRoot = nil
            self.manifestFile = nil
            self.backupManifestFile = nil
            self.lockFile = nil
            self.lockFileDescriptor = nil
            self.isStorageReadOnly = true
            return
        }

        guard let applicationSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else {
            self.storageRoot = nil
            self.profilesRoot = nil
            self.manifestFile = nil
            self.backupManifestFile = nil
            self.lockFile = nil
            self.lockFileDescriptor = nil
            self.pendingInitializationError = ClientError.storageUnavailable
            return
        }

        let root = applicationSupport.appendingPathComponent("Swihomo", isDirectory: true)
        let profiles = root.appendingPathComponent("Profiles", isDirectory: true)
        let paths = StoragePaths(
            root: root,
            profiles: profiles,
            manifest: root.appendingPathComponent("profiles.json"),
            backupManifest: root.appendingPathComponent("profiles.json.bak"),
            lock: root.appendingPathComponent("profiles.lock")
        )
        self.storageRoot = paths.root
        self.profilesRoot = paths.profiles
        self.manifestFile = paths.manifest
        self.backupManifestFile = paths.backupManifest
        self.lockFile = paths.lock

        let bootstrap = Self.bootstrapStorage(paths: paths, logger: logger)
        self.lockFileDescriptor = bootstrap.lockFileDescriptor
        self.isStorageReadOnly = bootstrap.isStorageReadOnly
        self.snapshot = bootstrap.snapshot
        self.profileContentsByID = bootstrap.contentsByID
        self.profileFileURLs = bootstrap.fileURLsByID
        self.pendingInitializationError = bootstrap.pendingError
    }

    deinit {
        if let lockFileDescriptor {
            // Closing the descriptor releases the exclusive lock acquired via O_EXLOCK.
            _ = Darwin.close(lockFileDescriptor)
        }
    }

    func loadSnapshot() throws -> ClientSnapshot {
        try throwPendingInitializationErrorIfNeeded()
        return snapshot
    }

    func createLocalProfile(name: String, contents: String) throws -> ClientSnapshot {
        try createProfile(name: name, source: .local, remoteURL: nil, contents: contents)
    }

    func createRemoteProfile(
        name: String,
        remoteURL: URL,
        customUserAgent: String?
    ) async throws -> ClientSnapshot {
        try ensureWritable()
        let downloadedProfile = try await downloadProfile(at: remoteURL, customUserAgent: customUserAgent)
        return try createProfile(
            name: name,
            source: .remote,
            remoteURL: remoteURL,
            customUserAgent: customUserAgent,
            contents: downloadedProfile.contents,
            subscriptionInfo: downloadedProfile.subscriptionInfo
        )
    }

    func refreshProfile(_ id: UUID) async throws -> ClientSnapshot {
        try ensureWritable()
        guard let profile = snapshot.profiles.first(where: { $0.id == id }),
              let remoteURL = profile.remoteURL else {
            throw ClientError.missingProfile
        }

        let downloadedProfile = try await downloadProfile(
            at: remoteURL,
            customUserAgent: profile.customUserAgent
        )
        guard let index = snapshot.profiles.firstIndex(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }

        let now = Date.syncComparableNow
        profileContentsByID[id] = downloadedProfile.contents
        snapshot.profiles[index].updatedAt = now
        snapshot.profiles[index].lastFetchedAt = now
        snapshot.profiles[index].subscriptionInfo = downloadedProfile.subscriptionInfo
        try writeProfileContents(downloadedProfile.contents, for: id)
        try save(snapshot)
        return snapshot
    }

    func updateRemoteProfile(
        _ id: UUID,
        name: String,
        remoteURL: URL,
        customUserAgent: String?
    ) throws -> ClientSnapshot {
        try ensureWritable()
        guard let index = snapshot.profiles.firstIndex(where: { $0.id == id }),
              snapshot.profiles[index].source == .remote else {
            throw ClientError.missingProfile
        }

        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedUserAgent = customUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines)
        snapshot.profiles[index].name = trimmedName.isEmpty ? remoteURL.host ?? "Online Profile" : trimmedName
        snapshot.profiles[index].remoteURL = remoteURL
        snapshot.profiles[index].customUserAgent = trimmedUserAgent?.isEmpty == false ? trimmedUserAgent : nil
        snapshot.profiles[index].updatedAt = .syncComparableNow
        try save(snapshot)
        return snapshot
    }

    func profileContents(for id: UUID) throws -> String {
        try throwPendingInitializationErrorIfNeeded()
        guard snapshot.profiles.contains(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }
        guard let contents = profileContentsByID[id] else {
            throw ProfileStorageError.contentsUnavailable
        }
        return contents
    }

    func updateProfileContents(_ contents: String, for id: UUID) throws -> ClientSnapshot {
        try ensureWritable()
        guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientError.invalidProfile
        }

        guard let index = snapshot.profiles.firstIndex(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }
        profileContentsByID[id] = contents
        snapshot.profiles[index].updatedAt = .syncComparableNow
        try writeProfileContents(contents, for: id)
        try save(snapshot)
        return snapshot
    }

    func setCustomOverridesEnabled(_ isEnabled: Bool, for id: UUID) throws -> ClientSnapshot {
        try ensureWritable()
        guard let index = snapshot.profiles.firstIndex(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }
        snapshot.profiles[index].customOverridesEnabled = isEnabled
        // Bump the modification time: sync diffing and last-writer-wins are
        // driven by updatedAt, and override toggles change no other field.
        snapshot.profiles[index].updatedAt = .syncComparableNow
        try save(snapshot)
        return snapshot
    }

    func setCustomOverrideYAML(_ contents: String, for id: UUID) throws -> ClientSnapshot {
        try ensureWritable()
        guard let index = snapshot.profiles.firstIndex(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }
        snapshot.profiles[index].customOverrideYAML = contents
        snapshot.profiles[index].updatedAt = .syncComparableNow
        try save(snapshot)
        return snapshot
    }

    /// What applySyncedChanges actually committed, so the sync engine can
    /// fold exactly this into its merge base. Anything skipped (stale remote
    /// versions, raced deletions) or failed stays out of the base and is
    /// retried on the next cycle.
    struct SyncApplyResult {
        var appliedUpsertIDs: Set<UUID> = []
        var appliedDeletionIDs: Set<UUID> = []
        var overridesApplied = false
    }

    /// Applies changes pulled from iCloud. Last-writer-wins is re-validated
    /// here, inside the actor, so a local mutation racing the apply cannot be
    /// clobbered by older remote state: upserts lose to a newer local
    /// `updatedAt`, and a deletion loses when the local profile was edited
    /// after the base version the deletion was decided against. The work is
    /// staged on a copy and committed only after the manifest save lands, so
    /// a throw leaves actor state and disk consistent — files this call
    /// created are removed, and the removed profiles' files are deleted only
    /// on success. The manifest save suppresses the save observer to avoid
    /// echoing back to the sync engine.
    @discardableResult
    func applySyncedChanges(
        upserts: [(profile: Profile, contents: String)],
        deletions: [(id: UUID, baseUpdatedAt: Date?)],
        overrides: (value: ProxyOverrides, updatedAt: Date)?,
        order: [UUID]?
    ) throws -> SyncApplyResult {
        try ensureWritable()
        var result = SyncApplyResult()
        var working = snapshot
        var workingContents = profileContentsByID
        var workingURLs = profileFileURLs
        var removedFiles: [URL] = []
        // Upsert contents are staged in temp files and renamed over the
        // finals only after the manifest save lands, so a throw never leaves
        // a YAML file ahead of the manifest.
        var stagedFiles: [(temporary: URL, final: URL)] = []

        do {
            for deletion in deletions {
                guard let index = working.profiles.firstIndex(where: { $0.id == deletion.id }) else { continue }
                if let baseUpdatedAt = deletion.baseUpdatedAt,
                   working.profiles[index].updatedAt > baseUpdatedAt {
                    continue
                }
                let id = deletion.id
                working.profiles.removeAll { $0.id == id }
                if working.activeProfileID == id {
                    working.activeProfileID = nil
                }
                workingContents.removeValue(forKey: id)
                if let url = workingURLs.removeValue(forKey: id) {
                    removedFiles.append(url)
                }
                result.appliedDeletionIDs.insert(id)
            }

            for upsert in upserts {
                let id = upsert.profile.id
                if let index = working.profiles.firstIndex(where: { $0.id == id }) {
                    guard upsert.profile.updatedAt >= working.profiles[index].updatedAt else { continue }
                    working.profiles[index] = upsert.profile
                } else {
                    working.profiles.append(upsert.profile)
                    workingURLs[id] = try canonicalConfigurationURL(for: id)
                }
                guard let url = workingURLs[id] else { throw ClientError.storageUnavailable }
                let temporary = url.deletingLastPathComponent().appendingPathComponent(
                    ".\(url.lastPathComponent).\(UUID().uuidString).tmp"
                )
                try ensureDirectory(url.deletingLastPathComponent())
                try upsert.contents.write(to: temporary, atomically: true, encoding: .utf8)
                try setPermissions(temporary, to: 0o600)
                stagedFiles.append((temporary, url))
                workingContents[id] = upsert.contents
                result.appliedUpsertIDs.insert(id)
            }

            if let overrides, overrides.updatedAt > working.overridesUpdatedAt {
                working.overrides = overrides.value
                working.overridesUpdatedAt = overrides.updatedAt
                result.overridesApplied = true
            }

            var orderApplied = false
            if let order {
                // Remote order wins for the IDs it names; local-only
                // profiles keep their relative order after it. Unknown
                // remote IDs are skipped, so nothing is ever dropped.
                let byID = Dictionary(uniqueKeysWithValues: working.profiles.map { ($0.id, $0) })
                // The record is untrusted input: drop repeated IDs so a
                // malformed order can never persist duplicated profiles
                // (which would crash every later dictionary build).
                var seen = Set<UUID>()
                var reordered: [Profile] = []
                for id in order where seen.insert(id).inserted {
                    if let profile = byID[id] { reordered.append(profile) }
                }
                let included = Set(reordered.map(\.id))
                reordered += working.profiles.filter { !included.contains($0.id) }
                orderApplied = reordered.map(\.id) != working.profiles.map(\.id)
                working.profiles = reordered
            }

            let changed = !result.appliedUpsertIDs.isEmpty
                || !result.appliedDeletionIDs.isEmpty
                || result.overridesApplied
                || orderApplied
            if changed {
                suppressSaveObserver = true
                // save() consumes the flag on success; the defer covers the
                // throw path so the next user save still notifies the engine.
                defer { suppressSaveObserver = false }
                try save(working)
            }
        } catch {
            for staged in stagedFiles {
                try? fileManager.removeItem(at: staged.temporary)
            }
            throw error
        }

        snapshot = working
        profileContentsByID = workingContents
        profileFileURLs = workingURLs
        for url in removedFiles {
            try? fileManager.removeItem(at: url)
        }
        for staged in stagedFiles {
            try? fileManager.removeItem(at: staged.final)
            try? fileManager.moveItem(at: staged.temporary, to: staged.final)
        }
        return result
    }

    func deleteProfile(_ id: UUID) throws -> ClientSnapshot {
        try ensureWritable()
        let configuration = try configurationURL(for: id)
        snapshot.profiles.removeAll { $0.id == id }
        if snapshot.activeProfileID == id {
            snapshot.activeProfileID = nil
        }
        profileContentsByID.removeValue(forKey: id)
        profileFileURLs.removeValue(forKey: id)
        try? fileManager.removeItem(at: configuration)
        try save(snapshot)
        return snapshot
    }

    /// Moves a profile to an absolute position in the list (0 = top).
    /// Saving triggers the snapshot observer, so the new order syncs.
    func moveProfile(_ id: UUID, to newIndex: Int) throws -> ClientSnapshot {
        try ensureWritable()
        guard let from = snapshot.profiles.firstIndex(where: { $0.id == id }),
              !snapshot.profiles.isEmpty else { return snapshot }
        let bounded = max(0, min(newIndex, snapshot.profiles.count - 1))
        guard from != bounded else { return snapshot }
        snapshot.profiles.insert(snapshot.profiles.remove(at: from), at: bounded)
        try save(snapshot)
        return snapshot
    }

    func activateProfile(_ id: UUID) throws -> ClientSnapshot {
        try ensureWritable()
        guard snapshot.profiles.contains(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }
        snapshot.activeProfileID = id
        try save(snapshot)
        return snapshot
    }

    func saveOverrides(_ overrides: ProxyOverrides) throws -> ClientSnapshot {
        try ensureWritable()
        snapshot.overrides = overrides
        snapshot.overridesUpdatedAt = .syncComparableNow
        try save(snapshot)
        return snapshot
    }

    func runtimeConfiguration(for id: UUID) throws -> (profile: Profile, contents: String, overrides: ProxyOverrides) {
        try throwPendingInitializationErrorIfNeeded()
        guard let profile = snapshot.profiles.first(where: { $0.id == id }) else {
            throw ClientError.missingProfile
        }
        guard let contents = profileContentsByID[id] else {
            throw ProfileStorageError.contentsUnavailable
        }
        return (profile, contents, snapshot.overrides)
    }
    /// Deterministic remote-profile identity (SHA-256, UUIDv5-shaped): the
    /// same name + subscription URL imported on two devices yields the
    /// same UUID, so iCloud sync merges them as one profile. Never used
    /// for local files, whose same-named content may differ per device.
    private static func deterministicProfileID(name: String, remoteURL: URL?) -> UUID {
        var key = "swihomo-profile-v1\n\(name)"
        if let remoteURL { key += "\n\(remoteURL.absoluteString)" }
        let digest = SHA256.hash(data: Data(key.utf8))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }

    private func createProfile(
        name: String,
        source: ProfileSource,
        remoteURL: URL?,
        customUserAgent: String? = nil,
        contents: String,
        subscriptionInfo: MihomoSubscriptionInfo? = nil
    ) throws -> ClientSnapshot {
        try ensureWritable()
        guard !contents.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ClientError.invalidProfile
        }

        let now = Date.syncComparableNow
        let resolvedName = name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Profile" : name
        // Deterministic identity for REMOTE subscriptions only: the same
        // name + URL imported on two devices produces the same UUID, so
        // sync merges them as one profile instead of creating duplicates.
        // Derived only at creation — renames never change identity. An
        // intentional second copy falls back to a random UUID.
        // Local files keep random IDs: two devices can hold different
        // content under the same name (e.g. "Untitled Profile"), and
        // merging those by name would silently overwrite user-authored
        // YAML via last-writer-wins.
        var id = source == .remote
            ? Self.deterministicProfileID(name: resolvedName, remoteURL: remoteURL)
            : UUID()
        if snapshot.profiles.contains(where: { $0.id == id }) {
            id = UUID()
        }
        let profile = Profile(
            id: id,
            name: resolvedName,
            source: source,
            remoteURL: remoteURL,
            customUserAgent: customUserAgent,
            createdAt: now,
            updatedAt: now,
            lastFetchedAt: source == .remote ? now : nil,
            subscriptionInfo: subscriptionInfo
        )
        profileContentsByID[profile.id] = contents
        profileFileURLs[profile.id] = try canonicalConfigurationURL(for: profile.id)
        snapshot.profiles.append(profile)
        try writeProfileContents(contents, for: profile.id)
        try save(snapshot)
        return snapshot
    }

    private func downloadProfile(at url: URL, customUserAgent: String? = nil) async throws -> DownloadedProfile {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        let userAgent = customUserAgent?.trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue(userAgent?.isEmpty == false ? userAgent : MihomoCoreVersion.userAgent, forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let response = response as? HTTPURLResponse,
           !(200..<300).contains(response.statusCode) {
            throw ClientError.httpFailure(response.statusCode)
        }
        let contents = try SubscriptionProfileConverter.yaml(from: data)
        let subscriptionInfo = (response as? HTTPURLResponse).flatMap {
            MihomoSubscriptionInfo(subscriptionUserInfo: $0.value(forHTTPHeaderField: "subscription-userinfo"))
        }
        return DownloadedProfile(contents: contents, subscriptionInfo: subscriptionInfo)
    }

    private func ensureWritable() throws {
        try throwPendingInitializationErrorIfNeeded()
        guard !isStorageReadOnly else {
            throw ProfileStorageError.readOnly
        }
    }

    private func throwPendingInitializationErrorIfNeeded() throws {
        // Sticky on purpose: a one-shot error would let a later load proceed
        // on the empty fallback snapshot, and profile sync would then treat
        // every cloud copy as remotely deleted.
        if let error = pendingInitializationError { throw error }
    }

    private static func bootstrapStorage(
        paths: StoragePaths,
        fileManager: FileManager = .default,
        logger: Logger
    ) -> BootstrapResult {
        var descriptor: Int32?
        var isReadOnly = false
        var snapshot = ClientSnapshot.empty()
        var contentsByID: [UUID: String] = [:]
        var fileURLsByID: [UUID: URL] = [:]
        var pendingError: Error?

        do {
            try ensureDirectory(paths.root, fileManager: fileManager)
            try ensureDirectory(paths.profiles, fileManager: fileManager)
            let lock = acquireStorageLock(at: paths.lock, logger: logger)
            descriptor = lock.descriptor
            isReadOnly = lock.isReadOnly
            if !isReadOnly {
                try repairStoragePermissions(paths: paths, fileManager: fileManager)
            }
            let loaded = try loadStorage(
                paths: paths,
                isReadOnly: isReadOnly,
                fileManager: fileManager,
                logger: logger
            )
            snapshot = loaded.snapshot
            contentsByID = loaded.contentsByID
            fileURLsByID = loaded.fileURLsByID
            if loaded.rebuilt, !isReadOnly {
                try writeManifest(loaded.snapshot, paths: paths, fileManager: fileManager)
            }
        } catch {
            pendingError = error
        }

        return BootstrapResult(
            lockFileDescriptor: descriptor,
            isStorageReadOnly: isReadOnly,
            snapshot: snapshot,
            contentsByID: contentsByID,
            fileURLsByID: fileURLsByID,
            pendingError: pendingError
        )
    }

    private static func acquireStorageLock(at lockFile: URL, logger: Logger) -> (descriptor: Int32?, isReadOnly: Bool) {
        // O_EXLOCK | O_NONBLOCK atomically acquires a non-blocking exclusive
        // flock(2) lock at open time; closing the descriptor releases it.
        let descriptor = lockFile.path.withCString { path in
            Darwin.open(path, O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK, mode_t(0o600))
        }
        guard descriptor >= 0 else {
            let openError = errno
            if openError == EAGAIN {
                logger.error("profiles.lock is held by another instance; profile storage is read-only.")
            } else {
                logger.error("Unable to open profiles.lock (errno \(openError)); profile storage is read-only.")
            }
            return (nil, true)
        }
        _ = Darwin.chmod(lockFile.path, mode_t(0o600))
        return (descriptor, false)
    }

    private static func loadStorage(
        paths: StoragePaths,
        isReadOnly: Bool,
        fileManager: FileManager = .default,
        logger: Logger
    ) throws -> LoadedStorage {
        let primaryExists = fileManager.fileExists(atPath: paths.manifest.path)
        let backupExists = fileManager.fileExists(atPath: paths.backupManifest.path)

        if primaryExists, let snapshot = try? decodeManifest(at: paths.manifest) {
            return try loadProfileContents(for: snapshot, profilesRoot: paths.profiles, rebuilt: false)
        }
        if backupExists, let snapshot = try? decodeManifest(at: paths.backupManifest) {
            return try loadProfileContents(for: snapshot, profilesRoot: paths.profiles, rebuilt: false)
        }

        if primaryExists || backupExists {
            if !isReadOnly {
                if primaryExists {
                    archiveCorruptManifest(
                        at: paths.manifest,
                        isBackup: false,
                        primaryExists: primaryExists,
                        fileManager: fileManager,
                        logger: logger
                    )
                }
                if backupExists {
                    archiveCorruptManifest(
                        at: paths.backupManifest,
                        isBackup: true,
                        primaryExists: primaryExists,
                        fileManager: fileManager,
                        logger: logger
                    )
                }
            }
            logger.warning("Both profile manifests were undecodable; rebuilding metadata from local YAML files.")
        }

        let rebuilt = try rebuildManifestFromProfiles(profilesRoot: paths.profiles, fileManager: fileManager)
        return LoadedStorage(
            snapshot: rebuilt.snapshot,
            contentsByID: rebuilt.contentsByID,
            fileURLsByID: rebuilt.fileURLsByID,
            rebuilt: primaryExists || backupExists || !rebuilt.snapshot.profiles.isEmpty
        )
    }

    private static func decodeManifest(at url: URL) throws -> ClientSnapshot {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ClientSnapshot.self, from: data)
    }

    private static func loadProfileContents(
        for snapshot: ClientSnapshot,
        profilesRoot: URL,
        rebuilt: Bool
    ) throws -> LoadedStorage {
        var contentsByID: [UUID: String] = [:]
        var fileURLsByID: [UUID: URL] = [:]
        for profile in snapshot.profiles {
            let url = profilesRoot.appendingPathComponent("\(profile.id.uuidString).yaml")
            contentsByID[profile.id] = try String(contentsOf: url, encoding: .utf8)
            fileURLsByID[profile.id] = url
        }
        return LoadedStorage(
            snapshot: snapshot,
            contentsByID: contentsByID,
            fileURLsByID: fileURLsByID,
            rebuilt: rebuilt
        )
    }

    private static func rebuildManifestFromProfiles(
        profilesRoot: URL,
        fileManager: FileManager = .default
    ) throws -> LoadedStorage {
        let files = try fileManager.contentsOfDirectory(
            at: profilesRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.lowercased() == "yaml" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

        var profiles: [Profile] = []
        var contentsByID: [UUID: String] = [:]
        var fileURLsByID: [UUID: URL] = [:]
        // Rebuilt metadata is degraded (name falls back to the file stem,
        // subscription info is lost), so the timestamps must lose every
        // last-writer-wins comparison: remote copies then repair the local
        // manifest through sync instead of the rebuild spreading to peers.
        let stale = Date.distantPast
        for file in files {
            let contents = try String(contentsOf: file, encoding: .utf8)
            let stem = file.deletingPathExtension().lastPathComponent
            let id = UUID(uuidString: stem) ?? UUID()
            let profile = Profile(
                id: id,
                name: stem,
                source: .local,
                remoteURL: nil,
                customUserAgent: nil,
                createdAt: stale,
                updatedAt: stale,
                lastFetchedAt: nil,
                subscriptionInfo: nil
            )
            profiles.append(profile)
            contentsByID[id] = contents
            fileURLsByID[id] = file
        }

        // Remote URLs and override metadata are unrecoverable here because the YAML filenames carry only local content.
        let snapshot = ClientSnapshot(
            schemaVersion: 1,
            profiles: profiles,
            activeProfileID: profiles.first?.id,
            overrides: .default()
        )
        return LoadedStorage(
            snapshot: snapshot,
            contentsByID: contentsByID,
            fileURLsByID: fileURLsByID,
            rebuilt: true
        )
    }

    private static func archiveCorruptManifest(
        at url: URL,
        isBackup: Bool,
        primaryExists: Bool,
        fileManager: FileManager = .default,
        logger: Logger
    ) {
        let timestamp = Int(Date.now.timeIntervalSince1970 * 1_000)
        let suffix = isBackup && primaryExists ? "-backup" : ""
        var destination = url.deletingLastPathComponent()
            .appendingPathComponent("profiles.corrupt-\(timestamp)\(suffix).json")
        while fileManager.fileExists(atPath: destination.path) {
            destination = url.deletingLastPathComponent()
                .appendingPathComponent("profiles.corrupt-\(timestamp)-\(UUID().uuidString)\(suffix).json")
        }
        do {
            try fileManager.moveItem(at: url, to: destination)
        } catch {
            logger.error("Unable to preserve corrupt profile manifest at \(url.lastPathComponent, privacy: .public).")
        }
    }

    private static func repairStoragePermissions(
        paths: StoragePaths,
        fileManager: FileManager = .default
    ) throws {
        try setPermissions(paths.root, to: 0o700, fileManager: fileManager)
        try setPermissions(paths.profiles, to: 0o700, fileManager: fileManager)
        let files = try fileManager.contentsOfDirectory(
            at: paths.profiles,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        for file in files where file.pathExtension.lowercased() == "yaml" {
            try setPermissions(file, to: 0o600, fileManager: fileManager)
        }
        if fileManager.fileExists(atPath: paths.manifest.path) {
            try setPermissions(paths.manifest, to: 0o600, fileManager: fileManager)
        }
        if fileManager.fileExists(atPath: paths.backupManifest.path) {
            try setPermissions(paths.backupManifest, to: 0o600, fileManager: fileManager)
        }
    }

    private static func ensureDirectory(_ url: URL, fileManager: FileManager = .default) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try setPermissions(url, to: 0o700, fileManager: fileManager)
    }

    private static func setPermissions(_ url: URL, to permissions: Int, fileManager: FileManager = .default) throws {
        try fileManager.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    private static func writeManifest(
        _ snapshot: ClientSnapshot,
        paths: StoragePaths,
        fileManager: FileManager = .default
    ) throws {
        try ensureDirectory(paths.root, fileManager: fileManager)
        try ensureDirectory(paths.profiles, fileManager: fileManager)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try atomicWrite(data, to: paths.manifest, fileManager: fileManager)
        try atomicWrite(data, to: paths.backupManifest, fileManager: fileManager)
    }

    private static func atomicWrite(
        _ data: Data,
        to destination: URL,
        fileManager: FileManager = .default
    ) throws {
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(
            ".\(destination.lastPathComponent).\(UUID().uuidString).tmp"
        )
        defer { try? fileManager.removeItem(at: temporary) }
        try data.write(to: temporary)
        guard Darwin.chmod(temporary.path, mode_t(0o600)) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: temporary.path])
        }
        guard Darwin.rename(temporary.path, destination.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSFilePathErrorKey: destination.path])
        }
    }

    private func ensureDirectory(_ url: URL) throws {
        try Self.ensureDirectory(url, fileManager: fileManager)
    }

    private func setPermissions(_ url: URL, to permissions: Int) throws {
        try Self.setPermissions(url, to: permissions, fileManager: fileManager)
    }

    private func manifestURL() throws -> URL {
        guard let manifestFile else { throw ClientError.storageUnavailable }
        return manifestFile
    }

    private func backupManifestURL() throws -> URL {
        guard let backupManifestFile else { throw ClientError.storageUnavailable }
        return backupManifestFile
    }

    private func configurationURL(for id: UUID) throws -> URL {
        if let url = profileFileURLs[id] {
            return url
        }
        return try canonicalConfigurationURL(for: id)
    }

    private func canonicalConfigurationURL(for id: UUID) throws -> URL {
        guard let profilesRoot else { throw ClientError.storageUnavailable }
        return profilesRoot.appendingPathComponent("\(id.uuidString).yaml")
    }

    private func writeProfileContents(_ contents: String, for id: UUID) throws {
        let directory = try profilesDirectory()
        try ensureDirectory(directory)
        let url = try configurationURL(for: id)
        try contents.write(to: url, atomically: true, encoding: .utf8)
        try setPermissions(url, to: 0o600)
    }

    private func save(_ snapshot: ClientSnapshot) throws {
        let root = try storageDirectory()
        let paths = StoragePaths(
            root: root,
            profiles: try profilesDirectory(),
            manifest: try manifestURL(),
            backupManifest: try backupManifestURL(),
            lock: lockFile ?? root.appendingPathComponent("profiles.lock")
        )
        try Self.writeManifest(snapshot, paths: paths, fileManager: fileManager)

        if suppressSaveObserver {
            suppressSaveObserver = false
        } else {
            snapshotSaveObserver?(snapshot)
        }
    }

    private func storageDirectory() throws -> URL {
        guard let storageRoot else { throw ClientError.storageUnavailable }
        return storageRoot
    }

    private func profilesDirectory() throws -> URL {
        guard let profilesRoot else { throw ClientError.storageUnavailable }
        return profilesRoot
    }
}

private enum SubscriptionProfileConverter {
    static func yaml(from data: Data) throws -> String {
        guard let contents = String(data: data, encoding: .utf8) else {
            throw ClientError.invalidSubscriptionResponse
        }
        return try yaml(from: contents, allowsBase64: true)
    }

    private static func yaml(from rawContents: String, allowsBase64: Bool) throws -> String {
        let contents = rawContents
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !contents.isEmpty else {
            throw ClientError.invalidSubscriptionResponse
        }

        if let jsonYAML = yamlFromJSON(contents) {
            return jsonYAML
        }
        if isYAMLConfiguration(contents) {
            return contents
        }
        if let proxyYAML = try yamlFromProxyLinks(contents) {
            return proxyYAML
        }
        if allowsBase64, let decodedContents = decodedBase64Contents(from: contents) {
            return try yaml(from: decodedContents, allowsBase64: false)
        }
        throw ClientError.invalidSubscriptionResponse
    }

    private static func yamlFromJSON(_ contents: String) -> String? {
        guard let data = contents.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              object is [String: Any] || object is [Any] else {
            return nil
        }

        let profile: Any = if let proxies = object as? [Any] {
            proxySubscriptionProfile(with: proxies)
        } else {
            object
        }
        return yamlDocument(from: profile)
    }

    private static func isYAMLConfiguration(_ contents: String) -> Bool {
        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.hasPrefix("#"), !line.hasPrefix("---"),
                  let separator = line.firstIndex(of: ":") else {
                continue
            }

            let key = line[..<separator].trimmingCharacters(in: .whitespaces)
            let remainder = line[line.index(after: separator)...]
            guard remainder.isEmpty || remainder.first?.isWhitespace == true || remainder.first == "[" || remainder.first == "{" else {
                continue
            }
            if key.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    private static func yamlFromProxyLinks(_ contents: String) throws -> String? {
        let links = contents
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        guard !links.isEmpty, links.allSatisfy({ $0.contains("://") }) else {
            return nil
        }

        var usedNames: [String: Int] = [:]
        let proxies = try links.enumerated().map { index, link in
            var proxy = try proxy(from: String(link), fallbackName: "Proxy \(index + 1)")
            let name = (proxy["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = name?.isEmpty == false ? name! : "Proxy \(index + 1)"
            let duplicateCount = usedNames[baseName, default: 0]
            usedNames[baseName] = duplicateCount + 1
            proxy["name"] = duplicateCount == 0 ? baseName : "\(baseName) \(duplicateCount + 1)"
            return proxy
        }
        return yamlDocument(from: proxySubscriptionProfile(with: proxies))
    }

    private static func proxySubscriptionProfile(with proxies: [Any]) -> [String: Any] {
        let proxyNames = proxies.compactMap { ($0 as? [String: Any])?["name"] as? String }
        return [
            "proxies": proxies,
            "proxy-groups": [[
                "name": "Proxy",
                "type": "select",
                "proxies": proxyNames + ["DIRECT"]
            ]],
            "rules": ["MATCH,Proxy"]
        ]
    }

    private static func proxy(from link: String, fallbackName: String) throws -> [String: Any] {
        guard let scheme = URLComponents(string: link)?.scheme?.lowercased() else {
            throw ClientError.invalidSubscriptionResponse
        }

        switch scheme {
        case "vmess":
            return try vmessProxy(from: link, fallbackName: fallbackName)
        case "ss":
            return try shadowsocksProxy(from: link, fallbackName: fallbackName)
        case "ssr":
            return try shadowsocksRProxy(from: link, fallbackName: fallbackName)
        case "vless", "trojan", "hysteria", "hysteria2", "hy2", "tuic", "socks", "socks5", "http", "https":
            return try URLProxy(link: link, scheme: scheme, fallbackName: fallbackName).make()
        default:
            throw ClientError.invalidSubscriptionResponse
        }
    }

    private static func vmessProxy(from link: String, fallbackName: String) throws -> [String: Any] {
        let payload = String(link.dropFirst("vmess://".count).split(separator: "#", maxSplits: 1)[0])
        guard let decoded = decodedBase64Contents(from: payload),
              let data = decoded.data(using: .utf8),
              let values = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let server = stringValue(values["add"]),
              let port = portValue(values["port"]),
              let uuid = stringValue(values["id"]) else {
            throw ClientError.invalidSubscriptionResponse
        }

        var proxy: [String: Any] = [
            "name": stringValue(values["ps"]) ?? fallbackName,
            "type": "vmess",
            "server": server,
            "port": port,
            "uuid": uuid,
            "alterId": intValue(values["aid"]) ?? 0,
            "cipher": stringValue(values["scy"]) ?? "auto"
        ]
        let network = stringValue(values["net"]) ?? "tcp"
        proxy["network"] = network
        if isEnabled(values["tls"]) { proxy["tls"] = true }
        copyString("servername", from: values["sni"], into: &proxy)
        copyString("client-fingerprint", from: values["fp"], into: &proxy)
        if isEnabled(values["allowInsecure"]) { proxy["skip-cert-verify"] = true }
        if let alpn = stringList(values["alpn"]) { proxy["alpn"] = alpn }

        let host = stringValue(values["host"])
        let path = stringValue(values["path"])
        switch network {
        case "ws":
            var options: [String: Any] = [:]
            if let path { options["path"] = path }
            if let host, !host.isEmpty { options["headers"] = ["Host": host] }
            if !options.isEmpty { proxy["ws-opts"] = options }
        case "grpc":
            if let path, !path.isEmpty { proxy["grpc-opts"] = ["grpc-service-name": path] }
        case "h2":
            var options: [String: Any] = [:]
            if let host, !host.isEmpty { options["host"] = host.split(separator: ",").map(String.init) }
            if let path, !path.isEmpty { options["path"] = path }
            if !options.isEmpty { proxy["h2-opts"] = options }
        default:
            break
        }
        return proxy
    }

    private static func shadowsocksProxy(from link: String, fallbackName: String) throws -> [String: Any] {
        let body = String(link.dropFirst("ss://".count))
        let (withoutFragment, name) = splitURLPart(body, separator: "#")
        let (authority, query) = splitURLPart(withoutFragment, separator: "?")
        let credentialsAndHost: String
        if authority.contains("@") {
            credentialsAndHost = authority
        } else if let decoded = decodedBase64Contents(from: authority) {
            credentialsAndHost = decoded
        } else {
            throw ClientError.invalidSubscriptionResponse
        }

        let parts = credentialsAndHost.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { throw ClientError.invalidSubscriptionResponse }
        let encodedCredentials = String(parts[0])
        let credentials = encodedCredentials.contains(":")
            ? decodeURLPart(encodedCredentials)
            : decodedBase64Contents(from: encodedCredentials) ?? decodeURLPart(encodedCredentials)
        let credentialParts = credentials.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard credentialParts.count == 2,
              let endpoint = URLComponents(string: "ss://\(parts[1])"),
              let server = endpoint.host,
              let port = endpoint.port else {
            throw ClientError.invalidSubscriptionResponse
        }

        var proxy: [String: Any] = [
            "name": name ?? fallbackName,
            "type": "ss",
            "server": server,
            "port": port,
            "cipher": decodeURLPart(String(credentialParts[0])),
            "password": decodeURLPart(String(credentialParts[1]))
        ]
        if let plugin = queryValues(query ?? "")["plugin"], !plugin.isEmpty {
            let options = plugin.split(separator: ";", omittingEmptySubsequences: true)
            proxy["plugin"] = String(options[0])
            let pluginOptions = options.dropFirst().reduce(into: [String: String]()) { result, value in
                let pair = value.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                result[String(pair[0])] = pair.count == 2 ? String(pair[1]) : "true"
            }
            if !pluginOptions.isEmpty { proxy["plugin-opts"] = pluginOptions }
        }
        return proxy
    }

    private static func shadowsocksRProxy(from link: String, fallbackName: String) throws -> [String: Any] {
        let payload = String(link.dropFirst("ssr://".count))
        guard let decoded = decodedBase64Contents(from: payload) else {
            throw ClientError.invalidSubscriptionResponse
        }
        let parts = decoded.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false)
        let values = parts[0].split(separator: ":", omittingEmptySubsequences: false)
        guard values.count >= 6, let port = Int(values[1]) else {
            throw ClientError.invalidSubscriptionResponse
        }
        let query = parts.count == 2 ? queryValues(String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "?"))) : [:]
        var proxy: [String: Any] = [
            "name": decodedBase64Contents(from: query["remarks"] ?? "") ?? fallbackName,
            "type": "ssr",
            "server": String(values[0]),
            "port": port,
            "protocol": String(values[2]),
            "cipher": String(values[3]),
            "obfs": String(values[4]),
            "password": decodedBase64Contents(from: String(values[5])) ?? String(values[5])
        ]
        for (queryKey, yamlKey) in [("obfsparam", "obfs-param"), ("protoparam", "protocol-param")] {
            if let value = query[queryKey], let decodedValue = decodedBase64Contents(from: value) {
                proxy[yamlKey] = decodedValue
            }
        }
        return proxy
    }

    private static func decodedBase64Contents(from value: String) -> String? {
        let compact = value.components(separatedBy: .whitespacesAndNewlines).joined()
        guard compact.count >= 4,
              compact.unicodeScalars.allSatisfy({
                  CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=_-").contains($0)
              }) else {
            return nil
        }
        let unpadded = compact.replacingOccurrences(of: "=", with: "")
        guard !unpadded.isEmpty, unpadded.count % 4 != 1 else { return nil }
        let normalized = unpadded
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
            + String(repeating: "=", count: (4 - unpadded.count % 4) % 4)
        guard let data = Data(base64Encoded: normalized),
              let decoded = String(data: data, encoding: .utf8),
              !decoded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return decoded
    }

    private static func yamlDocument(from object: Any) -> String {
        yamlLines(for: object, indentation: 0).joined(separator: "\n")
    }

    private static func yamlLines(for value: Any, indentation: Int) -> [String] {
        if let inline = yamlInlineValue(for: value) {
            return [String(repeating: " ", count: indentation) + inline]
        }
        if let dictionary = value as? [String: Any] {
            return dictionary.keys.sorted().flatMap { key in
                let item = dictionary[key]!
                let prefix = String(repeating: " ", count: indentation) + yamlKey(key) + ":"
                if let inline = yamlInlineValue(for: item) {
                    return ["\(prefix) \(inline)"]
                }
                return [prefix] + yamlLines(for: item, indentation: indentation + 2)
            }
        }
        if let array = value as? [Any] {
            return array.flatMap { item in
                let prefix = String(repeating: " ", count: indentation) + "-"
                if let inline = yamlInlineValue(for: item) {
                    return ["\(prefix) \(inline)"]
                }
                return [prefix] + yamlLines(for: item, indentation: indentation + 2)
            }
        }
        return []
    }

    private static func yamlInlineValue(for value: Any) -> String? {
        if value is NSNull { return "null" }
        if let string = value as? String { return yamlQuoted(string) }
        if let number = value as? NSNumber {
            return String(cString: number.objCType) == "c" ? (number.boolValue ? "true" : "false") : number.stringValue
        }
        if let dictionary = value as? [String: Any], dictionary.isEmpty { return "{}" }
        if let array = value as? [Any], array.isEmpty { return "[]" }
        return nil
    }

    private static func yamlKey(_ value: String) -> String {
        value.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil ? value : yamlQuoted(value)
    }

    private static func yamlQuoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }

    private static func stringValue(_ value: Any?) -> String? {
        switch value {
        case let value as String:
            value.isEmpty ? nil : value
        case let value as NSNumber:
            value.stringValue
        default:
            nil
        }
    }

    private static func intValue(_ value: Any?) -> Int? {
        switch value {
        case let value as NSNumber:
            value.intValue
        case let value as String:
            Int(value)
        default:
            nil
        }
    }

    private static func portValue(_ value: Any?) -> Int? {
        guard let port = intValue(value), (1...65_535).contains(port) else { return nil }
        return port
    }

    private static func isEnabled(_ value: Any?) -> Bool {
        guard let string = stringValue(value)?.lowercased() else { return false }
        return ["1", "true", "tls"].contains(string)
    }

    private static func stringList(_ value: Any?) -> [String]? {
        guard let value = stringValue(value), !value.isEmpty else { return nil }
        let values = value.split(separator: ",").map { String($0) }.filter { !$0.isEmpty }
        return values.isEmpty ? nil : values
    }

    private static func copyString(_ key: String, from value: Any?, into proxy: inout [String: Any]) {
        if let value = stringValue(value) { proxy[key] = value }
    }

    private static func splitURLPart(_ value: String, separator: Character) -> (String, String?) {
        let parts = value.split(separator: separator, maxSplits: 1, omittingEmptySubsequences: false)
        return (String(parts[0]), parts.count == 2 ? decodeURLPart(String(parts[1])) : nil)
    }

    private static func decodeURLPart(_ value: String) -> String {
        value.removingPercentEncoding ?? value
    }

    private static func queryValues(_ query: String) -> [String: String] {
        query.split(separator: "&", omittingEmptySubsequences: true).reduce(into: [:]) { values, item in
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first else { return }
            values[decodeURLPart(String(key))] = parts.count == 2 ? decodeURLPart(String(parts[1])) : ""
        }
    }

    private struct URLProxy {
        let link: String
        let scheme: String
        let fallbackName: String

        func make() throws -> [String: Any] {
            guard let components = URLComponents(string: link),
                  let server = components.host,
                  let port = components.port else {
                throw ClientError.invalidSubscriptionResponse
            }
            let query = components.queryItems?.reduce(into: [String: String]()) { values, item in
                values[item.name] = item.value ?? ""
            } ?? [:]
            let name = decodeURLPart(components.fragment ?? "").isEmpty ? fallbackName : decodeURLPart(components.fragment ?? "")
            let user = decodeURLPart(components.user ?? "")
            let password = decodeURLPart(components.password ?? "")

            switch scheme {
            case "vless":
                guard !user.isEmpty else { throw ClientError.invalidSubscriptionResponse }
                var proxy: [String: Any] = [
                    "name": name, "type": "vless", "server": server, "port": port, "uuid": user,
                    "network": query["type"] ?? "tcp", "udp": true
                ]
                copyOptional("flow", from: query["flow"], into: &proxy)
                copyOptional("encryption", from: query["encryption"], into: &proxy)
                applyTransport(query, to: &proxy)
                return proxy
            case "trojan":
                guard !user.isEmpty else { throw ClientError.invalidSubscriptionResponse }
                var proxy: [String: Any] = [
                    "name": name, "type": "trojan", "server": server, "port": port, "password": user, "udp": true
                ]
                applyTransport(query, to: &proxy)
                return proxy
            case "hysteria":
                guard !user.isEmpty else { throw ClientError.invalidSubscriptionResponse }
                var proxy: [String: Any] = [
                    "name": name, "type": "hysteria", "server": server, "port": port, "auth-str": user
                ]
                copyOptional("up", from: query["upmbps"], into: &proxy)
                copyOptional("down", from: query["downmbps"], into: &proxy)
                applyTransport(query, to: &proxy)
                return proxy
            case "hysteria2", "hy2":
                guard !user.isEmpty else { throw ClientError.invalidSubscriptionResponse }
                var proxy: [String: Any] = [
                    "name": name, "type": "hysteria2", "server": server, "port": port, "password": user
                ]
                copyOptional("obfs", from: query["obfs"], into: &proxy)
                copyOptional("obfs-password", from: query["obfs-password"], into: &proxy)
                applyTransport(query, to: &proxy)
                return proxy
            case "tuic":
                guard !user.isEmpty else { throw ClientError.invalidSubscriptionResponse }
                var proxy: [String: Any] = [
                    "name": name, "type": "tuic", "server": server, "port": port, "uuid": user, "password": password
                ]
                for key in ["congestion_control", "udp_relay_mode"] {
                    copyOptional(key.replacingOccurrences(of: "_", with: "-"), from: query[key], into: &proxy)
                }
                applyTransport(query, to: &proxy)
                return proxy
            case "socks", "socks5":
                var proxy: [String: Any] = ["name": name, "type": "socks5", "server": server, "port": port]
                copyOptional("username", from: user, into: &proxy)
                copyOptional("password", from: password, into: &proxy)
                return proxy
            case "http", "https":
                var proxy: [String: Any] = ["name": name, "type": "http", "server": server, "port": port]
                if scheme == "https" { proxy["tls"] = true }
                copyOptional("username", from: user, into: &proxy)
                copyOptional("password", from: password, into: &proxy)
                return proxy
            default:
                throw ClientError.invalidSubscriptionResponse
            }
        }

        private func applyTransport(_ query: [String: String], to proxy: inout [String: Any]) {
            let security = query["security"]?.lowercased()
            if ["tls", "reality"].contains(security) { proxy["tls"] = true }
            if query["insecure"] == "1" || query["allowInsecure"] == "1" { proxy["skip-cert-verify"] = true }
            copyOptional("servername", from: query["sni"] ?? query["peer"], into: &proxy)
            copyOptional("client-fingerprint", from: query["fp"], into: &proxy)
            if let alpn = query["alpn"], !alpn.isEmpty { proxy["alpn"] = alpn.split(separator: ",").map(String.init) }

            if security == "reality" {
                var options: [String: Any] = [:]
                copyOptional("public-key", from: query["pbk"], into: &options)
                copyOptional("short-id", from: query["sid"], into: &options)
                if !options.isEmpty { proxy["reality-opts"] = options }
            }

            switch query["type"] {
            case "ws":
                var options: [String: Any] = [:]
                copyOptional("path", from: query["path"], into: &options)
                if let host = query["host"], !host.isEmpty { options["headers"] = ["Host": host] }
                if !options.isEmpty { proxy["ws-opts"] = options }
            case "grpc":
                copyOptional("grpc-opts", from: query["serviceName"], into: &proxy, nestedKey: "grpc-service-name")
            default:
                break
            }
        }

        private func copyOptional(_ key: String, from value: String?, into dictionary: inout [String: Any], nestedKey: String? = nil) {
            guard let value, !value.isEmpty else { return }
            if let nestedKey {
                dictionary[key] = [nestedKey: value]
            } else {
                dictionary[key] = value
            }
        }
    }
}
