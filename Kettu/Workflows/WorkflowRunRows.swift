import KettuKit
import SwiftUI

// The rows of a started workflow's card.

/// "Step 4 of 5 · 11 min", moving on by whole minutes.
struct RunningLine: View {
  let focus: RunFocus
  let since: Double

  var body: some View {
    let place = RunWords.place(focus)
    if focus.look == .running {
      TimelineView(.periodic(from: Date(timeIntervalSince1970: since / 1000), by: 60)) { context in
        let time = TaskWords.minutes(since: since, now: context.date)
        Text(verbatim: [place, time].compactMap(\.self).joined(separator: " · "))
      }
    } else {
      Text(verbatim: place)
    }
  }
}

/// "Review: Reading total.ts", what a folded card says is going on.
struct RunBrief: View {
  let host: HostModel
  let sessionId: String?
  let step: String

  var body: some View {
    let doing = StepDoing.text(sessionId.flatMap(host.summary))
    Text("\(Text(verbatim: step)): \(doing)").lineLimit(1)
  }
}

/// A step of a started workflow: how it stands, its name with who does it and for how long, and under
/// them what came of it, what it does now, or what it needs of the user with the button for it. The
/// row opens the step once it began.
struct RunStepRow: View, @MainActor Equatable {
  let host: HostModel
  let step: TaskStepSummary
  let look: StepLook
  let name: String
  let help: StepHelp?
  /// Its answer is being written in the field under it, or on its way.
  let answered: Bool
  let enabled: Bool
  let open: () -> Void
  let press: () -> Void
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  static func == (a: Self, b: Self) -> Bool {
    a.host === b.host && a.step == b.step && a.look == b.look && a.name == b.name && a.help == b.help
      && a.answered == b.answered && a.enabled == b.enabled
  }

  /// Nothing opens for a step that has not begun.
  private var opens: Bool { step.sessionId != nil && look != .waiting && !step.isSkipped }
  /// Who worked on it and for how long is told of a step that is or was at work, one that did
  /// nothing aside.
  private var worked: Bool {
    look == .cut ? step.stoppedHalfway == true && !step.isSkipped : look != .waiting && step.startedAt != nil
  }
  private var stacks: Bool { dynamicTypeSize.isAccessibilitySize }

