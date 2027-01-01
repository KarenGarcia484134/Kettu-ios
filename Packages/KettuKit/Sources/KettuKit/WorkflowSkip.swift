// Which steps the user can leave out of a workflow, as the host decides it (`canSkipStep` in
// `src/shared/workflow.ts`). The host refuses what this rule does not allow, so both sides keep the
// same rule and the same cases (`workflow-skip.test.ts`).

extension Workflow {
  /// The one way on from a step that is left out: the outcome to follow when no agent is there to
  /// choose one. An arrow back and an outcome that gives the task up are no way on, and outcomes that
  /// lead to different places leave nothing to follow, so the step cannot be left out.
  public func wayForward(from stepId: String) -> WorkflowOutcome? {
    guard let step = steps.first(where: { $0.id == stepId }) else { return nil }
    let forward = step.outcomes.filter { $0.end != .dropped && !pointsBack(from: stepId, $0) }
    let places = Set(forward.map { outcome in outcome.end.map { ["end", $0.rawValue] } ?? ["to"] + outcome.to })
    return places.count == 1 ? forward[0] : nil
  }

  /// Whether a step can be left out together with the ones left out already. One step always stays,
  /// and a step that both brings branches together and splits again has to run, to merge them.
  public func canSkip(_ stepId: String, with skipped: some Sequence<String> = []) -> Bool {
    guard wayForward(from: stepId) != nil else { return false }
    let out = Set(skipped).union([stepId])
    guard !steps.allSatisfy({ out.contains($0.id) }) else { return false }
    return !out.contains { id in
      (wayForward(from: id)?.to.count ?? 0) > 1 && bringsTogether(id, skipped: out)
    }
  }

  /// Whether several branches can still be apart when they reach the step: it brings them together
  /// itself, or no agent merges them at a step before it.
  private func bringsTogether(_ stepId: String, skipped: Set<String>) -> Bool {
    let from = steps.filter { step in
      step.outcomes.contains { $0.to.contains(stepId) && !pointsBack(from: step.id, $0) }
    }
    if from.count > 1 { return true }
    return from.contains { step in
      (skipped.contains(step.id) || step.by == .you) && bringsTogether(step.id, skipped: skipped)
    }
  }

  /// As the host tells an arrow back: one to a step the workflow does not have counts as one too.
  private func pointsBack(from stepId: String, _ outcome: WorkflowOutcome) -> Bool {
    let at = stepIndex(stepId) ?? -1
    return outcome.to.contains { (stepIndex($0) ?? -1) <= at }
  }
}

/// What the user can leave out of a running task now, and what becomes of it then.
public struct TaskSkips: Hashable, Sendable {
  public let task: TaskSummary
  public let workflow: Workflow
  /// The steps left out so far.
  public let skipped: Set<String>

  /// `workflow` is the task's own where it was read; else its arrows as the summary lists them do,
  /// so a menu knows its items when it opens. Nil from a host that lists none.
  public init?(_ task: TaskSummary, workflow: Workflow? = nil) {
    guard let workflow = workflow ?? Workflow(arrowsOf: task) else { return nil }
    self.task = task
    self.workflow = workflow
    skipped = Set(task.steps.filter(\.isSkipped).map(\.id))
  }

  /// Whether the step can be left out now: it is not done, and the task can pass it.
  public func canSkip(_ stepId: String) -> Bool {
    guard task.status == .running, let step = task.steps.first(where: { $0.id == stepId }),
      step.state != .done, !step.isSkipped
    else { return false }
    return workflow.canSkip(stepId, with: skipped)
  }

  /// The steps the task goes on to when this one is left out too; none when it ends there.
  public func after(_ stepId: String) -> [String] {
    var reached: [String] = []
    var seen: Set<String> = []
    var queue = [stepId]
    while !queue.isEmpty {
      let id = queue.removeFirst()
      guard seen.insert(id).inserted else { continue }
      if id == stepId || skipped.contains(id) {
        queue += workflow.wayForward(from: id)?.to ?? []
      } else {
        reached.append(id)
      }
    }
    return reached
  }

