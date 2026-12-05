import Foundation
import Testing

@testable import KettuKit

@Suite struct DevicePlatformTests {
  @Test func formatsCanonicalAppleClientPlatform() {
    #expect(DevicePlatform.appleClient(systemName: "iOS", systemVersion: "27.3") == "iOS 27.3")
    #expect(DevicePlatform.appleClient(systemName: "iPadOS", systemVersion: "27.3", isPad: true) == "iPadOS 27.3")
    #expect(DevicePlatform.appleClient(systemName: "iPhone OS", systemVersion: "18.5") == "iOS 18.5")
    #expect(DevicePlatform.appleClient(systemName: "iphone os", systemVersion: "18.5") == "iOS 18.5")
    #expect(DevicePlatform.appleClient(systemName: "  iPhone   OS  ", systemVersion: " 18.5 ") == "iOS 18.5")
    #expect(DevicePlatform.appleClient(systemName: "ios", systemVersion: "26.1") == "iOS 26.1")
    #expect(DevicePlatform.appleClient(systemName: "ipados", systemVersion: "26.1", isPad: true) == "iPadOS 26.1")
    #expect(DevicePlatform.appleClient(systemName: "visionOS", systemVersion: "2.0") == "visionOS 2.0")

    // Empty or whitespace-only versions omit the trailing space.
    #expect(DevicePlatform.appleClient(systemName: "iOS", systemVersion: "") == "iOS")
    #expect(DevicePlatform.appleClient(systemName: "iOS", systemVersion: "   ") == "iOS")
    #expect(DevicePlatform.appleClient(systemName: "iPadOS", systemVersion: "", isPad: true) == "iPadOS")
    #expect(DevicePlatform.appleClient(systemName: "iPhone OS", systemVersion: "") == "iOS")

    // Empty system names fall back cleanly to iOS or iPadOS.
    #expect(DevicePlatform.appleClient(systemName: "", systemVersion: "27.3", isPad: false) == "iOS 27.3")
    #expect(DevicePlatform.appleClient(systemName: "", systemVersion: "27.3", isPad: true) == "iPadOS 27.3")
    #expect(DevicePlatform.appleClient(systemName: "   ", systemVersion: "", isPad: false) == "iOS")
    #expect(DevicePlatform.appleClient(systemName: "   ", systemVersion: "", isPad: true) == "iPadOS")

    // Control characters are stripped and overly long strings are capped to the protocol limit.
    #expect(DevicePlatform.appleClient(systemName: "iOS\u{0007}", systemVersion: "27.3\n") == "iOS 27.3")
    let oversized = DevicePlatform.appleClient(
      systemName: "iOS", systemVersion: String(repeating: "1", count: 80))
    #expect(oversized.utf16.count == DevicePlatform.maxLength)
    #expect(oversized.hasPrefix("iOS "))
  }

  @Test func formatsCanonicalAndVersionedPlatformNames() {
    #expect(DevicePlatform.name("macOS 27.0.1") == "macOS 27.0.1")
    #expect(DevicePlatform.name("iOS 26.1") == "iOS 26.1")
    #expect(DevicePlatform.name("iPadOS 26.1") == "iPadOS 26.1")
    #expect(DevicePlatform.name("Android 15") == "Android 15")
    #expect(DevicePlatform.name("Windows 10.0.26100") == "Windows 10.0.26100")
    #expect(DevicePlatform.name("Linux 6.8.0") == "Linux 6.8.0")
    #expect(DevicePlatform.name("Ubuntu 24.04.1 LTS") == "Ubuntu 24.04.1 LTS")
    #expect(DevicePlatform.name("ChromeOS") == "ChromeOS")
    #expect(DevicePlatform.name("Web") == "Web")
  }

  @Test func normalizesLegacyProcessPlatformAndHardwareLabels() {
    #expect(DevicePlatform.name("ios") == "iOS")
    #expect(DevicePlatform.name("ios 26.1") == "iOS 26.1")
    #expect(DevicePlatform.name("ipados") == "iPadOS")
    #expect(DevicePlatform.name("ipados 26.1") == "iPadOS 26.1")
    #expect(DevicePlatform.name("iPhone OS") == "iOS")
    #expect(DevicePlatform.name("iPhone OS 18.5") == "iOS 18.5")
    #expect(DevicePlatform.name("android") == "Android")
    #expect(DevicePlatform.name("android 15") == "Android 15")
    #expect(DevicePlatform.name("harmonyos") == "HarmonyOS")
    #expect(DevicePlatform.name("harmonyos 5.0") == "HarmonyOS 5.0")
    #expect(DevicePlatform.name("darwin") == "macOS")
    #expect(DevicePlatform.name("darwin 24.0.0") == "macOS 24.0.0")
    #expect(DevicePlatform.name("macos") == "macOS")
    #expect(DevicePlatform.name("macos 27.0.1") == "macOS 27.0.1")
    #expect(DevicePlatform.name("win32") == "Windows")
    #expect(DevicePlatform.name("win32 10.0.26100") == "Windows 10.0.26100")
    #expect(DevicePlatform.name("windows") == "Windows")
    #expect(DevicePlatform.name("windows 11") == "Windows 11")
    #expect(DevicePlatform.name("linux") == "Linux")
    #expect(DevicePlatform.name("linux 6.8.0") == "Linux 6.8.0")
    #expect(DevicePlatform.name("chromeos") == "ChromeOS")
    #expect(DevicePlatform.name("cros") == "ChromeOS")
    #expect(DevicePlatform.name("web") == "Web")
    #expect(DevicePlatform.name("Mac") == "macOS")
    #expect(DevicePlatform.name("iPhone") == "iOS")
    #expect(DevicePlatform.name("iPad") == "iPadOS")
  }

