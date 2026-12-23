import KettuKit
import SwiftUI

// What every request is answered with, wherever it shows. Green lets it happen and red stops it,
// always in the same two places; how dangerous it is shows on the card and never changes what a
// button's color means. Nothing is chosen beforehand and nothing is answered by a swipe.

extension Palette {
  static let allowInk = Color(light: 0x12662F, dark: 0x6BD694)
  static let allowFill = Color(light: 0x22A05A, 0.2, dark: 0x3FBF86, 0.28)
  static let allowEdge = Color(light: 0x22A05A, 0.55, dark: 0x3FBF86, 0.55)
  static let denyInk = Color(light: 0xC4332E, dark: 0xFF7B72)
  static let denyFill = Color(light: 0xDC3F3A, 0.13, dark: 0xE5534B, 0.24)
  static let riskInk = Color(light: 0x8A6000, dark: 0xE0A92E)
  static let riskFill = Color(light: 0xE5A000, 0.16, dark: 0xE0A92E, 0.22)
  static let destroyFill = Color(light: 0xDC3F3A, 0.06, dark: 0xE5534B, 0.12)
  static let destroyTag = Color(light: 0xDC3F3A, 0.16, dark: 0xE5534B, 0.22)
  static let destroyEdge = Color(light: 0xDC3F3A, 0.28, dark: 0xE5534B, 0.28)
  /// The ground of what a request asks for, on a white card or drawer.
  static let askFill = Color(light: 0x000000, 0.045, dark: 0xFFFFFF, 0.045)
  /// A drawer that holds one thing to decide or pick from rather than cards.
  static let panel = Color(light: 0xFFFFFF, dark: 0x222225)
}

/// A capsule that answers: Deny, Allow once, or a choice that is neither.
struct AnswerCapsule: ButtonStyle {
  enum Tone { case allow, deny, blue, plain }

  let tone: Tone
  /// Allowing something destructive: the green stays, its fill goes.
  var outlined = false
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(Typography.scaled(17, .semibold, relativeTo: .body))
      .lineLimit(1)
      .minimumScaleFactor(0.78)
      .foregroundStyle(ink)
      .padding(.horizontal, 12)
      .frame(maxWidth: .infinity, minHeight: 50)
      .background(fill, in: Capsule())
      .overlay { if outlined { Capsule().strokeBorder(Palette.allowEdge, lineWidth: 1.2) } }
      .contentShape(Capsule())
      .opacity(configuration.isPressed ? 0.6 : isEnabled ? 1 : 0.45)
      .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
  }

  private var ink: Color {
    switch tone {
    case .allow: Palette.allowInk
    case .deny: Palette.denyInk
    case .blue: Palette.primaryInk
    case .plain: Palette.ink
    }
  }

  private var fill: Color {
    if outlined { return .clear }
    return switch tone {
    case .allow: Palette.allowFill
    case .deny: Palette.denyFill
    case .blue: Palette.primaryBg
    case .plain: Palette.selected
    }
  }
}

/// An answer's icon and words.
struct AnswerTitle: View {
  let title: Text
  var icon: ImageResource?

  var body: some View {
    HStack(spacing: 7) {
      if let icon { Image(icon: icon).font(Typography.icon(16, .bold)) }
      title
    }
  }
}

/// Answers side by side, or one under the other where their words would not fit.
struct AnswerRow<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 10) { content }
      VStack(spacing: 8) { content }
    }
  }
}

/// A quiet line under the answers: what else can be answered, named exactly.
struct AnswerLine: View {
  let title: Text
  var icon: ImageResource = .checkDouble
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Image(icon: icon).font(Typography.icon(15)).foregroundStyle(Palette.ink3)
        title.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
      }
      .font(Typography.scaled(15, relativeTo: .subheadline))
      .foregroundStyle(Palette.ink2)
      .padding(.vertical, 6)
      .frame(maxWidth: .infinity, minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(PressScale(scale: 0.98))
  }
}

/// A request's answers as every place shows them: the one that stops it on the left, the one that
/// lets it happen on the right, and the wider ones as lines under them.
struct RequestAnswers: View {
  let answers: [RequestAnswer]
  /// Says why nothing wider is offered.
  var askedEveryTime = false
  /// Right as an answer is given.
  var given: () -> Void = {}

  var body: some View {
    let stops = answers.filter { $0.role == .decline }
    let allows = answers.filter { $0.role == .main }
    let wider = answers.filter { $0.role == .more || $0.role == .extra }
    VStack(spacing: 2) {
      AnswerRow {
        ForEach(stops) { capsule($0) }
        ForEach(allows) { capsule($0) }
      }
      ForEach(wider) { answer in
        AnswerLine(title: answer.title, icon: answer.icon) { give(answer) }
      }
      if askedEveryTime, wider.isEmpty {
        Text("Asked every time. It can’t be always allowed.")
          .font(Typography.facts)
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .frame(maxWidth: .infinity, minHeight: 44)
      }
    }
  }

