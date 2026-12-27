import Darwin
import Foundation
import Network
import Security
import os
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Clipboard

enum DiagnosticClipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

// MARK: - DNS Models

enum DoHProvider: String, CaseIterable, Identifiable {
    case cloudflare
    case google
    case alidns
    case quad9

    var id: Self { self }

    var displayName: String {
        switch self {
        case .cloudflare: "Cloudflare"
        case .google: "Google"
        case .alidns: "AliDNS"
        case .quad9: "Quad9"
        }
    }

    var endpointURL: URL {
        switch self {
        case .cloudflare: URL(string: "https://cloudflare-dns.com/dns-query")!
        case .google: URL(string: "https://dns.google/resolve")!
        case .alidns: URL(string: "https://dns.alidns.com/resolve")!
        case .quad9: URL(string: "https://dns.quad9.net:5053/dns-query")!
        }
    }
}

enum DNSRecordType: String, CaseIterable, Identifiable {
    case a = "A"
    case aaaa = "AAAA"
    case cname = "CNAME"
    case https = "HTTPS"
    case txt = "TXT"
    case mx = "MX"
    case ns = "NS"
    case srv = "SRV"
    case soa = "SOA"
    case ptr = "PTR"

    var id: Self { self }
}

struct DNSLookupResult: Sendable {
    let queryHost: String
    let recordType: String
    let resolverLabel: String
    let statusName: String
    let flags: String
    let elapsedMs: Double
    let answers: [MihomoDNSRecord]
    let authority: [MihomoDNSRecord]
    let additional: [MihomoDNSRecord]
}

// MARK: - Ping Models

struct PingProbeResult: Identifiable, Hashable, Sendable {
    let id = UUID()
    let sequence: Int
    let latencyMs: Double?
    let detail: String?
    let remoteAddress: String?
    let errorMessage: String?
    let timestamp: Date

    var isSuccess: Bool { latencyMs != nil }
}

// MARK: - HTTP Probe Models

struct HTTPTimingBreakdown: Hashable, Sendable {
    let dnsMs: Double?
    let tcpMs: Double?
    let tlsMs: Double?
    let ttfbMs: Double?
    let downloadMs: Double?
    let totalMs: Double?
}

struct HTTPHeaderEntry: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let value: String
}

struct HTTPProbeResult: Sendable {
    let finalURL: String
    let method: String
    let statusCode: Int
    let redirectChain: [String]
    let timing: HTTPTimingBreakdown
    let networkProtocol: String?
    let tlsVersion: String?
    let tlsCipherSuite: String?
    let remoteAddress: String?
    let remotePort: Int?
    let localAddress: String?
    let localPort: Int?
    let isReusedConnection: Bool
    let isProxyConnection: Bool
    let headers: [HTTPHeaderEntry]
    let bodySize: Int
    let bodyPreview: String?
    let isBodyTruncated: Bool
}

// MARK: - Speed Test Models

enum SpeedTestPreset: String, CaseIterable, Identifiable {
    case cloudflare10MB
    case cloudflare25MB
    case cloudflare50MB
    case appleCDN
    case custom

    var id: Self { self }

    var downloadURL: URL? {
        switch self {
        case .cloudflare10MB: URL(string: "https://speed.cloudflare.com/__down?bytes=10000000")
        case .cloudflare25MB: URL(string: "https://speed.cloudflare.com/__down?bytes=25000000")
        case .cloudflare50MB: URL(string: "https://speed.cloudflare.com/__down?bytes=50000000")
        case .appleCDN: URL(string: "https://mensura.cdn-apple.com/api/v1/gm/large")
        case .custom: nil
        }
    }

    var uploadURL: URL? {
        switch self {
        case .cloudflare10MB, .cloudflare25MB, .cloudflare50MB:
            URL(string: "https://speed.cloudflare.com/__up")
        case .appleCDN, .custom:
            nil
        }
    }

    var expectedDownloadBytes: Int64? {
        switch self {
        case .cloudflare10MB: 10_000_000
        case .cloudflare25MB: 25_000_000
        case .cloudflare50MB: 50_000_000
        case .appleCDN, .custom: nil
        }
    }

    var localizationKey: String {
        switch self {
        case .cloudflare10MB: "speedTest.preset.cloudflare10"
        case .cloudflare25MB: "speedTest.preset.cloudflare25"
        case .cloudflare50MB: "speedTest.preset.cloudflare50"
        case .appleCDN: "speedTest.preset.apple"
        case .custom: "speedTest.preset.custom"
        }
    }

    var supportsUpload: Bool { uploadURL != nil }
}

enum SpeedTestPhase: Equatable, Sendable {
    case idle
    case latency
    case download
    case upload
    case completed
    case failed(String)

    var isRunning: Bool {
        switch self {
        case .latency, .download, .upload: true
        default: false
        }
    }
}

struct SpeedTestProgress: Sendable {
    var phase: SpeedTestPhase = .idle
    var idleLatencyMs: Double?
    var jitterMs: Double?
    var downloadMbps: Double = 0
    var peakDownloadMbps: Double = 0
    var downloadSamples: [Double] = []
    var downloadedBytes: Int64 = 0
    var uploadMbps: Double = 0
    var peakUploadMbps: Double = 0
    var uploadSamples: [Double] = []
    var uploadedBytes: Int64 = 0
    var progress: Double = 0
}

