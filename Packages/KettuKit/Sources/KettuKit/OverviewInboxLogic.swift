import Foundation

/// Top-bar badge state for Overview: waiting requests take priority over ready items.
public enum OverviewBadgeState: Equatable, Sendable {
  case waiting(Int)
  case ready(Int)
  case hidden

  public static func resolve(waitingCount: Int, readyCount: Int) -> OverviewBadgeState {
    if waitingCount > 0 { return .waiting(waitingCount) }
    if readyCount > 0 { return .ready(readyCount) }
    return .hidden
  }

  public static func formattedCount(_ count: Int, cap: Int = 99) -> String {
    count > cap ? "\(cap)+" : "\(count)"
  }

  public var count: Int {
    switch self {
    case .waiting(let n), .ready(let n): n
    case .hidden: 0
    }
  }

  public var displayText: String? {
    switch self {
    case .waiting(let n), .ready(let n): Self.formattedCount(n)
    case .hidden: nil
    }
  }
}

/// Filter chips shown above the Inbox Needs you list.
public enum InboxRequestCategory: String, CaseIterable, Hashable, Sendable {
  case all, permissions, questions, plans
}

/// Semantic kind of a waiting request row in Overview Inbox.
public enum InboxRequestRowKind: Equatable, Sendable {
  case permission(PermissionRisk)
  case question
  case plan
  case other

  public var category: InboxRequestCategory {
    switch self {
    case .permission: .permissions
    case .question: .questions
    case .plan: .plans
    case .other: .all
    }
  }

  public func matches(_ filter: InboxRequestCategory) -> Bool {
    switch filter {
    case .all: true
    case .permissions:
      if case .permission = self { true } else { false }
    case .questions: self == .question
    case .plans: self == .plan
    }
  }

  public var isDestructive: Bool {
    self == .permission(.destructive)
  }
}

