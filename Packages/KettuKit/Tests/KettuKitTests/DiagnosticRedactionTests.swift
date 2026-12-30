import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import KettuKit

@Suite("Diagnostic report privacy redaction, EXIF stripping, and upload/export coordination (#1154, #1155)")
struct DiagnosticRedactionTests {

  // MARK: - Log redaction (#1154)

  @Test("Scrubs private, VPN/Tailscale, loopback, link-local, and port-qualified IPv4 addresses")
  func scrubsSensitiveIPv4Addresses() {
    let raw = """
      2026-12-29T05:09:17Z info remote: Tried 192.168.1.42, 10.24.0.8:51760, 172.16.5.9, 172.31.255.1
      2026-12-29T05:09:18Z debug remote: Tailscale 100.64.12.34 and 100.127.99.2, link-local 169.254.1.9, loopback 127.0.0.1:8080
      2026-12-29T05:09:19Z debug remote: VPN fake-IP 198.18.0.5 and external 203.0.113.7:51760
      2026-12-29T05:09:20Z notice remote: App 0.0.10 iOS 26.4.2 sessions.list failed at receive: timeout, after 5000 ms
      """
    let scrubbed = DiagnosticRedaction.scrubLog(raw)

    for leaked in [
      "192.168.1.42", "10.24.0.8", "172.16.5.9", "172.31.255.1",
      "100.64.12.34", "100.127.99.2", "169.254.1.9", "127.0.0.1",
      "198.18.0.5", "203.0.113.7",
    ] {
      #expect(!scrubbed.contains(leaked), "Leaked IPv4: \(leaked)")
    }
    // Preserve timestamps, versions, method names, and error codes.
    #expect(scrubbed.contains("2026-12-29T05:09:17Z"))
    #expect(scrubbed.contains("App 0.0.10 iOS 26.4.2"))
    #expect(scrubbed.contains("sessions.list failed at receive: timeout, after 5000 ms"))
  }

  @Test("Scrubs IPv6 ULA, Tailscale, link-local with zone, loopback, and IPv4-mapped without corrupting timestamps")
  func scrubsIPv6AddressesAndPreservesTimestamps() {
    let raw = """
      2026-12-29T05:09:17Z info remote: Direct [fd7a:115c:a1e0::1]:51760 and fe80::1a2b:3c4d:5e6f:7890%en0
      2026-12-29T05:09:18Z info remote: Mapped ::ffff:192.168.1.5 and loopback ::1 and ula fd00::42: ok
      """
    let scrubbed = DiagnosticRedaction.scrubLog(raw)

    for leaked in ["fd7a:115c:a1e0::1", "fe80::1a2b:3c4d:5e6f:7890", "%en0", "::ffff:192.168.1.5", "fd00::42"] {
      #expect(!scrubbed.contains(leaked), "Leaked IPv6: \(leaked)")
    }
    #expect(!scrubbed.contains("::1"))
    #expect(scrubbed.contains("2026-12-29T05:09:17Z"))
    #expect(scrubbed.contains("2026-12-29T05:09:18Z"))
    #expect(scrubbed.contains("info remote:"))
    #expect(scrubbed.contains(": ok"))
  }

  @Test("Scrubs .local mDNS, Tailscale .ts.net, and private LAN hostnames plus direct path keys")
  func scrubsLocalHostnamesAndDirectPathKeys() {
    let raw = """
      2026-12-29T05:09:17Z info remote: Moving the device session to direct Alice-MacBook-Pro.local 51760
      2026-12-29T05:09:18Z info remote: Keeping direct 192.168.1.42 51760 as the standby
      2026-12-29T05:09:19Z info remote: Resolving Bob-Studio.local:51760 and workstation.tail1a2b3.ts.net and router.lan
      2026-12-29T05:09:20Z info remote: Moving the device session to direct home.example-ddns.org 51760
      2026-12-29T05:09:21Z info remote: Direct attempt 2 succeeded
      """
    let scrubbed = DiagnosticRedaction.scrubLog(raw)

    for leaked in [
      "Alice-MacBook-Pro.local", "192.168.1.42", "Bob-Studio.local",
      "workstation.tail1a2b3.ts.net", "router.lan", "home.example-ddns.org",
    ] {
      #expect(!scrubbed.contains(leaked), "Leaked hostname: \(leaked)")
    }
    #expect(scrubbed.contains("direct <redacted-host>"))
    #expect(scrubbed.contains("Direct attempt 2 succeeded"))
  }

