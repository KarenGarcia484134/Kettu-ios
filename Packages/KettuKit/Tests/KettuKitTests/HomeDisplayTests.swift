import Foundation
import Testing

@testable import KettuKit

@Suite("HomeDisplay ordering and sorting")
struct HomeDisplayTests {
  @Test("HomeSequenceOrder preserves saved order and appends unseen items in original order")
  func orderedAppendsUnseen() {
    let items = ["h1", "h2", "h3", "h4"]
    let ordered = HomeSequenceOrder.ordered(items, savedOrder: ["h3", "h1", "deleted"], id: { $0 })
    #expect(ordered == ["h3", "h1", "h2", "h4"])
  }

  @Test("HomeSequenceOrder move reorders visible items without losing hidden slots")
  func movePreservesHiddenSlots() {
    let saved = ["otherAccount", "mason", "friendMac", "buildBox"]
    let shown = ["mason", "friendMac", "buildBox"]
    // 将 buildBox（index 2）移动到首位（destination 0）
    let next = HomeSequenceOrder.move(from: IndexSet(integer: 2), to: 0, shownIds: shown, savedOrder: saved)
    #expect(next == ["otherAccount", "buildBox", "mason", "friendMac"])
  }

  @Test("HomeSequenceOrder move downwards handles destination offset properly")
  func moveDownwards() {
    let shown = ["a", "b", "c", "d"]
    // SwiftUI List 将 index 0 拖到 index 2 之后时，toOffset 为 3
    let next = HomeSequenceOrder.move(from: IndexSet(integer: 0), to: 3, shownIds: shown, savedOrder: shown)
    #expect(next == ["b", "c", "a", "d"])
  }

  @Test("HomeSequenceOrder seed captures visible order while preserving hidden entries")
  func seedCapturesVisualOrder() {
    let saved = ["hiddenHost/p1", "mason/a", "mason/b"]
    let shown = ["mason/b", "friend/x", "mason/a"]
    let seeded = HomeSequenceOrder.seed(shownIds: shown, savedOrder: saved)
    #expect(seeded == ["hiddenHost/p1", "mason/b", "friend/x", "mason/a"])
  }

  @Test("HomeProjectSorter sorts by custom, recent, and name accurately")
  func sortProjectsAllModes() {
    let samples = [
      HomeSortableProject(id: "m/kettu", isNoProject: false, name: "KettuAI", updatedAt: 500),
      HomeSortableProject(id: "m/:none", isNoProject: true, name: "No project", updatedAt: 200),
      HomeSortableProject(id: "m/alpha", isNoProject: false, name: "alpha", updatedAt: 100),
    ]

    let groupedCustom = HomeProjectSorter.sortProjects(
      samples, by: .custom, keepNoProjectFirstInCustom: true, descriptor: { $0 }
    )
    #expect(groupedCustom.map(\.id) == ["m/:none", "m/kettu", "m/alpha"])

    let flatCustom = HomeProjectSorter.sortProjects(
      samples, by: .custom, keepNoProjectFirstInCustom: false, descriptor: { $0 }
    )
    #expect(flatCustom.map(\.id) == ["m/kettu", "m/:none", "m/alpha"])

    let recent = HomeProjectSorter.sortProjects(
      samples, by: .recent, keepNoProjectFirstInCustom: true, descriptor: { $0 }
    )
    #expect(recent.map(\.id) == ["m/kettu", "m/:none", "m/alpha"])

    let byName = HomeProjectSorter.sortProjects(
      samples, by: .name, keepNoProjectFirstInCustom: true, descriptor: { $0 }
    )
    #expect(byName.map(\.id) == ["m/:none", "m/alpha", "m/kettu"])
  }

  @Test("HomeProjectSorter sorts hosts by custom, recent activity, and name")
  func sortHostsAllModes() {
    struct StubHost {
      let id: String
      let name: String
      let latest: Double
    }
    let hosts = [
      StubHost(id: "1", name: "Mason", latest: 100),
      StubHost(id: "2", name: "build-box", latest: 900),
      StubHost(id: "3", name: "friendMac", latest: 400),
    ]

    let custom = HomeProjectSorter.sortHosts(hosts, by: .custom, name: \.name, latestActivity: \.latest)
    #expect(custom.map(\.id) == ["1", "2", "3"])

    let recent = HomeProjectSorter.sortHosts(hosts, by: .recent, name: \.name, latestActivity: \.latest)
    #expect(recent.map(\.id) == ["2", "3", "1"])

    let byName = HomeProjectSorter.sortHosts(hosts, by: .name, name: \.name, latestActivity: \.latest)
    #expect(byName.map(\.id) == ["2", "3", "1"])
  }