  var body: some View {
    let button = help != nil && !answered
    let row = stacks ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 8))
    row {
      if opens {
        Button(action: open) { words.contentShape(Rectangle()) }
          .buttonStyle(PressedGroundStyle(radius: 10))
          .accessibilityHint(Text(verbatim: RunWords.open(name)))
      } else {
        words
      }
      if button, let help {
        Button(help.button, action: press)
          .buttonStyle(RunButtonStyle())
          .disabled(!enabled)
          .accessibilityLabel(Text(verbatim: "\(help.button), \(name)"))
          .padding(.leading, stacks ? Typography.iconSpace(28) : 0)
      }
    }
    .padding(.horizontal, 16)
  }

  private var words: some View {
    HStack(alignment: .top, spacing: 0) {
      mark
        .frame(width: Typography.iconSpace(28), height: Typography.iconSpace(20), alignment: .leading)
        .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        if stacks {
          title
          under
          if worked, help == nil { by }
        } else {
          HStack(spacing: 8) {
            title.frame(maxWidth: .infinity, alignment: .leading)
            if worked, help == nil { by }
          }
          under
        }
      }
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(.vertical, 7)
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
  }

  private var title: some View {
    let now = look == .running || look == .asking || look == .stuck || look == .held
    let quiet = look == .waiting || look == .cut
    return Text(verbatim: name)
      .strikethrough(look == .cut, color: Palette.threadFaint)
      .threadFont(15, now ? .semibold : quiet ? .regular : .medium, relativeTo: .subheadline)
      .foregroundStyle(quiet ? Palette.threadMuted : Palette.threadInk)
      .lineLimit(stacks ? nil : 1)
      .accessibilityLabel(Text(verbatim: [name, RunWords.state(look)].compactMap(\.self).joined(separator: ", ")))
  }

  @ViewBuilder private var under: some View {
    Group {
      if look == .running {
        StepDoing(host: host, sessionId: step.sessionId).foregroundStyle(Palette.threadInk).lineLimit(1)
          .truncationMode(.middle)
      } else if let help {
        Text(verbatim: help.text).foregroundStyle(Palette.threadInk).lineLimit(answered ? nil : 6)
          .fixedSize(horizontal: false, vertical: true)
      } else if let words = RunWords.under(step, look) {
        Text(verbatim: words)
          .foregroundStyle(look == .cut ? Palette.threadMuted : Palette.threadText)
          .lineLimit(stacks ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .threadFont(13.5, relativeTo: .footnote)
    .lineSpacing(1)
  }

  /// Who does it and for how long.
  private var by: some View {
    HStack(spacing: 0) {
      if let agentId = step.agentId {
        AgentMark(agentId, size: 14).accessibilityLabel(Text(verbatim: host.agentName(agentId)))
      }
      RunStepTime(host: host, step: step, look: look)
        .threadFont(13, relativeTo: .footnote)
        .foregroundStyle(Palette.threadMuted)
        .monospacedDigit()
        .lineLimit(1)
        .frame(minWidth: stacks ? 0 : 52, alignment: .trailing)
        .padding(.leading, stacks ? 6 : 0)
    }
    .fixedSize()
  }

  @ViewBuilder private var mark: some View {
    switch look {
    case .done: Image(icon: .check).font(Typography.icon(16)).foregroundStyle(Palette.threadText)
    case .running: DotMatrix(size: 14, live: host.state.isConnected)
    case .asking: WaitDot(size: 8).padding(.leading, 4)
    case .stuck: Image(icon: .alertCircle).font(Typography.icon(17)).foregroundStyle(Palette.dangerStrong)
    case .held: Image(icon: .pauseCircle).font(Typography.icon(17)).foregroundStyle(Palette.threadText)
    case .waiting:
      Circle().strokeBorder(Palette.threadFaint, lineWidth: 1.5).frame(width: 7, height: 7).padding(.leading, 5)
    case .cut: Image(icon: .minus).font(Typography.icon(16)).foregroundStyle(Palette.threadFaint)
    }
  }
}

/// How long a step has worked: by whole minutes while it does, else what it took. A held one has not
/// ended, so its session tells when it stopped.
private struct RunStepTime: View {
  let host: HostModel
  let step: TaskStepSummary
  let look: StepLook

  var body: some View {
    if look == .running, let from = step.effectiveRoundStartedAt.map(host.clock.local) {
      TimelineView(.periodic(from: Date(timeIntervalSince1970: from / 1000), by: 60)) { context in
        Text(verbatim: TaskWords.minutes(since: from, now: context.date) ?? "")
      }
    } else if let took {
      Text(verbatim: TaskWords.time(took))
    }
  }

  private var took: Double? {
    if look != .held { return step.took }
    guard let from = step.effectiveRoundStartedAt, let to = step.sessionId.flatMap(host.summary)?.lastTurn?.endedAt
    else { return nil }
    return max(0, to - from)
  }
}

/// The steps a long workflow keeps in one line, such as "First 5 steps done".
struct RunFoldedRows: View {
  let words: String
  let time: String?
  let open: Bool
  let toggle: () -> Void

  var body: some View {
    Button(action: toggle) {
      HStack(spacing: 0) {
        Image(icon: .chevronRight)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.threadFaint)
          .rotationEffect(.degrees(open ? 90 : 0))
          .frame(width: Typography.iconSpace(28), alignment: .leading)
        Text(verbatim: words).threadFont(14.5, relativeTo: .subheadline).frame(maxWidth: .infinity, alignment: .leading)
        if let time { Text(verbatim: time).threadFont(13, relativeTo: .footnote).monospacedDigit() }
      }
      .foregroundStyle(Palette.threadMuted)
      .multilineTextAlignment(.leading)
      .padding(.horizontal, 16)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .combine)
    .accessibilityValue(open ? Text("Expanded") : Text("Collapsed"))
  }
}

/// The field that opens under a step asking something. Its words go to the step's session, as a
/// message written there would.
struct RunAnswer: View {
  let model: SessionModel
  let run: WorkflowRun
  let sessionId: String
  let name: String
  /// Called once it went, or with false when the user puts it aside; what was typed is kept.
  let close: (_ sent: Bool) -> Void
  @FocusState private var writing: Bool

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
    let placeholder = String(localized: "workflow.run.answerField", defaultValue: "Answer \u{201C}\(name)\u{201D}…")
    VStack(alignment: .leading, spacing: 8) {
      TextField(placeholder, text: run.draft(sessionId), axis: .vertical)
        .threadFont(15, relativeTo: .callout)
        .foregroundStyle(Palette.threadInk)
        .lineLimit(1...6)
        .focused($writing)
        .disabled(run.sending)
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .frame(minHeight: 44)
        .background(Palette.subtle, in: shape)
        .contentShape(shape)
        .onTapGesture { writing = true }
      if let failure = run.answerFailure {
        Text(verbatim: failure).threadFont(13, relativeTo: .footnote).foregroundStyle(Palette.dangerStrong)
          .fixedSize(horizontal: false, vertical: true)
      }
      HStack(spacing: 6) {
        Spacer(minLength: 0)
        Button("Cancel") {
          writing = false
          close(false)
        }
        .buttonStyle(RunQuietButtonStyle())
        Button {
          Task {
            if await run.send(to: sessionId) {
              writing = false
              close(true)
            }
          }
        } label: {
          Text("Send").opacity(run.sending ? 0 : 1)
            .overlay { if run.sending { ProgressView().controlSize(.small).tint(Palette.primaryInk) } }
        }
        .buttonStyle(RunButtonStyle())
        .disabled(run.sending || run.drafts[sessionId]?.noteValue == nil)
      }
    }
    .padding(.leading, 16 + Typography.iconSpace(28))
    .padding(.trailing, 16)
    .padding(.top, 2)
    .padding(.bottom, 4)
    .background { KeyboardRevealArea() }
    .onChange(of: writing) { model.answeringStep = writing }
    .onDisappear { model.answeringStep = false }
    .task {
      // The keyboard comes once the row has made room for the field, which it then brings into view.
      try? await Task.sleep(for: .seconds(0.35))
      if !Task.isCancelled { writing = true }
    }
  }
}