  @Test func preservesUnknownAndMultiWordValuesAndEmptyFallbacks() {
    #expect(DevicePlatform.name("Mac OS X 10.15") == "Mac OS X 10.15")
    #expect(DevicePlatform.name("iPhone 17") == "iPhone 17")
    #expect(DevicePlatform.name("FreeBSD 14.2") == "FreeBSD 14.2")
    #expect(DevicePlatform.name("  ios   26.1  ") == "iOS 26.1")
    #expect(DevicePlatform.name("") == "")
    #expect(DevicePlatform.name("   ") == "")
  }

  @Test func identifiesPlatformFamiliesAcrossCanonicalVersionedAndLegacyValues() {
    #expect(DevicePlatform.family("ios") == .apple)
    #expect(DevicePlatform.family("iOS 26.1") == .apple)
    #expect(DevicePlatform.family("ipados") == .apple)
    #expect(DevicePlatform.family("iPadOS 26.1") == .apple)
    #expect(DevicePlatform.family("iPhone OS 18.5") == .apple)
    #expect(DevicePlatform.family("darwin") == .apple)
    #expect(DevicePlatform.family("macOS") == .apple)
    #expect(DevicePlatform.family("macOS 27.0.1") == .apple)
    #expect(DevicePlatform.family("Mac") == .apple)
    #expect(DevicePlatform.family("Mac OS X 10.15") == .apple)
    #expect(DevicePlatform.family("iPhone") == .apple)

    #expect(DevicePlatform.family("win32") == .windows)
    #expect(DevicePlatform.family("Windows") == .windows)
    #expect(DevicePlatform.family("Windows 10.0.26100") == .windows)

    #expect(DevicePlatform.family("android") == .android)
    #expect(DevicePlatform.family("android 15") == .android)
    #expect(DevicePlatform.family("Android 15") == .android)

    #expect(DevicePlatform.family("linux") == .linux)
    #expect(DevicePlatform.family("Linux 6.8.0") == .linux)
    #expect(DevicePlatform.family("Ubuntu 24.04.1 LTS") == .linux)
    #expect(DevicePlatform.family("Fedora Linux 41") == .linux)
    #expect(DevicePlatform.family("Debian GNU/Linux 12 (bookworm)") == .linux)
    #expect(DevicePlatform.family("Red Hat Enterprise Linux 9") == .linux)
    #expect(DevicePlatform.family("NixOS 25.05") == .linux)

    #expect(DevicePlatform.family("web") == nil)
    #expect(DevicePlatform.family("ChromeOS") == nil)
    #expect(DevicePlatform.family("FreeBSD") == nil)
    #expect(DevicePlatform.family("mylinux") == nil)
    #expect(DevicePlatform.family("") == nil)
  }

  @Test func resolvesDesktopHostOSAndExcludesMobilePlatforms() {
    #expect(DevicePlatform.hostOS("macOS") == .macOS)
    #expect(DevicePlatform.hostOS("macOS 27.0.1") == .macOS)
    #expect(DevicePlatform.hostOS("macOS 27.1 (arm64)") == .macOS)
    #expect(DevicePlatform.hostOS("darwin") == .macOS)
    #expect(DevicePlatform.hostOS("macos") == .macOS)
    #expect(DevicePlatform.hostOS("Mac") == .macOS)
    #expect(DevicePlatform.hostOS("Mac OS X 10.15") == .macOS)

    #expect(DevicePlatform.hostOS("Windows") == .windows)
    #expect(DevicePlatform.hostOS("Windows 10.0.26100") == .windows)
    #expect(DevicePlatform.hostOS("win32") == .windows)

    #expect(DevicePlatform.hostOS("Linux") == .linux)
    #expect(DevicePlatform.hostOS("Linux 6.8.0") == .linux)
    #expect(DevicePlatform.hostOS("linux") == .linux)
    #expect(DevicePlatform.hostOS("Ubuntu 24.04.1 LTS") == .linux)
    #expect(DevicePlatform.hostOS("Debian GNU/Linux 12 (bookworm)") == .linux)

    #expect(DevicePlatform.hostOS("ios") == nil)
    #expect(DevicePlatform.hostOS("iOS 27.3") == nil)
    #expect(DevicePlatform.hostOS("iPadOS 27.3") == nil)
    #expect(DevicePlatform.hostOS("iPhone OS 18.5") == nil)
    #expect(DevicePlatform.hostOS("Android 15") == nil)
    #expect(DevicePlatform.hostOS("Web") == nil)
    #expect(DevicePlatform.hostOS("ChromeOS") == nil)
    #expect(DevicePlatform.hostOS("FreeBSD 14.2") == nil)
    #expect(DevicePlatform.hostOS("") == nil)
  }

  @Test func encodesCanonicalPlatformInHelloMessage() {
    let iphoneHello = helloMessage(
      ClientInfo(version: "0.1.0", platform: DevicePlatform.appleClient(systemName: "iOS", systemVersion: "27.3")))
    #expect(iphoneHello["client"]?["kind"] == .string("ios"))
    #expect(iphoneHello["client"]?["platform"] == .string("iOS 27.3"))

    let ipadHello = helloMessage(
      ClientInfo(
        version: "0.1.0",
        platform: DevicePlatform.appleClient(systemName: "iPadOS", systemVersion: "27.3", isPad: true)))
    #expect(ipadHello["client"]?["kind"] == .string("ios"))
    #expect(ipadHello["client"]?["platform"] == .string("iPadOS 27.3"))
  }
}
