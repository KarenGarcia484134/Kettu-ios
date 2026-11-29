import Foundation
import Testing

@testable import KettuKit

private let baseSessionJSON: JSONObject = [
  "id": "s1", "agentId": "claude-code", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "ready",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [],
  "queuePaused": false,
]

private func makeThread(_ entries: [JSONObject] = []) throws -> ThreadState {
  try ThreadState(snapshot: SessionSnapshot(session: baseSessionJSON, entries: entries, seq: 0, older: nil, plan: nil))
}

private func hostUserEntry(
  id: String,
  content: [UserContent],
  deviceId: String? = "dev-ios",
  deviceName: String = "My iPhone",
  at: Double? = nil,
  steered: Bool? = nil
) throws -> JSONObject {
  var obj: JSONObject = [
    "kind": "user",
    "id": .string(id),
    "content": try JSONValue(encoding: content),
  ]
  if let deviceId { obj["device"] = ["id": .string(deviceId), "name": .string(deviceName)] }
  if let at { obj["at"] = .double(at) }
  if let steered { obj["steered"] = .bool(steered) }
  return obj
}

@Suite struct OptimisticSends {
  @Test func settlesOrdinaryPatchEchoInPlaceWithoutDuplicates() throws {
    let initial: JSONObject = ["kind": "agent", "id": "a:0", "markdown": "Hello", "attachments": [], "streaming": false]
    var thread = try makeThread([initial])
    var queue = OptimisticSendQueue()

    let opt = try queue.enqueue(content: [.text("Run tests")], into: &thread, id: "optimistic:1")
    #expect(thread.order == ["a:0", opt.id])
    #expect(queue.pending.count == 1)

    // 主机通过 session.patches 推回真实 user 条目（带本设备标识与后续 agent 回复）
    let realUser = try hostUserEntry(id: "u:1", content: [.text("Run tests")], deviceId: "dev-ios")
    let reply: JSONObject = ["kind": "agent", "id": "a:1", "markdown": "Running...", "attachments": [], "streaming": true]
    let batch = PatchBatch(sessionId: "s1", seq: 1, patches: [.entryAdd(realUser), .entryAdd(reply)])

    let result = try queue.apply([batch], after: 0, ownDeviceId: "dev-ios", to: &thread)
    #expect(result.lastSeq == 1)
    #expect(queue.isEmpty)
    // 原位替换无重复气泡：不存在 optimistic:1，只有一条 u:1
    #expect(thread.order == ["a:0", "u:1", "a:1"])
    #expect(thread.byId[opt.id] == nil)
  }

  @Test func settlesSnapshotEchoAndGuardsAgainstStaleDuplicateHistory() throws {
    let oldMsg = try hostUserEntry(id: "u:old", content: [.text("ok")], deviceId: "dev-ios", at: 1_000)
    var thread = try makeThread([oldMsg])
    var queue = OptimisticSendQueue()

    let sentAt = Date(timeIntervalSince1970: 500)
    let opt = try queue.enqueue(content: [.text("ok")], into: &thread, id: "optimistic:snap", at: sentAt)
    #expect(opt.afterEntryId == "u:old")

    // 情况 1：快照还未收录新消息（仅含历史同名 u:old），乐观气泡必须留在末尾不误删
    var snapBefore = try makeThread([oldMsg])
    queue.reconcileSnapshot(&snapBefore, ownDeviceId: "dev-ios")
    #expect(queue.pending.count == 1)
    #expect(snapBefore.order == ["u:old", opt.id])

    // 情况 2：快照已收录新消息 u:new，乐观气泡无感去重结算
    let newMsg = try hostUserEntry(id: "u:new", content: [.text("ok")], deviceId: "dev-ios", at: 500_100)
    var snapAfter = try makeThread([oldMsg, newMsg])
    queue.reconcileSnapshot(&snapAfter, ownDeviceId: "dev-ios")
    #expect(queue.isEmpty)
    #expect(snapAfter.order == ["u:old", "u:new"])
  }