/// The card's buttons, 34 high with a touch of 44: words alone, or the blue one that does the thing.
struct RunQuietButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .threadFont(14.5, .medium, relativeTo: .subheadline)
      .foregroundStyle(Palette.threadText)
      .lineLimit(1)
      .padding(.horizontal, 8)
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.45)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

struct RunButtonStyle: ButtonStyle {
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .threadFont(14.5, .medium, relativeTo: .subheadline)
      .foregroundStyle(Palette.primaryInk)
      .lineLimit(1)
      .padding(.horizontal, 12)
      .frame(minHeight: 34)
      .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      .frame(minHeight: 44)
      .contentShape(Rectangle())
      .opacity(configuration.isPressed ? 0.72 : isEnabled ? 1 : 0.45)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }
}

// MARK: The result

/// What a workflow came to: what it says of it, what it delivered, and the files that wait to be
/// committed; nothing while there are none.
struct WorkflowRunResult: View {
  let run: WorkflowRun
  let host: HostModel
  let status: TaskStatus
  let says: String?
  /// The steps that were at work when the user ended it early: nothing reported what they did, so
  /// this says so in place of an earlier step's words.
  let halfway: [String]
  let deliverables: [TaskDeliveryEntry.Deliverable]
  let changes: WorkflowChanges?
  let openChanges: () -> Void
  @Environment(AppModel.self) private var app

  private static let shownFiles = 3

  /// The files not delivered already, which have a row of their own.
  private var files: [ChangedFile] {
    (changes?.files ?? []).filter { file in
      !deliverables.contains {
        if case .file(_, _, let path) = $0 { path == file.path || path.hasSuffix("/" + file.path) } else { false }
      }
    }
  }

