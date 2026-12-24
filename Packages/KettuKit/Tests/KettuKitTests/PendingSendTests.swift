import Foundation
import Synchronization
import Testing

@testable import KettuKit

/// A host that runs each `requestId` once, and whose answers can be lost on the way back.
private final class LossyHost: HostChannel {
  struct State {
    var ran: [String] = []
    var ids: [String] = []
    var known: Set<String> = []
    var lost = 0
    var checks = 0
    var knowsChecks = true
  }

  let state = Mutex(State())

  func loseAnswers(_ count: Int) { state.withLock { $0.lost = count } }

  func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
    try state.withLock { state in
      if method == "sessions.checkSend" {
        state.checks += 1
        guard state.knowsChecks else { throw HostRequestError(code: "unknown_method", message: "") }
        return ["sent": .bool(state.known.contains(params["requestId"]?.stringValue ?? ""))]
      }
      let id = params["requestId"]?.stringValue
      if let id { state.ids.append(id) }
      if id.map({ state.known.insert($0).inserted }) ?? true { state.ran.append(method) }
      if state.lost > 0 {
        state.lost -= 1
        throw HostRequestError(code: "host_restarted", message: "")
      }
      return ["itemId": nil]
    }
  }

  func messages() -> AsyncStream<ChannelMessage> { AsyncStream { $0.finish() } }
}

private let dropped = HostRequestError(code: "host_restarted", message: "")
private let refused = HostRequestError(code: "invalid_params", message: "No")

@Suite struct PendingSendTests {
  private func next(_ before: PendingSend?, _ text: String, options: String = "a") -> PendingSend {
    .next(after: before, scope: "s1", message: PendingSend.message(text: text), options: options)
  }

  @Test func everySendCarriesItsId() async throws {
    let session: JSONValue = ["id": "s2", "agentId": "codex", "title": nil, "status": "idle"]
    let channel = CallRecorder(["sessions.delegate": session])
    let client = HostClient(channel: channel)
    let text: [UserContent] = [.text("Go")]
    try await client.prompt("s1", content: text, requestId: "r1")
    _ = try await client.queue("s1", content: text, requestId: "r1")
    try await client.switchAgent("s1", agentId: "codex", content: text, requestId: "r1")
    try await client.sideAsk("s1", question: "Why?", requestId: "r1")
    _ = try? await client.delegate("s1", agentId: "codex", content: text, requestId: "r1")
    _ = try? await client.sendBotChat(botId: "b1", chatId: "main", text: "Go", requestId: "r1")
    #expect(channel.requests.count == 6)
    #expect(channel.requests.allSatisfy { $0.params["requestId"] == "r1" })
    try await client.prompt("s1", content: text)
    #expect(channel.last?.params["requestId"] == nil)
  }

  @Test func onlyAnUnchangedRetryKeepsTheId() throws {
    let first = next(nil, "Run the tests")
    let kept = try #require(first.failed(with: dropped))
    #expect(kept.unsure)
    #expect(next(kept, "Run the tests").requestId == first.requestId)
    #expect(next(kept, " Run the tests\n").requestId == first.requestId)
    #expect(next(kept, "Run all the tests").requestId != first.requestId)
    #expect(next(kept, "Run the tests", options: "b").requestId != first.requestId)
    // Confirmed, or refused by the host: a new send.
    #expect(next(nil, "Run the tests").requestId != first.requestId)
    #expect(first.failed(with: refused) == nil)
  }

