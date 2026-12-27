import Foundation

enum ProfileSource: String, Codable, CaseIterable, Identifiable {
    case local
    case remote

    var id: Self { self }

    var displayName: String {
        switch self {
        case .local: "Local"
        case .remote: "Online"
        }
    }

    var localizationKey: String {
        switch self {
        case .local: "profiles.source.local"
        case .remote: "profiles.source.online"
        }
    }

    var detailLocalizationKey: String {
        switch self {
        case .local: "profiles.detail.importedConfiguration"
        case .remote: "profiles.detail.onlineConfiguration"
        }
    }
}

struct Profile: Codable, Identifiable, Hashable {
    let id: UUID
    var name: String
    var source: ProfileSource
    var remoteURL: URL?
    var customUserAgent: String?
    var createdAt: Date
    var updatedAt: Date
    var lastFetchedAt: Date?
    var subscriptionInfo: MihomoSubscriptionInfo?
    var customOverridesEnabled: Bool
    var customOverrideYAML: String

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case source
        case remoteURL
        case customUserAgent
        case createdAt
        case updatedAt
        case lastFetchedAt
        case subscriptionInfo
        case customOverridesEnabled
        case customOverrideYAML
    }

    init(
        id: UUID,
        name: String,
        source: ProfileSource,
        remoteURL: URL?,
        customUserAgent: String?,
        createdAt: Date,
        updatedAt: Date,
        lastFetchedAt: Date?,
        subscriptionInfo: MihomoSubscriptionInfo?,
        customOverridesEnabled: Bool = true,
        customOverrideYAML: String = ""
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.remoteURL = remoteURL
        self.customUserAgent = customUserAgent
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastFetchedAt = lastFetchedAt
        self.subscriptionInfo = subscriptionInfo
        self.customOverridesEnabled = customOverridesEnabled
        self.customOverrideYAML = customOverrideYAML
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        source = try container.decode(ProfileSource.self, forKey: .source)
        remoteURL = try container.decodeIfPresent(URL.self, forKey: .remoteURL)
        customUserAgent = try container.decodeIfPresent(String.self, forKey: .customUserAgent)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        lastFetchedAt = try container.decodeIfPresent(Date.self, forKey: .lastFetchedAt)
        subscriptionInfo = try container.decodeIfPresent(MihomoSubscriptionInfo.self, forKey: .subscriptionInfo)
        customOverridesEnabled = try container.decodeIfPresent(Bool.self, forKey: .customOverridesEnabled) ?? true
        customOverrideYAML = try container.decodeIfPresent(String.self, forKey: .customOverrideYAML) ?? ""
    }

    var detail: String {
        switch source {
        case .local:
            "Imported configuration"
        case .remote:
            remoteURL?.host ?? "Online configuration"
        }
    }
}

enum ProxyMode: String, Codable, CaseIterable, Identifiable {
    case rule
    case global
    case direct

    var id: Self { self }

    var displayName: String { rawValue.capitalized }

    var localizationKey: String { "overrides.routingMode.\(rawValue)" }
}

enum MihomoLogLevel: String, Codable, CaseIterable, Identifiable {
    case debug
    case info
    case warning
    case error
    case silent

    var id: Self { self }
    var displayName: String { rawValue.capitalized }

    var localizationKey: String { "overrides.logLevel.\(rawValue)" }
}

enum PacketTunnelMTULimits {
    static let defaultValue = 1500
    static let minimum = 1280
    static let maximum = 4064
}

/// Userspace IP stack backing the packet tunnel.
enum PacketTunnelIPStack: String, CaseIterable, Identifiable {
    case gvisor
    case mipstack

    var id: Self { self }

    var displayName: String {
        switch self {
        case .gvisor: "gVisor"
        case .mipstack: "mipstack"
        }
    }
}

/// TCP congestion controller used by the mipstack network stack.
enum PacketTunnelCongestionController: String, CaseIterable, Identifiable {
    case cubic
    case reno
    case bbr
    case bbr3

    var id: Self { self }

    var displayName: String {
        switch self {
        case .cubic: "Cubic"
        case .reno: "Reno"
        case .bbr: "BBR"
        case .bbr3: "BBRv3"
        }
    }
}

