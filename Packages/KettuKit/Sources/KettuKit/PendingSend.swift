import CryptoKit
import Foundation

/// A message sent to a session or a Bot whose answer has not come: it may have arrived. Its
/// `requestId` is kept with what was sent, so the same message sent again carries it and the host
/// runs it once, and the host is asked whether the first one arrived.
public struct PendingSend: Codable, Hashable, Sendable {
  public let requestId: String
  /// What it was to, as its host knows it: the id of a session or a Bot.
  public let scope: String
  /// Fingerprints of the message, and of what else decides how it runs, such as the model.
  public let message: String
  public let options: String
  /// It went out and no answer came, so it is neither done nor failed.
  public private(set) var unsure: Bool

  public init(scope: String, message: String, options: String, requestId: String = UUID().uuidString.lowercased()) {
    self.requestId = requestId
    self.scope = scope
    self.message = message
    self.options = options
    unsure = false
  }

  /// The send of a message: the one that waits for its answer when nothing of it changed, else a
  /// new one.
  public static func next(after before: PendingSend?, scope: String, message: String, options: String)
    -> PendingSend
  {
    if let before, before.scope == scope, before.message == message, before.options == options { return before }
    return PendingSend(scope: scope, message: message, options: options)
  }

  /// What to keep of the send after it failed with `error`, for the message sent again; nil once
  /// the host refused it, since it did not run. One that may have arrived before is kept whatever
  /// the next try ends with: the host can refuse that one and still have run the first.
  public func failed(with error: any Error) -> PendingSend? {
    if Self.mayHaveArrived(error) {
      var kept = self
      kept.unsure = true
      return kept
    }
    return unsure ? self : nil
  }

  /// Whether the message went out and nothing is known of what became of it. `offline` is thrown
  /// before anything is sent.
  public static func mayHaveArrived(_ error: any Error) -> Bool {
    switch error {
    case let error as HostRequestError:
      // An answer that could not be read is one the host gave.
      error.reply != nil || ["timeout", "host_restarted", "host_offline", "unavailable"].contains(error.code)
    case is DecodingError: true
    case let error as URLError: [.timedOut, .networkConnectionLost].contains(error.code)
    default: false
    }
  }

  /// A short text that is the same for the same values.
  public static func fingerprint(_ value: some Encodable) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    let data = (try? encoder.encode(value)) ?? Data()
    return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
  }

  /// The fingerprint of what the user wrote and put in a box: its text but for the white space
  /// around it, the host's records of its attachments, the words of what it mentions, and its
  /// comments on passages.
  public static func message(
    text: String, attachments: [String] = [], surfaces: [String] = [], comments: [PassageComment] = []
  ) -> String {
    fingerprint([
      [text.trimmingCharacters(in: .whitespacesAndNewlines)], attachments, surfaces,
      comments.flatMap { [$0.passage, $0.note] },
    ])
  }

  /// How long to wait before each time the host is asked, for half an hour in all.
  public static let waits: [Duration] =
    [.zero, .seconds(2), .seconds(5), .seconds(10), .seconds(30)] + Array(repeating: .seconds(60), count: 30)

  /// Asks the host until it says the message arrived. False once `isCurrent` says nobody waits for
  /// it any more, the host is too old to tell, or it took too long. A host that has not got the
  /// message is asked again, since it can still be on its way.
  @MainActor
  public func confirm(
    with client: HostClient,
    isCurrent: @MainActor () -> Bool,
    wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async -> Bool {
    for duration in Self.waits {
      if duration > .zero {
        do { try await wait(duration) } catch { return false }
      }
      guard isCurrent() else { return false }
      do {
        if try await client.checkSend(requestId, to: scope) { return isCurrent() }
      } catch let error as HostRequestError where error.code == "unknown_method" {
        return false
      } catch {
        // Not reached now; asked again.
      }
    }
    return false
  }
}

extension PendingSend {
  /// What became of a send the app closed on, as the host says.
  public enum Fate: Equatable, Sendable {
    case arrived
    /// The host never ran it.
    case missing
    /// The host is too old to tell.
    case unknown
  }

