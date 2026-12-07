import Foundation
import Synchronization
import Testing

@testable import KettuKit

// A host's projects in its order and the No project group, in the shapes the host's
// `src/shared/agent-host.ts` writes and `src/agent-host/validate.ts` checks.

private final class RecordingChannel: HostChannel {
  private let results: [String: JSONValue]
  private let asked = Mutex<[(String, JSONValue)]>([])

  init(_ results: [String: JSONValue] = [:]) {
    self.results = results
  }

  var requests: [(method: String, params: JSONValue)] { asked.withLock { $0.map { ($0.0, $0.1) } } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    asked.withLock { $0.append((method, params)) }
    return results[method] ?? .null
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private func project(_ path: String, order: JSONValue? = nil, extra: JSONObject = [:]) -> JSONValue {
  var object: JSONObject = ["path": .string(path), "name": .string(path), "missing": false, "lastOpenedAt": 1]
  if let order { object["order"] = order }
  return .object(object.merging(extra) { _, new in new })
}

@Suite struct ProjectOrder {
  @Test func readsWhatTheHostSaysOfAProject() throws {
    let json: JSONValue = [
      "path": "/Users/me/Dev/app", "name": "app", "customName": true,
      "icon": ["kind": "icon", "value": "rocket", "color": "orange"],
      "folders": ["/Users/me/Dev/app", "/Users/me/Dev/app-docs"], "missingFolders": ["/Users/me/Dev/app-docs"],
      "missing": false, "lastOpenedAt": 1_795_000_000_000, "pinnedAt": 1_795_000_000_001, "archivedAt": nil,
      "order": 2, "sessionSort": "custom", "sessionOrder": ["s2", "t1", "s1"],
      "repositories": [
        ["path": "/Users/me/Dev/app", "name": "app", "source": "root", "git": false],
        ["path": "/Users/me/Dev/app/web", "name": "web", "source": "discovered", "git": true],
        ["path": "/Users/me/Dev/app-docs", "name": "app-docs", "source": "added", "git": false, "missing": true],
      ],
    ]
    let read = try json.decode(as: Project.self)
    #expect(read.icon == .icon(.rocket, color: .orange))
    #expect(read.folders == ["/Users/me/Dev/app", "/Users/me/Dev/app-docs"])
    #expect(read.pinnedAt == 1_795_000_000_001 && read.archivedAt == nil)
    #expect(read.order == 2 && read.movable)
    #expect(read.sessionSort == .custom && read.sessionOrder == ["s2", "t1", "s1"])
    #expect(read.repositories?.map(\.source) == ["root", "discovered", "added"])
    #expect(read.repositories?.last?.missing == true)
    #expect(read.isRepository)
  }

  @Test func tellsAHostWithoutAnOrderFromOneNotMovedYet() throws {
    let older = try project("/a").decode(as: Project.self)
    #expect(older.order == nil && !older.movable)
    #expect(older.sessionSort == nil && older.repositories == nil && !older.isRepository)
    let notMoved = try project("/a", order: .null).decode(as: Project.self)
    #expect(notMoved.order == nil && notMoved.movable)
  }

  @Test func keepsWhetherItCanBeMovedThroughTheDeviceCache() throws {
    let projects = try [project("/a"), project("/b", order: .null), project("/c", order: 0)].map {
      try $0.decode(as: Project.self)
    }
    let data = try JSONEncoder().encode(projects)
    let back = try JSONDecoder().decode([Project].self, from: data)
    #expect(back == projects)
    #expect(back.map(\.movable) == [false, true, true])
  }

  @Test func readsASortALaterHostAddsAsTheDefault() throws {
    let json = project("/a", extra: ["sessionSort": "priority"])
    #expect(try json.decode(as: Project.self).sessionSort == nil)
  }

  @Test func readsTheNoProjectGroupOnItsOwnAndWithTheProjects() throws {
    let group: JSONValue = [
      "pinnedAt": nil, "sessionSort": "name", "sessionOrder": [], "pinnedSessionSort": "pin",
      "pinnedSessionOrder": ["s1"], "pinnedProjectOrder": nil,
    ]
    let read = try group.decode(as: NoProject.self)
    #expect(read.pinnedAt == nil && read.sessionSort == .name && read.pinnedSessionSort == .pin)
    #expect(read.pinnedSessionOrder == ["s1"] && read.pinnedProjectOrder == nil)

    let changed = try HostEvent(json: ["type": "projects.changed", "projects": [project("/a")], "noProject": group])
    guard case .projectsChanged(let projects, let noProject) = changed else {
      Issue.record("not a projects event")
      return
    }
    #expect(projects.map(\.path) == ["/a"] && noProject == read)

    let older = try HostEvent(json: ["type": "projects.changed", "projects": [project("/a")]])
    guard case .projectsChanged(_, let none) = older else {
      Issue.record("not a projects event")
      return
    }
    #expect(none == nil)
  }

  @Test func keepsTheNoProjectGroupAnOlderEventLeavesOut() throws {
    var cache = HostCache()
    let group = NoProject(sessionSort: .created)
    cache.apply(
      try HostEvent(json: [
        "type": "projects.changed", "projects": [], "noProject": ["pinnedAt": nil, "sessionSort": "created"],
      ]))
    #expect(cache.noProject == group)
    cache.apply(try HostEvent(json: ["type": "projects.changed", "projects": [project("/a")]]))
    #expect(cache.noProject == group && cache.projects.map(\.path) == ["/a"])
    let saved = cache.cached()
    var reloaded = HostCache()
    reloaded.load(saved)
    #expect(reloaded.noProject == group)
  }

  @Test func movesAProjectAsTheHostDoes() throws {
    var cache = HostCache()
    cache.load(projects: try ["/a", "/b", "/c", "/d"].map { try project($0, order: .null).decode(as: Project.self) })
    var moved = cache.moveProject("/d", before: "/b")
    #expect(moved)
    #expect(cache.projects.map(\.path) == ["/a", "/d", "/b", "/c"])
    #expect(cache.projects.map(\.order) == [0, 1, 2, 3])
    moved = cache.moveProject("/a", before: nil)
    #expect(moved)
    #expect(cache.projects.map(\.path) == ["/d", "/b", "/c", "/a"])
    moved = cache.moveProject("/b", before: "/b")
    #expect(!moved)
    moved = cache.moveProject("/x", before: nil)
    #expect(!moved)
    moved = cache.moveProject("/b", before: "/x")
    #expect(!moved)
    #expect(cache.projects.map(\.path) == ["/d", "/b", "/c", "/a"])
  }

  @Test func asksTheHostToMoveAndSortInItsShapes() async throws {
    let channel = RecordingChannel(["projects.noProject": ["pinnedAt": 5, "sessionSort": "activity"]])
    let client = HostClient(channel: channel)
    try await client.moveProject("/a", before: "/b")
    try await client.moveProject("/a", before: nil)
    try await client.setSessionSort(.custom, for: .project("/a"), order: ["s1", "t1"])
    try await client.setSessionSort(.name, for: .noProject)
    try await client.setSessionSort(.pin, for: .pinned)
    let group = try await client.noProject()
    #expect(group.pinnedAt == 5 && group.sessionSort == .activity)
    let asked = channel.requests
    #expect(
      asked.map(\.method).prefix(5) == [
        "projects.move", "projects.move", "projects.setSessionSort", "projects.setSessionSort",
        "projects.setSessionSort",
      ])
    #expect(asked[0].params == ["path": "/a", "before": "/b"])
    #expect(asked[1].params == ["path": "/a", "before": nil])
    #expect(asked[2].params == ["path": "/a", "sort": "custom", "order": ["s1", "t1"]])
    #expect(asked[3].params == ["path": nil, "sort": "name"])
    #expect(asked[4].params == ["pinned": true, "sort": "pin"])
    #expect(asked[5].method == "projects.noProject")
  }

  @Test func readsWhetherABotHasWorkUnseen() throws {
    let bot: JSONValue = ["id": "b1", "name": "Dev", "unread": true]
    #expect(try bot.decode(as: BotView.self).unread)
    let older: JSONValue = ["id": "b1", "name": "Dev"]
    #expect(try older.decode(as: BotView.self).unread == false)
  }
}