struct ProxyOverrides: Codable, Equatable {
    var mode: ProxyMode
    var logLevel: MihomoLogLevel
    var mixedPort: Int
    var allowLAN: Bool
    var ipv6Enabled: Bool
    var dnsEnabled: Bool
    var externalControllerEnabled: Bool
    var controllerPort: Int
    var controllerSecret: String
    var customYAML: String

    private enum CodingKeys: String, CodingKey {
        case mode
        case logLevel
        case mixedPort
        case allowLAN
        case ipv6Enabled
        case dnsEnabled
        case externalControllerEnabled
        case controllerPort
        case controllerSecret
        case customYAML
    }

    init(
        mode: ProxyMode,
        logLevel: MihomoLogLevel = .info,
        mixedPort: Int,
        allowLAN: Bool,
        ipv6Enabled: Bool,
        dnsEnabled: Bool,
        externalControllerEnabled: Bool = false,
        controllerPort: Int,
        controllerSecret: String,
        customYAML: String = ""
    ) {
        self.mode = mode
        self.logLevel = logLevel
        self.mixedPort = mixedPort
        self.allowLAN = allowLAN
        self.ipv6Enabled = ipv6Enabled
        self.dnsEnabled = dnsEnabled
        self.externalControllerEnabled = externalControllerEnabled
        self.controllerPort = controllerPort
        self.controllerSecret = controllerSecret
        self.customYAML = customYAML
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        mode = try container.decode(ProxyMode.self, forKey: .mode)
        logLevel = try container.decodeIfPresent(MihomoLogLevel.self, forKey: .logLevel) ?? .info
        mixedPort = try container.decode(Int.self, forKey: .mixedPort)
        allowLAN = try container.decode(Bool.self, forKey: .allowLAN)
        ipv6Enabled = try container.decode(Bool.self, forKey: .ipv6Enabled)
        dnsEnabled = try container.decode(Bool.self, forKey: .dnsEnabled)
        externalControllerEnabled = try container.decodeIfPresent(Bool.self, forKey: .externalControllerEnabled) ?? false
        controllerPort = try container.decode(Int.self, forKey: .controllerPort)
        controllerSecret = try container.decode(String.self, forKey: .controllerSecret)
        customYAML = try container.decodeIfPresent(String.self, forKey: .customYAML) ?? ""
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(mode, forKey: .mode)
        try container.encode(logLevel, forKey: .logLevel)
        try container.encode(mixedPort, forKey: .mixedPort)
        try container.encode(allowLAN, forKey: .allowLAN)
        try container.encode(ipv6Enabled, forKey: .ipv6Enabled)
        try container.encode(dnsEnabled, forKey: .dnsEnabled)
        try container.encode(externalControllerEnabled, forKey: .externalControllerEnabled)
        try container.encode(controllerPort, forKey: .controllerPort)
        try container.encode(controllerSecret, forKey: .controllerSecret)
        try container.encode(customYAML, forKey: .customYAML)
    }

    static func `default`() -> ProxyOverrides {
        ProxyOverrides(
            mode: .rule,
            logLevel: .info,
            mixedPort: 7890,
            allowLAN: false,
            ipv6Enabled: false,
            dnsEnabled: true,
            controllerPort: 9090,
            controllerSecret: UUID().uuidString.replacingOccurrences(of: "-", with: ""),
            customYAML: ""
        )
    }
}

struct ClientSnapshot: Codable, Equatable {
    var schemaVersion: Int
    var profiles: [Profile]
    var activeProfileID: UUID?
    var overrides: ProxyOverrides
    /// Last local modification time of `overrides`; the iCloud profile sync
    /// uses it for last-writer-wins. `.distantPast` means never recorded.
    var overridesUpdatedAt: Date = .distantPast

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case profiles
        case activeProfileID
        case overrides
        case overridesUpdatedAt
    }

    init(
        schemaVersion: Int,
        profiles: [Profile],
        activeProfileID: UUID?,
        overrides: ProxyOverrides,
        overridesUpdatedAt: Date = .distantPast
    ) {
        self.schemaVersion = schemaVersion
        self.profiles = profiles
        self.activeProfileID = activeProfileID
        self.overrides = overrides
        self.overridesUpdatedAt = overridesUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        profiles = try container.decode([Profile].self, forKey: .profiles)
        activeProfileID = try container.decodeIfPresent(UUID.self, forKey: .activeProfileID)
        overrides = try container.decode(ProxyOverrides.self, forKey: .overrides)
        overridesUpdatedAt = try container.decodeIfPresent(Date.self, forKey: .overridesUpdatedAt) ?? .distantPast
    }

    static func empty() -> ClientSnapshot {
        ClientSnapshot(
            schemaVersion: 1,
            profiles: [],
            activeProfileID: nil,
            overrides: .default()
        )
    }

    var activeProfile: Profile? {
        profiles.first { $0.id == activeProfileID }
    }
}