  private var words: String? {
    let uncommitted = changes?.files?.isEmpty == false
    if status == .cancelled {
      return uncommitted
        ? String(
          localized: "workflow.run.keptUncommitted", defaultValue: "Every changed file is kept, not committed yet.")
        : String(localized: "workflow.run.kept", defaultValue: "Every changed file is kept.")
    }
    return halfway.isEmpty ? says?.noteValue : RunWords.halfway(halfway, uncommitted: uncommitted)
  }

  var body: some View {
    let files = files
    if words != nil || !deliverables.isEmpty || !files.isEmpty {
      VStack(alignment: .leading, spacing: 0) {
        if let words {
          Text(verbatim: words)
            .threadFont(15, relativeTo: .callout)
            .foregroundStyle(Palette.threadInk)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .padding(.bottom, 6)
        }
        if !deliverables.isEmpty {
          TaskDeliverableRows(deliverables: deliverables, host: host, block: true) { artifactId, _ in
            app.open(.artifact(hostId: host.id, id: artifactId, sheet: nil))
          }
        }
        ForEach(files.prefix(Self.shownFiles)) { file in
          Button(action: openChanges) { RunFileRow(file: file) }.buttonStyle(.plain)
        }
        if files.count > Self.shownFiles {
          let more = files.count - Self.shownFiles
          Button(action: openChanges) {
            Text(verbatim: String(localized: "workflow.run.moreFiles", defaultValue: "\(more) more files"))
              .threadFont(14, relativeTo: .subheadline)
              .foregroundStyle(Palette.threadMuted)
              .padding(.leading, 26)
              .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
        }
      }
      .padding(.horizontal, 16)
      .padding(.top, 12)
      .padding(.bottom, 6)
      CardRule().padding(.horizontal, 16)
    }
  }
}

/// A file that waits to be committed: its folder quiet, its name, and the lines it gained and lost.
private struct RunFileRow: View {
  let file: ChangedFile

  var body: some View {
    let name = FilePath.name(file.path)
    let folder = String(file.path.dropLast(name.count))
    HStack(spacing: 8) {
      FileMark(name: name)
      Text("\(Text(verbatim: folder).foregroundStyle(Palette.threadMuted))\(Text(verbatim: name).fontWeight(.medium))")
        .threadFont(14, relativeTo: .subheadline)
        .foregroundStyle(Palette.threadInk)
        .lineLimit(1)
        .truncationMode(.head)
      Spacer(minLength: 6)
      LineCounts(added: file.insertions ?? 0, removed: file.deletions ?? 0)
    }
    .frame(minHeight: 40)
    // 40 points high, with a touch of 44.
    .contentShape(Rectangle().inset(by: -2))
  }
}

/// Under a result: the way to its steps, and what can be done with it.
struct RunFoot<Acts: View>: View {
  /// Whether the steps show; nil where only the task's page has them.
  let seen: Bool?
  let see: () -> Void
  @ViewBuilder let acts: Acts

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 4) {
        way
        Spacer(minLength: 8)
        acts
      }
      VStack(alignment: .leading, spacing: 0) {
        way
        HStack(spacing: 4) {
          Spacer(minLength: 0)
          acts
        }
      }
    }
    .padding(.leading, 16)
    .padding(.trailing, 12)
    .padding(.vertical, 4)
  }

  private var way: some View {
    Button(action: see) {
      HStack(spacing: 0) {
        Image(icon: .chevronRight)
          .font(Typography.icon(14))
          .foregroundStyle(Palette.threadFaint)
          .rotationEffect(.degrees(seen == true ? 90 : 0))
          .frame(width: Typography.iconSpace(28), alignment: .leading)
        Group {
          if seen == nil {
            Text("Open task")
          } else {
            Text(LocalizedStringResource("workflow.run.seeSteps", defaultValue: "See each step"))
          }
        }
        .threadFont(14.5, relativeTo: .subheadline)
        .foregroundStyle(Palette.threadText)
        .lineLimit(1)
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityValue(seen.map { $0 ? Text("Expanded") : Text("Collapsed") } ?? Text(verbatim: ""))
  }
}