  /// Asks the host until it can say. Nil when cancelled or the host was not reached for too long,
  /// so the send stays kept and is asked about again.
  @MainActor
  public func fate(
    with client: HostClient,
    wait: @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) async -> Fate? {
    for duration in Self.waits {
      if duration > .zero {
        do { try await wait(duration) } catch { return nil }
      }
      guard !Task.isCancelled else { return nil }
      do {
        if let ran = try await client.sendRan(requestId, to: scope) { return ran ? .arrived : .missing }
      } catch let error as HostRequestError where error.code == "unknown_method" {
        return .unknown
      } catch {
        // Not reached now; asked again.
      }
    }
    return nil
  }
}

/// The snapshot of one thread's user-authored comments included in an outbound comment batch.
public struct CommentThreadSnapshot: Hashable, Sendable {
  public let threadId: String
  /// User comments (excluding agent replies) present in the thread when the message was built.
  public let userComments: [ArtifactComment]

  public init(thread: CommentThread) {
    threadId = thread.id
    userComments = thread.comments.filter { !$0.byAgent }
  }

  public init(threadId: String, userComments: [ArtifactComment]) {
    self.threadId = threadId
    self.userComments = userComments
  }

  /// Whether `latest` still holds the exact user comments that were sent and can safely be marked
  /// sent without silently swallowing a reply added while the send was in flight.
  public func canMarkSent(given latest: CommentThread?) -> Bool {
    guard let latest, !latest.isResolved, latest.sentAt == nil else { return false }
    return latest.comments.filter { !$0.byAgent } == userComments
  }
}

/// Result of delivering and marking a batch of artifact comment threads.
public struct CommentSendOutcome: Equatable, Sendable {
  /// Thread ids actually marked sent on the host (unchanged since the sent snapshot).
  public var markedThreadIds: [String]
  /// Thread ids left unmarked because new user replies arrived while the send was in flight.
  public var skippedChangedThreadIds: [String]
  /// Whether `sessions.queue` ran in this attempt (false when retrying marking alone).
  public var queued: Bool

  public init(markedThreadIds: [String], skippedChangedThreadIds: [String], queued: Bool) {
    self.markedThreadIds = markedThreadIds
    self.skippedChangedThreadIds = skippedChangedThreadIds
    self.queued = queued
  }
}

/// Sends from places that keep no draft on disk, each message once: one whose answer never came
/// keeps its `requestId`, which the same message sent again from there carries.
@MainActor
public final class SendOnce {
  public static let shared = SendOnce()

  private struct Key: Hashable {
    let place: String
    let hostId: String
    let scope: String
    let message: String
  }

  private struct ArtifactScope: Hashable {
    let hostId: String
    let artifactId: String
  }

  private struct CommentDeliveryScope: Hashable {
    let hostId: String
    let artifactId: String
    let sessionId: String
  }

  private var kept: [Key: PendingSend] = [:]
  /// Exact user-comment snapshots already queued to a session whose `artifacts.markSent` has not
  /// succeeded yet; retries skip `sessions.queue` for matching snapshots and repeat only marking.
  private var deliveredComments: [CommentDeliveryScope: [String: CommentThreadSnapshot]] = [:]
  /// Active comment sends per artifact so local replies immediately taint their thread id before
  /// `artifacts.markSent` is dispatched.
  private var activeCommentSends: [ArtifactScope: [UUID: Set<String>]] = [:]
  /// In-flight local `artifacts.reply` counts per artifact and thread id.
  private var inFlightReplies: [ArtifactScope: [String: Int]] = [:]
  /// In-flight `artifacts.markSent` tasks per artifact so a local reply submitted while marking is
  /// already on the wire waits for marking to finish before posting, keeping the new reply pending.
  private var activeCommentMarks: [ArtifactScope: [UUID: Task<Void, Never>]] = [:]
  private let wait: @MainActor (Duration) async throws -> Void

  public init(wait: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
    self.wait = wait
  }

  /// Runs `send` with the message's `requestId`. `place` is the control it is sent from, `scope`
  /// the id of what it is to, and `sent` holds everything that decides what runs. `arrived` is
  /// called when the send failed for want of an answer and the host said later that it had come.
  /// With `untilAnswered` the id stays until an answer comes, for a send whose answer the caller
  /// needs, such as the session it made: the host gives it to the same send again.
  public func callAsFunction<T>(
    from place: String, on hostId: String, to scope: String, sent: some Encodable, client: HostClient,
    untilAnswered: Bool = false, arrived: @escaping @MainActor () -> Void = {},
    send: @MainActor (_ requestId: String) async throws -> T
  ) async throws -> T {
    let message = PendingSend.fingerprint(sent)
    let key = Key(place: place, hostId: hostId, scope: scope, message: message)
    let made = PendingSend.next(after: kept[key], scope: scope, message: message, options: "")
    do {
      let result = try await send(made.requestId)
      kept[key] = nil
      return result
    } catch {
      kept[key] = made.failed(with: error)
      if let pending = kept[key], !made.unsure, !untilAnswered { ask(pending, key, client, arrived) }
      throw error
    }
  }