// MARK: - IP & Connectivity Models

struct CloudflareTraceInfo: Sendable {
    let ip: String?
    let loc: String?
    let colo: String?
    let httpVersion: String?
    let tlsVersion: String?
    let sni: String?
    let warp: String?
}

struct IPGeoInfo: Sendable {
    let ip: String?
    let country: String?
    let countryCode: String?
    let region: String?
    let city: String?
    let isp: String?
    let asn: String?
    let timezone: String?
}

enum ConnectivityCategory: Sendable {
    case global
    case regional
}

struct ConnectivityCheckTarget: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let url: URL
    let category: ConnectivityCategory

    static let defaults: [ConnectivityCheckTarget] = [
        ConnectivityCheckTarget(id: "apple", name: "Apple", url: URL(string: "https://www.apple.com/library/test/success.html")!, category: .global),
        ConnectivityCheckTarget(id: "cloudflare", name: "Cloudflare", url: URL(string: "https://1.1.1.1/cdn-cgi/trace")!, category: .global),
        ConnectivityCheckTarget(id: "google", name: "Google", url: URL(string: "https://www.google.com/generate_204")!, category: .global),
        ConnectivityCheckTarget(id: "github", name: "GitHub", url: URL(string: "https://github.com/robots.txt")!, category: .global),
        ConnectivityCheckTarget(id: "youtube", name: "YouTube", url: URL(string: "https://www.youtube.com/generate_204")!, category: .global),
        ConnectivityCheckTarget(id: "openai", name: "OpenAI", url: URL(string: "https://api.openai.com")!, category: .global),
        ConnectivityCheckTarget(id: "x", name: "X", url: URL(string: "https://x.com/robots.txt")!, category: .global),
        ConnectivityCheckTarget(id: "bilibili", name: "Bilibili", url: URL(string: "https://www.bilibili.com/favicon.ico")!, category: .regional),
        ConnectivityCheckTarget(id: "baidu", name: "Baidu", url: URL(string: "https://www.baidu.com/favicon.ico")!, category: .regional),
    ]
}

struct ConnectivityCheckResult: Identifiable, Hashable, Sendable {
    let targetID: String
    let isReachable: Bool
    let statusCode: Int?
    let latencyMs: Double?
    let errorMessage: String?

    var id: String { targetID }
}

// MARK: - Network Interface Models

struct NetworkInterfaceSnapshot: Identifiable, Hashable, Sendable {
    var id: String { name }
    let name: String
    let ipv4Addresses: [String]
    let ipv6Addresses: [String]
    let isTunnel: Bool
    let isLoopback: Bool
    let isRunning: Bool
}

// MARK: - Diagnostics Implementation

enum NetworkDiagnostics {
    static func isFakeIP(_ ip: String) -> Bool {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("198.18.") || trimmed.hasPrefix("198.19.")
    }

    static func normalizeHost(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: value), let host = url.host, !host.isEmpty {
            return host
        }
        if let schemeRange = value.range(of: "://") {
            value = String(value[schemeRange.upperBound...])
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        if let at = value.lastIndex(of: "@") {
            value = String(value[value.index(after: at)...])
        }
        if value.hasPrefix("["), let closing = value.firstIndex(of: "]") {
            return String(value[value.index(after: value.startIndex)..<closing])
        }
        if let colon = value.lastIndex(of: ":"), value.firstIndex(of: ":") == colon {
            value = String(value[..<colon])
        }
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalizeURL(_ raw: String, defaultScheme: String = "https") -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "\(defaultScheme)://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    static func flagsDescription(for response: MihomoDNSQueryResponse) -> String {
        var flags: [String] = []
        if response.rd { flags.append("RD") }
        if response.ra { flags.append("RA") }
        if response.ad { flags.append("AD") }
        if response.cd { flags.append("CD") }
        if response.tc { flags.append("TC") }
        return flags.isEmpty ? "—" : flags.joined(separator: " ")
    }

    // MARK: Ephemeral Sessions

    fileprivate static func makeEphemeralSession(
        timeout: TimeInterval,
        delegate: URLSessionDelegate? = nil
    ) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = max(timeout * 2, 20)
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    // MARK: DNS