struct MihomoProxy: Decodable, Identifiable, Hashable {
    let name: String
    let type: String
    let all: [String]
    let now: String?

    var id: String { name }

    private enum CodingKeys: String, CodingKey {
        case name
        case type
        case all
        case now
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        type = try container.decode(String.self, forKey: .type)
        all = try container.decodeIfPresent([String].self, forKey: .all) ?? []
        now = try container.decodeIfPresent(String.self, forKey: .now)
    }
}

struct MihomoProxyResponse: Decodable {
    let proxies: [MihomoProxy]

    private enum CodingKeys: String, CodingKey {
        case proxies
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let proxiesContainer = try container.nestedContainer(
            keyedBy: MihomoProxyCodingKey.self,
            forKey: .proxies
        )
        proxies = try proxiesContainer.allKeys.map {
            try proxiesContainer.decode(MihomoProxy.self, forKey: $0)
        }
    }
}

private struct MihomoProxyCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int? = nil

    init?(stringValue: String) {
        self.stringValue = stringValue
    }

    init?(intValue: Int) {
        nil
    }
}

struct MihomoProxyGroup: Identifiable, Hashable {
    let name: String
    let selected: String?
    let candidates: [String]

    var id: String { name }
}

enum ProxyGroupSortCriterion: String, CaseIterable, Identifiable {
    case original
    case name

    var id: Self { self }

    var displayName: String {
        switch self {
        case .original: "Original"
        case .name: "Name"
        }
    }

    var localizationKey: String {
        switch self {
        case .original: "proxies.sort.original"
        case .name: "proxies.sort.name"
        }
    }
}

enum ProxyNodeSortCriterion: String, CaseIterable, Identifiable {
    case original
    case name
    case delay

    var id: Self { self }

    var displayName: String {
        switch self {
        case .original: "Original"
        case .name: "Name"
        case .delay: "Delay"
        }
    }

    var localizationKey: String {
        switch self {
        case .original: "proxies.sort.original"
        case .name: "proxies.sort.name"
        case .delay: "proxies.sort.delay"
        }
    }
}

enum ConnectionSortCriterion: String, CaseIterable, Identifiable {
    case process
    case speed
    case rule

    var id: Self { self }

    var displayName: String {
        switch self {
        case .process: "Process"
        case .speed: "Live Speed"
        case .rule: "Rule"
        }
    }

    var localizationKey: String {
        switch self {
        case .process: "connections.sort.process"
        case .speed: "connections.sort.liveSpeed"
        case .rule: "connections.sort.rule"
        }
    }
}

enum ProxySortDirection: String, CaseIterable, Identifiable {
    case ascending
    case descending

    var id: Self { self }

    var displayName: String {
        switch self {
        case .ascending: "Ascending"
        case .descending: "Descending"
        }
    }

    var localizationKey: String {
        switch self {
        case .ascending: "common.ascending"
        case .descending: "common.descending"
        }
    }

    var systemImage: String {
        switch self {
        case .ascending: "arrow.up"
        case .descending: "arrow.down"
        }
    }
}

struct MihomoDelayResponse: Decodable {
    let delay: Int?
}

enum DelayTestFailure {
    case error
    case timeout
}

struct MihomoConnectionResponse: Decodable {
    let connections: [MihomoConnection]
}

struct MihomoTrafficFrame: Decodable {
    let up: Int64
    let down: Int64
    let upTotal: Int64
    let downTotal: Int64
}

struct MihomoConnection: Decodable, Identifiable, Hashable {
    let id: String
    let metadata: MihomoConnectionMetadata
    let upload: Int64
    let download: Int64
    let startedAt: String?
    let chains: [String]
    let providerChains: [String]
    let rule: String
    let rulePayload: String