  /// What the task does since the step was left out: the steps after it that are at work, else
  /// whichever are, such as another branch their join waits for, else the steps after it.
  public func since(_ stepId: String) -> [String] {
    let after = after(stepId)
    let atWork = task.steps.filter(\.isAtWork).map(\.id)
    let next = after.filter(atWork.contains)
    return next.isEmpty ? (atWork.isEmpty ? after : atWork) : next
  }

  /// The steps that stop when one left out comes back: those at work past it. None while the task has
  /// yet to reach it.
  public func stoppedByBringingBack(_ stepId: String) -> [String] {
    var seen: Set<String> = []
    var queue = workflow.wayForward(from: stepId)?.to ?? []
    while !queue.isEmpty {
      let id = queue.removeFirst()
      guard id != stepId, seen.insert(id).inserted else { continue }
      for outcome in workflow.steps.first(where: { $0.id == id })?.outcomes ?? []
      where !workflow.isBack(from: id, outcome) {
        queue += outcome.to
      }
    }
    return task.steps.filter { seen.contains($0.id) && $0.isAtWork }.map(\.id)
  }
}

extension TaskSummary {
  /// Whether it can end here as done, which takes a step that is done or handed in its work: without
  /// one it is a stop.
  public var canFinishEarly: Bool {
    status == .running && steps.contains { !$0.isSkipped && ($0.state == .done || $0.handedIn == true) }
  }

  /// The step it is on and of how many, among those that count; nil before any started.
  public var place: (at: Int, total: Int)? {
    guard let at, !keptSteps.isEmpty else { return nil }
    return (max(1, steps.prefix(at).count(where: keeps)), keptSteps.count)
  }

  /// The step a menu of the task is about: the one it is on, else the one that waits to start.
  public var stepAtHand: TaskStepSummary? {
    let kept = keptSteps
    let started = steps.prefix(at ?? 0).last { !$0.isSkipped }
    let active =
      kept.first { $0.heldByUser != nil } ?? kept.first { $0.state == .running }
      ?? kept.first { $0.state == .needsYou || $0.state == .error } ?? started
    if let active, active.state != .done { return active }
    return kept.first { $0.state == .waiting }
  }
}

extension TaskStepSummary {
  /// It works now, or stopped on the way.
  fileprivate var isAtWork: Bool {
    !isSkipped && (state == .running || state == .needsYou || state == .error)
  }
}

extension Workflow {
  /// A workflow with only the steps and arrows a task's summary lists.
  fileprivate init?(arrowsOf task: TaskSummary) {
    guard let edges = task.edges, !edges.isEmpty else { return nil }
    format = 1
    name = task.workflowName
    description = ""
    locales = [:]
    sendBackLimit = 0
    steps = task.steps.map { step in
      WorkflowStep(
        id: step.id, name: step.name, prompt: "", by: step.mode == "input" ? .you : .agent, handIn: .note,
        outcomes: edges.filter { $0.from == step.id }.map {
          WorkflowOutcome(name: $0.outcome, to: $0.to, end: $0.end, limit: $0.limit)
        },
        youReview: false, reviewOf: [], tools: StepTools(mcp: [], skills: []))
    }
  }
}

extension Workflow {
  /// The workflow as its chart draws it: a step left out keeps its place and only its way forward, and
  /// an arrow back shows while both of its ends remain, or once the task took it.
  public func drawn(without skipped: Set<String>, taken: (_ from: String, _ outcome: String) -> Bool) -> Workflow {
    guard !skipped.isEmpty else { return self }
    var drawn = self
    drawn.steps = steps.map { step in
      let forward = skipped.contains(step.id) ? wayForward(from: step.id) : nil
      var kept = step
      kept.outcomes = step.outcomes.compactMap { outcome in
        if taken(step.id, outcome.name) { return outcome }
        if skipped.contains(step.id) { return outcome == forward ? outcome : nil }
        guard isBack(from: step.id, outcome) else { return outcome }
        var back = outcome
        back.to.removeAll(where: skipped.contains)
        return back.to.isEmpty ? nil : back
      }
      return kept
    }
    return drawn
  }
}
