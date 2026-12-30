import Darwin
import Foundation

/// Privacy redaction and report-packaging helpers for diagnostic logs and phone problem reports.
///
/// Logs exported in diagnostic reports must never carry private/VPN/Tailscale IP addresses,
/// `.local` mDNS hostnames, self-hosted relay URLs, credentials, user home usernames, or raw
/// provider/host error messages.
public enum DiagnosticRedaction {
  public static let redactedIP = "<redacted-ip>"
  public static let redactedHost = "<redacted-host>"
  public static let redactedURL = "<redacted-url>"
  public static let redactedToken = "<redacted-token>"
  public static let redactedEmail = "<redacted-email>"
  public static let redactedRelay = "<custom-relay>"

  /// Returns whether `host` belongs to Kettu's official domain (`kettu.sh` or `*.kettu.sh`).
  public static func isOfficialKettuHost(_ rawHost: String) -> Bool {
    let trimmed = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let host = trimmed.hasSuffix(".") ? String(trimmed.dropLast()) : trimmed
    guard !host.isEmpty else { return false }
    return host == "kettu.sh" || host.hasSuffix(".kettu.sh")
  }

  /// Returns whether `origin` is an official Kettu HTTP(S)/WebSocket origin with no userinfo.
  public static func isOfficialKettuOrigin(_ origin: String) -> Bool {
    guard let components = URLComponents(string: origin),
      let scheme = components.scheme?.lowercased(),
      ["http", "https", "ws", "wss"].contains(scheme),
      components.user == nil,
      components.password == nil,
      let host = components.host
    else { return false }
    return isOfficialKettuHost(host)
  }

  /// Privacy-safe relay origin label for diagnostic logs.
  ///
  /// Official `*.kettu.sh` origins are preserved (without credentials, query, or fragment);
  /// self-hosted relays, bare IP addresses, and non-Kettu origins are replaced with `<custom-relay>`.
  public static func redactRelayOrigin(_ origin: String, sendsToken: Bool? = nil) -> String {
    if sendsToken == false { return redactedRelay }
    guard let components = URLComponents(string: origin),
      let scheme = components.scheme?.lowercased(),
      ["http", "https", "ws", "wss"].contains(scheme),
      components.user == nil,
      components.password == nil,
      let host = components.host?.lowercased(),
      isOfficialKettuHost(host)
    else {
      return redactedRelay
    }
    let defaultPort = (scheme == "https" || scheme == "wss") ? 443 : 80
    let portSuffix = components.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? ""
    return "\(scheme)://\(host)\(portSuffix)"
  }

  /// Privacy-safe summary for a direct host address without exposing IPs, `.local` names, or ports.
  public static func redactDirectAddress(_ address: DirectAddress) -> String {
    let raw = address.host.trimmingCharacters(in: .whitespacesAndNewlines)
    let stripped = stripIPv6BracketsAndZone(raw).lowercased()
    let withoutDot = stripped.hasSuffix(".") ? String(stripped.dropLast()) : stripped
    if withoutDot.hasSuffix(".local") {
      return "direct .local"
    }
    if isSensitiveIPAddress(stripped) || DirectAddress.isPrivateLANHost(raw) {
      return "direct private-ip"
    }
    return "direct host"
  }

  /// Structured, non-sensitive error summary suitable for `privacy: .public` log lines.
  ///
  /// Never includes `error.localizedDescription`, `HostRequestError.message`, or
  /// `String(reflecting: error)` associated payloads.
  public static func errorSummary(_ error: any Error) -> String {
    switch error {
    case is CancellationError:
      return "CancellationError"
    case let error as HostRequestError:
      let code = safeErrorCode(error.reply?.code ?? error.code)
      return "HostRequestError(\(code))"
    case let error as URLError:
      return "URLError(\(error.code.rawValue))"
    case let error as DecodingError:
      let kind: String =
        switch error {
        case .typeMismatch: "typeMismatch"
        case .valueNotFound: "valueNotFound"
        case .keyNotFound: "keyNotFound"
        case .dataCorrupted: "dataCorrupted"
        @unknown default: "unknown"
        }
      return "DecodingError(\(kind))"
    default:
      let nsError = error as NSError
      let typeName = String(describing: type(of: error))
      let safeType = safeIdentifier(typeName) ?? "Error"
      let safeDomain = safeIdentifier(nsError.domain) ?? "unknown"
      return "\(safeType)(domain=\(safeDomain), code=\(nsError.code))"
    }
  }

