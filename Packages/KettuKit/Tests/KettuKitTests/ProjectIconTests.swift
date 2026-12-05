import Foundation
import Testing

@testable import KettuKit

@Suite struct ProjectIconTests {
  @Test func catalogCoversAllBuiltInIconsColorsAndCuratedEmojis() {
    #expect(ProjectIconName.allCases.count == 42)
    #expect(ProjectIconColor.allCases.count == 8)
    #expect(ProjectIconCatalog.entries.count == 42)
    #expect(ProjectIconCatalog.entries.map(\.name) == ProjectIconName.allCases)
    #expect(ProjectIconCatalog.colorSwatches.count == 9)
    #expect(ProjectIconCatalog.colorSwatches.first == .some(nil))
    #expect(ProjectIconCatalog.curatedEmojis.count == 48)
    for emoji in ProjectIconCatalog.curatedEmojis {
      #expect(ProjectIcon.isValidEmoji(emoji), "Expected curated emoji to be valid: \(emoji)")
    }
  }

  @Test func validatesSingleEmojiGraphemesAndRejectsInvalidInputs() {
    let valid: [(String, String)] = [
      ("🚀", "🚀"),
      ("  🚀  ", "🚀"),
      ("👨‍👩‍👧‍👦", "👨‍👩‍👧‍👦"),
      ("👍🏽", "👍🏽"),
      ("🇺🇸", "🇺🇸"),
      ("1️⃣", "1️⃣"),
      ("#⃣", "#⃣"),
      ("🛠️", "🛠️"),
      ("🏴󠁧󠁢󠁥󠁮󠁧󠁿", "🏴󠁧󠁢󠁥󠁮󠁧󠁿"),
    ]
    for (input, expected) in valid {
      #expect(ProjectIcon.extractSingleEmoji(input) == expected, "Input: \(input)")
    }

    let invalid = [
      "",
      "   ",
      "A",
      "1",
      "#",
      "项目",
      "🚀🔥",
      "🚀 a",
      "a 🚀",
      "🚀\n",
      "\t🚀",
      "🚀\u{007F}",
      String(repeating: "👨\u{200D}", count: 12) + "👩",
    ]
    for input in invalid {
      #expect(ProjectIcon.extractSingleEmoji(input) == nil, "Expected rejection for: \(input.debugDescription)")
    }
  }