  private func capsule(_ answer: RequestAnswer) -> some View {
    Button {
      give(answer)
    } label: {
      AnswerTitle(title: answer.title, icon: answer.icon)
    }
    .buttonStyle(AnswerCapsule(tone: answer.tone, outlined: answer.outlined))
  }

  private func give(_ answer: RequestAnswer) {
    given()
    answer.action()
  }
}

/// What a request asks for, on the ground its risk gives it: nothing said when it is safe, a small
/// amber tag when it is risky, and the whole card red when it destroys something.
struct AskCard<Content: View>: View {
  let icon: ImageResource
  let title: Text
  var risk = PermissionRisk.safe
  @ViewBuilder let content: Content

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    let destroys = risk == .destructive
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Image(icon: icon).font(Typography.icon(16))
          .foregroundStyle(destroys ? Palette.denyInk : Palette.ink2)
          .frame(width: 18)
          .accessibilityHidden(true)
        title.font(Typography.scaled(16, .medium, relativeTo: .callout)).foregroundStyle(Palette.ink)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        RiskTag(risk: risk)
      }
      content
    }
    .padding(13)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(destroys ? Palette.destroyFill : Palette.askFill, in: shape)
    .overlay { if destroys { shape.strokeBorder(Palette.destroyEdge, lineWidth: 0.75) } }
    .environment(\.askRisk, risk)
    .accessibilityElement(children: .contain)
  }
}

extension AskCard where Content == EmptyView {
  init(icon: ImageResource, title: Text, risk: PermissionRisk = .safe) {
    self.init(icon: icon, title: title, risk: risk) { EmptyView() }
  }
}

extension EnvironmentValues {
  @Entry fileprivate var askRisk = PermissionRisk.safe
}

struct RiskTag: View {
  let risk: PermissionRisk

  var body: some View {
    switch risk {
    case .safe: EmptyView()
    case .risky: tag(Text("Risky"), Palette.riskInk, Palette.riskFill)
    case .destructive: tag(Text("Destructive"), Palette.denyInk, Palette.destroyTag)
    }
  }

  private func tag(_ words: Text, _ ink: Color, _ fill: Color) -> some View {
    words.font(Typography.scaled(12, .semibold, relativeTo: .caption)).foregroundStyle(ink)
      .lineLimit(1)
      .padding(.horizontal, 8)
      .frame(minHeight: 21)
      .background(fill, in: Capsule())
      .fixedSize()
  }
}

/// The command or path a request is about, as it will run.
struct AskCode: View {
  let text: String
  var lines = 6

  var body: some View {
    Text(verbatim: text)
      .font(Typography.mono(13, relativeTo: .footnote))
      .foregroundStyle(Palette.ink2)
      .lineLimit(lines)
      .textSelection(.enabled)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.leading, 26)
      .padding(.top, 7)
  }
}

/// One thing to know before answering, in the color of the risk.
struct AskFact: View {
  let icon: ImageResource
  let text: Text
  var lines: Int?
  /// Never in the color of the risk, such as the agent's own reason.
  var quiet = false
  @Environment(\.askRisk) private var cardRisk

  private var risk: PermissionRisk { quiet ? .safe : cardRisk }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(icon: icon).font(Typography.icon(14)).frame(width: 18).accessibilityHidden(true)
      text.font(Typography.scaled(13, risk == .safe ? .regular : .medium, relativeTo: .footnote))
        .lineLimit(lines)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .foregroundStyle(ink)
    .padding(.top, 7)
  }

  private var ink: Color {
    switch risk {
    case .safe: Palette.ink3
    case .risky: Palette.riskInk
    case .destructive: Palette.denyInk
    }
  }
}

/// Rows of what a request would change or start, inside its card.
struct AskRows<Content: View>: View {
  @ViewBuilder var content: Content

  var body: some View {
    VStack(spacing: 0) {
      Group(subviews: content) { rows in
        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
          row
            .frame(minHeight: 36)
            .overlay(alignment: .top) {
              if index > 0 { Rectangle().fill(Palette.line).frame(height: 0.5) }
            }
        }
      }
    }
    .font(Typography.scaled(14.5, relativeTo: .subheadline))
    .padding(.leading, 26)
    .padding(.top, 5)
  }
}

/// A permission in plain words: what kind of thing it does and what is always true of doing it.
/// The words are Kettu's own, read from the command itself, so an agent cannot dress up what it
/// asks for; the agent's reason is shown as its own line.
struct PermissionWords {
  let icon: ImageResource
  let title: Text
  /// What always follows from it, shown when the host says it is risky.
  var truth: (icon: ImageResource, text: Text)?

