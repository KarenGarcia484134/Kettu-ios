import Foundation
import Testing

@testable import KettuKit

private func makeArchived(
  _ id: String,
  title: String? = "Session",
  agentId: String = "antigravity",
  projectPath: String = "/Users/dev/KettuAI",
  scratch: Bool = false,
  branch: String? = nil,
  archivedAt: Double
) throws -> SessionSummary {
  let json: JSONValue = [
    "id": .string(id),
    "agentId": .string(agentId),
    "projectPath": .string(projectPath),
    "scratch": .bool(scratch),
    "title": title.map(JSONValue.string) ?? nil,
    "status": "ready",
    "attention": "none",
    "permissionCount": 0,
    "createdAt": .double(archivedAt - 10_000),
    "updatedAt": .double(archivedAt - 1_000),
    "parentId": nil,
    "origin": "user",
    "description": nil,
    "missing": false,
    "branch": branch.map(JSONValue.string) ?? nil,
    "pr": nil,
    "model": nil,
    "pinnedAt": nil,
    "archivedAt": .double(archivedAt),
  ]
  return try json.decode()
}

@Suite struct ArchivedSessionsModelTests {
  private let projectNames: [String: String] = [
    "/Users/dev/KettuAI": "KettuAI",
    "/Users/dev/ios": "ios",
  ]
  private let agentNames: [String: String] = [
    "antigravity": "Google Antigravity",
    "claude-code": "Claude Code",
    "codex": "Codex",
  ]

  @Test func filtersByProjectAgentAndMultiWordQuery() throws {
    let sessions = [
      try makeArchived(
        "s1", title: "iOS 输入框遮挡与细节调整", agentId: "antigravity", projectPath: "/Users/dev/KettuAI",
        branch: "fix/keyboard-inset", archivedAt: 5000),
      try makeArchived(
        "s2", title: "高保真界面设计稿", agentId: "claude-code", projectPath: "/Users/dev/KettuAI",
        archivedAt: 4000),
      try makeArchived(
        "s3", title: "iOS 归档交互", agentId: "codex", projectPath: "/Users/dev/ios",
        archivedAt: 3000),
      try makeArchived(
        "s4", title: "随手查 SwiftUI 材质", agentId: "antigravity", projectPath: "/tmp/scratch",
        scratch: true, archivedAt: 2000),
    ]

    let byProject = ArchivedSessionsModel.filter(
      sessions,
      project: .project("/Users/dev/KettuAI"),
      agentId: nil,
      query: "",
      projectName: { projectNames[$0] ?? $0 },
      agentName: { $0.flatMap { agentNames[$0] } ?? "" }
    )
    #expect(byProject.map(\.id) == ["s1", "s2"])

    let scratchOnly = ArchivedSessionsModel.filter(
      sessions,
      project: .noProject,
      agentId: nil,
      query: "",
      projectName: { projectNames[$0] ?? $0 },
      agentName: { $0.flatMap { agentNames[$0] } ?? "" }
    )
    #expect(scratchOnly.map(\.id) == ["s4"])

    let combined = ArchivedSessionsModel.filter(
      sessions,
      project: .all,
      agentId: "antigravity",
      query: "ios keyboard",
      projectName: { projectNames[$0] ?? $0 },
      agentName: { $0.flatMap { agentNames[$0] } ?? "" }
    )
    #expect(combined.map(\.id) == ["s1"])
  }

  @Test func groupsByTodayYesterdayThisWeekAndMonth() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.firstWeekday = 2  // 周一为每周第一天

    // 2026-12-04（周五）14:00 UTC
    let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 14))!
    let todayMs =
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 10))!.timeIntervalSince1970 * 1000
    let yesterdayMs =
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 20))!.timeIntervalSince1970 * 1000
    let thisWeekMs =
      calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 9))!.timeIntervalSince1970 * 1000
    let novMs =
      calendar.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 18))!.timeIntervalSince1970 * 1000
    let novStart = calendar.date(from: DateComponents(year: 2026, month: 11, day: 1))!

    let sessions = [
      try makeArchived("today-1", archivedAt: todayMs),
      try makeArchived("today-2", archivedAt: todayMs - 60_000),
      try makeArchived("yest-1", archivedAt: yesterdayMs),
      try makeArchived("week-1", archivedAt: thisWeekMs),
      try makeArchived("nov-1", archivedAt: novMs),
    ]

    let groups = ArchivedSessionsModel.groupByDate(sessions, now: now, calendar: calendar)
    #expect(groups.map(\.bucket) == [.today, .yesterday, .thisWeek, .month(novStart)])
    #expect(groups[0].sessions.map(\.id) == ["today-1", "today-2"])
    #expect(groups[1].sessions.map(\.id) == ["yest-1"])
    #expect(groups[2].sessions.map(\.id) == ["week-1"])
    #expect(groups[3].sessions.map(\.id) == ["nov-1"])
  }

  @Test func buildsSortedProjectAndAgentFacets() throws {
    let sessions = [
      try makeArchived("s1", agentId: "antigravity", projectPath: "/Users/dev/KettuAI", archivedAt: 5000),
      try makeArchived("s2", agentId: "antigravity", projectPath: "/Users/dev/KettuAI", archivedAt: 4000),
      try makeArchived("s3", agentId: "claude-code", projectPath: "/Users/dev/ios", archivedAt: 3000),
      try makeArchived("s4", agentId: "claude-code", projectPath: "/tmp/s", scratch: true, archivedAt: 2000),
    ]

    let projects = ArchivedSessionsModel.projectFacets(
      sessions,
      projectName: { projectNames[$0] ?? $0 },
      noProjectLabel: "No project"
    )
    #expect(projects.map(\.filter) == [.project("/Users/dev/KettuAI"), .project("/Users/dev/ios"), .noProject])
    #expect(projects.map(\.count) == [2, 1, 1])

    let agents = ArchivedSessionsModel.agentFacets(
      sessions,
      agentName: { $0.flatMap { agentNames[$0] } ?? "" }
    )
    // 同为 2 条时按名称升序：Claude Code 在 Google Antigravity 之前
    #expect(agents.map(\.agentId) == ["claude-code", "antigravity"])
    #expect(agents.map(\.count) == [2, 2])
  }
}