  @Test("Scrubs self-hosted relay URLs and credentials while preserving clean official Kettu origins")
  func scrubsSelfHostedRelayURLsAndPreservesOfficialOrigins() {
    let raw = """
      2026-12-29T05:09:17Z debug remote: Relays to try (auto): [https://relay.kettu.sh, https://us-west.relay.kettu.sh, https://relay.mycompany.org:8443, http://192.168.1.9:8080]
      2026-12-29T05:09:18Z info remote: Joined https://relay.kettu.sh/v1/hosts/abcdefghijklmnop2345672345/connect?token=secret#frag
      2026-12-29T05:09:19Z warning remote: Rejected https://alice:hunter2@relay.kettu.sh and https://kettu.sh.evil.example/relay
      """
    let scrubbed = DiagnosticRedaction.scrubLog(raw)

    #expect(scrubbed.contains("https://relay.kettu.sh"))
    #expect(scrubbed.contains("https://us-west.relay.kettu.sh"))
    #expect(scrubbed.contains("https://relay.kettu.sh/v1/hosts/<redacted>/connect"))
    for leaked in [
      "relay.mycompany.org", "192.168.1.9", "abcdefghijklmnop2345672345",
      "token=secret", "#frag", "alice:hunter2", "kettu.sh.evil.example",
    ] {
      #expect(!scrubbed.contains(leaked), "Leaked URL detail: \(leaked)")
    }
  }

  @Test("Scrubs tokens, home paths, and email addresses")
  func scrubsTokensHomePathsAndEmails() {
    let raw = """
      Authorization: Bearer supersecret_token_value_12345
      Relay token kr1.eyJob3N0IjoiYWJjIn0.signature123456
      JWT eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcDEF1234567890
      Path /Users/alice/Projects/secret and /home/bob/work and C:\\Users\\carol\\repo
      Contact alice@example.com
      """
    let scrubbed = DiagnosticRedaction.scrubLog(raw)

    for leaked in [
      "supersecret_token_value_12345",
      "kr1.eyJob3N0IjoiYWJjIn0.signature123456",
      "eyJhbGciOiJIUzI1NiJ9",
      "/Users/alice/",
      "/home/bob/",
      "C:\\Users\\carol\\",
      "alice@example.com",
    ] {
      #expect(!scrubbed.contains(leaked), "Leaked secret/PII: \(leaked)")
    }
    #expect(scrubbed.contains("Bearer <redacted-token>"))
    #expect(scrubbed.contains("/Users/<redacted>/Projects/secret"))
    #expect(scrubbed.contains("/home/<redacted>/work"))
    #expect(scrubbed.contains("C:\\Users\\<redacted>\\repo"))
    #expect(scrubbed.contains("<redacted-email>"))
  }