    private enum CodingKeys: String, CodingKey {
        case id
        case metadata
        case upload
        case download
        case startedAt = "start"
        case chains
        case providerChains
        case rule
        case rulePayload
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        metadata = try container.decode(MihomoConnectionMetadata.self, forKey: .metadata)
        upload = try container.decodeIfPresent(Int64.self, forKey: .upload) ?? 0
        download = try container.decodeIfPresent(Int64.self, forKey: .download) ?? 0
        startedAt = try container.decodeIfPresent(String.self, forKey: .startedAt)
        chains = try container.decodeIfPresent([String].self, forKey: .chains) ?? []
        providerChains = try container.decodeIfPresent([String].self, forKey: .providerChains) ?? []
        rule = try container.decodeIfPresent(String.self, forKey: .rule) ?? ""
        rulePayload = try container.decodeIfPresent(String.self, forKey: .rulePayload) ?? ""
    }

    var processName: String {
        metadata.process.isEmpty ? "Unknown Process" : metadata.process
    }

    var destination: String {
        if !metadata.host.isEmpty { return metadata.host }
        if !metadata.remoteDestination.isEmpty { return metadata.remoteDestination }
        return metadata.destinationIP
    }

    var ruleDescription: String {
        [rule, rulePayload]
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    var proxyChainDescription: String {
        chains.reversed().joined(separator: " > ")
    }

    var providerChainDescription: String {
        providerChains
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " > ")
    }

    var routingDescription: String {
        [ruleDescription, proxyChainDescription]
            .filter { !$0.isEmpty }
            .joined(separator: " -> ")
    }
}

struct MihomoConnectionMetadata: Decodable, Hashable {
    let network: String
    let type: String
    let sourceIP: String
    let sourcePort: String
    let destinationIP: String
    let destinationPort: String
    let host: String
    let process: String
    let processPath: String
    let remoteDestination: String

    private enum CodingKeys: String, CodingKey {
        case network
        case type
        case sourceIP
        case sourcePort
        case destinationIP
        case destinationPort
        case host
        case process
        case processPath
        case remoteDestination
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        network = try container.decodeIfPresent(String.self, forKey: .network) ?? ""
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        sourceIP = try container.decodeIfPresent(String.self, forKey: .sourceIP) ?? ""
        sourcePort = try Self.stringValue(forKey: .sourcePort, in: container)
        destinationIP = try container.decodeIfPresent(String.self, forKey: .destinationIP) ?? ""
        destinationPort = try Self.stringValue(forKey: .destinationPort, in: container)
        host = try container.decodeIfPresent(String.self, forKey: .host) ?? ""
        process = try container.decodeIfPresent(String.self, forKey: .process) ?? ""
        processPath = try container.decodeIfPresent(String.self, forKey: .processPath) ?? ""
        remoteDestination = try container.decodeIfPresent(String.self, forKey: .remoteDestination) ?? ""
    }

    private static func stringValue(
        forKey key: CodingKeys,
        in container: KeyedDecodingContainer<CodingKeys>
    ) throws -> String {
        if let value = try container.decodeIfPresent(String.self, forKey: key) {
            return value
        }
        if let value = try container.decodeIfPresent(Int.self, forKey: key) {
            return String(value)
        }
        return ""
    }
}

struct MihomoConnectionActivity: Identifiable, Hashable {
    let connection: MihomoConnection
    let uploadSpeed: Int64
    let downloadSpeed: Int64

    var id: String { connection.id }
    var totalSpeed: Int64 { uploadSpeed + downloadSpeed }
}

struct MihomoControllerQueryItem: Codable {
    let name: String
    let value: String?
}

struct MihomoControllerRequest: Codable {
    let path: String
    let method: String
    let body: Data?
    let queryItems: [MihomoControllerQueryItem]
}

struct MihomoControllerResponse: Codable {
    let statusCode: Int?
    let body: Data
    let errorMessage: String?
}

enum LogSource: String, Codable, CaseIterable {
    case app
    case core

    var displayName: String { rawValue.capitalized }

    var localizationKey: String { "logs.source.\(rawValue)" }
}

/// How subscription usage appears in resources and profiles rows.
enum SubscriptionInfoDisplay: String, CaseIterable {
    case hidden
    case used
    case remaining

    var localizationKey: String {
        switch self {
        case .hidden: "preferences.subscriptionInfo.hidden"
        case .used: "preferences.subscriptionInfo.used"
        case .remaining: "preferences.subscriptionInfo.remaining"
        }
    }
}

enum LogLevel: String, Codable, CaseIterable {
    case debug
    case info
    case warning
    case error

    var displayName: String {
        switch self {
        case .debug: "Debug"
        case .info: "Info"
        case .warning: "Warning"
        case .error: "Error"
        }
    }

