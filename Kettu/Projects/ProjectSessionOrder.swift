import Foundation
import KettuKit

/// A group of a project's page: its pinned rows, a day or month of the rest, or all of the rest
/// when they are ordered by name or by hand.
struct ProjectSessionGroup: Identifiable {
  enum Kind: Hashable {
    case pinned, today, yesterday, thisWeek
    /// The first moment of the month.
    case month(Date)
    case all
  }

  let kind: Kind
  var nodes: [HomeNode]

  var id: Kind { kind }
}

/// A project's sessions and tasks in the order its computer keeps for it, as the desktop sidebar
/// lists them.
enum ProjectSessionOrder {
  /// Where rows a hand-made order does not name go: a project's new rows lead it, the Pinned
  /// group's newly pinned ones follow it.
  enum Unlisted { case top, bottom }

  /// The pinned rows first, in the Pinned group's order, then the rest by `sort`: by day while
  /// they follow activity or creation, the dates the sort reads, else as one group.
  static func groups(
    _ nodes: [HomeNode], sort: SessionSort, order: [String]?, pinnedSort: SessionSort, pinnedOrder: [String]?,
    now: Date = .now, calendar: Calendar = .current
  ) -> [ProjectSessionGroup] {
    let pinned = nodes.filter { $0.pinnedAt != nil }
    let rest = nodes.filter { $0.pinnedAt == nil }
    var groups: [ProjectSessionGroup] = []
    if !pinned.isEmpty {
      groups.append(
        ProjectSessionGroup(
          kind: .pinned, nodes: sorted(pinned, by: pinnedSort, order: pinnedOrder, unlisted: .bottom)))
    }
    let ordered = sorted(rest, by: sort, order: order, unlisted: .top)
    switch sort {
    case .activity, .created:
      for node in ordered {
        let at = sort == .created ? node.createdAt : node.updatedAt
        let kind = day(at, now: now, calendar: calendar)
        if groups.last?.kind == kind {
          groups[groups.count - 1].nodes.append(node)
        } else {
          groups.append(ProjectSessionGroup(kind: kind, nodes: [node]))
        }
      }
    default:
      if !ordered.isEmpty { groups.append(ProjectSessionGroup(kind: .all, nodes: ordered)) }
    }
    return groups
  }

  /// Today, Yesterday, earlier this week, else the month, for a time in milliseconds.
  static func day(_ ms: Double, now: Date, calendar: Calendar) -> ProjectSessionGroup.Kind {
    let date = Date(timeIntervalSince1970: ms / 1000)
    if calendar.isDate(date, inSameDayAs: now) || date > now { return .today }
    if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday)
    {
      return .yesterday
    }
    if let week = calendar.dateInterval(of: .weekOfYear, for: now), date >= week.start { return .thisWeek }
    let month = calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    return .month(month)
  }

  static func sorted(_ nodes: [HomeNode], by sort: SessionSort, order: [String]?, unlisted: Unlisted) -> [HomeNode] {
    switch sort {
    case .activity: return nodes.sorted(by: latest)
    case .created: return nodes.sorted(by: newest)
    case .pin: return nodes.sorted(by: pinOrder)
    case .name:
      return nodes.sorted { a, b in
        let compared = a.title.compare(
          b.title, options: [.caseInsensitive, .diacriticInsensitive, .numeric], locale: .current)
        if compared != .orderedSame { return compared == .orderedAscending }
        if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        return a.parentId < b.parentId
      }
    case .custom:
      var rank: [String: Int] = [:]
      for (index, id) in (order ?? []).enumerated() where rank[id] == nil { rank[id] = index }
      return nodes.sorted { a, b in
        switch (rank[a.parentId], rank[b.parentId]) {
        case (let x?, let y?): return x < y
        case (_?, nil): return unlisted == .bottom
        case (nil, _?): return unlisted == .top
        case (nil, nil): return unlisted == .top ? newest(a, b) : pinOrder(a, b)
        }
      }
    }
  }

  private static func latest(_ a: HomeNode, _ b: HomeNode) -> Bool {
    if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
    if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
    return a.parentId < b.parentId
  }

  private static func newest(_ a: HomeNode, _ b: HomeNode) -> Bool {
    if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
    if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
    return a.parentId < b.parentId
  }

  private static func pinOrder(_ a: HomeNode, _ b: HomeNode) -> Bool {
    let x = a.pinnedAt ?? 0
    let y = b.pinnedAt ?? 0
    return x != y ? x < y : a.parentId < b.parentId
  }
}

extension HomeNode {
  var createdAt: Double {
    switch kind {
    case .session(let summary): summary.createdAt
    case .task(let task): task.createdAt
    }
  }

  /// Its title or branch, or one of the rows under it, holds `query`.
  func matches(_ query: String) -> Bool {
    let sessions = [session].compactMap { $0 } + children.compactMap(\.session)
    let words = [title] + sessions.flatMap { [$0.shownTitle, $0.branch ?? ""] } + [task?.branch ?? ""]
    return words.contains { $0.localizedStandardContains(query) }
  }
}
