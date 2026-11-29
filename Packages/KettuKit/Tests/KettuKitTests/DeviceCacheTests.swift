import Foundation
import Testing

@testable import KettuKit

// Which copy of a session's thread the device cache keeps when it is saved by where it is kept.

private let session: JSONObject = [
  "id": "s1", "agentId": "fake-agent", "projectPath": "/tmp/project", "acpSessionId": "acp-1", "status": "running",
  "title": nil, "config": [], "commands": [], "usage": nil, "error": nil, "turnStartedAt": nil, "turnStartUsed": nil,
  "createdAt": 1, "updatedAt": 1, "parentId": nil, "origin": "user", "subagent": nil, "routine": nil, "queue": [],
  "queuePaused": false,
]

@MainActor private final class Kept {
  var thread: ThreadState?
}

private func markdown(_ cached: CachedThread?) -> String? {
  cached?.entries.first { $0["id"]?.stringValue == "m:1" }?["markdown"]?.stringValue
}

@Suite struct DeviceCacheThreads {
  @MainActor @Test func writesTheThreadAsItIsWhenTheWriteComes() throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DeviceCache(folder: root, delay: 60)
    let kept = Kept()
    kept.thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session, entries: [["kind": "agent", "id": "m:1", "markdown": "Hel", "streaming": true]], seq: 0))
    cache.save(threadOf: "s1", on: "host-a") { kept.thread }
    try kept.thread?.apply([.entryAppendText(id: "m:1", text: "lo")])
    // Read from where it is kept while it waits, then written as it is when the write comes.
    #expect(markdown(cache.thread("s1", on: "host-a")) == "Hello")
    try kept.thread?.apply([.entryAppendText(id: "m:1", text: "!")])
    cache.flushLatestNow()
    #expect(markdown(DeviceCache(folder: root).thread("s1", on: "host-a")) == "Hello!")
    // Gone from where it was kept: the copy written before stays.
    cache.save(threadOf: "s1", on: "host-a") { nil }
    cache.flushLatestNow()
    #expect(markdown(DeviceCache(folder: root).thread("s1", on: "host-a")) == "Hello!")
  }

  @MainActor @Test func writesAThreadLetGoBeforeTheWrite() throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DeviceCache(folder: root, delay: 60)
    let kept = Kept()
    kept.thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session, entries: [["kind": "agent", "id": "m:1", "markdown": "Hello!", "streaming": false]], seq: 0))
    cache.save(threadOf: "s1", on: "host-a") { kept.thread }
    cache.settle(threadOf: "s1", on: "host-a")
    kept.thread = nil
    cache.flushLatestNow()
    #expect(markdown(DeviceCache(folder: root).thread("s1", on: "host-a")) == "Hello!")
  }

  @Test func measuresAnEntryAgainOnceItChanged() throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let entries: [JSONObject] = (1...5).map {
      ["kind": "agent", "id": .string("m:\($0)"), "markdown": "x", "streaming": false]
    }
    let size = { (entry: JSONObject) in try JSONEncoder().encode(JSONValue.object(entry)).count }
    var grown = entries[4]
    grown["markdown"] = .string("x" + String(repeating: "y", count: 400))
    // Room for the grown last entry and two before it.
    var limits = DeviceCache.Limits()
    limits.bytesPerThread = try size(grown) + size(entries[2]) + size(entries[3]) + 8
    let cache = DeviceCache(folder: root, limits: limits, delay: 60)
    var thread = try ThreadState(snapshot: SessionSnapshot(session: session, entries: entries, seq: 0))
    cache.save(thread, on: "host-a")
    cache.flushNow()
    #expect(DeviceCache(folder: root).thread("s1", on: "host-a")?.entries.count == 5)
    try thread.apply([.entryAppendText(id: "m:5", text: String(repeating: "y", count: 400))])
    cache.save(thread, on: "host-a")
    cache.flushNow()
    // The size kept from before no longer holds for the entry that changed.
    let saved = DeviceCache(folder: root).thread("s1", on: "host-a")
    #expect(saved?.entries.map { $0["id"]?.stringValue } == ["m:3", "m:4", "m:5"])
    #expect(saved?.entries.last == grown)
  }
}

@Suite struct DeviceCacheWrites {
  @Test func writesOnceSavesPauseOrAfterTheLongestWait() async throws {
    let root = FileManager.default.temporaryDirectory.appending(
      path: "cache-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DeviceCache(folder: root, delay: 0.5, longestWait: 1.5)
    var thread = try ThreadState(
      snapshot: SessionSnapshot(
        session: session, entries: [["kind": "agent", "id": "m:1", "markdown": "", "streaming": true]], seq: 0))
    var text = ""
    let start = ContinuousClock.now
    var writtenEarly = 0
    // A save every 50 ms for 2.5 s, as a streaming turn makes them.
    while ContinuousClock.now - start < .milliseconds(2500) {
      text += "x"
      try thread.apply([.entryAppendText(id: "m:1", text: "x")])
      cache.save(thread, on: "host-a")
      if ContinuousClock.now - start < .milliseconds(1000) { writtenEarly = cache.bytesWritten }
      try await Task.sleep(for: .milliseconds(50))
    }
    // Nothing while they kept coming within the pause, then the longest wait wrote one.
    #expect(writtenEarly == 0)
    #expect(cache.bytesWritten > 0)
    try await Task.sleep(for: .milliseconds(1500))
    #expect(markdown(DeviceCache(folder: root).thread("s1", on: "host-a")) == text)
  }
}
