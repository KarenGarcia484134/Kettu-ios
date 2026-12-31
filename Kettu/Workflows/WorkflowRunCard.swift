import KettuKit
import SwiftUI

// A workflow in the conversation it started from, one card from its start to its result: what each
// step did, does or waits for, the one thing to press when it waits for the user, and what came of it.

/// The card of one started workflow, read from its task while the host lists it and from the entry
/// that tells how it ended. `result` is the one at the end of a conversation that went on: its result,
/// while the card above folds to one line.
struct WorkflowRunCard: View {
  let model: SessionModel
  let taskId: String
  /// The workflow as its suggestion planned it, for its steps' names.
  var workflow: Workflow?
  var entry: TaskDeliveryEntry?
  let title: String
  /// An agent wrote it for this task, so it can be kept.
  let written: Bool
  var result = false
  @Environment(AppModel.self) private var app
  @Environment(\.openInPlace) private var openInPlace
  @State private var stopping: WorkflowStopPrompt?

  private var host: HostModel { model.host }
  private var task: TaskSummary? { host.tasks[taskId] }
  private var run: WorkflowRun { WorkflowRun.of(host, taskId) }
  private var place: WorkflowPlace? { model.workflowPlaces.byTask[taskId] }
  private var folds: WorkflowCardFolds { .shared }

  private var status: TaskStatus {
    switch entry?.status {
    case .done: .done
    case .dropped: .dropped
    case .cancelled: .cancelled
    case nil: task?.status ?? .running
    }
  }

  private var over: Bool { status == .done || status == .dropped || status == .cancelled }

  /// Its result shows further down: here it is one line, and opened, the steps alone.
  private var above: Bool { over && !result && place?.below == true }
  private var part: WorkflowCardPart { result ? .below : above ? .above : .card }
  private var folded: Bool { folds.folded(taskId, part) ?? above }

  /// Where it worked, whose files are its own when it had a worktree.
  private var folder: String? { task?.worktreePath ?? model.folder ?? task?.projectPath }
  private var showsResult: Bool { over && !(above && place?.end != nil) }
  private var showsChanges: Bool { task?.worktreePath != nil || place?.past != true }