    static func dohLookup(
        host: String,
        type: DNSRecordType,
        provider: DoHProvider,
        timeout: TimeInterval = 8
    ) async throws -> DNSLookupResult {
        var components = URLComponents(url: provider.endpointURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "name", value: host),
            URLQueryItem(name: "type", value: type.rawValue)
        ]
        guard let url = components.url else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue("application/dns-json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = timeout

        let session = makeEphemeralSession(timeout: timeout)
        defer { session.invalidateAndCancel() }

        let clock = ContinuousClock()
        let start = clock.now
        let (data, response) = try await session.data(for: request)
        let elapsedMs = elapsedMilliseconds(since: start, clock: clock)

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.httpFailure(http.statusCode)
        }
        let decoded = try JSONDecoder().decode(MihomoDNSQueryResponse.self, from: data)
        return DNSLookupResult(
            queryHost: host,
            recordType: type.rawValue,
            resolverLabel: "DoH (\(provider.displayName))",
            statusName: decoded.statusName,
            flags: flagsDescription(for: decoded),
            elapsedMs: elapsedMs,
            answers: decoded.answer,
            authority: decoded.authority,
            additional: decoded.additional
        )
    }

    static func systemDNSLookup(host: String) async throws -> DNSLookupResult {
        try await Task.detached(priority: .userInitiated) {
            let clock = ContinuousClock()
            let start = clock.now

            var hints = addrinfo()
            hints.ai_family = AF_UNSPEC
            hints.ai_socktype = SOCK_STREAM

            var resultList: UnsafeMutablePointer<addrinfo>?
            let status = host.withCString { cHost in
                getaddrinfo(cHost, nil, &hints, &resultList)
            }
            let elapsedMs = elapsedMilliseconds(since: start, clock: clock)

            guard status == 0 else {
                let message = String(cString: gai_strerror(status))
                throw ClientError.controllerRequestFailed("getaddrinfo: \(message)")
            }
            defer {
                if let resultList {
                    freeaddrinfo(resultList)
                }
            }

            var seen = Set<String>()
            var records: [MihomoDNSRecord] = []
            var cursor = resultList
            let fqdn = host.hasSuffix(".") ? host : "\(host)."
            while let entry = cursor {
                defer { cursor = entry.pointee.ai_next }
                guard let sockaddr = entry.pointee.ai_addr else { continue }
                let family = entry.pointee.ai_family
                if family == AF_INET {
                    var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    let ok = sockaddr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { ptr in
                        var addr = ptr.pointee.sin_addr
                        return inet_ntop(AF_INET, &addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil
                    }
                    if ok {
                        let ip = String(cString: buffer)
                        if seen.insert("A:\(ip)").inserted {
                            records.append(MihomoDNSRecord(name: fqdn, type: 1, ttl: 0, data: ip))
                        }
                    }
                } else if family == AF_INET6 {
                    var buffer = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
                    let ok = sockaddr.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { ptr in
                        var addr = ptr.pointee.sin6_addr
                        return inet_ntop(AF_INET6, &addr, &buffer, socklen_t(INET6_ADDRSTRLEN)) != nil
                    }
                    if ok {
                        let ip = String(cString: buffer)
                        if seen.insert("AAAA:\(ip)").inserted {
                            records.append(MihomoDNSRecord(name: fqdn, type: 28, ttl: 0, data: ip))
                        }
                    }
                }
            }

            return DNSLookupResult(
                queryHost: host,
                recordType: "A/AAAA",
                resolverLabel: "System (getaddrinfo)",
                statusName: records.isEmpty ? "NOANSWER" : "NOERROR",
                flags: "—",
                elapsedMs: elapsedMs,
                answers: records,
                authority: [],
                additional: []
            )
        }.value
    }

    // MARK: Ping

    static func tcpPing(
        host: String,
        port: UInt16,
        timeout: TimeInterval = 5
    ) async -> (latencyMs: Double?, remoteAddress: String?, errorMessage: String?) {
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            return (nil, nil, "Invalid port \(port)")
        }

        let endpointHost = NWEndpoint.Host(host)
        let connection = NWConnection(host: endpointHost, port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "com.swihomo.diag.tcp-ping")
        let finished = OSAllocatedUnfairLock(initialState: false)
        let clock = ContinuousClock()
        let start = clock.now

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let finish: (Double?, String?, String?) -> Void = { latency, remote, error in
                    let shouldResume = finished.withLock { state -> Bool in
                        if state { return false }
                        state = true
                        return true
                    }
                    guard shouldResume else { return }
                    connection.stateUpdateHandler = nil
                    connection.cancel()
                    continuation.resume(returning: (latency, remote, error))
                }

                let timeoutWorkItem = DispatchWorkItem {
                    finish(nil, nil, "Timeout (\(Int(timeout * 1000)) ms)")
                }

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        timeoutWorkItem.cancel()
                        let elapsed = elapsedMilliseconds(since: start, clock: clock)
                        let remote = formattedRemoteEndpoint(connection.currentPath?.remoteEndpoint)
                        finish(elapsed, remote, nil)
                    case .failed(let error):
                        timeoutWorkItem.cancel()
                        finish(nil, nil, error.localizedDescription)
                    case .waiting(let error):
                        if case .posix(let code) = error,
                           code == .ECONNREFUSED || code == .EHOSTUNREACH || code == .ENETUNREACH || code == .EADDRNOTAVAIL {
                            timeoutWorkItem.cancel()
                            finish(nil, nil, error.localizedDescription)
                        }
                    case .cancelled:
                        timeoutWorkItem.cancel()
                        finish(nil, nil, "Cancelled")
                    default:
                        break
                    }
                }

                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout, execute: timeoutWorkItem)
            }
        } onCancel: {
            connection.cancel()
        }
    }

    static func httpPing(
        url: URL,
        timeout: TimeInterval = 5
    ) async -> (latencyMs: Double?, statusCode: Int?, detail: String?, remoteAddress: String?, errorMessage: String?) {
        let delegate = ProbeMetricsDelegate(followRedirects: false)
        let session = makeEphemeralSession(timeout: timeout, delegate: delegate)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout

        let clock = ContinuousClock()
        let start = clock.now
        do {
            let (_, response) = try await session.data(for: request)
            let elapsed = elapsedMilliseconds(since: start, clock: clock)
            let metrics = delegate.latestTransactionMetrics
            let statusCode = (response as? HTTPURLResponse)?.statusCode
            var parts: [String] = []
            if let statusCode {
                parts.append("HTTP \(statusCode)")
            }
            if let proto = metrics?.networkProtocolName, !proto.isEmpty {
                parts.append(proto)
            }
            let rtt = metrics.flatMap { totalMilliseconds(for: $0) } ?? elapsed
            return (rtt, statusCode, parts.isEmpty ? nil : parts.joined(separator: " · "), metrics?.remoteAddress, nil)
        } catch {
            return (nil, nil, nil, nil, error.localizedDescription)
        }
    }

    // MARK: HTTP & TLS Probe

    static func httpProbe(
        url: URL,
        method: String = "GET",
        followRedirects: Bool = true,
        timeout: TimeInterval = 12
    ) async throws -> HTTPProbeResult {
        let delegate = ProbeMetricsDelegate(followRedirects: followRedirects)
        let session = makeEphemeralSession(timeout: timeout, delegate: delegate)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Swihomo-Diagnostics/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ClientError.controllerRequestFailed("Non-HTTP response received.")
        }

        let metrics = delegate.latestTransactionMetrics
        let timing = makeTimingBreakdown(from: metrics)

        let sortedHeaders: [HTTPHeaderEntry] = http.allHeaderFields
            .map { key, value -> HTTPHeaderEntry in
                let name = String(describing: key)
                let val = String(describing: value)
                return HTTPHeaderEntry(id: "\(name.lowercased()):\(val)", name: name, value: val)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        let maxPreviewBytes = 8 * 1024
        let isTruncated = data.count > maxPreviewBytes
        let previewSlice = isTruncated ? data.prefix(maxPreviewBytes) : data
        let bodyPreview: String?
        if data.isEmpty {
            bodyPreview = nil
        } else if let text = String(data: previewSlice, encoding: .utf8) {
            bodyPreview = text
        } else {
            bodyPreview = nil
        }

        let tlsVersion = metrics?.negotiatedTLSProtocolVersion.map(tlsProtocolName)
        let tlsCipher = metrics?.negotiatedTLSCipherSuite.map(tlsCipherSuiteName)

        return HTTPProbeResult(
            finalURL: http.url?.absoluteString ?? url.absoluteString,
            method: method,
            statusCode: http.statusCode,
            redirectChain: delegate.redirects,
            timing: timing,
            networkProtocol: metrics?.networkProtocolName,
            tlsVersion: tlsVersion,
            tlsCipherSuite: tlsCipher,
            remoteAddress: metrics?.remoteAddress,
            remotePort: metrics?.remotePort,
            localAddress: metrics?.localAddress,
            localPort: metrics?.localPort,
            isReusedConnection: metrics?.isReusedConnection ?? false,
            isProxyConnection: metrics?.isProxyConnection ?? false,
            headers: sortedHeaders,
            bodySize: data.count,
            bodyPreview: bodyPreview,
            isBodyTruncated: isTruncated
        )
    }

    // MARK: IP & Connectivity

    static func fetchCloudflareTrace(timeout: TimeInterval = 8) async throws -> CloudflareTraceInfo {
        let session = makeEphemeralSession(timeout: timeout)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: URL(string: "https://1.1.1.1/cdn-cgi/trace")!)
        request.timeoutInterval = timeout

        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.httpFailure(http.statusCode)
        }
        let body = String(decoding: data, as: UTF8.self)
        var values: [String: String] = [:]
        for line in body.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1)
            if parts.count == 2 {
                values[String(parts[0])] = String(parts[1])
            }
        }
        return CloudflareTraceInfo(
            ip: values["ip"],
            loc: values["loc"],
            colo: values["colo"],
            httpVersion: values["http"],
            tlsVersion: values["tls"],
            sni: values["sni"],
            warp: values["warp"]
        )
    }

    static func fetchPublicIP(ipv6: Bool, timeout: TimeInterval = 6) async -> String? {
        let urlString = ipv6 ? "https://api6.ipify.org" : "https://api4.ipify.org"
        guard let url = URL(string: urlString) else { return nil }
        let session = makeEphemeralSession(timeout: timeout)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            return nil
        }
        let ip = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return ip.isEmpty ? nil : ip
    }

    static func fetchIPGeoInfo(timeout: TimeInterval = 8) async -> IPGeoInfo? {
        let session = makeEphemeralSession(timeout: timeout)
        defer { session.invalidateAndCancel() }

        if let info = await fetchIPWhoIs(session: session, timeout: timeout) {
            return info
        }
        return await fetchIPInfoIO(session: session, timeout: timeout)
    }

    private static func fetchIPWhoIs(session: URLSession, timeout: TimeInterval) async -> IPGeoInfo? {
        struct ConnectionInfo: Decodable {
            let asn: Int?
            let isp: String?
            let org: String?
        }
        struct TimezoneInfo: Decodable {
            let id: String?
        }
        struct Payload: Decodable {
            let success: Bool?
            let ip: String?
            let country: String?
            let country_code: String?
            let region: String?
            let city: String?
            let connection: ConnectionInfo?
            let timezone: TimezoneInfo?
        }

        var request = URLRequest(url: URL(string: "https://ipwho.is/")!)
        request.timeoutInterval = timeout
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data),
              decoded.success != false else {
            return nil
        }
        let asnText = decoded.connection?.asn.map { "AS\($0)" }
        let ispText = decoded.connection?.isp ?? decoded.connection?.org
        return IPGeoInfo(
            ip: decoded.ip,
            country: decoded.country,
            countryCode: decoded.country_code,
            region: decoded.region,
            city: decoded.city,
            isp: ispText,
            asn: asnText,
            timezone: decoded.timezone?.id
        )
    }

    private static func fetchIPInfoIO(session: URLSession, timeout: TimeInterval) async -> IPGeoInfo? {
        struct Payload: Decodable {
            let ip: String?
            let country: String?
            let region: String?
            let city: String?
            let org: String?
            let timezone: String?
        }
        var request = URLRequest(url: URL(string: "https://ipinfo.io/json")!)
        request.timeoutInterval = timeout
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(Payload.self, from: data) else {
            return nil
        }
        var asn: String?
        var isp = decoded.org
        if let org = decoded.org, org.hasPrefix("AS"), let space = org.firstIndex(of: " ") {
            asn = String(org[..<space])
            isp = String(org[org.index(after: space)...])
        }
        return IPGeoInfo(
            ip: decoded.ip,
            country: decoded.country,
            countryCode: decoded.country,
            region: decoded.region,
            city: decoded.city,
            isp: isp,
            asn: asn,
            timezone: decoded.timezone
        )
    }

    static func checkEndpoint(_ target: ConnectivityCheckTarget, timeout: TimeInterval = 6) async -> ConnectivityCheckResult {
        let session = makeEphemeralSession(timeout: timeout)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: target.url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = timeout

        let clock = ContinuousClock()
        let start = clock.now
        do {
            let (_, response) = try await session.data(for: request)
            let elapsed = elapsedMilliseconds(since: start, clock: clock)
            let status = (response as? HTTPURLResponse)?.statusCode
            return ConnectivityCheckResult(
                targetID: target.id,
                isReachable: true,
                statusCode: status,
                latencyMs: elapsed,
                errorMessage: nil
            )
        } catch {
            return ConnectivityCheckResult(
                targetID: target.id,
                isReachable: false,
                statusCode: nil,
                latencyMs: nil,
                errorMessage: error.localizedDescription
            )
        }
    }

    // MARK: Local Network Interfaces

    static func localNetworkInterfaces() -> [NetworkInterfaceSnapshot] {
        var pointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&pointer) == 0, let head = pointer else {
            return []
        }
        defer { freeifaddrs(head) }

        struct Entry {
            var ipv4: [String] = []
            var ipv6: [String] = []
            var isRunning = false
        }

        var map: [String: Entry] = [:]
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, let addr = current.pointee.ifa_addr else { continue }
            let family = Int32(addr.pointee.sa_family)
            guard family == AF_INET || family == AF_INET6 else { continue }

            let name = String(cString: current.pointee.ifa_name)
            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let length = socklen_t(addr.pointee.sa_len)
            let rc = getnameinfo(addr, length, &hostBuffer, socklen_t(hostBuffer.count), nil, 0, NI_NUMERICHOST)
            guard rc == 0 else { continue }
            var ip = String(cString: hostBuffer)
            if let zone = ip.firstIndex(of: "%") {
                ip = String(ip[..<zone])
            }

            var entry = map[name] ?? Entry()
            entry.isRunning = entry.isRunning || (flags & IFF_RUNNING) != 0
            if family == AF_INET {
                if !entry.ipv4.contains(ip) { entry.ipv4.append(ip) }
            } else {
                if !entry.ipv6.contains(ip) { entry.ipv6.append(ip) }
            }
            map[name] = entry
        }

        return map.compactMap { name, entry -> NetworkInterfaceSnapshot? in
            guard !entry.ipv4.isEmpty || !entry.ipv6.isEmpty else { return nil }
            return NetworkInterfaceSnapshot(
                name: name,
                ipv4Addresses: entry.ipv4.sorted(),
                ipv6Addresses: entry.ipv6.sorted(),
                isTunnel: name.hasPrefix("utun"),
                isLoopback: name.hasPrefix("lo"),
                isRunning: entry.isRunning
            )
        }
        .sorted { lhs, rhs in
            if lhs.isTunnel != rhs.isTunnel { return lhs.isTunnel }
            if lhs.isLoopback != rhs.isLoopback { return !lhs.isLoopback }
            return lhs.name < rhs.name
        }
    }

    // MARK: Helpers

    fileprivate static func elapsedMilliseconds(since start: ContinuousClock.Instant, clock: ContinuousClock = ContinuousClock()) -> Double {
        let duration = start.duration(to: clock.now)
        let seconds = Double(duration.components.seconds)
        let attoseconds = Double(duration.components.attoseconds) / 1e18
        return max(0, (seconds + attoseconds) * 1000.0)
    }

    private static func totalMilliseconds(for metrics: URLSessionTaskTransactionMetrics) -> Double? {
        guard let start = metrics.fetchStartDate, let end = metrics.responseEndDate else { return nil }
        let ms = end.timeIntervalSince(start) * 1000.0
        return ms >= 0 ? ms : nil
    }

    private static func intervalMs(_ start: Date?, _ end: Date?) -> Double? {
        guard let start, let end else { return nil }
        let ms = end.timeIntervalSince(start) * 1000.0
        return ms >= 0 ? ms : nil
    }

    private static func makeTimingBreakdown(from metrics: URLSessionTaskTransactionMetrics?) -> HTTPTimingBreakdown {
        guard let metrics else {
            return HTTPTimingBreakdown(dnsMs: nil, tcpMs: nil, tlsMs: nil, ttfbMs: nil, downloadMs: nil, totalMs: nil)
        }
        let dns = intervalMs(metrics.domainLookupStartDate, metrics.domainLookupEndDate)
        let tcp: Double?
        if let connectStart = metrics.connectStartDate {
            let connectEnd = metrics.secureConnectionStartDate ?? metrics.connectEndDate
            tcp = intervalMs(connectStart, connectEnd)
        } else {
            tcp = nil
        }
        let tls = intervalMs(metrics.secureConnectionStartDate, metrics.secureConnectionEndDate)
        let ttfb = intervalMs(metrics.requestStartDate, metrics.responseStartDate)
        let download = intervalMs(metrics.responseStartDate, metrics.responseEndDate)
        let total = intervalMs(metrics.fetchStartDate, metrics.responseEndDate)
        return HTTPTimingBreakdown(dnsMs: dns, tcpMs: tcp, tlsMs: tls, ttfbMs: ttfb, downloadMs: download, totalMs: total)
    }

    private static func formattedRemoteEndpoint(_ endpoint: NWEndpoint?) -> String? {
        guard case let .hostPort(host, port)? = endpoint else { return nil }
        return "\(host):\(port)"
    }

    private static func tlsProtocolName(_ version: tls_protocol_version_t) -> String {
        switch version.rawValue {
        case 0x0301: "TLS 1.0"
        case 0x0302: "TLS 1.1"
        case tls_protocol_version_t.TLSv12.rawValue: "TLS 1.2"
        case tls_protocol_version_t.TLSv13.rawValue: "TLS 1.3"
        case 0xFEFF: "DTLS 1.0"
        case tls_protocol_version_t.DTLSv12.rawValue: "DTLS 1.2"
        default: String(format: "0x%04X", version.rawValue)
        }
    }

    private static func tlsCipherSuiteName(_ suite: tls_ciphersuite_t) -> String {
        switch suite.rawValue {
        case tls_ciphersuite_t.AES_128_GCM_SHA256.rawValue: "TLS_AES_128_GCM_SHA256"
        case tls_ciphersuite_t.AES_256_GCM_SHA384.rawValue: "TLS_AES_256_GCM_SHA384"
        case tls_ciphersuite_t.CHACHA20_POLY1305_SHA256.rawValue: "TLS_CHACHA20_POLY1305_SHA256"
        case tls_ciphersuite_t.ECDHE_ECDSA_WITH_AES_128_GCM_SHA256.rawValue: "ECDHE_ECDSA_AES_128_GCM_SHA256"
        case tls_ciphersuite_t.ECDHE_ECDSA_WITH_AES_256_GCM_SHA384.rawValue: "ECDHE_ECDSA_AES_256_GCM_SHA384"
        case tls_ciphersuite_t.ECDHE_ECDSA_WITH_CHACHA20_POLY1305_SHA256.rawValue: "ECDHE_ECDSA_CHACHA20_POLY1305_SHA256"
        case tls_ciphersuite_t.ECDHE_RSA_WITH_AES_128_GCM_SHA256.rawValue: "ECDHE_RSA_AES_128_GCM_SHA256"
        case tls_ciphersuite_t.ECDHE_RSA_WITH_AES_256_GCM_SHA384.rawValue: "ECDHE_RSA_AES_256_GCM_SHA384"
        case tls_ciphersuite_t.ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256.rawValue: "ECDHE_RSA_CHACHA20_POLY1305_SHA256"
        default: String(format: "0x%04X", suite.rawValue)
        }
    }
}