  @Test("HostReach.redactedPathKey and redactRelayOrigin never expose private IPs, .local names, or custom relays")
  func redactsHostReachAndRelayOrigins() {
    let localReach = HostReach.direct(DirectAddress(host: "Alice-MacBook.local", port: 51760))
    #expect(localReach.redactedPathKey == "direct .local")
    #expect(!localReach.redactedPathKey.contains("Alice"))

    let lanReach = HostReach.direct(DirectAddress(host: "192.168.1.42", port: 51760))
    #expect(lanReach.redactedPathKey == "direct private-ip")
    #expect(!lanReach.redactedPathKey.contains("192.168"))

    let tailscaleReach = HostReach.direct(DirectAddress(host: "100.64.5.6", port: 51760))
    #expect(tailscaleReach.redactedPathKey == "direct private-ip")

    let externalReach = HostReach.direct(DirectAddress(host: "203.0.113.10", port: 51760))
    #expect(externalReach.redactedPathKey == "direct host")
    #expect(!externalReach.redactedPathKey.contains("203.0.113.10"))

    let ownRelay = HostReach.relay(
      origin: "https://relay.private.example:8443", region: nil, regionNames: [:], own: true)
    #expect(ownRelay.redactedPathKey == "relay <custom-relay>")
    #expect(!ownRelay.redactedPathKey.contains("private.example"))

    let officialRegion = HostReach.relay(
      origin: "https://203.0.113.99", region: "us-west", regionNames: [:], own: false)
    #expect(officialRegion.redactedPathKey == "relay us-west")
    #expect(!officialRegion.redactedPathKey.contains("203.0.113.99"))

    let officialMain = HostReach.relay(
      origin: "https://relay.kettu.sh", region: nil, regionNames: [:], own: false)
    #expect(officialMain.redactedPathKey == "relay https://relay.kettu.sh")

    #expect(
      DiagnosticRedaction.redactRelayOrigin("https://relay.kettu.sh", sendsToken: true) == "https://relay.kettu.sh")
    #expect(
      DiagnosticRedaction.redactRelayOrigin("https://relay.kettu.sh", sendsToken: false) == "<custom-relay>")
    #expect(
      DiagnosticRedaction.redactRelayOrigin("https://selfhosted.example.org", sendsToken: true) == "<custom-relay>")
  }

  @Test("errorSummary omits raw host/provider messages and Swift error associated values")
  func redactsErrorSummaries() {
    let hostError = HostRequestError(
      code: "provider_error",
      message: "OpenAI key sk-1234567890abcdef rejected for /Users/alice/secret-prompt"
    )
    let hostSummary = DiagnosticRedaction.errorSummary(hostError)
    #expect(hostSummary == "HostRequestError(provider_error)")
    #expect(!hostSummary.contains("sk-1234567890abcdef"))
    #expect(!hostSummary.contains("alice"))

    let verboseCodeError = HostRequestError(code: "raw prompt words with spaces", message: "secret")
    #expect(DiagnosticRedaction.errorSummary(verboseCodeError) == "HostRequestError(other)")

    struct PrivatePayloadError: Error {
      let secretPrompt: String
      let endpoint: String
    }
    let opaque = PrivatePayloadError(secretPrompt: "my private code", endpoint: "https://internal.corp")
    let opaqueSummary = DiagnosticRedaction.errorSummary(opaque)
    #expect(!opaqueSummary.contains("my private code"))
    #expect(!opaqueSummary.contains("internal.corp"))
    #expect(opaqueSummary.contains("PrivatePayloadError"))
  }

  // MARK: - Photo EXIF/GPS metadata stripping (#1154)

  @Test("stripImageMetadata removes EXIF, GPS, TIFF, IPTC metadata and bakes EXIF orientation into pixels")
  func stripsEXIFAndGPSMetadataFromJPEGAndPNG() throws {
    let jpegWithMetadata = try Self.makeImageWithEXIFAndGPS(
      type: .jpeg,
      width: 40,
      height: 20,
      orientation: 6  // 90 deg CW: display dimensions become 20 x 40
    )

    // Verify source genuinely contains GPS + EXIF + TIFF metadata before stripping.
    let beforeSource = try #require(CGImageSourceCreateWithData(jpegWithMetadata as CFData, nil))
    let beforeProps = try #require(CGImageSourceCopyPropertiesAtIndex(beforeSource, 0, nil) as? [CFString: Any])
    #expect(beforeProps[kCGImagePropertyGPSDictionary] != nil)
    #expect(beforeProps[kCGImagePropertyExifDictionary] != nil)

    let sanitized = try #require(PhotoLibraryAttachment.stripImageMetadata(from: jpegWithMetadata))
    #expect(sanitized.fileExtension == "jpg")

    let allowedExifKeys: Set<String> = [
      kCGImagePropertyExifColorSpace as String,
      kCGImagePropertyExifPixelXDimension as String,
      kCGImagePropertyExifPixelYDimension as String,
    ]

    let afterSource = try #require(CGImageSourceCreateWithData(sanitized.data as CFData, nil))
    let afterProps = try #require(CGImageSourceCopyPropertiesAtIndex(afterSource, 0, nil) as? [CFString: Any])
    #expect(afterProps[kCGImagePropertyGPSDictionary] == nil)
    #expect(afterProps[kCGImagePropertyIPTCDictionary] == nil)
    #expect(afterProps[kCGImagePropertyMakerAppleDictionary] == nil)
    if let exif = afterProps[kCGImagePropertyExifDictionary] as? [String: Any] {
      #expect(Set(exif.keys).isSubset(of: allowedExifKeys), "Unexpected EXIF keys retained: \(exif.keys)")
    }
    if let tiff = afterProps[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
      #expect(tiff[kCGImagePropertyTIFFMake] == nil)
      #expect(tiff[kCGImagePropertyTIFFModel] == nil)
      #expect(tiff[kCGImagePropertyTIFFSoftware] == nil)
    }
    let rawASCII = String(decoding: sanitized.data, as: UTF8.self)
    #expect(!rawASCII.contains("Sensitive EXIF comment"))
    #expect(!rawASCII.contains("iPhone 17 Pro"))
    #expect(!rawASCII.contains("2026:12:29"))
    // Orientation 6 was physically applied into the output pixel dimensions (40x20 -> 20x40).
    let afterImage = try #require(CGImageSourceCreateImageAtIndex(afterSource, 0, nil))
    #expect(afterImage.width == 20)
    #expect(afterImage.height == 40)

    // PNG with EXIF/GPS stays PNG and strips all metadata.
    let pngWithMetadata = try Self.makeImageWithEXIFAndGPS(type: .png, width: 16, height: 16, orientation: 1)
    let sanitizedPNG = try #require(PhotoLibraryAttachment.stripImageMetadata(from: pngWithMetadata))
    #expect(sanitizedPNG.fileExtension == "png")
    let afterPNGSource = try #require(CGImageSourceCreateWithData(sanitizedPNG.data as CFData, nil))
    let afterPNGProps = try #require(CGImageSourceCopyPropertiesAtIndex(afterPNGSource, 0, nil) as? [CFString: Any])
    #expect(afterPNGProps[kCGImagePropertyGPSDictionary] == nil)
    #expect(afterPNGProps[kCGImagePropertyIPTCDictionary] == nil)
    if let pngExif = afterPNGProps[kCGImagePropertyExifDictionary] as? [String: Any] {
      #expect(Set(pngExif.keys).isSubset(of: allowedExifKeys), "Unexpected PNG EXIF keys retained: \(pngExif.keys)")
    }
    let rawPNGASCII = String(decoding: sanitizedPNG.data, as: UTF8.self)
    #expect(!rawPNGASCII.contains("Sensitive EXIF comment"))
    #expect(!rawPNGASCII.contains("iPhone 17 Pro"))

    // Corrupted / non-image bytes fail closed (return nil rather than leaking raw bytes).
    #expect(PhotoLibraryAttachment.stripImageMetadata(from: Data("not an image".utf8)) == nil)
  }

  private static func makeImageWithEXIFAndGPS(
    type: UTType, width: Int, height: Int, orientation: Int
  ) throws -> Data {
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let context = try #require(
      CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: width * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      ))
    context.setFillColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1.0)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let cgImage = try #require(context.makeImage())

    let out = NSMutableData()
    let destination = try #require(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
    let properties: [CFString: Any] = [
      kCGImagePropertyOrientation: orientation,
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifUserComment: "Sensitive EXIF comment",
        kCGImagePropertyExifDateTimeOriginal: "2026:12:29 05:09:17",
      ],
      kCGImagePropertyGPSDictionary: [
        kCGImagePropertyGPSLatitude: 37.7749,
        kCGImagePropertyGPSLatitudeRef: "N",
        kCGImagePropertyGPSLongitude: 122.4194,
        kCGImagePropertyGPSLongitudeRef: "W",
      ],
      kCGImagePropertyTIFFDictionary: [
        kCGImagePropertyTIFFMake: "Apple",
        kCGImagePropertyTIFFModel: "iPhone 17 Pro",
        kCGImagePropertyTIFFSoftware: "iOS 26.4",
      ],
    ]
    CGImageDestinationAddImage(destination, cgImage, properties as CFDictionary)
    #expect(CGImageDestinationFinalize(destination))
    return out as Data
  }

  // MARK: - Cloud gating, retry deduplication, and combined export (#1155)

  @Test("PhoneReportSubmissionTracker excludes cloud-disabled hosts and skips already-submitted hosts on retry")
  func submissionTrackerRespectsCloudEnabledAndDeduplicatesRetries() {
    var tracker = PhoneReportSubmissionTracker()
    let items = [
      PhoneReportSubmissionTracker.ComputerItem(
        hostId: "h1", displayName: "Mac Studio", reportRef: "ref-1", cloudEnabled: true),
      PhoneReportSubmissionTracker.ComputerItem(
        hostId: "h2", displayName: "Local Mini", reportRef: "ref-2", cloudEnabled: false),
      PhoneReportSubmissionTracker.ComputerItem(
        hostId: "h3", displayName: "Work Laptop", reportRef: "ref-3", cloudEnabled: true),
    ]

    // Initially only cloud-enabled hosts are pending.
    #expect(tracker.pendingCloudItems(from: items).map(\.hostId) == ["h1", "h3"])

    // Simulate h1 succeeding before h3 fails.
    tracker.recordSuccess(hostId: "h1", displayName: "Mac Studio", reportRef: "ref-1", reportId: "KR-AAAAAA")
    #expect(tracker.submittedId(forHost: "h1", ref: "ref-1") == "KR-AAAAAA")
    // Retry must skip h1 and only attempt h3 (h2 stays excluded because cloudEnabled == false).
    #expect(tracker.pendingCloudItems(from: items).map(\.hostId) == ["h3"])

    // Simulate h3 succeeding on retry before phone upload fails.
    tracker.recordSuccess(hostId: "h3", displayName: "Work Laptop", reportRef: "ref-3", reportId: "KR-BBBBBB")
    #expect(tracker.pendingCloudItems(from: items).isEmpty)

    // Final retry of phone upload includes both submitted computer IDs in display order.
    let desc = tracker.fullDescription(base: "Something froze", for: items)
    #expect(
      desc == """
        Something froze

        Logs from Mac Studio: KR-AAAAAA
        Logs from Work Laptop: KR-BBBBBB
        """)

    // A newly packed report ref invalidates previous submission state for that host.
    let repacked = [
      PhoneReportSubmissionTracker.ComputerItem(
        hostId: "h1", displayName: "Mac Studio", reportRef: "ref-1-new", cloudEnabled: true)
    ]
    #expect(tracker.submittedId(forHost: "h1", ref: "ref-1-new") == nil)
    #expect(tracker.pendingCloudItems(from: repacked).map(\.hostId) == ["h1"])

    tracker.reset()
    #expect(tracker.submittedId(forHost: "h1", ref: "ref-1") == nil)
  }

  @Test("PhoneReportArchiveLayout sanitizes computer names, deduplicates collisions, and bundles all selected archives")
  func combinedExportStagingIncludesPhoneAndSelectedComputerArchives() throws {
    let names = PhoneReportArchiveLayout.computerArchiveFileNames(for: [
      "Alice's MacBook Pro",
      "Alice's MacBook Pro",
      "../weird/name:1",
      "   ",
    ])
    #expect(names == ["Alice's-MacBook-Pro.zip", "Alice's-MacBook-Pro-2.zip", "weird-name-1.zip", "computer.zip"])

    let fm = FileManager.default
    let root = fm.temporaryDirectory.appending(
      path: "kettu-test-export-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? fm.removeItem(at: root) }
    let phoneDir = root.appending(path: "phone", directoryHint: .isDirectory)
    let exportDir = root.appending(path: "export", directoryHint: .isDirectory)
    try fm.createDirectory(at: phoneDir, withIntermediateDirectories: true)

    try Data("{\"app\":\"0.0.10\"}".utf8).write(to: phoneDir.appending(path: "device.json"))
    try Data("scrubbed log line".utf8).write(to: phoneDir.appending(path: "log.txt"))

    let macZip = Data("PK\u{03}\u{04}mac".utf8)
    let linuxZip = Data("PK\u{03}\u{04}linux".utf8)
    try PhoneReportArchiveLayout.writeCombinedExportStaging(
      phoneFilesFolder: phoneDir,
      computerArchives: [
        (displayName: "Mac Studio", zip: macZip),
        (displayName: "Mac Studio", zip: linuxZip),
      ],
      to: exportDir
    )

    #expect(try Data(contentsOf: exportDir.appending(path: "device.json")) == Data("{\"app\":\"0.0.10\"}".utf8))
    #expect(try Data(contentsOf: exportDir.appending(path: "log.txt")) == Data("scrubbed log line".utf8))
    let computersDir = exportDir.appending(
      path: PhoneReportArchiveLayout.computersDirectoryName, directoryHint: .isDirectory)
    #expect(try Data(contentsOf: computersDir.appending(path: "Mac-Studio.zip")) == macZip)
    #expect(try Data(contentsOf: computersDir.appending(path: "Mac-Studio-2.zip")) == linuxZip)
  }
}