  private func name(_ step: TaskStepSummary) -> String {
    let own = workflow ?? run.view?.workflow
    return own?.stepIndex(step.id) != nil
      ? own?.stepName(step.id, locale: TaskWords.locale) ?? step.shownName : step.shownName
  }

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
    let focus = over ? nil : task?.focus
    let help = focus?.steps.first.flatMap(help)
    VStack(alignment: .leading, spacing: 0) {
      heading(focus, help)
      if let failure = run.failure {
        Text(verbatim: failure)
          .threadFont(13.5, relativeTo: .footnote)
          .foregroundStyle(Palette.dangerStrong)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 16)
          .padding(.bottom, 10)
      }
      if !folded {
        CardRule().padding(.horizontal, 16)
        content.transition(.opacity)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .clipShape(shape)
    .background(Palette.card, in: shape)
    .overlay(shape.strokeBorder(Palette.line, lineWidth: 0.5))
    .accessibilityElement(children: .contain)
    .stopWorkflowAlert(
      isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }), prompt: stopping
    ) {
      stopping = nil
      run.stop()
    }
    .modifier(WorkflowRunReads(run: run, host: host, reads: reads(focus)))
    // An answer is over once its step goes on, so the same question asked again gets its button too.
    .onChange(of: focus?.look == .asking ? focus?.steps.map(\.id) : nil) { _, asking in
      if let answering = run.answering, asking?.contains(answering.stepId) != true { run.answering = nil }
    }
  }

  private func reads(_ focus: RunFocus?) -> WorkflowRunReads.Reads {
    let begun = task?.steps.filter { !over && [.running, .held].contains($0.look(ended: over)) } ?? []
    return .init(
      task: (focus.map { $0.look == .asking || $0.look == .stuck } ?? false)
        || (written && status == .done && showsResult && !folded),
      sessions: begun.compactMap(\.sessionId),
      changesIn: showsResult && showsChanges && !folded ? folder : nil,
      saved: written && status == .done && showsResult && !folded)
  }

  private func help(_ step: TaskStepSummary) -> StepHelp? {
    StepHelp.of(step, look: step.look(ended: over), name: name(step), view: run.view, host: host)
  }

  // MARK: The heading

  private func fold(_ next: Bool) {
    openInPlace {
      folds.set(next, taskId, part)
      // What was typed is kept, and the folded card has the button that opens the field again.
      if next, run.answering?.sent == false { run.answering = nil }
    }
  }

  private func heading(_ focus: RunFocus?, _ help: StepHelp?) -> some View {
    let acts = focus?.look == .held || (folded && help != nil)
    return RunHeading(title: title, folded: folded, stacks: acts, toggle: { fold(!folded) }) {
      if status == .running || status == .unknown {
        if let task { TaskRing(task: task, size: 17, line: 2.4) }
      } else {
        Image(icon: status == .done ? .checkCircle : status == .dropped ? .minusCircle : .stopCircle)
          .font(Typography.icon(18))
          .foregroundStyle(status == .done ? Palette.ok : Palette.ink3)
      }
    } line: {
      if over {
        Text(verbatim: endedLine)
      } else if let focus, let task {
        if folded { brief(focus, help) } else { RunningLine(focus: focus, since: host.clock.local(task.createdAt)) }
      }
    } quiet: {
      if !over, let task {
        Button("Stop workflow") {
          stopping = WorkflowStopPrompt(summary: task, workflow: workflow ?? run.view?.workflow)
        }
        .buttonStyle(RunQuietButtonStyle())
        .disabled(!host.state.isConnected || run.busy)
      }
    } primary: {
      if let step = focus?.steps.first {
        if focus?.look == .held {
          Button(String(localized: "workflow.hold.keepGoing", defaultValue: "Keep going")) {
            run.goOn(step.id, held: true)
          }
          .buttonStyle(RunButtonStyle())
          .disabled(!host.state.isConnected || run.busy)
        } else if folded, let help {
          helpButton(step, help)
        }
      }
    }
  }

  private var endedLine: String {
    let done = task?.doneCount ?? entry?.steps ?? 0
    let early = task.flatMap { task in
      task.endedEarly == true ? task.steps.last { $0.state == .done && !$0.isSkipped }.map(name) : nil
    }
    let took = entry?.durationMs ?? task.flatMap { task in task.endedAt.map { max(0, $0 - task.createdAt) } }
    return RunWords.ended(status, steps: done, early: early, took: took)
  }

  /// What a folded card says is going on.
  @ViewBuilder private func brief(_ focus: RunFocus, _ help: StepHelp?) -> some View {
    if let first = focus.steps.first {
      let step = name(first)
      switch focus.look {
      case .asking:
        if let help, help.press == .answer {
          Text(
            verbatim: String(
              localized: "workflow.run.asks", defaultValue: "\u{201C}\(step)\u{201D} asks: \(help.text)"))
        } else {
          Text(verbatim: RunWords.place(focus))
        }
      case .stuck:
        Text("\(Text(verbatim: step)): \(Text(verbatim: help?.text ?? ""))")
      case .held:
        Text(verbatim: String(localized: "workflow.run.heldIn", defaultValue: "Stopped at \u{201C}\(step)\u{201D}"))
      default:
        if focus.steps.count > 1 {
          let names = TaskWords.list(focus.steps.map(name))
          Text(verbatim: String(localized: "workflow.run.several", defaultValue: "Working on \(names)"))
        } else {
          RunBrief(host: host, sessionId: first.sessionId, step: step)
        }
      }
    } else {
      Text(verbatim: RunWords.place(focus))
    }
  }

  @ViewBuilder private func helpButton(_ step: TaskStepSummary, _ help: StepHelp) -> some View {
    if answering(step, help) == nil {
      Button(help.button) { press(step, help) }
        .buttonStyle(RunButtonStyle())
        .disabled(help.press == .retry && (run.busy || !host.state.isConnected))
    }
  }

  /// The answer to what the step asks now: being written, or sent and not taken yet.
  private func answering(_ step: TaskStepSummary, _ help: StepHelp?) -> WorkflowRun.Answering? {
    guard let help, help.press == .answer, let answering = run.answering, answering.stepId == step.id,
      answering.asked == step.asked(help.text)
    else { return nil }
    return answering
  }

  private func press(_ step: TaskStepSummary, _ help: StepHelp) {
    switch help.press {
    case .answer:
      openInPlace {
        if folded { folds.set(false, taskId, part) }
        run.answerFailure = nil
        run.answering = .init(stepId: step.id, asked: step.asked(help.text))
      }
    case .retry: run.goOn(step.id, held: false)
    case .openSession: open(step)
    case .openTask: app.open(TaskRef(hostId: host.id, taskId: taskId))
    }
  }

  private func open(_ step: TaskStepSummary) {
    if let sessionId = step.sessionId {
      app.open(SessionRef(hostId: host.id, sessionId: sessionId), regular: app.usesSplitSelection)
    } else {
      app.open(TaskRef(hostId: host.id, taskId: taskId))
    }
  }

  // MARK: What it holds

  @ViewBuilder private var content: some View {
    if !showsResult {
      steps.padding(.vertical, 6)
    } else {
      WorkflowRunResult(
        run: run, host: host, status: status, says: task?.result ?? entry?.result,
        halfway: (task?.cutShortSteps ?? []).map(name),
        deliverables: entry?.deliverables ?? [], changes: showsChanges ? run.changes : nil,
        openChanges: openChanges)
      RunFoot(
        seen: task == nil ? nil : run.stepsShown,
        see: {
          if task == nil {
            app.open(TaskRef(hostId: host.id, taskId: taskId))
          } else {
            openInPlace { run.stepsShown.toggle() }
          }
        }
      ) {
        if written && status == .done {
          Button {
            run.keep(publish: false)
          } label: {
            run.saved ? Text("In my workflows") : Text("Save as my workflow")
          }
          .buttonStyle(RunQuietButtonStyle())
          .disabled(run.saved || run.busy || !host.state.isConnected)
          PopButton {
            [
              .row(String(localized: "Publish to the Marketplace"), icon: .marketplace) { run.keep(publish: true) },
              .row(String(localized: "Open task"), icon: .flowchart) {
                app.open(TaskRef(hostId: host.id, taskId: taskId))
              },
            ]
          } label: {
            Image(icon: .more).font(Typography.icon(16)).foregroundStyle(Palette.ink3)
              .frame(width: 34, height: 44).contentShape(Rectangle())
          }
          .accessibilityLabel(Text("More"))
        }
        // A worktree of several repositories is a folder that holds them, and no repository itself.
        if showsChanges, let changes = run.changes, changes.files != nil || task?.worktreePath != nil,
          !(status == .done && changes.isClean)
        {
          Button {
            openChanges()
          } label: {
            Text(LocalizedStringResource("workflow.origin.viewChanges", defaultValue: "View changes"))
          }
          .buttonStyle(.secondary(.regular))
          .frame(minHeight: 44)
          .contentShape(Rectangle())
        }
      }
      if let entry, let writer = entry.written, publishWaits(entry) {
        Text("\(host.agentName(writer.agentId)) is making it general first; publishing waits for you in its card.")
          .threadFont(13, relativeTo: .footnote)
          .foregroundStyle(Palette.threadMuted)
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 16)
          .padding(.bottom, 12)
      }
      if run.stepsShown { steps.padding(.bottom, 6).transition(.opacity) }
    }
  }

  @ViewBuilder private var steps: some View {
    if let task {
      let looks = task.steps.map { $0.look(ended: over) }
      let folds = over ? FoldedSteps([]) : FoldedSteps(looks)
      let head = Array(task.steps.prefix(folds.before))
      let tail = Array(task.steps.suffix(folds.after))
      let run = run
      VStack(alignment: .leading, spacing: 0) {
        if !head.isEmpty {
          RunFoldedRows(
            words: RunWords.firstDone(head.count { !$0.isSkipped }), time: TaskSummary.took(head).map(TaskWords.time),
            open: run.firstShown
          ) {
            openInPlace { run.firstShown.toggle() }
          }
          if run.firstShown { rows(head) }
        }
        rows(Array(task.steps.dropFirst(folds.before).dropLast(folds.after)))
        if !tail.isEmpty {
          RunFoldedRows(words: RunWords.moreSteps(tail.count { !$0.isSkipped }), time: nil, open: run.lastShown) {
            openInPlace { run.lastShown.toggle() }
          }
          if run.lastShown { rows(tail) }
        }
      }
    }
  }

  private func rows(_ steps: [TaskStepSummary]) -> some View {
    ForEach(steps) { step in
      let look = step.look(ended: over)
      let help = help(step)
      let answering = answering(step, help)
      RunStepRow(
        host: host, step: step, look: look, name: name(step), help: help,
        answered: answering != nil,
        enabled: help?.press != .retry || (!run.busy && host.state.isConnected),
        open: { open(step) }, press: { if let help { press(step, help) } }
      )
      .equatable()
      if let answering, !answering.sent, let sessionId = step.sessionId {
        RunAnswer(model: model, run: run, sessionId: sessionId, name: name(step)) { sent in
          openInPlace {
            // The next question may have come while this one went.
            guard run.answering == answering else { return }
            if sent { run.answering?.sent = true } else { run.answering = nil }
          }
        }
        .id(answering.asked)
        .transition(.opacity)
      }
    }
  }

  // MARK: The files

  /// Opens what changed where the workflow worked: a step's session when it had a worktree, else this
  /// conversation, which shows the same folder.
  private func openChanges() {
    let here = SessionRef(hostId: host.id, sessionId: model.id)
    guard let task, let sessionId = task.startedSteps.last?.sessionId,
      task.worktreePath != nil || model.folder == nil
    else {
      app.open(.sessionPanel(here, .changes))
      return
    }
    let step = SessionRef(hostId: host.id, sessionId: sessionId)
    if host.session(sessionId).folder != nil {
      app.open(.sessionPanel(step, .changes))
      return
    }
    Task {
      await host.loadTaskSessions(task.id)
      if host.session(sessionId).folder != nil {
        app.open(.sessionPanel(step, .changes))
      } else {
        app.open(TaskRef(hostId: host.id, taskId: task.id))
      }
    }
  }

  /// The publish the user last asked for still waits: no publishing card came after the entry, or the
  /// latest one is unanswered.
  private func publishWaits(_ entry: TaskDeliveryEntry) -> Bool {
    guard entry.publishAsked != nil, case let entries = model.entries,
      let at = entries.firstIndex(where: { $0.id == entry.id })
    else { return false }
    for case .marketPublish(let card) in entries[(at + 1)...].reversed() { return card.outcome == nil }
    return true
  }
}