// MARK: - Speed Test Runner

enum SpeedTestRunner {
    private static let maxPhaseDurationSeconds: TimeInterval = 15
    private static let sampleIntervalSeconds: Double = 0.15
    private static let uploadPayloadBytes = 8 * 1024 * 1024

    static func run(
        preset: SpeedTestPreset,
        customURL: URL?,
        includeUpload: Bool,
        onUpdate: @MainActor (SpeedTestProgress) -> Void
    ) async {
        guard let downloadURL = preset == .custom ? customURL : preset.downloadURL else {
            await onUpdate(SpeedTestProgress(phase: .failed("Invalid speed test URL.")))
            return
        }

        var progress = SpeedTestProgress(phase: .latency, progress: 0.02)
        await onUpdate(progress)

        let shouldUpload = includeUpload && preset.uploadURL != nil
        let latencyWeight = 0.10
        let downloadWeight = shouldUpload ? 0.55 : 0.90
        let uploadWeight = shouldUpload ? 0.35 : 0.0

        do {
            // 1. Idle latency (5 sequential HEAD probes)
            let latencyTarget = preset.uploadURL ?? downloadURL
            var rtts: [Double] = []
            for idx in 0..<5 {
                try Task.checkCancellation()
                let probe = await NetworkDiagnostics.httpPing(url: latencyTarget, timeout: 5)
                if let ms = probe.latencyMs {
                    rtts.append(ms)
                }
                progress.idleLatencyMs = median(rtts)
                progress.jitterMs = averageJitter(rtts)
                progress.progress = latencyWeight * (Double(idx + 1) / 5.0)
                await onUpdate(progress)
            }

            // 2. Streaming download
            try Task.checkCancellation()
            progress.phase = .download
            await onUpdate(progress)

            let dlSession = NetworkDiagnostics.makeEphemeralSession(timeout: maxPhaseDurationSeconds)
            defer { dlSession.invalidateAndCancel() }

            var dlRequest = URLRequest(url: downloadURL)
            dlRequest.timeoutInterval = maxPhaseDurationSeconds
            let (bytes, response) = try await dlSession.bytes(for: dlRequest)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw ClientError.httpFailure(http.statusCode)
            }

            let expectedBytes = preset.expectedDownloadBytes
                ?? (response.expectedContentLength > 0 ? response.expectedContentLength : nil)
            let dlStart = Date()
            var lastSampleTime = dlStart
            var bytesInWindow: Int64 = 0
            var totalBytes: Int64 = 0

            for try await _ in bytes {
                try Task.checkCancellation()
                totalBytes += 1
                bytesInWindow += 1

                if totalBytes & 0x3FFF == 0 {
                    let now = Date()
                    let dt = now.timeIntervalSince(lastSampleTime)
                    if dt >= sampleIntervalSeconds {
                        let elapsed = max(now.timeIntervalSince(dlStart), 0.001)
                        let windowMbps = (Double(bytesInWindow) * 8.0) / (dt * 1_000_000.0)
                        let avgMbps = (Double(totalBytes) * 8.0) / (elapsed * 1_000_000.0)
                        progress.downloadedBytes = totalBytes
                        progress.downloadMbps = avgMbps
                        progress.peakDownloadMbps = max(progress.peakDownloadMbps, windowMbps)
                        progress.downloadSamples.append(windowMbps)
                        if progress.downloadSamples.count > 48 {
                            progress.downloadSamples.removeFirst(progress.downloadSamples.count - 48)
                        }
                        let timeFraction = min(elapsed / maxPhaseDurationSeconds, 1.0)
                        let byteFraction = expectedBytes.map { min(Double(totalBytes) / Double($0), 1.0) } ?? timeFraction
                        progress.progress = latencyWeight + downloadWeight * max(timeFraction, byteFraction)
                        lastSampleTime = now
                        bytesInWindow = 0
                        await onUpdate(progress)
                        if elapsed >= maxPhaseDurationSeconds {
                            break
                        }
                    }
                }
            }

            let dlElapsed = max(Date().timeIntervalSince(dlStart), 0.001)
            progress.downloadedBytes = totalBytes
            progress.downloadMbps = (Double(totalBytes) * 8.0) / (dlElapsed * 1_000_000.0)
            progress.peakDownloadMbps = max(progress.peakDownloadMbps, progress.downloadMbps)
            if progress.downloadSamples.isEmpty && progress.downloadMbps > 0 {
                progress.downloadSamples = [progress.downloadMbps]
            }
            progress.progress = latencyWeight + downloadWeight
            await onUpdate(progress)

            // 3. Optional upload
            if shouldUpload, let uploadURL = preset.uploadURL {
                try Task.checkCancellation()
                progress.phase = .upload
                await onUpdate(progress)

                let payload = makeRandomPayload(byteCount: uploadPayloadBytes)
                let uploadDelegate = UploadProgressDelegate(startTime: Date(), sampleInterval: sampleIntervalSeconds)
                let ulSession = NetworkDiagnostics.makeEphemeralSession(timeout: maxPhaseDurationSeconds, delegate: uploadDelegate)
                defer { ulSession.invalidateAndCancel() }

                var ulRequest = URLRequest(url: uploadURL)
                ulRequest.httpMethod = "POST"
                ulRequest.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
                ulRequest.timeoutInterval = maxPhaseDurationSeconds

                let ulTask = Task {
                    try await ulSession.upload(for: ulRequest, from: payload, delegate: uploadDelegate)
                }

                let ulStart = Date()
                while !ulTask.isCancelled {
                    if Task.isCancelled {
                        ulTask.cancel()
                        throw CancellationError()
                    }
                    let snapshot = uploadDelegate.snapshot()
                    let elapsed = max(Date().timeIntervalSince(ulStart), 0.001)
                    progress.uploadedBytes = snapshot.totalBytesSent
                    progress.uploadMbps = snapshot.avgMbps
                    progress.peakUploadMbps = max(progress.peakUploadMbps, snapshot.peakMbps)
                    progress.uploadSamples = snapshot.samples
                    let fraction = min(Double(snapshot.totalBytesSent) / Double(uploadPayloadBytes), 1.0)
                    progress.progress = latencyWeight + downloadWeight + uploadWeight * fraction
                    await onUpdate(progress)

                    if snapshot.finished || elapsed >= maxPhaseDurationSeconds {
                        break
                    }
                    try await Task.sleep(nanoseconds: 150_000_000)
                }

                if Date().timeIntervalSince(ulStart) >= maxPhaseDurationSeconds {
                    ulTask.cancel()
                } else {
                    let (_, ulResponse) = try await ulTask.value
                    if let http = ulResponse as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw ClientError.httpFailure(http.statusCode)
                    }
                }
                let finalUL = uploadDelegate.snapshot()
                progress.uploadedBytes = max(progress.uploadedBytes, finalUL.totalBytesSent)
                progress.uploadMbps = finalUL.avgMbps > 0 ? finalUL.avgMbps : progress.uploadMbps
                progress.peakUploadMbps = max(progress.peakUploadMbps, finalUL.peakMbps)
                if !finalUL.samples.isEmpty {
                    progress.uploadSamples = finalUL.samples
                }
            }