  static func of(_ tool: ToolEntry, folder: String?) -> PermissionWords {
    switch tool.toolKind {
    case .execute:
      return command(tool.rawInput ?? tool.title)
    case .fetch:
      let subject = PermissionSubject.of(tool, folder: folder)
      if let host = URL(string: subject)?.host() { return .init(icon: .globe, title: Text("Open \(host)")) }
      return .init(icon: .globe, title: Text("Open a page"))
    case .edit: return .init(icon: .fileEdit, title: Text("Edit a file"))
    case .delete:
      return .init(
        icon: .trash, title: Text("Delete a file"), truth: (.alert, Text("It doesn’t go to the Trash")))
    case .move: return .init(icon: .fileEdit, title: Text("Move a file"))
    case .read: return .init(icon: .fileView, title: Text("Read a file"))
    case .search: return .init(icon: .search, title: Text("Search"))
    default: return .init(icon: tool.kindIcon, title: Text(verbatim: tool.title))
    }
  }

  private static func command(_ command: String) -> PermissionWords {
    for (pattern, words) in known where command.contains(pattern) { return words() }
    return .init(icon: .terminal, title: Text("Run a command"))
  }

  /// The commands whose meaning does not depend on their arguments, the most destructive first.
  private static let known: [(Regex<Substring>, () -> PermissionWords)] = [
    (
      /\brm\s+(?:-\w+\s+)*\S/,
      { .init(icon: .trash, title: Text("Delete files"), truth: (.alert, Text("It can’t be undone"))) }
    ),
    (
      /\bgit\s+push\b[^|;&]*(?:\s-f\b|\s--force)/,
      {
        .init(
          icon: .upload, title: Text("Overwrite a branch on the server"),
          truth: (.alert, Text("It can drop commits others pushed")))
      }
    ),
    (
      /\bgit\s+(?:reset\s+--hard|clean\s+-\w*f|checkout\s+--\s)/,
      { .init(icon: .undo, title: Text("Throw away changes"), truth: (.alert, Text("Uncommitted work is lost"))) }
    ),
    (
      /\bgit\s+worktree\s+remove\b/,
      {
        .init(
          icon: .trash, title: Text("Remove a worktree"),
          truth: (.alert, Text("Uncommitted work in it is lost")))
      }
    ),
    (
      /\bgit\s+push\b/,
      {
        .init(
          icon: .upload, title: Text("Push a branch"), truth: (.eye, Text("Everyone in the repository will see it")))
      }
    ),
    (/\bgit\s+commit\b/, { .init(icon: .commit, title: Text("Commit changes")) }),
    (
      /\bgh\s+pr\s+merge\b/,
      { .init(icon: .merge, title: Text("Merge a pull request"), truth: (.eye, Text("It changes the shared branch"))) }
    ),
    (
      /\bgh\s+pr\s+create\b/,
      {
        .init(
          icon: .pr, title: Text("Open a pull request"), truth: (.eye, Text("Everyone in the repository will see it")))
      }
    ),
    (
      /\bsudo\s/,
      {
        .init(
          icon: .terminal, title: Text("Run a command as administrator"),
          truth: (.alert, Text("It can change anything on the computer")))
      }
    ),
    (
      /\b(?:npm|pnpm|yarn|bun)\s+publish\b/,
      { .init(icon: .package, title: Text("Publish a package"), truth: (.eye, Text("Everyone can install it"))) }
    ),
    (
      /\b(?:(?:npm|pnpm|yarn|bun|brew|pip3?|cargo|gem)\s+(?:install|add|i)\b|apt(?:-get)?\s+install\b)/,
      { .init(icon: .package, title: Text("Install packages")) }
    ),
    (
      /\b(?:npm|pnpm|yarn|bun|cargo|go|swift)\s+(?:run\s+)?test|\b(?:vitest|jest|pytest)\b/,
      { .init(icon: .test, title: Text("Run tests")) }
    ),
  ]
}

extension PendingPermission.Option {
  /// What choosing this always allows, named as the host names it, with commands in mono.
  func alwaysWords() -> Text {
    if id == kettuAllowBotMcpOptionId { return Text("Always allow for this Bot") }
    if id == kettuAllowSessionOptionId { return Text("Always allow in this session") }
    // An agent that says no more than this says it in English.
    if name == "Always allow" { return Text("Always allow") }
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    guard name.contains("`"), var words = try? AttributedString(markdown: name, options: options) else {
      return Text(verbatim: name)
    }
    for run in words.runs where run.inlinePresentationIntent?.contains(.code) == true {
      words[run.range].font = Typography.mono(14, relativeTo: .subheadline)
    }
    return Text(words)
  }
}