  /// Scrubs sensitive network identifiers, custom URLs, tokens, emails, and user home paths from
  /// exported diagnostic log text while preserving timestamps, categories, and diagnostic codes.
  public static func scrubLog(_ text: String) -> String {
    guard !text.isEmpty else { return text }
    var result = text
    result = scrubDirectPathKeys(result)
    result = scrubURLs(result)
    result = scrubTokens(result)
    result = scrubHomePaths(result)
    result = scrubEmails(result)
    result = scrubLocalHostnames(result)
    result = scrubIPv6Addresses(result)
    result = scrubIPv4Addresses(result)
    return result
  }

  /// Returns true when `raw` is a private, LAN, VPN/CGNAT (Tailscale), loopback, link-local,
  /// unspecified, or fake-IP IPv4/IPv6 address.
  public static func isSensitiveIPAddress(_ raw: String) -> Bool {
    let candidate = stripIPv6BracketsAndZone(raw)
    guard !candidate.isEmpty else { return false }

    var ipv4 = in_addr()
    if inet_pton(AF_INET, candidate, &ipv4) == 1 {
      return isSensitiveIPv4(ipv4.s_addr)
    }

    var ipv6 = in6_addr()
    if inet_pton(AF_INET6, candidate, &ipv6) == 1 {
      return true
    }

    return false
  }

  // MARK: - Redaction passes

  private static func safeErrorCode(_ code: String) -> String {
    let isCode =
      !code.isEmpty && code.count <= 40
      && code.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-.".contains($0)) }
    return isCode ? code : "other"
  }