/// Pure formatting helpers for single-line Inbox request titles.
public enum InboxRequestFormatter {
  /// Returns the first non-empty line of a shell command for single-line mono display.
  public static func commandTitle(_ raw: String) -> String {
    for line in raw.split(whereSeparator: \.isNewline) {
      let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmed.isEmpty { return trimmed }
    }
    return raw.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  /// Extracts a plan's heading from its Markdown, falling back to the first meaningful line.
  public static func planTitle(markdown: String?) -> String? {
    guard let markdown else { return nil }
    var firstNonEmpty: String?
    for rawLine in markdown.split(whereSeparator: \.isNewline) {
      let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !trimmed.isEmpty else { continue }
      if trimmed.hasPrefix("#") {
        let stripped = trimmed.drop(while: { $0 == "#" || $0 == " " })
          .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stripped.isEmpty { return stripInlineMarkdown(stripped) }
      }
      if firstNonEmpty == nil {
        let plain = stripListPrefix(trimmed)
        if !plain.isEmpty { firstNonEmpty = stripInlineMarkdown(plain) }
      }
    }
    return firstNonEmpty
  }

  private static func stripListPrefix(_ line: String) -> String {
    if let match = line.firstMatch(of: /^(?:\d{1,3}[.)]|[-*+])\s+(?:\[[ xX]\]\s+)?(.+)$/) {
      return String(match.1).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return line
  }

  private static func stripInlineMarkdown(_ text: String) -> String {
    text.replacingOccurrences(of: "**", with: "")
      .replacingOccurrences(of: "__", with: "")
      .replacingOccurrences(of: "`", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Core metadata for one waiting request row produced from a session's `sessions.requests` response.
public struct InboxRequestRow: Equatable, Sendable {
  public var entryId: String
  public var kind: InboxRequestRowKind
  public var askedAt: Double
  public var isBatchEligible: Bool
  public var isSuggestion: Bool
  public var commandTitle: String?
  public var questionText: String?
  public var planTitle: String?

  public init(
    entryId: String, kind: InboxRequestRowKind, askedAt: Double, isBatchEligible: Bool, isSuggestion: Bool = false,
    commandTitle: String? = nil, questionText: String? = nil, planTitle: String? = nil
  ) {
    self.entryId = entryId
    self.kind = kind
    self.askedAt = askedAt
    self.isBatchEligible = isBatchEligible
    self.isSuggestion = isSuggestion
    self.commandTitle = commandTitle
    self.questionText = questionText
    self.planTitle = planTitle
  }

  /// Expands one session's waiting entries and workflow suggestions into one row per waiting request.
  public static func rows(
    entries: [ThreadEntry],
    askedAt: [String: Double]?,
    suggestions: [WorkflowSuggestion]?,
    hiddenEntryIds: Set<String> = [],
    fallbackAskedAt: Double
  ) -> [InboxRequestRow] {
    var out: [InboxRequestRow] = []
    for entry in entries {
      guard let mapped = map(entry: entry, askedAt: askedAt, fallbackAskedAt: fallbackAskedAt) else { continue }
      guard !hiddenEntryIds.contains(mapped.entryId) else { continue }
      out.append(mapped)
    }
    for suggestion in suggestions ?? [] {
      guard !hiddenEntryIds.contains(suggestion.id) else { continue }
      out.append(
        InboxRequestRow(
          entryId: suggestion.id, kind: .other, askedAt: suggestion.createdAt, isBatchEligible: false,
          isSuggestion: true))
    }
    return out
  }

  /// Computes chip counts across All, Permissions, Questions, and Plans.
  public static func filterCounts(for kinds: [InboxRequestRowKind]) -> [InboxRequestCategory: Int] {
    var counts: [InboxRequestCategory: Int] = [
      .all: kinds.count,
      .permissions: 0,
      .questions: 0,
      .plans: 0,
    ]
    for kind in kinds {
      switch kind {
      case .permission: counts[.permissions, default: 0] += 1
      case .question: counts[.questions, default: 0] += 1
      case .plan: counts[.plans, default: 0] += 1
      case .other: break
      }
    }
    return counts
  }

  private static func map(
    entry: ThreadEntry, askedAt: [String: Double]?, fallbackAskedAt: Double
  ) -> InboxRequestRow? {
    func mapTool(_ tool: ToolEntry, timestampKey: String) -> InboxRequestRow? {
      guard let permission = tool.permission, tool.permissionResult == nil else { return nil }
      let at = askedAt?[timestampKey] ?? fallbackAskedAt
      if permission.elicitation != nil {
        return InboxRequestRow(entryId: tool.id, kind: .other, askedAt: at, isBatchEligible: false)
      }
      if permission.questions?.isEmpty == false {
        let text = permission.questions?.first?.question ?? tool.question ?? tool.title
        return InboxRequestRow(
          entryId: tool.id, kind: .question, askedAt: at, isBatchEligible: false, questionText: text)
      }
      if let plan = permission.plan {
        return InboxRequestRow(
          entryId: tool.id, kind: .plan, askedAt: at, isBatchEligible: false,
          planTitle: InboxRequestFormatter.planTitle(markdown: plan.markdown))
      }
      let risk = tool.effectivePermissionRisk
      let command =
        tool.toolKind == .execute
        ? InboxRequestFormatter.commandTitle(tool.rawInput ?? tool.title)
        : nil
      return InboxRequestRow(
        entryId: tool.id, kind: .permission(risk), askedAt: at, isBatchEligible: tool.isBatchSafePermission,
        commandTitle: command)
    }

    switch entry {
    case .tool(let tool):
      return mapTool(tool, timestampKey: tool.id)
    case .botWorkRequest(let work) where work.waits:
      return mapTool(work.syntheticToolEntry, timestampKey: work.id)
    case .settingsChange(let e) where e.asked && e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .surfaceAccess(let e) where e.decision == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .deviceAccess(let e) where e.decision == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .mcpChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .botChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .botTargetAccess(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .botSshAccess(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .sshAccess(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .sshExec(let e) where e.phase == .pendingExec:
      return InboxRequestRow(
        entryId: "\(e.id):exec", kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .sshExec(let e) where e.phase == .pendingRollout:
      return InboxRequestRow(
        entryId: "\(e.id):rollout", kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .routineChange(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .projectHooks(let e) where e.decision == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .memory(let e) where (e.layer == .global || e.layer == .bot) && e.status == .proposed:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .controlAsk(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .hostRequest(let e) where e.answer == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .marketPublish(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .problemReport(let e) where e.outcome == nil:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    case .genui(let e) where e.status == .waiting:
      return InboxRequestRow(
        entryId: e.id, kind: .other, askedAt: askedAt?[e.id] ?? fallbackAskedAt, isBatchEligible: false)
    default:
      // Non-blocking project MCP cards and answered entries are excluded from Inbox waiting rows.
      return nil
    }
  }
}