  /// Hands work from the session `origin` to a new one on `hostId`, in a new worktree when one is
  /// given. The same work handed over again after a lost answer gets the session and the worktree
  /// the first try made.
  public func startSession(
    from origin: String, on hostId: String, agentId: String, projectPath: String?, prompt: [UserContent],
    worktree: NewWorktree?, client: HostClient
  ) async throws -> SessionSummary {
    let sent: JSONValue = [
      "origin": .string(origin), "agentId": .string(agentId), "projectPath": projectPath.map(JSONValue.string) ?? .null,
      "prompt": try JSONValue(encoding: prompt), "worktree": worktree?.json ?? .null,
    ]
    return try await self(
      from: "delegate", on: hostId, to: "sessions.create", sent: sent, client: client, untilAnswered: true,
      send: {
        try await client.createSession(
          agentId: agentId, projectPath: projectPath, prompt: prompt, worktree: worktree, requestId: $0)
      })
  }

  /// Starts the session `start` asks for on `hostId`. The same start sent again after a lost answer
  /// gets the session the first try made, with its worktree.
  public func startSession(_ start: SessionStart, on hostId: String, client: HostClient) async throws -> SessionSummary
  {
    try await self(
      from: "new-session", on: hostId, to: "sessions.create", sent: try start.asked, client: client,
      untilAnswered: true,
      send: {
        try await client.createSession(
          agentId: start.agentId, projectPath: start.projectPath, options: start.options, prompt: start.prompt,
          preparedId: start.preparedId, parentId: start.parentId, worktree: start.worktree, role: start.role,
          provider: start.provider, requestId: $0)
      })
  }

  /// Records synchronously that the user started replying to `threadId` on this device so any
  /// in-flight comment send excludes `threadId` from `artifacts.markSent`.
  public func noteCommentThreadChanged(artifactId: String, on hostId: String, threadId: String) {
    let scope = ArtifactScope(hostId: hostId, artifactId: artifactId)
    guard var active = activeCommentSends[scope] else { return }
    for id in active.keys {
      active[id, default: []].insert(threadId)
    }
    activeCommentSends[scope] = active
  }

  /// Coordinates a local reply against any in-flight comment send or `artifacts.markSent` RPC so a
  /// reply created while comments are being sent is never marked as sent.
  public func replyComment<T>(
    artifactId: String,
    on hostId: String,
    threadId: String,
    send: @MainActor () async throws -> T
  ) async throws -> T {
    let scope = ArtifactScope(hostId: hostId, artifactId: artifactId)
    noteCommentThreadChanged(artifactId: artifactId, on: hostId, threadId: threadId)
    inFlightReplies[scope, default: [:]][threadId, default: 0] += 1
    defer {
      if var counts = inFlightReplies[scope] {
        let remaining = (counts[threadId] ?? 1) - 1
        counts[threadId] = remaining > 0 ? remaining : nil
        inFlightReplies[scope] = counts.isEmpty ? nil : counts
      }
    }
    let marks = activeCommentMarks[scope].map { Array($0.values) } ?? []
    for task in marks { await task.value }
    return try await send()
  }