    var localizationKey: String { "common.\(rawValue)" }

    func includes(_ level: LogLevel) -> Bool {
        priority <= level.priority
    }

    private var priority: Int {
        switch self {
        case .debug: 0
        case .info: 1
        case .warning: 2
        case .error: 3
        }
    }
}

struct LogEntry: Codable, Identifiable, Hashable {
    let id: UUID
    let timestamp: Date
    let source: LogSource
    let module: String
    let level: LogLevel
    let message: String

    private enum CodingKeys: String, CodingKey {
        case id
        case timestamp
        case source
        case module
        case level
        case message
    }

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        source: LogSource,
        module: String,
        level: LogLevel,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.source = source
        self.module = module
        self.level = level
        self.message = message
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        source = try container.decode(LogSource.self, forKey: .source)
        module = try container.decodeIfPresent(String.self, forKey: .module) ?? source.displayName
        level = try container.decode(LogLevel.self, forKey: .level)
        message = try container.decode(String.self, forKey: .message)
    }
}

enum ExternalResourceKind: String, Codable, CaseIterable {
    case proxyProvider
    case ruleProvider
    case geoData

    var displayName: String {
        switch self {
        case .proxyProvider: "Proxy Providers"
        case .ruleProvider: "Rule Providers"
        case .geoData: "Geo Data"
        }
    }

    var localizationKey: String {
        switch self {
        case .proxyProvider: "resources.kind.proxyProviders"
        case .ruleProvider: "resources.kind.ruleProviders"
        case .geoData: "resources.kind.geoData"
        }
    }
}

struct ExternalResource: Codable, Identifiable, Hashable {
    let id: String
    let kind: ExternalResourceKind
    let name: String
    let providerType: String
    let path: String
    let url: String?
    let behavior: String?
    let isPresent: Bool
    var updatedAt: Date?
    var subscriptionInfo: MihomoSubscriptionInfo?
    var ruleCount: Int?
    /// Rule-provider file format from the API (e.g. "Yaml", "Text"); nil for other kinds.
    var format: String? = nil
}

struct MihomoProviderResponse: Decodable {
    let providers: [String: MihomoProvider]
}

struct MihomoProvider: Decodable {
    let updatedAt: String?
    let subscriptionInfo: MihomoSubscriptionInfo?
    let ruleCount: Int?
    let format: String?
    let proxies: [MihomoProviderProxy]?
}

struct MihomoProviderProxy: Decodable {
    let name: String
}

struct MihomoSubscriptionInfo: Codable, Hashable {
    let upload: Int64
    let download: Int64
    let total: Int64
    let expire: Int64

    private enum CodingKeys: String, CodingKey {
        case upload = "Upload"
        case download = "Download"
        case total = "Total"
        case expire = "Expire"
    }

    init(upload: Int64, download: Int64, total: Int64, expire: Int64) {
        self.upload = upload
        self.download = download
        self.total = total
        self.expire = expire
    }

    init?(subscriptionUserInfo: String?) {
        guard let subscriptionUserInfo else { return nil }

        var upload: Int64 = 0
        var download: Int64 = 0
        var total: Int64 = 0
        var expire: Int64 = 0
        var foundValue = false

        for field in subscriptionUserInfo.replacingOccurrences(of: " ", with: "").split(separator: ";") {
            let parts = field.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }

            let value: Int64
            if let integer = Int64(parts[1]) {
                value = integer
            } else if let decimal = Double(parts[1]) {
                value = Int64(decimal)
            } else {
                continue
            }

            switch parts[0].lowercased() {
            case "upload": upload = value
            case "download": download = value
            case "total": total = value
            case "expire": expire = value
            default: continue
            }
            foundValue = true
        }

        guard foundValue else { return nil }
        self.init(upload: upload, download: download, total: total, expire: expire)
    }

    var used: Int64 { max(0, upload) + max(0, download) }

    var usageFraction: Double? {
        guard total > 0 else { return nil }
        return min(max(Double(used) / Double(total), 0), 1)
    }

    var expirationDate: Date? {
        guard expire > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(expire))
    }
}

struct MihomoProviderDetails: Hashable {
    let updatedAt: Date?
    let subscriptionInfo: MihomoSubscriptionInfo?
    let ruleCount: Int?
    let format: String?
}

