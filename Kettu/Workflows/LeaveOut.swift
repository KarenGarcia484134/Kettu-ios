import KettuKit
import SwiftUI

// Leaving a step of a workflow out and bringing it back, before it starts and while it runs, and
// ending one early: the words, the menu items, and the question asked before others stop.

/// The words the places that leave steps out share, the same as the desktop's.
enum LeaveOutWords {
  /// On a step left out.
  static var leftOut: String { String(localized: "workflow.leaveOut.state", defaultValue: "Left out") }
  static var bringBack: String { String(localized: "workflow.leaveOut.bringBack", defaultValue: "Bring back") }

  static func leaveOut(_ step: String) -> String {
    String(localized: "workflow.leaveOut.step", defaultValue: "Leave out \u{201C}\(step)\u{201D}")
  }

  static func bringBack(_ step: String) -> String {
    String(localized: "workflow.leaveOut.bringBackStep", defaultValue: "Bring back \u{201C}\(step)\u{201D}")
  }

  static func skip(_ step: String) -> String {
    String(localized: "workflow.skip.step", defaultValue: "Skip \u{201C}\(step)\u{201D}")
  }

  static func skipped(_ step: String) -> String {
    String(localized: "workflow.skip.skipped", defaultValue: "Skipped \u{201C}\(step)\u{201D}")
  }

  static func see(_ step: String) -> String {
    String(localized: "workflow.skip.see", defaultValue: "Open \u{201C}\(step)\u{201D}")
  }
}

/// A step the user left out of a workflow from one session's page, said above that page's composer
/// until they write there or leave.
struct SkippedStep: Hashable {
  let taskId: String
  let stepId: String
}

extension SessionModel {
  /// Leaves a step out from this session's page, which then says so.
  func skipStep(_ stepId: String, of taskId: String) async {
    guard await host.skipStep(stepId, of: taskId, skip: true) else { return }
    skippedStep = SkippedStep(taskId: taskId, stepId: stepId)
  }

  /// Brings the step left out from here back.
  func undoSkip() async {
    guard let left = skippedStep, await host.skipStep(left.stepId, of: left.taskId, skip: false) else { return }
    skippedStep = nil
  }

  /// The task a step was just left out of from here, while the step still is and the task was not
  /// stopped since, with the workflow its steps are named by.
  private func leftOut(_ step: StepSessionModel?) -> (stepId: String, task: TaskSummary, workflow: Workflow?)? {
    guard let left = skippedStep, let task = host.tasks[left.taskId], task.status != .cancelled,
      task.steps.contains(where: { $0.id == left.stepId && $0.isSkipped })
    else { return nil }
    return (left.stepId, task, step?.view?.workflow ?? SuggestionCards.of(host, session: id).workflow(of: task.id))
  }

  /// The row above this session's composer.
  func stepRow(_ step: StepSessionModel?) -> StepRowState? {
    guard let left = leftOut(step) else { return step?.holdBarState.map(StepRowState.held) }
    let running = left.task.status == .running
    let since = running ? TaskSkips(left.task, workflow: left.workflow)?.since(left.stepId).first : nil
    return .skipped(
      step: host.stepName(left.stepId, of: left.task, in: left.workflow),
      next: since.map { host.stepName($0, of: left.task, in: left.workflow) },
      undoes: running && host.leavesStepsOut)
  }

  /// What the row's button opens: the step the workflow went on to, else the task's page.
  func stepAfterSkip(_ step: StepSessionModel?) -> (taskId: String, sessionId: String?)? {
    guard let left = leftOut(step) else { return nil }
    let since = TaskSkips(left.task, workflow: left.workflow)?.since(left.stepId).first
    let running = left.task.status == .running
    return (left.task.id, running ? left.task.steps.first { $0.id == since }?.sessionId : nil)
  }
}

extension StepSessionModel {
  /// The step to leave out from its session's page: its own, unless a later session works for it now.
  var ownStepId: String? {
    guard let ref, let step = summary?.steps.first(where: { $0.id == ref.stepId }) else { return nil }
    return step.sessionId == nil || step.sessionId == session.id ? step.id : nil
  }

  /// The user left its step out, so the workflow went on without its report.
  var isLeftOut: Bool { summary?.steps.first { $0.id == ref?.stepId }?.isSkipped == true }

  /// Its own step can be left out now.
  var canSkip: Bool {
    guard session.host.leavesStepsOut, let ownStepId, let summary else { return false }
    return TaskSkips(summary, workflow: view?.workflow)?.canSkip(ownStepId) == true
  }
}

