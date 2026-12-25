import Foundation

private final class LockedByteCountFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    func string(fromByteCount value: Int64) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(fromByteCount: value)
    }
}

private let sharedByteCountFormatter = LockedByteCountFormatter()

func byteCount(_ value: Int64) -> String {
    sharedByteCountFormatter.string(fromByteCount: value)
}

func byteRate(_ value: Int64) -> String {
    // Three significant digits below 999 of the chosen unit, rounded integer
    // at or above. Binary (1024-based) units, KB at minimum so idle links
    // still read "0.00 KB/s" instead of switching to a B unit.
    var rate = Double(max(value, 0)) / 1024.0
    var unitIndex = 0
    while rate >= 1024.0, unitIndex < 2 {
        rate /= 1024.0
        unitIndex += 1
    }

    let unit: StaticString
    switch unitIndex {
    case 0: unit = "KB/s"
    case 1: unit = "MB/s"
    default: unit = "GB/s"
    }

    // Thresholds sit half a last-digit step below the boundary so rounding
    // (e.g. 9.996 -> "10.0", 99.96 -> "100") never emits four significant digits.
    if rate < 9.995 {
        let scaled = Int((rate * 100.0).rounded())
        let whole = scaled / 100
        let frac = scaled % 100
        let tens = frac / 10
        let ones = frac % 10
        return "\(whole).\(tens)\(ones) \(unit)"
    } else if rate < 99.95 {
        let scaled = Int((rate * 10.0).rounded())
        let whole = scaled / 10
        let frac = scaled % 10
        return "\(whole).\(frac) \(unit)"
    } else {
        let whole = Int(rate.rounded())
        return "\(whole) \(unit)"
    }
}

/// Fully describes an error for logs: type, domain, code, every userInfo entry,
/// and the whole underlying-error chain. Shared by the app and the Packet Tunnel.
func verboseErrorDescription(_ error: Error) -> String {
    let nsError = error as NSError
    var details = [
        "type=\(String(reflecting: type(of: error)))",
        "domain=\(nsError.domain)",
        "code=\(nsError.code)",
        "description=\(nsError.localizedDescription)"
    ]

    if let reason = nsError.localizedFailureReason,
       !reason.isEmpty,
       reason != nsError.localizedDescription {
        details.append("reason=\(reason)")
    }
    if let suggestion = nsError.localizedRecoverySuggestion, !suggestion.isEmpty {
        details.append("suggestion=\(suggestion)")
    }

    let reportedKeys: Set<String> = [
        NSLocalizedDescriptionKey,
        NSLocalizedFailureReasonErrorKey,
        NSLocalizedRecoverySuggestionErrorKey,
        NSUnderlyingErrorKey
    ]
    let extraUserInfo = nsError.userInfo
        .filter { !reportedKeys.contains($0.key) }
        .map { "\($0.key)=\(String(describing: $0.value))" }
        .sorted()
    if !extraUserInfo.isEmpty {
        details.append("userInfo={\(extraUserInfo.joined(separator: ", "))}")
    }

    if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
        details.append("underlying=[\(verboseErrorDescription(underlying))]")
    }
    return details.joined(separator: " | ")
}