enum TunnelProviderOperation: String, Codable {
    case controller
    case controllerStreamOpen
    case controllerStreamRead
    case controllerStreamClose
    case coreLogs
    case clearCoreLogs
    case proxyGroupOrder
    case externalResources
    case readExternalResource
    case writeExternalResource
}

struct TunnelProviderRequest: Codable {
    let operation: TunnelProviderOperation
    let controllerRequest: MihomoControllerRequest?
    let resourceIdentifier: String?
    let resourceContents: Data?
    let streamID: Int?
    let path: String?
    let method: String?
    let body: Data?
    let queryItems: [MihomoControllerQueryItem]?

    init(
        operation: TunnelProviderOperation,
        controllerRequest: MihomoControllerRequest? = nil,
        resourceIdentifier: String? = nil,
        resourceContents: Data? = nil,
        streamID: Int? = nil
    ) {
        self.operation = operation
        self.controllerRequest = controllerRequest
        self.resourceIdentifier = resourceIdentifier
        self.resourceContents = resourceContents
        self.streamID = streamID
        path = controllerRequest?.path
        method = controllerRequest?.method
        body = controllerRequest?.body
        queryItems = controllerRequest?.queryItems
    }
}

struct TunnelProviderResponse: Codable {
    let controllerResponse: MihomoControllerResponse?
    let coreLogs: [LogEntry]?
    let proxyGroupOrder: [String]?
    let externalResources: [ExternalResource]?
    let resourceContents: Data?
    let errorMessage: String?
    // Streaming replies: identifier on open, drained chunk + end-of-stream on read.
    var streamID: Int? = nil
    var streamData: Data? = nil
    var streamEOF: Bool? = nil
}

enum ClientError: LocalizedError {
    case appGroupUnavailable
    case storageUnavailable
    case invalidProfile
    case missingProfile
    case invalidSubscriptionResponse
    case httpFailure(Int)
    case coreUnavailable
    case tunnelUnavailable
    case controllerRequestFailed(String)

    var errorDescription: String? {
        switch self {
        case .appGroupUnavailable:
            "The App Group container is unavailable. Check the signing capabilities."
        case .storageUnavailable:
            "The app's private storage container is unavailable."
        case .invalidProfile:
            "The profile is empty or invalid."
        case .missingProfile:
            "The selected profile no longer exists."
        case .invalidSubscriptionResponse:
            "The subscription did not return a UTF-8 configuration."
        case let .httpFailure(status):
            "The server returned HTTP \(status)."
        case .coreUnavailable:
            "No mihomo bridge is linked to the Packet Tunnel extension."
        case .tunnelUnavailable:
            "The Packet Tunnel is not connected."
        case let .controllerRequestFailed(message):
            message
        }
    }
}

struct MihomoDNSQuestion: Decodable, Hashable, Sendable {
    let name: String
    let qtype: Int
    let qclass: Int

    private enum CodingKeys: String, CodingKey {
        case name = "Name"
        case qtype = "Qtype"
        case qclass = "Qclass"
    }

    init(name: String, qtype: Int, qclass: Int = 1) {
        self.name = name
        self.qtype = qtype
        self.qclass = qclass
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        qtype = try container.decodeIfPresent(Int.self, forKey: .qtype) ?? 1
        qclass = try container.decodeIfPresent(Int.self, forKey: .qclass) ?? 1
    }
}

struct MihomoDNSRecord: Decodable, Hashable, Sendable {
    let name: String
    let type: Int
    let ttl: Int
    let data: String

    private enum CodingKeys: String, CodingKey {
        case name
        case type
        case ttl = "TTL"
        case data
    }

    init(name: String, type: Int, ttl: Int, data: String) {
        self.name = name
        self.type = type
        self.ttl = ttl
        self.data = data
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        type = try container.decodeIfPresent(Int.self, forKey: .type) ?? 0
        ttl = try container.decodeIfPresent(Int.self, forKey: .ttl) ?? 0
        data = try container.decodeIfPresent(String.self, forKey: .data) ?? ""
    }

    var typeName: String {
        switch type {
        case 1: "A"
        case 2: "NS"
        case 5: "CNAME"
        case 6: "SOA"
        case 12: "PTR"
        case 15: "MX"
        case 16: "TXT"
        case 28: "AAAA"
        case 33: "SRV"
        case 65: "HTTPS"
        default: "TYPE\(type)"
        }
    }