  private static func safeIdentifier(_ raw: String) -> String? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 80,
      trimmed.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) })
    else { return nil }
    return trimmed
  }

  private static func stripIPv6BracketsAndZone(_ raw: String) -> String {
    var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if candidate.hasPrefix("["), candidate.hasSuffix("]"), candidate.count >= 2 {
      candidate = String(candidate.dropFirst().dropLast())
    }
    if let percent = candidate.firstIndex(of: "%") {
      candidate = String(candidate[..<percent])
    }
    return candidate
  }

  private static func isSensitiveIPv4(_ networkOrderAddr: UInt32) -> Bool {
    let b0 = UInt8(networkOrderAddr & 0xff)
    let b1 = UInt8((networkOrderAddr >> 8) & 0xff)
    // 10.0.0.0/8 (RFC 1918)
    if b0 == 10 { return true }
    // 172.16.0.0/12 (RFC 1918)
    if b0 == 172 && (b1 & 0xf0) == 16 { return true }
    // 192.168.0.0/16 (RFC 1918)
    if b0 == 192 && b1 == 168 { return true }
    // 100.64.0.0/10 (RFC 6598 CGNAT / Tailscale / carrier VPN)
    if b0 == 100 && (b1 & 0xc0) == 64 { return true }
    // 169.254.0.0/16 (RFC 3927 link-local)
    if b0 == 169 && b1 == 254 { return true }
    // 127.0.0.0/8 (loopback) or 0.0.0.0/8 (unspecified)
    if b0 == 127 || b0 == 0 { return true }
    // 198.18.0.0/15 (benchmarking / VPN fake-IP pools)
    if b0 == 198 && (b1 == 18 || b1 == 19) { return true }
    return false
  }

  private static let directPathKeyRegex = try! NSRegularExpression(
    pattern: #"(?i)\bdirect\s+([^\s,;)\]"'<>]+)\s+(\d{1,5})\b"#
  )
  private static let urlRegex = try! NSRegularExpression(
    pattern: #"(?i)\b(?:https?|wss?)://[^\s"'<>)\]]+"#
  )
  private static let bearerTokenRegex = try! NSRegularExpression(
    pattern: #"(?i)\b(Bearer\s+)[A-Za-z0-9._~+/=-]{8,}"#
  )
  private static let secretTokenRegex = try! NSRegularExpression(
    pattern:
      #"\b(?:kr1\.[A-Za-z0-9._-]{8,}|eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}|sk-[A-Za-z0-9_-]{16,}|gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{16,})\b"#
  )
  private static let unixHomePathRegex = try! NSRegularExpression(
    pattern: #"(/Users/|/home/)([^/\s"'<>:;)\]]+)"#
  )
  private static let windowsHomePathRegex = try! NSRegularExpression(
    pattern: #"([A-Za-z]:\\Users\\)([^\\\s"'<>:;)\]]+)"#
  )
  private static let emailRegex = try! NSRegularExpression(
    pattern: #"\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b"#
  )
  private static let localHostnameRegex = try! NSRegularExpression(
    pattern:
      #"(?i)(?<![A-Za-z0-9_-])[A-Za-z0-9](?:[A-Za-z0-9_-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9_-]*[A-Za-z0-9])?)*\.(?:local|lan|home\.arpa|internal|localdomain|ts\.net)\.?(?::\d{1,5})?(?![A-Za-z0-9_-])"#
  )
  private static let bracketedIPv6Regex = try! NSRegularExpression(
    pattern: #"\[([0-9A-Fa-f:]+(?:\d{1,3}(?:\.\d{1,3}){3})?(?:%[A-Za-z0-9._-]+)?)\](?::(\d{1,5}))?"#
  )
  private static let bareIPv6Regex = try! NSRegularExpression(
    pattern: #"(?<![A-Za-z0-9_.])([0-9A-Fa-f:.]{2,}(?:%[A-Za-z0-9._-]+)?)(?![A-Za-z0-9_.-])"#
  )
  private static let ipv4Regex = try! NSRegularExpression(
    pattern: #"(?<![0-9.])(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?::(\d{1,5}))?(?![0-9.])"#
  )

  /// Replaces `HostReach.pathKey`-shaped `"direct <host> <port>"` strings when `<host>` looks like
  /// a hostname, IP address, or `localhost`.
  private static func scrubDirectPathKeys(_ input: String) -> String {
    replaceMatches(in: input, regex: directPathKeyRegex) { ns, match in
      let host = ns.substring(with: match.range(at: 1))
      let portStr = ns.substring(with: match.range(at: 2))
      guard let port = Int(portStr), (1...65535).contains(port) else { return nil }
      let lowered = host.lowercased()
      let looksLikeHost =
        lowered == "localhost" || host.contains(".") || host.contains(":")
      guard looksLikeHost else { return nil }
      return "direct \(redactedHost)"
    }
  }

  private static func scrubURLs(_ input: String) -> String {
    replaceMatches(in: input, regex: urlRegex) { ns, match in
      let raw = ns.substring(with: match.range)
      let trimmed = trimTrailingURLPunctuation(raw)
      let suffix = String(raw.dropFirst(trimmed.count))
      let replacement = redactURL(trimmed)
      return replacement + suffix
    }
  }

  private static func trimTrailingURLPunctuation(_ raw: String) -> String {
    var end = raw.endIndex
    while end > raw.startIndex {
      let prev = raw.index(before: end)
      let ch = raw[prev]
      if ch == "," || ch == ";" || ch == "." || ch == ":" || ch == ")" || ch == "]" || ch == "}" {
        end = prev
      } else {
        break
      }
    }
    return String(raw[..<end])
  }

  private static func redactURL(_ raw: String) -> String {
    guard let components = URLComponents(string: raw),
      let scheme = components.scheme?.lowercased(),
      ["http", "https", "ws", "wss"].contains(scheme),
      components.user == nil,
      components.password == nil,
      let host = components.host?.lowercased(),
      isOfficialKettuHost(host)
    else {
      return redactedURL
    }
    let defaultPort = (scheme == "https" || scheme == "wss") ? 443 : 80
    let portSuffix = components.port.flatMap { $0 == defaultPort ? nil : ":\($0)" } ?? ""
    var path = components.percentEncodedPath
    if path == "/" { path = "" }
    // Scrub host IDs in `/v1/hosts/<id>/...` while keeping generic official endpoints readable.
    if !path.isEmpty {
      let segments = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
      var scrubbed: [String] = []
      var redactNext = false
      for segment in segments {
        if redactNext, !segment.isEmpty {
          scrubbed.append("<redacted>")
          redactNext = false
        } else {
          scrubbed.append(segment)
          if segment == "hosts" { redactNext = true }
        }
      }
      path = scrubbed.joined(separator: "/")
    }
    return "\(scheme)://\(host)\(portSuffix)\(path)"
  }

  private static func scrubTokens(_ input: String) -> String {
    var result = replaceMatches(in: input, regex: bearerTokenRegex) { ns, match in
      ns.substring(with: match.range(at: 1)) + redactedToken
    }
    result = replaceMatches(in: result, regex: secretTokenRegex) { _, _ in redactedToken }
    return result
  }

  private static func scrubHomePaths(_ input: String) -> String {
    var result = replaceMatches(in: input, regex: unixHomePathRegex) { ns, match in
      let user = ns.substring(with: match.range(at: 2))
      if user == "<redacted>" || user == "Shared" { return nil }
      return ns.substring(with: match.range(at: 1)) + "<redacted>"
    }
    result = replaceMatches(in: result, regex: windowsHomePathRegex) { ns, match in
      let user = ns.substring(with: match.range(at: 2))
      if user == "<redacted>" || user.lowercased() == "public" { return nil }
      return ns.substring(with: match.range(at: 1)) + "<redacted>"
    }
    return result
  }

  private static func scrubEmails(_ input: String) -> String {
    replaceMatches(in: input, regex: emailRegex) { _, _ in redactedEmail }
  }

  private static func scrubLocalHostnames(_ input: String) -> String {
    replaceMatches(in: input, regex: localHostnameRegex) { _, _ in redactedHost }
  }

  private static func scrubIPv6Addresses(_ input: String) -> String {
    var result = replaceMatches(in: input, regex: bracketedIPv6Regex) { ns, match in
      let inner = ns.substring(with: match.range(at: 1))
      guard inner.contains(":") else { return nil }
      let candidate = stripIPv6BracketsAndZone(inner)
      var addr = in6_addr()
      guard inet_pton(AF_INET6, candidate, &addr) == 1 else { return nil }
      return redactedIP
    }
    result = replaceMatches(in: result, regex: bareIPv6Regex) { ns, match in
      let token = ns.substring(with: match.range(at: 1))
      var core = token
      var trailingColon = ""
      // Preserve a trailing delimiter colon on log categories or labels when not `::`.
      if core.hasSuffix(":"), !core.hasSuffix("::") {
        core.removeLast()
        trailingColon = ":"
      }
      var colonCount = 0
      for ch in core where ch == ":" { colonCount += 1 }
      guard colonCount >= 2 else { return nil }
      // Avoid matching stray `::` tokens with no hex digits.
      guard core.contains(where: \.isHexDigit) else { return nil }
      let candidate = stripIPv6BracketsAndZone(core)
      var addr = in6_addr()
      guard inet_pton(AF_INET6, candidate, &addr) == 1 else { return nil }
      return redactedIP + trailingColon
    }
    return result
  }

  private static func scrubIPv4Addresses(_ input: String) -> String {
    replaceMatches(in: input, regex: ipv4Regex) { ns, match in
      guard let o0 = Int(ns.substring(with: match.range(at: 1))), (0...255).contains(o0),
        let o1 = Int(ns.substring(with: match.range(at: 2))), (0...255).contains(o1),
        let o2 = Int(ns.substring(with: match.range(at: 3))), (0...255).contains(o2),
        let o3 = Int(ns.substring(with: match.range(at: 4))), (0...255).contains(o3)
      else { return nil }

      let hasPort: Bool
      let portRange = match.range(at: 5)
      if portRange.location != NSNotFound,
        let port = Int(ns.substring(with: portRange)),
        (1...65535).contains(port)
      {
        hasPort = true
      } else {
        hasPort = false
      }

      let addr = UInt32(o0) | (UInt32(o1) << 8) | (UInt32(o2) << 16) | (UInt32(o3) << 24)
      guard hasPort || isSensitiveIPv4(addr) else { return nil }
      return redactedIP
    }
  }

  private static func replaceMatches(
    in input: String,
    regex: NSRegularExpression,
    transform: (NSString, NSTextCheckingResult) -> String?
  ) -> String {
    let ns = input as NSString
    let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return input }
    let mutable = NSMutableString(string: input)
    for match in matches.reversed() {
      guard let replacement = transform(ns, match) else { continue }
      mutable.replaceCharacters(in: match.range, with: replacement)
    }
    return mutable as String
  }
}

