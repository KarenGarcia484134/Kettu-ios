import KettuKit
import Observation
import SwiftUI

/// The parts of one workflow's card that fold on their own: the card, and once the conversation went
/// on past it, the line it leaves behind and its result further down.
enum WorkflowCardPart: String {
  case card, above, below
}

/// How the user last left each workflow's card on this device, open or folded. A card nobody touched
/// has no choice, so it stands as it does by itself. The latest 200 are kept.
@Observable
@MainActor
final class WorkflowCardFolds {
  private struct Kept: Codable {
    var key: String
    var folded: Bool
  }

  static let shared = WorkflowCardFolds()
  private static let defaultsKey = "workflowCardFolds"
  private static let kept = 200
  private var list: [Kept]

  private init() {
    let data = UserDefaults.standard.data(forKey: Self.defaultsKey)
    list = data.flatMap { try? JSONDecoder().decode([Kept].self, from: $0) } ?? []
  }

  private static func key(_ taskId: String, _ part: WorkflowCardPart) -> String { "\(taskId)/\(part.rawValue)" }

  func folded(_ taskId: String, _ part: WorkflowCardPart) -> Bool? {
    let key = Self.key(taskId, part)
    return list.last { $0.key == key }?.folded
  }

  func set(_ folded: Bool, _ taskId: String, _ part: WorkflowCardPart) {
    let key = Self.key(taskId, part)
    list.removeAll { $0.key == key }
    list.append(Kept(key: key, folded: folded))
    if list.count > Self.kept { list.removeFirst(list.count - Self.kept) }
    if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: Self.defaultsKey) }
  }
}

/// What the card of one workflow holds beside its task: which question is being answered and what is
/// written for it, what is folded open, and what it read of the task. Kept with the host, since the
/// thread lets go of a row that scrolls away.
@Observable
@MainActor
final class WorkflowRun {
  let taskId: String
  @ObservationIgnored private unowned let host: HostModel
  /// The question whose field is open, or whose answer went and waits to be taken.
  var answering: Answering?
  /// Answers not sent yet, by the step's session.
  var drafts: [String: String] = [:]
  /// An answer belongs to the one question it was opened for, so the next one gets its button again.
  struct Answering: Equatable {
    let stepId: String
    let asked: String
    var sent = false
  }

  private(set) var sending = false
  /// Why the last answer did not go, under its field.
  var answerFailure: String?
  /// The steps under a result.
  var stepsShown = false
  /// The rows a long workflow folds at its start and at its end.
  var firstShown = false
  var lastShown = false
  private(set) var busy = false
  var failure: String?
  /// The files that wait to be committed where it worked, once read.
  private(set) var changes: WorkflowChanges?
  /// The library holds the workflow already.
  var saved = false
  private var page: TaskPageModel?
  private var lastView: TaskView?

  private final class Bucket {
    var runs: [String: WorkflowRun] = [:]
    var order: [String] = []
  }

  private static let buckets = NSMapTable<HostModel, Bucket>.weakToStrongObjects()
  private static let kept = 64

  static func of(_ host: HostModel, _ taskId: String) -> WorkflowRun {
    let bucket =
      buckets.object(forKey: host)
      ?? {
        let made = Bucket()
        buckets.setObject(made, forKey: host)
        return made
      }()
    if let run = bucket.runs[taskId] { return run }
    let run = WorkflowRun(host: host, taskId: taskId)
    bucket.runs[taskId] = run
    bucket.order.append(taskId)
    if bucket.order.count > kept { bucket.runs[bucket.order.removeFirst()] = nil }
    return run
  }

  private init(host: HostModel, taskId: String) {
    self.host = host
    self.taskId = taskId
  }

  /// The task in full, read only while the card has to say more than the lists know.
  var view: TaskView? { page?.view ?? lastView }

  /// Follows the task in full while the calling view shows.
  func follow() async {
    let page = TaskPageModel(host: host, taskId: taskId)
    self.page = page
    await page.start()
    guard self.page === page else { return }
    lastView = page.view
    self.page = nil
  }

  // MARK: A step that waits

  func draft(_ sessionId: String) -> Binding<String> {
    Binding(
      get: { self.drafts[sessionId] ?? "" },
      set: { self.drafts[sessionId] = $0.isEmpty ? nil : $0 })
  }

  /// Sends what is written as the user's own message to the step's session; true once it went.
  func send(to sessionId: String) async -> Bool {
    guard !sending, let text = drafts[sessionId]?.noteValue else { return false }
    sending = true
    answerFailure = nil
    defer { sending = false }
    do {
      let requestId = UUID().uuidString
      if host.summary(sessionId)?.status == .running {
        _ = try await host.client.queue(sessionId, content: [.text(text)], requestId: requestId)
      } else {
        try await host.client.prompt(sessionId, content: [.text(text)], requestId: requestId)
      }
      drafts[sessionId] = nil
      return true
    } catch {
      answerFailure = host.words(for: error)
      return false
    }
  }

  /// Lets a step that was stopped, is stuck or could not start go on.
  func goOn(_ stepId: String, held: Bool) {
    guard !busy else { return }
    busy = true
    failure = nil
    Task {
      defer { busy = false }
      // Every page that answers a waiting step goes the same way, so one of them alone is sent.
      if !held, let page, page.view != nil {
        if await !page.retry(stepId, note: nil) { failure = page.actionError }
        return
      }
      do {
        let view = try await host.client.retryStep(taskId: taskId, stepId: stepId, note: nil)
        host.applyTaskSummary(view.summary)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  func stop() {
    guard !busy else { return }
    busy = true
    failure = nil
    Task {
      defer { busy = false }
      do {
        let view = try await host.client.cancelTask(taskId)
        host.applyTaskSummary(view.summary)
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  // MARK: What it came to

  /// Keeps the files that wait to be committed in `folder` current while the calling view shows.
  func followChanges(in folder: String) async {
    let watch = GitWatch(client: host.client, projectPath: folder, watcher: "workflow-\(taskId)")
    let updates = host.updates()
    if let status = try? await watch.status() { await read(status, in: folder) }
    for await update in updates {
      if let status = try? await watch.status(after: update) { await read(status, in: folder) }
    }
    Task { try? await watch.stop() }
  }

  private func read(_ status: GitStatus, in folder: String) async {
    guard status.repo != nil else {
      changes = WorkflowChanges(folder: folder, files: nil)
      return
    }
    guard let files = try? await host.client.gitChanges(folder) else { return }
    let next = WorkflowChanges(folder: folder, files: files)
    if changes != next { changes = next }
  }

  /// Keeps the workflow as the user's own, or asks the agent to publish it.
  func keep(publish: Bool) {
    guard !busy else { return }
    busy = true
    failure = nil
    Task {
      defer { busy = false }
      do {
        if publish {
          try await host.client.publishTaskWorkflow(taskId)
        } else {
          _ = try await host.client.saveTaskWorkflow(taskId)
          saved = true
        }
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  func readSaved() async {
    guard let hash = view?.workflowHash, let library = try? await host.client.workflows() else { return }
    saved = library.contains { $0.hash == hash }
  }
}

/// The files that wait to be committed in one folder.
struct WorkflowChanges: Equatable {
  var folder: String
  /// Nil where there is no repository.
  var files: [ChangedFile]?

  var isClean: Bool { files?.isEmpty == true }
}