    var isFakeIP: Bool {
        type == 1 && (data.hasPrefix("198.18.") || data.hasPrefix("198.19."))
    }
}

struct MihomoDNSQueryResponse: Decodable, Hashable, Sendable {
    let status: Int
    let tc: Bool
    let rd: Bool
    let ra: Bool
    let ad: Bool
    let cd: Bool
    let question: [MihomoDNSQuestion]
    let answer: [MihomoDNSRecord]
    let authority: [MihomoDNSRecord]
    let additional: [MihomoDNSRecord]

    private enum CodingKeys: String, CodingKey {
        case status = "Status"
        case tc = "TC"
        case rd = "RD"
        case ra = "RA"
        case ad = "AD"
        case cd = "CD"
        case question = "Question"
        case answer = "Answer"
        case authority = "Authority"
        case additional = "Additional"
    }

    init(
        status: Int,
        tc: Bool = false,
        rd: Bool = true,
        ra: Bool = true,
        ad: Bool = false,
        cd: Bool = false,
        question: [MihomoDNSQuestion] = [],
        answer: [MihomoDNSRecord] = [],
        authority: [MihomoDNSRecord] = [],
        additional: [MihomoDNSRecord] = []
    ) {
        self.status = status
        self.tc = tc
        self.rd = rd
        self.ra = ra
        self.ad = ad
        self.cd = cd
        self.question = question
        self.answer = answer
        self.authority = authority
        self.additional = additional
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decodeIfPresent(Int.self, forKey: .status) ?? 0
        tc = try container.decodeIfPresent(Bool.self, forKey: .tc) ?? false
        rd = try container.decodeIfPresent(Bool.self, forKey: .rd) ?? false
        ra = try container.decodeIfPresent(Bool.self, forKey: .ra) ?? false
        ad = try container.decodeIfPresent(Bool.self, forKey: .ad) ?? false
        cd = try container.decodeIfPresent(Bool.self, forKey: .cd) ?? false
        question = try container.decodeIfPresent([MihomoDNSQuestion].self, forKey: .question) ?? []
        answer = try container.decodeIfPresent([MihomoDNSRecord].self, forKey: .answer) ?? []
        authority = try container.decodeIfPresent([MihomoDNSRecord].self, forKey: .authority) ?? []
        additional = try container.decodeIfPresent([MihomoDNSRecord].self, forKey: .additional) ?? []
    }

    var statusName: String {
        switch status {
        case 0: "NOERROR"
        case 1: "FORMERR"
        case 2: "SERVFAIL"
        case 3: "NXDOMAIN"
        case 4: "NOTIMP"
        case 5: "REFUSED"
        default: "RCODE \(status)"
        }
    }
}

struct MihomoRuleExtra: Decodable, Hashable, Sendable {
    let disabled: Bool
    let hitCount: UInt64
    let hitAt: String?
    let missCount: UInt64
    let missAt: String?

    init(
        disabled: Bool,
        hitCount: UInt64,
        hitAt: String? = nil,
        missCount: UInt64 = 0,
        missAt: String? = nil
    ) {
        self.disabled = disabled
        self.hitCount = hitCount
        self.hitAt = hitAt
        self.missCount = missCount
        self.missAt = missAt
    }

    private enum CodingKeys: String, CodingKey {
        case disabled
        case hitCount
        case hitAt
        case missCount
        case missAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        disabled = try container.decodeIfPresent(Bool.self, forKey: .disabled) ?? false
        hitCount = try container.decodeIfPresent(UInt64.self, forKey: .hitCount) ?? 0
        hitAt = try container.decodeIfPresent(String.self, forKey: .hitAt)
        missCount = try container.decodeIfPresent(UInt64.self, forKey: .missCount) ?? 0
        missAt = try container.decodeIfPresent(String.self, forKey: .missAt)
    }
}

struct MihomoRule: Decodable, Identifiable, Hashable, Sendable {
    let index: Int
    let type: String
    let payload: String
    let proxy: String
    let size: Int
    let extra: MihomoRuleExtra?

    var id: Int { index }

    init(
        index: Int,
        type: String,
        payload: String,
        proxy: String,
        size: Int = -1,
        extra: MihomoRuleExtra? = nil
    ) {
        self.index = index
        self.type = type
        self.payload = payload
        self.proxy = proxy
        self.size = size
        self.extra = extra
    }

