import KettuKit
import SwiftUI

/// The words of a started workflow's card, the same as the desktop's.
enum RunWords {
  /// "Step 4 of 5", or which step waits for the user, stopped or is stuck.
  static func place(_ focus: RunFocus) -> String {
    let at = focus.at
    return switch focus.look {
    case .asking:
      String(localized: "workflow.run.askAt", defaultValue: "Step \(at) is waiting for you")
    case .stuck: String(localized: "workflow.run.stuckAt", defaultValue: "Step \(at) is stuck")
    case .held: String(localized: "workflow.run.heldAt", defaultValue: "Stopped at step \(at)")
    default: String(localized: "workflow.run.at", defaultValue: "Step \(at) of \(focus.total)")
    }
  }

  /// "All 5 steps done · 18 min", "Finished at “Test” · 9 min" or "Stopped · 3 steps done".
  static func ended(_ status: TaskStatus, steps: Int, early: String?, took: Double?) -> String {
    let time = took.map(TaskWords.time)
    let how: String
    switch status {
    case .cancelled:
      return steps > 0
        ? String(localized: "workflow.run.stopped", defaultValue: "Stopped · \(steps) steps done")
        : String(localized: "Stopped")
    case .dropped: how = String(localized: "Not worth doing")
    default:
      how =
        early.map { String(localized: "workflow.run.doneEarly", defaultValue: "Finished at \u{201C}\($0)\u{201D}") }
        ?? String(localized: "workflow.run.done", defaultValue: "All \(steps) steps done")
    }
    return [how, time].compactMap(\.self).joined(separator: " · ")
  }

  static func firstDone(_ count: Int) -> String {
    String(localized: "workflow.run.firstDone", defaultValue: "First \(count) steps done")
  }

  static func moreSteps(_ count: Int) -> String {
    String(localized: "workflow.run.moreSteps", defaultValue: "\(count) more steps")
  }

  /// "“Edit” was stopped halfway. The changed files are kept, not committed yet."
  static func halfway(_ steps: [String], uncommitted: Bool) -> String {
    let names = TaskWords.quoted(steps)
    let stopped =
      steps.count == 1
      ? String(localized: "workflow.run.halfway", defaultValue: "\(names) was stopped halfway.")
      : String(localized: "workflow.run.halfwaySeveral", defaultValue: "\(names) were stopped halfway.")
    let kept =
      uncommitted
      ? String(
        localized: "workflow.run.halfwayUncommitted", defaultValue: "The changed files are kept, not committed yet.")
      : String(localized: "workflow.run.halfwayKept", defaultValue: "The changed files are kept.")
    return [stopped, kept].joined(separator: String(localized: "workflow.run.halfwayJoin", defaultValue: " "))
  }

  static func open(_ step: String) -> String {
    String(localized: "workflow.run.open", defaultValue: "Open \u{201C}\(step)\u{201D}")
  }

  /// What stands under the name of a step that is not at work; nil when there is nothing to say.
  static func under(_ step: TaskStepSummary, _ look: StepLook) -> String? {
    switch look {
    case .done: step.did
    case .held:
      step.heldByUser == .talking
        ? String(localized: "workflow.run.talking", defaultValue: "Let it go on when you are done.")
        : String(localized: "workflow.run.youStopped", defaultValue: "You stopped it")
    case .cut:
      step.isSkipped
        ? String(localized: "workflow.run.skipped", defaultValue: "You said to leave it out")
        : step.stoppedHalfway == true
          ? String(localized: "workflow.run.unfinished", defaultValue: "Not finished")
          : String(localized: "workflow.run.notRun", defaultValue: "Not run")
    default: nil
    }
  }

  /// How the step stands, for VoiceOver, which does not see its mark.
  static func state(_ look: StepLook) -> String? {
    switch look {
    case .done: String(localized: "Done")
    case .running: String(localized: "Running")
    case .held: String(localized: "Stopped")
    case .asking: String(localized: "Needs you")
    case .stuck: String(localized: "Stuck")
    case .waiting: String(localized: "Not started")
    case .cut: nil
    }
  }
}

/// What waits for the user in a step, and what the button beside it does.
struct StepHelp: Equatable {
  enum Press {
    /// Opens the field under the step.
    case answer
    /// Opens the step's session, or the task's page for what is answered there.
    case openSession, openTask
    case retry
  }

  var text: String
  var press: Press
  /// It asks something, if only in its session.
  var asks = false

  var button: String {
    switch press {
    case .answer: String(localized: "workflow.run.answer", defaultValue: "Answer")
    case .retry: String(localized: "Retry")
    case .openSession, .openTask:
      asks
        ? String(localized: "workflow.run.answer", defaultValue: "Answer")
        : String(localized: "workflow.run.openStep", defaultValue: "Open step")
    }
  }

  /// What `step` needs of the user, read from the task once it is there; nil while it needs nothing.
  @MainActor
  static func of(_ step: TaskStepSummary, look: StepLook, name: String, view: TaskView?, host: HostModel) -> StepHelp? {
    guard look == .asking || look == .stuck else { return nil }
    let need = view?.needs.first { $0.stepId == step.id }
    if look == .stuck {
      let why: String? =
        switch need {
        case .stuck(_, let roundId, let reason, let detail):
          [
            TaskWords.stuckDetail(
              reason, step: name, agent: TaskDockWords.agent(view?.rounds.first { $0.id == roundId }, host: host)),
            detail,
          ].compactMap(\.self).joined(separator: "\n")
        case .endMerge(_, _, let error): error
        default: nil
        }
      return StepHelp(text: why ?? String(localized: "Stuck"), press: .retry)
    }
    var asked = step.question
    if asked == nil, case .asking(_, _, _, let question?) = need { asked = question }
    if let asked { return StepHelp(text: asked, press: step.sessionId == nil ? .openTask : .answer, asks: true) }
    switch need {
    case .blocked(_, let reason): return StepHelp(text: TaskWords.blocked(reason, host: host), press: .retry)
    case .review: return StepHelp(text: String(localized: "Your review"), press: .openTask)
    case .person: return StepHelp(text: String(localized: "Your turn"), press: .openTask)
    case .paused(_, let limit):
      return StepHelp(
        text: limit.map(TaskWords.paused) ?? String(localized: "Continue it on your computer."), press: .openTask)
    case .asking:
      return StepHelp(
        text: String(localized: "Its session waits for a permission or an answer."),
        press: step.sessionId == nil ? .openTask : .openSession, asks: true)
    default:
      return StepHelp(text: String(localized: "Needs you"), press: step.sessionId == nil ? .openTask : .openSession)
    }
  }
}

/// What a step's session is doing now, "Reading total.ts": the step of its plan, else the call it
/// makes. On its own, so only this is drawn again as the session goes on.
struct StepDoing: View {
  let host: HostModel
  let sessionId: String?

  var body: some View { Self.text(sessionId.flatMap(host.summary)) }

  static func text(_ session: SessionSummary?) -> Text {
    if let step = session?.plan?.current?.text, !step.isEmpty { return Text(verbatim: step) }
    if session?.activity == nil, session?.status == .starting { return Text("Starting…") }
    return (session?.activity).doing
  }
}