/// Tracks per-computer cloud submission progress across partial failures and retries so an
/// already-submitted computer report is never re-submitted and its report ID stays visible.
public struct PhoneReportSubmissionTracker: Hashable, Sendable {
  public struct ComputerItem: Hashable, Sendable {
    public var hostId: String
    public var displayName: String
    public var reportRef: String
    public var cloudEnabled: Bool

    public init(hostId: String, displayName: String, reportRef: String, cloudEnabled: Bool) {
      self.hostId = hostId
      self.displayName = displayName
      self.reportRef = reportRef
      self.cloudEnabled = cloudEnabled
    }
  }

  public struct SubmittedComputer: Hashable, Sendable {
    public var hostId: String
    public var displayName: String
    public var reportRef: String
    public var reportId: String

    public init(hostId: String, displayName: String, reportRef: String, reportId: String) {
      self.hostId = hostId
      self.displayName = displayName
      self.reportRef = reportRef
      self.reportId = reportId
    }
  }

  private var submittedByHost: [String: SubmittedComputer] = [:]

  public init() {}

  /// Computers that still need cloud submission: cloud-enabled and not yet submitted for their
  /// current `reportRef`.
  public func pendingCloudItems(from items: [ComputerItem]) -> [ComputerItem] {
    items.filter { item in
      guard item.cloudEnabled else { return false }
      return submittedId(forHost: item.hostId, ref: item.reportRef) == nil
    }
  }