    private enum CodingKeys: String, CodingKey {
        case index
        case type
        case payload
        case proxy
        case size
        case extra
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        index = try container.decodeIfPresent(Int.self, forKey: .index) ?? 0
        type = try container.decodeIfPresent(String.self, forKey: .type) ?? ""
        payload = try container.decodeIfPresent(String.self, forKey: .payload) ?? ""
        proxy = try container.decodeIfPresent(String.self, forKey: .proxy) ?? ""
        size = try container.decodeIfPresent(Int.self, forKey: .size) ?? -1
        extra = try container.decodeIfPresent(MihomoRuleExtra.self, forKey: .extra)
    }
}

struct MihomoRulesResponse: Decodable, Sendable {
    let rules: [MihomoRule]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        rules = try container.decodeIfPresent([MihomoRule].self, forKey: .rules) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case rules
    }
}

struct MihomoMemoryFrame: Decodable, Equatable, Sendable {
    let inuse: UInt64
    let oslimit: UInt64

    init(inuse: UInt64, oslimit: UInt64 = 0) {
        self.inuse = inuse
        self.oslimit = oslimit
    }
}

struct MihomoVersionInfo: Decodable, Equatable, Sendable {
    let meta: Bool
    let version: String

    init(meta: Bool, version: String) {
        self.meta = meta
        self.version = version
    }
}

struct MihomoRuntimeTunConfig: Decodable, Equatable, Sendable {
    let enable: Bool
    let device: String?
    let stack: String?
    let dnsMode: String?
    let mtu: Int?

    private enum CodingKeys: String, CodingKey {
        case enable
        case device
        case stack
        case dnsMode = "dns-mode"
        case mtu
    }

    init(
        enable: Bool,
        device: String? = nil,
        stack: String? = nil,
        dnsMode: String? = nil,
        mtu: Int? = nil
    ) {
        self.enable = enable
        self.device = device
        self.stack = stack
        self.dnsMode = dnsMode
        self.mtu = mtu
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enable = try container.decodeIfPresent(Bool.self, forKey: .enable) ?? false
        device = try container.decodeIfPresent(String.self, forKey: .device)
        stack = try container.decodeIfPresent(String.self, forKey: .stack)
        dnsMode = try container.decodeIfPresent(String.self, forKey: .dnsMode)
        mtu = try container.decodeIfPresent(Int.self, forKey: .mtu)
    }
}

struct MihomoRuntimeConfig: Decodable, Equatable, Sendable {
    let mode: String?
    let logLevel: String?
    let mixedPort: Int?
    let port: Int?
    let socksPort: Int?
    let allowLan: Bool?
    let ipv6: Bool?
    let bindAddress: String?
    let unifiedDelay: Bool?
    let sniffing: Bool?
    let tcpConcurrent: Bool?
    let findProcessMode: String?
    let interfaceName: String?
    let tun: MihomoRuntimeTunConfig?

    private enum CodingKeys: String, CodingKey {
        case mode
        case logLevel = "log-level"
        case mixedPort = "mixed-port"
        case port
        case socksPort = "socks-port"
        case allowLan = "allow-lan"
        case ipv6
        case bindAddress = "bind-address"
        case unifiedDelay = "unified-delay"
        case sniffing
        case tcpConcurrent = "tcp-concurrent"
        case findProcessMode = "find-process-mode"
        case interfaceName = "interface-name"
        case tun
    }

    init(
        mode: String? = nil,
        logLevel: String? = nil,
        mixedPort: Int? = nil,
        port: Int? = nil,
        socksPort: Int? = nil,
        allowLan: Bool? = nil,
        ipv6: Bool? = nil,
        bindAddress: String? = nil,
        unifiedDelay: Bool? = nil,
        sniffing: Bool? = nil,
        tcpConcurrent: Bool? = nil,
        findProcessMode: String? = nil,
        interfaceName: String? = nil,
        tun: MihomoRuntimeTunConfig? = nil
    ) {
        self.mode = mode
        self.logLevel = logLevel
        self.mixedPort = mixedPort
        self.port = port
        self.socksPort = socksPort
        self.allowLan = allowLan
        self.ipv6 = ipv6
        self.bindAddress = bindAddress
        self.unifiedDelay = unifiedDelay
        self.sniffing = sniffing
        self.tcpConcurrent = tcpConcurrent
        self.findProcessMode = findProcessMode
        self.interfaceName = interfaceName
        self.tun = tun
    }
}