  @Test("HomeProjectStyle and fold key match cross-platform contract")
  func styleAndFoldKeyContract() {
    #expect(HomeDisplayStorageKeys.projectStyle == "homeProjectStyle")
    #expect(HomeProjectStyle(rawValue: "drilldown") == .drilldown)
    #expect(HomeProjectStyle(rawValue: "tree") == .tree)
    #expect(homeProjectFoldKey(hostId: "mac", projectPath: "/repo/kettu") == "project:mac//repo/kettu")
    #expect(homeProjectFoldKey(hostId: "mac", projectPath: nil) == "project:mac/:none")
  }

  @Test("HomeTreeExpansion opens active projects by default and keeps empty projects closed")
  func treeExpansionPrefersActiveProjects() {
    let projects = [
      HomeTreeProjectMeta(id: "project:m/empty", isEmpty: true, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/p1", isEmpty: false, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/p2", isEmpty: false, hasActiveAttention: true),
      HomeTreeProjectMeta(id: "project:m/p3", isEmpty: false, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/p4", isEmpty: false, hasActiveAttention: true),
    ]
    let resolved = HomeTreeExpansion.resolve(projects: projects, savedFolds: [:])
    #expect(resolved["project:m/empty"] == false)
    #expect(resolved["project:m/p1"] == false)
    #expect(resolved["project:m/p2"] == true)
    #expect(resolved["project:m/p3"] == false)
    #expect(resolved["project:m/p4"] == true)
  }

  @Test("HomeTreeExpansion opens first two non-empty projects when everything is idle")
  func treeExpansionIdleFallbackOpensFirstTwoNonEmpty() {
    let projects = [
      HomeTreeProjectMeta(id: "project:m/empty0", isEmpty: true, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/p1", isEmpty: false, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/empty1", isEmpty: true, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/p2", isEmpty: false, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/p3", isEmpty: false, hasActiveAttention: false),
    ]
    let resolved = HomeTreeExpansion.resolve(projects: projects, savedFolds: [:])
    #expect(resolved["project:m/empty0"] == false)
    #expect(resolved["project:m/p1"] == true)
    #expect(resolved["project:m/empty1"] == false)
    #expect(resolved["project:m/p2"] == true)
    #expect(resolved["project:m/p3"] == false)
  }

  @Test("HomeTreeExpansion honors explicit saved choices while keeping empty projects closed")
  func treeExpansionHonorsSavedOverrides() {
    let projects = [
      HomeTreeProjectMeta(id: "project:m/empty", isEmpty: true, hasActiveAttention: false),
      HomeTreeProjectMeta(id: "project:m/active", isEmpty: false, hasActiveAttention: true),
      HomeTreeProjectMeta(id: "project:m/idle", isEmpty: false, hasActiveAttention: false),
    ]
    let saved: [String: Bool] = [
      "project:m/empty": true,
      "project:m/active": false,
      "project:m/idle": true,
    ]
    let resolved = HomeTreeExpansion.resolve(projects: projects, savedFolds: saved)
    // 空项目即便曾保存为展开，变空后也恒为 false
    #expect(resolved["project:m/empty"] == false)
    // 显式折叠的活跃项目维持折叠
    #expect(resolved["project:m/active"] == false)
    // 显式展开的空闲项目维持展开
    #expect(resolved["project:m/idle"] == true)
  }

  @Test("HomeTreeSessionLimiter caps to five while preserving trailing active items in original order")
  func treeSessionLimiterKeepsActiveInSight() {
    struct StubItem: Equatable {
      let id: Int
      let active: Bool
    }
    let short = (1...5).map { StubItem(id: $0, active: false) }
    #expect(HomeTreeSessionLimiter.limit(short, keepInSight: \.active) == short)

    let many = [
      StubItem(id: 1, active: false),
      StubItem(id: 2, active: true),
      StubItem(id: 3, active: false),
      StubItem(id: 4, active: false),
      StubItem(id: 5, active: false),
      StubItem(id: 6, active: false),
      StubItem(id: 7, active: true),
      StubItem(id: 8, active: false),
      StubItem(id: 9, active: true),
    ]
    let limited = HomeTreeSessionLimiter.limit(many, keepInSight: \.active)
    #expect(limited.map(\.id) == [1, 2, 3, 4, 5, 7, 9])

    let emptyResult = HomeTreeSessionLimiter.limit([StubItem](), keepInSight: \.active)
    #expect(emptyResult.isEmpty)
  }

  @Test("SessionSummary lastExecutedAt and hasBackgroundWork reflect turnStartedAt, lastTurn, and stillRunning")
  func sessionSummaryExecutionTimeAndBackgroundWork() throws {
    let json = """
      [
        {
          "id": "s-cancelled",
          "agentId": "codex",
          "projectPath": "/proj/a",
          "scratch": false,
          "status": "ready",
          "attention": "none",
          "permissionCount": 0,
          "createdAt": 10,
          "updatedAt": 100,
          "origin": "user",
          "missing": false,
          "lastTurn": { "reason": "cancelled", "endedAt": 350 }
        },
        {
          "id": "s-running",
          "agentId": "codex",
          "projectPath": "/proj/a",
          "scratch": false,
          "status": "running",
          "attention": "none",
          "permissionCount": 0,
          "createdAt": 10,
          "updatedAt": 120,
          "turnStartedAt": 500,
          "origin": "user",
          "missing": false
        },
        {
          "id": "s-bg",
          "agentId": "codex",
          "projectPath": "/proj/a",
          "scratch": false,
          "status": "ready",
          "attention": "none",
          "permissionCount": 0,
          "createdAt": 10,
          "updatedAt": 150,
          "origin": "user",
          "missing": false,
          "stillRunning": { "commands": 1, "subagents": 0, "reportsBack": false }
        }
      ]
      """
    let decoded = try JSONDecoder().decode([SessionSummary].self, from: Data(json.utf8))
    #expect(decoded[0].lastExecutedAt == 350)
    #expect(decoded[0].hasBackgroundWork == false)
    #expect(decoded[1].lastExecutedAt == 500)
    #expect(decoded[1].hasBackgroundWork == false)
    #expect(decoded[2].lastExecutedAt == 150)
    #expect(decoded[2].hasBackgroundWork == true)
  }

  @Test("HomeBotsVisibility follows A1 auto-hide when unset and honors explicit overrides")
  func homeBotsVisibilityContract() {
    #expect(HomeDisplayStorageKeys.showBots == "homeShowBots")

    // 默认自动态（未手动切换）：0 个 Bot 时不占位，有 Bot 时默认显示
    #expect(HomeBotsVisibility.resolve(preference: nil, hasBots: false) == false)
    #expect(HomeBotsVisibility.shouldShowSection(preference: nil, hasBots: false, hasOnlineHost: true) == false)
    #expect(HomeBotsVisibility.resolve(preference: nil, hasBots: true) == true)
    #expect(HomeBotsVisibility.shouldShowSection(preference: nil, hasBots: true, hasOnlineHost: false) == true)
    #expect(HomeBotsVisibility.shouldShowSection(preference: nil, hasBots: true, hasOnlineHost: true) == true)

    // 显式关闭：无论是否有 Bot 或在线主机，首页一律彻底隐藏
    #expect(HomeBotsVisibility.resolve(preference: false, hasBots: true) == false)
    #expect(HomeBotsVisibility.shouldShowSection(preference: false, hasBots: true, hasOnlineHost: true) == false)

    // 显式开启：有在线主机时允许 0 个 Bot 展示新建入口，全离线且无 Bot 时不画空壳
    #expect(HomeBotsVisibility.resolve(preference: true, hasBots: false) == true)
    #expect(HomeBotsVisibility.shouldShowSection(preference: true, hasBots: false, hasOnlineHost: true) == true)
    #expect(HomeBotsVisibility.shouldShowSection(preference: true, hasBots: false, hasOnlineHost: false) == false)
  }
}