/// "Skip “Code review”" and "Good as it is" in a running workflow's menus, above Stop workflow. Both act
/// at once, so nothing asks first.
@MainActor
enum LeaveOutMenu {
  /// `stepId` is the step the menu belongs to, or nil for one that no longer works for its step. An
  /// item that does not apply is not there.
  static func items(
    host: HostModel, task: TaskSummary, workflow: Workflow?, stepId: String?,
    skip: @escaping @MainActor (String) -> Void
  ) -> [PopItem] {
    guard host.leavesStepsOut else { return [] }
    let connected = host.state.isConnected
    var items: [PopItem] = []
    if let stepId, let skips = TaskSkips(task, workflow: workflow), skips.canSkip(stepId) {
      let name = { (id: String) in host.stepName(id, of: task, in: workflow) }
      let next = skips.after(stepId).map(name)
      items.append(
        .row(
          LeaveOutWords.skip(name(stepId)), icon: .skipStep,
          note: next.isEmpty
            ? String(localized: "workflow.skip.toEnd", defaultValue: "The last step, so the task is done")
            : String(localized: "workflow.skip.to", defaultValue: "Go straight to \(TaskWords.quoted(next))"),
          disabled: !connected
        ) { skip(stepId) })
    }
    if task.canFinishEarly {
      items.append(
        .row(
          String(localized: "workflow.finishEarly", defaultValue: "Good as it is"), icon: .flag,
          note: String(
            localized: "workflow.finishEarly.note", defaultValue: "Leave out the rest and count it as done"),
          disabled: !connected
        ) { Task { await host.finishEarly(task.id) } })
    }
    return items
  }
}

/// The menu of a step left out: its session, when it had begun, and Bring back.
struct LeftOutMenu<Label: View>: View {
  let name: String
  var open: (@MainActor () -> Void)?
  let bringBack: @MainActor () -> Void
  @ViewBuilder let label: Label

  var body: some View {
    PopButton {
      [
        open.map {
          .row(String(localized: "workflow.run.openStep", defaultValue: "Open step"), icon: .message, action: $0)
        },
        .row(LeaveOutWords.bringBack(name), icon: .undo, action: bringBack),
      ].compactMap(\.self)
    } label: {
      label
    }
    .buttonStyle(.plain)
  }
}

/// Asked before a step comes back while others past it work, which then stop.
struct BringBackPrompt: Identifiable, Hashable {
  let id: String
  let name: String
  let stopped: [String]

  /// Nil when nothing stops, so the step comes back at once.
  init?(_ stepId: String, in view: TaskView) {
    let stopped = TaskSkips(view.summary, workflow: view.workflow)?.stoppedByBringingBack(stepId) ?? []
    guard !stopped.isEmpty else { return nil }
    id = stepId
    name = TaskWords.step(view, stepId)
    self.stopped = stopped.map { TaskWords.step(view, $0) }
  }
}

extension View {
  /// Goes by itself once the task is no longer `running`: nothing can come back then.
  func bringBackAlert(
    _ prompt: Binding<BringBackPrompt?>, running: Bool, confirm: @escaping (String) -> Void
  ) -> some View {
    let asked = prompt.wrappedValue
    let isPresented = Binding(get: { prompt.wrappedValue != nil }, set: { if !$0 { prompt.wrappedValue = nil } })
    return alert(
      Text(
        LocalizedStringResource(
          "workflow.leaveOut.bringBackTitle", defaultValue: "Bring back \u{201C}\(asked?.name ?? "")\u{201D}?")),
      isPresented: isPresented, presenting: asked
    ) { asked in
      Button("Cancel", role: .cancel) {}
      Button(LeaveOutWords.bringBack) { confirm(asked.id) }
    } message: { asked in
      let names = TaskWords.quoted(asked.stopped)
      if asked.stopped.count == 1 {
        Text(
          LocalizedStringResource(
            "workflow.leaveOut.bringBackStops",
            defaultValue:
              "\(names) stops, and the workflow goes on from \u{201C}\(asked.name)\u{201D}. The changed files and every step's session stay."
          ))
      } else {
        Text(
          LocalizedStringResource(
            "workflow.leaveOut.bringBackStopsSeveral",
            defaultValue:
              "\(names) stop, and the workflow goes on from \u{201C}\(asked.name)\u{201D}. The changed files and every step's session stay."
          ))
      }
    }
    .onChange(of: running) { if !running { prompt.wrappedValue = nil } }
  }
}