  /// Delivers pending artifact comment `threads` to `sessionId` once and marks only the threads
  /// whose user comments still match the snapshot actually included in the outbound batch.
  ///
  /// - If `sessions.queue` already succeeded for a thread's exact snapshot and marking previously
  ///   failed, retrying skips `sessions.queue` for that thread and repeats only the marking step.
  /// - If a thread receives a new user reply while the send is in flight (locally or from another
  ///   device), that thread is excluded from `artifacts.markSent` so the new reply stays pending.
  @discardableResult
  public func sendComments(
    artifactId: String,
    title: String,
    version: Int,
    threads: [CommentThread],
    on hostId: String,
    to sessionId: String,
    client: HostClient,
    onBackgroundMarked: @escaping @MainActor () -> Void = {}
  ) async throws -> CommentSendOutcome {
    guard !threads.isEmpty else {
      return CommentSendOutcome(markedThreadIds: [], skippedChangedThreadIds: [], queued: false)
    }
    let artifactScope = ArtifactScope(hostId: hostId, artifactId: artifactId)
    let deliveryScope = CommentDeliveryScope(hostId: hostId, artifactId: artifactId, sessionId: sessionId)
    let sendToken = UUID()
    activeCommentSends[artifactScope, default: [:]][sendToken] = []
    defer {
      activeCommentSends[artifactScope]?[sendToken] = nil
      if activeCommentSends[artifactScope]?.isEmpty == true {
        activeCommentSends[artifactScope] = nil
      }
    }

    let snapshots = threads.map(CommentThreadSnapshot.init(thread:))
    let existingDelivered = deliveredComments[deliveryScope] ?? [:]
    let toDeliver = threads.filter { thread in
      existingDelivered[thread.id] != CommentThreadSnapshot(thread: thread)
    }

    var queued = false
    if !toDeliver.isEmpty {
      let deliveredBatchSnapshots = toDeliver.map(CommentThreadSnapshot.init(thread:))
      let message = Comments.message(
        artifactId: artifactId, title: title, version: version, threads: toDeliver)
      _ = try await self(
        from: "comments:\(artifactId)", on: hostId, to: sessionId, sent: message.sent, client: client,
        arrived: { [weak self] in
          guard let self else { return }
          self.recordDelivered(deliveredBatchSnapshots, in: deliveryScope)
          Task {
            do {
              _ = try await self.markDeliveredSnapshots(
                deliveredBatchSnapshots,
                artifactId: artifactId,
                artifactScope: artifactScope,
                deliveryScope: deliveryScope,
                sendToken: nil,
                client: client)
              onBackgroundMarked()
            } catch {
              // Keep delivered snapshots so a manual retry repeats only the marking step.
            }
          }
        },
        send: {
          try await client.queue(sessionId, content: [.text(message.text)], requestId: $0)
        })
      queued = true
      recordDelivered(deliveredBatchSnapshots, in: deliveryScope)
    }

    let marked = try await markDeliveredSnapshots(
      snapshots,
      artifactId: artifactId,
      artifactScope: artifactScope,
      deliveryScope: deliveryScope,
      sendToken: sendToken,
      client: client)
    return CommentSendOutcome(
      markedThreadIds: marked.marked,
      skippedChangedThreadIds: marked.skippedChanged,
      queued: queued)
  }

  private func recordDelivered(_ snapshots: [CommentThreadSnapshot], in scope: CommentDeliveryScope) {
    var current = deliveredComments[scope] ?? [:]
    for snapshot in snapshots {
      current[snapshot.threadId] = snapshot
    }
    deliveredComments[scope] = current
  }

  private func clearDelivered(_ snapshots: [CommentThreadSnapshot], in scope: CommentDeliveryScope) {
    guard var current = deliveredComments[scope] else { return }
    for snapshot in snapshots where current[snapshot.threadId] == snapshot {
      current[snapshot.threadId] = nil
    }
    deliveredComments[scope] = current.isEmpty ? nil : current
  }