  @Test func theMessageIsItsTextAttachmentsMentionsAndComments() {
    let plain = PendingSend.message(text: "Fix")
    #expect(plain == PendingSend.message(text: "Fix"))
    #expect(plain != PendingSend.message(text: "Fix", attachments: ["a1"]))
    #expect(PendingSend.message(text: "Fix", attachments: ["x"]) != PendingSend.message(text: "Fix", surfaces: ["x"]))
    #expect(plain != PendingSend.message(text: "Fix", comments: [PassageComment(passage: "p", note: "n")]))
    // A comment is the same one after it was put back.
    #expect(
      PendingSend.message(text: "", comments: [PassageComment(passage: "p", note: "n")])
        == PendingSend.message(text: "", comments: [PassageComment(passage: "p", note: "n")]))
  }

  @Test func aSendThatMayHaveArrivedStaysSoWhateverTheNextTrySays() throws {
    let kept = try #require(next(nil, "Go").failed(with: HostRequestError(code: "timeout", message: "")))
    #expect(kept.failed(with: refused) == kept)
    #expect(kept.failed(with: HostRequestError(code: "offline", message: "")) == kept)
    // Never left the phone.
    #expect(next(nil, "Go").failed(with: HostRequestError(code: "offline", message: "")) == nil)
  }

  @Test func outlivesTheAppWithTheDraftAndTheHeldMessages() async throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-pending-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let kept = try #require(next(nil, "Go").failed(with: dropped))
    let held = next(nil, "Later")
    let store = DraftStore(folder: folder, delay: 60)
    await store.saveAndFlush(
      SessionDraft(text: "Go", held: [.init(text: "Later", pending: held)], pending: kept), for: "s1", on: "h1")
    let read = try #require(DraftStore(folder: folder, delay: 60).draft("s1", on: "h1"))
    #expect(read.pending == kept)
    #expect(read.held.first?.pending == held)
    // Nothing left to send: the send goes with the draft.
    #expect(SessionDraft(text: "", pending: kept).isEmpty)
  }

  @Test func readsDraftsFromBeforeSendsHadIds() throws {
    let old: JSONValue = [
      "text": "Go", "items": [], "surfaces": [],
      "held": [["text": "Later", "comments": [], "items": [], "surfaces": []]],
    ]
    let draft = try old.decode(as: SessionDraft.self)
    #expect(draft.pending == nil && draft.held.first?.pending == nil)
  }

  @MainActor @Test func asksUntilTheHostSaysItArrived() async throws {
    let host = LossyHost()
    let pending = next(nil, "Go")
    var waited: [Duration] = []
    let arrived = await pending.confirm(
      with: HostClient(channel: host), isCurrent: { true },
      wait: {
        waited.append($0)
        if waited.count == 3 { host.state.withLock { _ = $0.known.insert(pending.requestId) } }
      })
    #expect(arrived)
    #expect(waited == Array(PendingSend.waits[1...3]))
  }

  @MainActor @Test func stopsAskingAnOldHostAndForASendNobodyWaitsFor() async throws {
    let host = LossyHost()
    let client = HostClient(channel: host)
    #expect(await next(nil, "Go").confirm(with: client, isCurrent: { false }, wait: { _ in }) == false)
    #expect(host.state.withLock { $0.checks } == 0)
    host.state.withLock { $0.knowsChecks = false }
    #expect(await next(nil, "Go").confirm(with: client, isCurrent: { true }, wait: { _ in }) == false)
    #expect(host.state.withLock { $0.checks } == 1)
  }
}

@MainActor @Suite struct SendOnceTests {
  private func send(
    _ once: SendOnce, _ host: LossyHost, _ text: String = "Continue",
    arrived: @escaping @MainActor @Sendable () -> Void = {}
  )
    async throws
  {
    let client = HostClient(channel: host)
    _ = try await once(
      from: "continue", on: "h1", to: "s1", sent: text, client: client, arrived: arrived,
      send: { try await client.queue("s1", content: [.text(text)], requestId: $0) })
  }

  @Test func aRetryAfterALostAnswerRunsOnce() async throws {
    let host = LossyHost()
    // Never asks the host, as while it is away.
    let once = SendOnce(wait: { _ in throw CancellationError() })
    host.state.withLock { $0.knowsChecks = false }
    host.loseAnswers(1)
    await #expect(throws: HostRequestError.self) { try await send(once, host) }
    try await send(once, host)
    #expect(host.state.withLock { $0.ran.count } == 1)
    #expect(host.state.withLock { Set($0.ids).count } == 1)
    // The same words after the first were confirmed are another message.
    try await send(once, host)
    #expect(host.state.withLock { $0.ran.count } == 2)
  }

  @Test func saysWhenALostSendHadArrived() async throws {
    let host = LossyHost()
    let once = SendOnce(wait: { _ in })
    host.loseAnswers(1)
    await withCheckedContinuation { done in
      Task { try? await send(once, host, arrived: { done.resume() }) }
    }
    // Confirmed, so the same words are a new message.
    try await send(once, host)
    #expect(host.state.withLock { $0.ran.count } == 2)
  }
}