            progress.phase = .completed
            progress.progress = 1.0
            await onUpdate(progress)
        } catch is CancellationError {
            progress.phase = .idle
            await onUpdate(progress)
        } catch {
            progress.phase = .failed(error.localizedDescription)
            await onUpdate(progress)
        }
    }

    private static func makeRandomPayload(byteCount: Int) -> Data {
        var data = Data(count: byteCount)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let ptr = rawBuffer.bindMemory(to: UInt64.self).baseAddress else { return }
            let count = rawBuffer.count / MemoryLayout<UInt64>.size
            var state: UInt64 = 0x9E3779B97F4A7C15
            for i in 0..<count {
                state &+= 0x9E3779B97F4A7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                ptr[i] = z ^ (z >> 31)
            }
        }
        return data
    }

    private static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) * 0.5
        }
        return sorted[mid]
    }

    private static func averageJitter(_ values: [Double]) -> Double? {
        guard values.count >= 2 else { return nil }
        var total = 0.0
        for index in 1..<values.count {
            total += abs(values[index] - values[index - 1])
        }
        return total / Double(values.count - 1)
    }
}

// MARK: - URLSession Delegates

private final class ProbeMetricsDelegate: NSObject, URLSessionTaskDelegate {
    private struct State {
        var metrics: URLSessionTaskTransactionMetrics?
        var redirects: [String] = []
    }

