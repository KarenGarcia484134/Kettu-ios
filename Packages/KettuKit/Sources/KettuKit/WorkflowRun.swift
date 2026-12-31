// What the card of a started workflow shows of its steps: how each stands, which one the heading
// tells of, which ones a long workflow keeps folded, and where its result shows. The desktop's card
// reads a run the same way (`workflow-run-model.ts`, `workflow-places.ts`).

/// How a step stands in the card. `cut` is a step that is not done and will not be: left out, or its
/// workflow ended before it.
public enum StepLook: Hashable, Sendable {
  case done, running, asking, stuck, held, waiting, cut
}

extension TaskStepSummary {
  /// Tells what it asks from its next question, by its round and its words. An agent that asks again
  /// at once may never show as at work in between.
  public func asked(_ question: String) -> String { "\(rounds) \(question)" }

  /// The user left it out, so the task passes through it.
  public var isSkipped: Bool { skipped == true }

  /// How the step stands; `ended` says its workflow is over.
  public func look(ended: Bool) -> StepLook {
    if isSkipped { return .cut }
    if state == .done { return .done }
    if ended { return .cut }
    if heldByUser != nil { return .held }
    return switch state {
    case .running: .running
    case .needsYou: .asking
    case .error: .stuck
    default: .waiting
    }
  }

  /// How long its latest round took, in milliseconds; nil while it has not ended.
  public var took: Double? {
    guard let from = effectiveRoundStartedAt, let endedAt else { return nil }
    return max(0, endedAt - from)
  }
}

/// The steps a running workflow's heading tells of, and how far along they are.
public struct RunFocus: Hashable, Sendable {
  public var look: StepLook
  /// The steps that stand so, in order; none between two steps.
  public var steps: [TaskStepSummary]
  /// The place of the first of them among the steps that are not left out, from 1.
  public var at: Int
  public var total: Int
}

extension TaskSummary {
  /// Whether it is over, however it ended.
  public var hasEnded: Bool { status == .done || status == .dropped || status == .cancelled }

  /// The steps that are part of the run: those the user did not leave out, and once they ended it
  /// early, only the finished ones.
  public var keptSteps: [TaskStepSummary] { steps.filter(keeps) }

  func keeps(_ step: TaskStepSummary) -> Bool {
    !step.isSkipped && (endedEarly != true || step.state == .done)
  }

  /// How many of its steps are done.
  public var doneCount: Int { steps.count { $0.state == .done && !$0.isSkipped } }

  /// The steps that were at work when the user ended it early. What they changed is there but nothing
  /// reported it, so the workflow then has no result to tell: an earlier step's would be wrong.
  public var cutShortSteps: [TaskStepSummary] {
    guard status == .done, endedEarly == true else { return [] }
    return steps.filter { $0.stoppedHalfway == true && !$0.isSkipped }
  }

  /// What the heading tells of: what waits for the user comes before what is only at work.
  public var focus: RunFocus {
    let kept = keptSteps
    let looks = kept.map { $0.look(ended: hasEnded) }
    let look = [StepLook.asking, .stuck, .held, .running].first(where: looks.contains) ?? .running
    let steps = zip(kept, looks).filter { $0.1 == look }.map(\.0)
    let first = looks.firstIndex(of: look) ?? looks.firstIndex(of: .waiting)
    return RunFocus(look: look, steps: steps, at: first.map { $0 + 1 } ?? kept.count, total: kept.count)
  }

  /// From the first of these steps' start to the last one's end, in milliseconds; nil when none ran.
  public static func took(_ steps: some Sequence<TaskStepSummary>) -> Double? {
    let from = steps.compactMap(\.startedAt).min()
    let to = steps.compactMap(\.endedAt).max()
    guard let from, let to else { return nil }
    return max(0, to - from)
  }
}

/// How many rows a long workflow folds at its start and at its end: all but the last of the steps
/// done so far, and all but the next of the ones not begun.
public struct FoldedSteps: Hashable, Sendable {
  /// Up to this many steps every one has its row.
  public static let allShown = 6

  public var before = 0
  public var after = 0

  public init(_ looks: [StepLook]) {
    guard looks.count > Self.allShown else { return }
    let head = looks.firstIndex { $0 != .done && $0 != .cut } ?? looks.count
    let before = looks[..<head].lastIndex(of: .done) ?? -1
    var tail = looks.count
    while tail > head, looks[tail - 1] == .waiting || looks[tail - 1] == .cut { tail -= 1 }
    let after = looks[tail...].firstIndex(of: .waiting).map { looks.count - $0 - 1 } ?? 0
    self.before = before > 1 ? before : 0
    self.after = after > 1 ? after : 0
  }
}

/// Where a started workflow's result shows in its conversation: in its own card while the user has
/// said nothing since, else at the end, where the conversation has gone on to.
public struct WorkflowPlace: Hashable, Sendable {
  /// The entry that tells how it ended; nil while there is none.
  public var end: String?
  /// The user wrote between its card and its end, so its result shows where that entry is.
  public var below = false
  /// The user wrote after it ended, and may have changed files since.
  public var past = false

  public init(end: String? = nil, below: Bool = false, past: Bool = false) {
    self.end = end
    self.below = below
    self.past = past
  }
}

/// The places of the workflows one conversation started, by task.
public struct WorkflowPlaces: Hashable, Sendable {
  /// What a card is known to have started: a task, nothing, or not read yet.
  public enum Started: Hashable, Sendable {
    case task(String), nothing, unread
  }

  public private(set) var byTask: [String: WorkflowPlace] = [:]
  /// The ends the thread does not draw: their cards show the results, or are still being read.
  public private(set) var hidden: Set<String> = []

  public init() {}

  /// Reads a thread in order; `started` is asked of each tool call and is nil for one with no card.
  public init(_ entries: some Sequence<ThreadEntry>, started: (ToolEntry) -> Started?) {
    // An end waits unseen for the card above it to be read, rather than showing for a moment.
    var unread = false
    for entry in entries {
      switch entry {
      case .tool(let tool):
        switch started(tool) {
        case .task(let taskId): byTask[taskId] = WorkflowPlace()
        case .unread: unread = true
        case .nothing, nil: break
        }
      case .user(let message) where message.isOwnMessage:
        unread = false
        for (taskId, place) in byTask {
          if place.end == nil { byTask[taskId]?.below = true } else { byTask[taskId]?.past = true }
        }
      case .taskDelivery(let end):
        if byTask[end.taskId] != nil {
          byTask[end.taskId]?.end = end.id
        } else if !unread {
          byTask[end.taskId] = WorkflowPlace(end: end.id, below: true)
        }
        if byTask[end.taskId]?.below != true { hidden.insert(end.id) }
      default: break
      }
    }
  }
}

extension UserEntry {
  /// Something the user wrote themselves: not a card's answer, nor a message of Kettu's or of
  /// another session's.
  fileprivate var isOwnMessage: Bool { approval != true && from == nil && kettu != true }
}