  @Test func strictlyValidatesUntrustedPayloads() {
    #expect(
      ProjectIcon.validate(["kind": "icon", "value": "rocket", "color": "blue"])
        == .valid(.icon(.rocket, color: .blue)))
    #expect(
      ProjectIcon.validate(["kind": "icon", "value": "terminal"])
        == .valid(.icon(.terminal, color: nil)))
    #expect(
      ProjectIcon.validate(["kind": "icon", "value": "terminal", "color": nil])
        == .valid(.icon(.terminal, color: nil)))
    #expect(
      ProjectIcon.validate(["kind": "emoji", "value": " 🚀 "])
        == .valid(.emoji("🚀")))

    let badPayloads: [JSONValue] = [
      .null,
      .string("rocket"),
      .array([]),
      ["kind": "unknown", "value": "rocket"],
      ["kind": "icon", "value": "future-icon"],
      ["kind": "icon", "value": "rocket", "color": "neon"],
      ["kind": "emoji", "value": "🚀", "color": "blue"],
      ["kind": "emoji", "value": "not-emoji"],
      ["kind": "emoji", "value": "🚀🔥"],
    ]
    for payload in badPayloads {
      if case .valid = ProjectIcon.validate(payload) {
        Issue.record("Expected invalid validation for \(payload)")
      }
    }
  }

  @Test func lenientlyParsesPersistedAndFuturePayloads() {
    #expect(
      ProjectIcon.parse(["kind": "icon", "value": "globe", "color": "green"])
        == .icon(.globe, color: .green))
    // Unknown color on a known built-in icon preserves the icon and drops the color.
    #expect(
      ProjectIcon.parse(["kind": "icon", "value": "globe", "color": "future-tint"])
        == .icon(.globe, color: nil))
    // Unknown built-in icon falls back to nil (default folder).
    #expect(ProjectIcon.parse(["kind": "icon", "value": "future-glyph", "color": "blue"]) == nil)
    #expect(ProjectIcon.parse(["kind": "emoji", "value": "🦊"]) == .emoji("🦊"))
    #expect(ProjectIcon.parse(["kind": "emoji", "value": "hello"]) == nil)
    #expect(ProjectIcon.parse(.string("corrupt")) == nil)
  }

  @Test func decodesAndEncodesProjectsWithLenientIconFallback() throws {
    let rawList: JSONValue = [
      [
        "path": "/Users/dev/web",
        "name": "Web App",
        "customName": true,
        "icon": ["kind": "icon", "value": "globe", "color": "green"],
        "missing": false,
        "lastOpenedAt": 100,
      ],
      [
        "path": "/Users/dev/lab",
        "name": "lab",
        "icon": ["kind": "emoji", "value": "🧪"],
        "missing": false,
        "lastOpenedAt": 200,
      ],
      [
        "path": "/Users/dev/future",
        "name": "future",
        "icon": ["kind": "icon", "value": "unknown-v99", "color": "blue"],
        "missing": false,
        "lastOpenedAt": 300,
      ],
      [
        "path": "/Users/dev/legacy",
        "name": "legacy",
        "missing": false,
        "lastOpenedAt": 400,
      ],
    ]
    let projects: [Project] = try rawList.decode()
    #expect(projects.count == 4)
    #expect(projects[0].customName == true)
    #expect(projects[0].icon == .icon(.globe, color: .green))
    #expect(projects[1].icon == .emoji("🧪"))
    #expect(projects[2].icon == nil)
    #expect(projects[3].icon == nil)

    // Roundtrip through Foundation JSONEncoder/JSONDecoder (used by DeviceCache and ShareChoices).
    let encoded = try JSONEncoder().encode(projects)
    let decoded = try JSONDecoder().decode([Project].self, from: encoded)
    #expect(decoded == projects)

    // Encoding a default icon omits the color key on the wire.
    let noColorJSON = ProjectIcon.icon(.code, color: nil).jsonValue
    #expect(noColorJSON == ["kind": "icon", "value": "code"])
    let coloredJSON = ProjectIcon.icon(.code, color: .purple).jsonValue
    #expect(coloredJSON == ["kind": "icon", "value": "code", "color": "purple"])
  }

  @Test func upsertsProjectsInHostCacheAndPersistsThroughDeviceCache() throws {
    var cache = HostCache()
    let a = Project(path: "/p/a", name: "a", missing: false, lastOpenedAt: 1)
    let b = Project(path: "/p/b", name: "b", missing: false, lastOpenedAt: 2)
    cache.load(sessions: [], projects: [a, b], agents: [], agentOptions: [])

    let updatedA = Project(
      path: "/p/a", name: "a", icon: .icon(.rocket, color: .orange), missing: false, lastOpenedAt: 1)
    cache.upsert(project: updatedA)
    #expect(cache.projects.map(\.path) == ["/p/a", "/p/b"])
    #expect(cache.projects[0].icon == .icon(.rocket, color: .orange))

    let addedC = Project(path: "/p/c", name: "c", icon: .emoji("🦊"), missing: false, lastOpenedAt: 3)
    cache.upsert(project: addedC)
    #expect(cache.projects.map(\.path) == ["/p/a", "/p/b", "/p/c"])

    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-project-icon-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let disk = DeviceCache(folder: folder, delay: 0.01, longestWait: 0.05)
    disk.save(cache.cached(), for: "host-1")
    disk.flushNow()
    let restored = try #require(disk.lists("host-1"))
    #expect(restored.projects == cache.projects)
  }

  @Test func filtersCatalogByEnglishChineseAndMultiWordQueries() {
    #expect(ProjectIconCatalog.filterIcons(query: "").count == 42)
    #expect(ProjectIconCatalog.filterIcons(query: "终端").map(\.name).contains(.terminal))
    #expect(ProjectIconCatalog.filterIcons(query: "git branch").map(\.name) == [.gitBranch])
    #expect(ProjectIconCatalog.filterIcons(query: "数据库 sql").map(\.name) == [.database])
    #expect(ProjectIconCatalog.filterIcons(query: "definitely-not-an-icon").isEmpty)
  }

  @Test func pickerLogicTransitionsBuiltInColorAndCustomEmoji() {
    #expect(ProjectIconCatalog.pickBuiltInIcon(.flask, activeColor: .purple) == .icon(.flask, color: .purple))
    #expect(ProjectIconCatalog.pickColor(.blue, current: nil) == .icon(.folder, color: .blue))
    #expect(ProjectIconCatalog.pickColor(.red, current: .emoji("🚀")) == .icon(.folder, color: .red))
    #expect(
      ProjectIconCatalog.pickColor(.green, current: .icon(.rocket, color: .blue)) == .icon(.rocket, color: .green))
    #expect(ProjectIconCatalog.pickColor(nil, current: .icon(.rocket, color: .blue)) == .icon(.rocket, color: nil))
    #expect(ProjectIconCatalog.applyCustomEmoji("  🦊 ") == .emoji("🦊"))
    #expect(ProjectIconCatalog.applyCustomEmoji("abc") == nil)
  }
}