    private let followRedirects: Bool
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(followRedirects: Bool) {
        self.followRedirects = followRedirects
    }

    var latestTransactionMetrics: URLSessionTaskTransactionMetrics? {
        state.withLock { $0.metrics }
    }

    var redirects: [String] {
        state.withLock { $0.redirects }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didFinishCollecting metrics: URLSessionTaskMetrics
    ) {
        let last = metrics.transactionMetrics.last
        state.withLock { $0.metrics = last }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        if let location = request.url?.absoluteString {
            state.withLock { $0.redirects.append(location) }
        }
        completionHandler(followRedirects ? request : nil)
    }
}

private final class UploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    struct Snapshot: Sendable {
        var totalBytesSent: Int64 = 0
        var avgMbps: Double = 0
        var peakMbps: Double = 0
        var samples: [Double] = []
        var finished = false
    }

    private struct InternalState {
        var lastSampleTime: Date
        var bytesSinceSample: Int64 = 0
        var snapshot = Snapshot()
    }

    private let startTime: Date
    private let sampleInterval: Double
    private let lock: OSAllocatedUnfairLock<InternalState>

    init(startTime: Date, sampleInterval: Double) {
        self.startTime = startTime
        self.sampleInterval = sampleInterval
        self.lock = OSAllocatedUnfairLock(initialState: InternalState(lastSampleTime: startTime))
    }

    func snapshot() -> Snapshot {
        lock.withLock { $0.snapshot }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let now = Date()
        lock.withLock { state in
            state.snapshot.totalBytesSent = totalBytesSent
            state.bytesSinceSample += bytesSent
            let elapsed = max(now.timeIntervalSince(startTime), 0.001)
            state.snapshot.avgMbps = (Double(totalBytesSent) * 8.0) / (elapsed * 1_000_000.0)
            let dt = now.timeIntervalSince(state.lastSampleTime)
            if dt >= sampleInterval {
                let windowMbps = (Double(state.bytesSinceSample) * 8.0) / (dt * 1_000_000.0)
                state.snapshot.peakMbps = max(state.snapshot.peakMbps, windowMbps)
                state.snapshot.samples.append(windowMbps)
                if state.snapshot.samples.count > 48 {
                    state.snapshot.samples.removeFirst(state.snapshot.samples.count - 48)
                }
                state.lastSampleTime = now
                state.bytesSinceSample = 0
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.withLock { state in
            if state.snapshot.samples.isEmpty && state.snapshot.avgMbps > 0 {
                state.snapshot.samples = [state.snapshot.avgMbps]
            }
            state.snapshot.finished = true
        }
    }
}