  private func markDeliveredSnapshots(
    _ snapshots: [CommentThreadSnapshot],
    artifactId: String,
    artifactScope: ArtifactScope,
    deliveryScope: CommentDeliveryScope,
    sendToken: UUID?,
    client: HostClient
  ) async throws -> (marked: [String], skippedChanged: [String]) {
    let latest = try await client.artifactComments(artifactId)
    let latestById = Dictionary(latest.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

    let locallyChanged = sendToken.flatMap { activeCommentSends[artifactScope]?[$0] } ?? []
    let replyingNow = inFlightReplies[artifactScope].map { Set($0.keys) } ?? []

    var toMark: [CommentThreadSnapshot] = []
    var skippedChanged: [String] = []
    var clearable: [CommentThreadSnapshot] = []

    for snapshot in snapshots {
      let threadId = snapshot.threadId
      let current = latestById[threadId]
      if locallyChanged.contains(threadId) || replyingNow.contains(threadId) {
        skippedChanged.append(threadId)
        if let current, current.comments.filter({ !$0.byAgent }) != snapshot.userComments {
          clearable.append(snapshot)
        }
        continue
      }
      if snapshot.canMarkSent(given: current) {
        toMark.append(snapshot)
      } else {
        if let current, !current.isResolved, current.sentAt == nil {
          skippedChanged.append(threadId)
        }
        clearable.append(snapshot)
      }
    }

    clearDelivered(clearable, in: deliveryScope)

    guard !toMark.isEmpty else {
      return (marked: [], skippedChanged: skippedChanged)
    }

    let threadIds = toMark.map(\.threadId)
    let markToken = UUID()
    let markTask = Task<Result<Void, any Error>, Never> {
      do {
        try await client.markSent(artifactId, threadIds: threadIds, sessionId: deliveryScope.sessionId)
        return .success(())
      } catch {
        return .failure(error)
      }
    }
    let waitTask = Task<Void, Never> { _ = await markTask.value }
    activeCommentMarks[artifactScope, default: [:]][markToken] = waitTask
    defer {
      activeCommentMarks[artifactScope]?[markToken] = nil
      if activeCommentMarks[artifactScope]?.isEmpty == true {
        activeCommentMarks[artifactScope] = nil
      }
    }

    switch await markTask.value {
    case .success:
      clearDelivered(toMark, in: deliveryScope)
      return (marked: threadIds, skippedChanged: skippedChanged)
    case .failure(let error):
      throw error
    }
  }

  private func ask(
    _ pending: PendingSend, _ key: Key, _ client: HostClient, _ arrived: @escaping @MainActor () -> Void
  ) {
    Task {
      let came = await pending.confirm(
        with: client, isCurrent: { self.kept[key]?.requestId == pending.requestId }, wait: wait)
      guard came else { return }
      kept[key] = nil
      arrived()
    }
  }
}

/// A session the user starts from a page of its own: what the host is sent, and what the user chose
/// of it.
public struct SessionStart: Sendable {
  /// What the user picked. The page fills in the rest from what it last read of the host, which can
  /// be something else after the drop that lost an answer: the host's prepared session goes with
  /// the connection, and its options with it.
  public struct Picks: Hashable, Sendable {
    public var options: [String: ConfigValue]
    public var provider: SessionProviderArg?
    /// What a new worktree is cut from; nil is wherever the project stands.
    public var base: String?

    public init(options: [String: ConfigValue] = [:], provider: SessionProviderArg? = nil, base: String? = nil) {
      self.options = options
      self.provider = provider
      self.base = base
    }
  }

  public var agentId: String
  public var projectPath: String?
  public var prompt: [UserContent]
  public var options: [String: ConfigValue]
  public var preparedId: String?
  public var parentId: String?
  public var worktree: NewWorktree?
  public var role: String?
  public var provider: SessionProviderArg?
  public var picks: Picks

  public init(
    agentId: String, projectPath: String?, prompt: [UserContent], options: [String: ConfigValue] = [:],
    preparedId: String? = nil, parentId: String? = nil, worktree: NewWorktree? = nil, role: String? = nil,
    provider: SessionProviderArg? = nil, picks: Picks
  ) {
    self.agentId = agentId
    self.projectPath = projectPath
    self.prompt = prompt
    self.options = options
    self.preparedId = preparedId
    self.parentId = parentId
    self.worktree = worktree
    self.role = role
    self.provider = provider
    self.picks = picks
  }

  /// What makes two starts the same one: only what the user asked for.
  var asked: JSONValue {
    get throws {
      var asked: JSONObject = [
        "agentId": .string(agentId), "prompt": try JSONValue(encoding: prompt),
        "options": .object(picks.options.mapValues(\.json)),
      ]
      asked["projectPath"] = projectPath.map(JSONValue.string)
      asked["parentId"] = parentId.map(JSONValue.string)
      asked["role"] = role.map(JSONValue.string)
      // Kettu's own models go as null, which is not the same as no pick.
      asked["provider"] = picks.provider.map { ["picked": $0.json] }
      if let worktree {
        asked["worktree"] = [
          "base": picks.base.map(JSONValue.string) ?? .null, "branch": worktree.branch.map(JSONValue.string) ?? .null,
        ]
      }
      return .object(asked)
    }
  }
}