  @Test func handlesTwoConsecutiveSendsInOrderWithoutDroppingSecond() throws {
    var thread = try makeThread()
    var queue = OptimisticSendQueue()

    let opt1 = try queue.enqueue(content: [.text("First")], into: &thread, id: "optimistic:1")
    let opt2 = try queue.enqueue(content: [.text("Second")], into: &thread, id: "optimistic:2")
    #expect(thread.order == [opt1.id, opt2.id])

    // 第一条回声连同它的回复先到：opt1 结算替换，opt2 仍保持在线程末尾
    let real1 = try hostUserEntry(id: "u:1", content: [.text("First")], deviceId: "dev-ios")
    let reply1: JSONObject = ["kind": "agent", "id": "a:1", "markdown": "Ack 1", "attachments": [], "streaming": false]
    _ = try queue.apply(
      [PatchBatch(sessionId: "s1", seq: 1, patches: [.entryAdd(real1), .entryAdd(reply1)])],
      after: 0, ownDeviceId: "dev-ios", to: &thread)
    #expect(queue.pending.map(\.id) == [opt2.id])
    #expect(thread.order == ["u:1", "a:1", opt2.id])

    // 第二条回声到达（含 steered 标记）
    let real2 = try hostUserEntry(id: "u:2", content: [.text("Second")], deviceId: "dev-ios", steered: true)
    _ = try queue.apply(
      [PatchBatch(sessionId: "s1", seq: 2, patches: [.entryAdd(real2)])],
      after: 1, ownDeviceId: "dev-ios", to: &thread)
    #expect(queue.isEmpty)
    #expect(thread.order == ["u:1", "a:1", "u:2"])
  }

  @Test func rollsBackOnlyTheFailedOptimisticBubble() throws {
    var thread = try makeThread()
    var queue = OptimisticSendQueue()

    let opt1 = try queue.enqueue(content: [.text("Keep me")], into: &thread, id: "optimistic:1")
    let opt2 = try queue.enqueue(content: [.text("Will fail")], into: &thread, id: "optimistic:2")
    var optionalThread: ThreadState? = thread

    #expect(queue.rollback(id: opt2.id, from: &optionalThread) == true)
    #expect(optionalThread?.order == [opt1.id])
    #expect(queue.pending.map(\.id) == [opt1.id])
    // 重复撤回返回 false，不产生副作用
    #expect(queue.rollback(id: opt2.id, from: &optionalThread) == false)
  }

  @Test func doesNotConsumeOptimisticBubbleOnOtherDeviceOrDifferentContent() throws {
    var thread = try makeThread()
    var queue = OptimisticSendQueue()

    let opt = try queue.enqueue(content: [.text("Deploy")], into: &thread, id: "optimistic:1")

    // 另一台设备发送了不同内容 + 相同内容；以及桌面端主窗口（无 device）发送了相同内容：都不应误删本机乐观气泡
    let otherContent = try hostUserEntry(id: "u:other-text", content: [.text("Check logs")], deviceId: "dev-ipad")
    let otherDeviceSame = try hostUserEntry(id: "u:other-dev", content: [.text("Deploy")], deviceId: "dev-ipad")
    let desktopSame = try hostUserEntry(id: "u:desktop", content: [.text("Deploy")], deviceId: nil)

    _ = try queue.apply(
      [
        PatchBatch(
          sessionId: "s1", seq: 1,
          patches: [.entryAdd(otherContent), .entryAdd(otherDeviceSame), .entryAdd(desktopSame)])
      ],
      after: 0, ownDeviceId: "dev-ios", to: &thread)

    #expect(queue.pending.map(\.id) == [opt.id])
    #expect(thread.order == ["u:other-text", "u:other-dev", "u:desktop", opt.id])
  }

  @Test func matchesHostEnrichedImageBlobHashAndAttachmentMetadata() throws {
    let sentContent: [UserContent] = [
      .text("Look at this\r\n"),
      .ref(.image(mimeType: "image/png", data: "base64-inline", blob: nil)),
      .ref(.attachment(Attachment(id: "att-1", type: "file", name: "log.txt", uri: nil, mimeType: nil, size: nil))),
    ]
    let hostContent: [UserContent] = [
      .text("Look at this\n"),
      .ref(.image(mimeType: "image/png", data: nil, blob: "sha256-blob-hash")),
      .ref(
        .attachment(
          Attachment(
            id: "att-1", type: "file", name: "log.txt", uri: "file:///tmp/log.txt", mimeType: "text/plain", size: 42,
            blob: "blob-2"))),
    ]
    #expect(OptimisticSendQueue.sameContent(sentContent, hostContent))
  }

  @Test func deviceCacheSkipsOptimisticEntries() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "kettu-opt-cache-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = DeviceCache(folder: folder, delay: 0.01, longestWait: 0.05)

    var thread = try makeThread([try hostUserEntry(id: "u:real", content: [.text("Saved")], deviceId: "dev-ios")])
    var queue = OptimisticSendQueue()
    _ = try queue.enqueue(content: [.text("Unsent optimistic")], into: &thread, id: "optimistic:temp")
    cache.save(thread, on: "h1")
    cache.flushNow()

    let loaded = try #require(cache.thread("s1", on: "h1"))
    #expect(loaded.entries.compactMap { $0["id"]?.stringValue } == ["u:real"])
  }
}