/// Reads what a card has to say beyond the lists, only while it shows and has to say it.
private struct WorkflowRunReads: ViewModifier {
  struct Reads: Equatable {
    var task: Bool
    /// The steps' sessions, whose doings the lists leave out until they are read.
    var sessions: [String]
    var changesIn: String?
    var saved: Bool
  }

  let run: WorkflowRun
  let host: HostModel
  let reads: Reads

  func body(content: Content) -> some View {
    content
      .task(id: reads.task) { if reads.task { await run.follow() } }
      .task(id: "\(reads.sessions)/\(host.state.isConnected)") {
        guard host.state.isConnected, reads.sessions.contains(where: { host.summary($0) == nil }) else { return }
        await host.loadTaskSessions(run.taskId)
      }
      .task(id: reads.changesIn) { if let folder = reads.changesIn { await run.followChanges(in: folder) } }
      .task(id: reads.saved ? run.view?.workflowHash : nil) { if reads.saved { await run.readSaved() } }
  }
}

// MARK: The heading's parts

/// The top of a workflow's card, which folds and unfolds it wherever it is tapped: its mark, its name
/// over one line, Stop workflow and the way it folds; what waits for the user gets a line of its own.
private struct RunHeading<Mark: View, Line: View, Quiet: View, Primary: View>: View {
  let title: String
  let folded: Bool
  /// The buttons stand under the words, for one that does the thing.
  let stacks: Bool
  let toggle: () -> Void
  @ViewBuilder let mark: Mark
  @ViewBuilder let line: Line
  @ViewBuilder let quiet: Quiet
  @ViewBuilder let primary: Primary
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let stacks = stacks || dynamicTypeSize.isAccessibilitySize
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .center, spacing: 0) {
        words
        if !stacks { quiet.fixedSize() }
        chevron
      }
      if stacks {
        HStack(spacing: 6) {
          Spacer(minLength: 0)
          quiet
          primary
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.trailing, 16)
        .padding(.top, -6)
        .padding(.bottom, 6)
      }
    }
  }

  private var words: some View {
    Button(action: toggle) {
      HStack(alignment: .top, spacing: 0) {
        mark
          .frame(width: Typography.iconSpace(28), height: Typography.iconSpace(22), alignment: .leading)
          .accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 1) {
          Text(verbatim: title)
            .threadFont(16, .semibold, relativeTo: .callout)
            .foregroundStyle(Palette.threadInk)
            .lineLimit(2)
          line
            .threadFont(13.5, relativeTo: .footnote)
            .foregroundStyle(Palette.threadMuted)
            .lineLimit(2)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .padding(.leading, 16)
      .padding(.vertical, 12)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityValue(folded ? Text("Collapsed") : Text("Expanded"))
    .accessibilityAddTraits(.isHeader)
  }

  private var chevron: some View {
    Button(action: toggle) {
      Image(icon: .chevronDown)
        .font(Typography.icon(15))
        .foregroundStyle(Palette.threadFaint)
        .rotationEffect(.degrees(folded ? 0 : 180))
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .padding(.trailing, 2)
    .accessibilityHidden(true)
  }
}