  /// Returns the submitted report ID for `hostId` if it matches the currently packed `ref`.
  public func submittedId(forHost hostId: String, ref: String) -> String? {
    guard let entry = submittedByHost[hostId], entry.reportRef == ref else { return nil }
    return entry.reportId
  }

  /// Records a successful computer report submission immediately so retries skip it.
  public mutating func recordSuccess(hostId: String, displayName: String, reportRef: String, reportId: String) {
    submittedByHost[hostId] = SubmittedComputer(
      hostId: hostId, displayName: displayName, reportRef: reportRef, reportId: reportId)
  }

  /// Returns submitted computers matching `items` in the items' display order.
  public func submittedEntries(for items: [ComputerItem]) -> [SubmittedComputer] {
    items.compactMap { item in
      guard let entry = submittedByHost[item.hostId], entry.reportRef == item.reportRef else { return nil }
      return entry
    }
  }

  /// Formats the phone report description including lines referencing every submitted computer ID.
  public func fullDescription(base: String, for items: [ComputerItem]) -> String {
    let lines = submittedEntries(for: items).map { "Logs from \($0.displayName): \($0.reportId)" }
    guard !lines.isEmpty else { return base }
    return ([base, lines.joined(separator: "\n")]).joined(separator: "\n\n")
  }

  /// Clears recorded submissions when re-packing or returning to the form.
  public mutating func reset() {
    submittedByHost = [:]
  }
}

/// Builds safe, deduplicated filenames and staging directories for combined phone + computer
/// diagnostic archive exports ("Export & share").
public enum PhoneReportArchiveLayout {
  public static let computersDirectoryName = "computers"

  /// Produces safe, unique `.zip` filenames (one per computer in order) suitable for placing inside
  /// `computers/` in an exported diagnostic archive.
  public static func computerArchiveFileNames(for displayNames: [String]) -> [String] {
    var usedLower: Set<String> = []
    return displayNames.map { raw in
      let base = sanitizeBaseName(raw)
      var candidate = "\(base).zip"
      var suffix = 2
      while !usedLower.insert(candidate.lowercased()).inserted {
        candidate = "\(base)-\(suffix).zip"
        suffix += 1
      }
      return candidate
    }
  }

  /// Populates `destinationFolder` with all files from `phoneFilesFolder` plus each selected
  /// computer's packed zip archive under `computers/<safe-name>.zip`.
  public static func writeCombinedExportStaging(
    phoneFilesFolder: URL,
    computerArchives: [(displayName: String, zip: Data)],
    to destinationFolder: URL
  ) throws {
    let manager = FileManager.default
    try manager.createDirectory(at: destinationFolder, withIntermediateDirectories: true)

    let phoneItems = try manager.contentsOfDirectory(
      at: phoneFilesFolder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    for item in phoneItems {
      try manager.copyItem(at: item, to: destinationFolder.appending(path: item.lastPathComponent))
    }

    guard !computerArchives.isEmpty else { return }
    let computersFolder = destinationFolder.appending(path: computersDirectoryName, directoryHint: .isDirectory)
    try manager.createDirectory(at: computersFolder, withIntermediateDirectories: true)

    let names = computerArchiveFileNames(for: computerArchives.map(\.displayName))
    for (name, archive) in zip(names, computerArchives) {
      try archive.zip.write(to: computersFolder.appending(path: name), options: .atomic)
    }
  }

  private static func sanitizeBaseName(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    var scalars: [Unicode.Scalar] = []
    var lastWasDash = false
    for scalar in trimmed.unicodeScalars {
      if scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "\0"
        || CharacterSet.controlCharacters.contains(scalar)
      {
        if !lastWasDash && !scalars.isEmpty {
          scalars.append("-")
          lastWasDash = true
        }
      } else if CharacterSet.whitespacesAndNewlines.contains(scalar) {
        if !lastWasDash && !scalars.isEmpty {
          scalars.append("-")
          lastWasDash = true
        }
      } else {
        scalars.append(scalar)
        lastWasDash = false
      }
    }
    var cleaned = String(String.UnicodeScalarView(scalars))
      .trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    while cleaned.contains("..") {
      cleaned = cleaned.replacingOccurrences(of: "..", with: "-")
    }
    if cleaned.count > 64 {
      cleaned = String(cleaned.prefix(64)).trimmingCharacters(in: CharacterSet(charactersIn: ".-"))
    }
    return cleaned.isEmpty ? "computer" : cleaned
  }
}
