import Foundation
import Testing

@testable import KettuKit

// What clearing a part of this device's storage deletes, and what it leaves.

private func scratch() throws -> URL {
  let folder = FileManager.default.temporaryDirectory.appending(
    path: "kept-\(UUID().uuidString)", directoryHint: .isDirectory)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  return folder
}

private func write(_ bytes: Int, to file: URL) throws {
  try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data(repeating: 1, count: bytes).write(to: file)
}

@Suite struct KeptCopiesClearing {
  @Test func measuresAndClearsOnlyItsOwnFoldersAndFiles() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let icons = root.appending(path: "SiteIcons", directoryHint: .isDirectory)
    try write(100, to: icons.appending(path: "a.png"))
    try write(50, to: icons.appending(path: "nested/b.png"))
    try write(30, to: root.appending(path: "artifacts-host1.json"))
    try write(20, to: root.appending(path: "artifacts-host2.json"))
    try write(70, to: root.appending(path: "other.json"))
    try write(40, to: root.appending(path: "Kept/artifacts-inner.json"))

    let part = KeptCopies(
      folders: [icons, root.appending(path: "Missing", directoryHint: .isDirectory)],
      files: [.init(in: root, prefix: "artifacts-")])
    #expect(part.size() == 200)
    try part.clear()
    #expect(part.size() == 0)
    let manager = FileManager.default
    #expect(!manager.fileExists(atPath: icons.path))
    #expect(!manager.fileExists(atPath: root.appending(path: "artifacts-host1.json").path))
    // What it does not name stays, a file with the prefix in a folder below included.
    #expect(manager.fileExists(atPath: root.appending(path: "other.json").path))
    #expect(manager.fileExists(atPath: root.appending(path: "Kept/artifacts-inner.json").path))
  }

  @Test func anEmptyPrefixNamesNothing() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    try write(10, to: root.appending(path: "a.json"))
    let part = KeptCopies(files: [.init(in: root, prefix: "")])
    #expect(part.size() == 0)
    try part.clear()
    #expect(FileManager.default.fileExists(atPath: root.appending(path: "a.json").path))
  }
}

@Suite struct DeviceCacheClearing {
  private func lists() -> CachedLists {
    CachedLists(savedAt: .now, sessions: [], projects: [], agents: [], agentOptions: [])
  }

  @Test func removesEverySavedHostAndWhatWaitsToBeWritten() throws {
    let root = try scratch()
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DeviceCache(folder: root.appending(path: "host-cache", directoryHint: .isDirectory), delay: 60)
    cache.save(lists(), for: "host-a")
    cache.save(lists(), for: "host-b")
    cache.flushNow()
    #expect(cache.size() > 0)
    #expect(cache.lists("host-a") != nil)
    // A save still waiting is dropped with the rest.
    cache.save(lists(), for: "host-c")
    cache.removeAll()
    cache.flushNow()
    #expect(cache.size() == 0)
    #expect(cache.lists("host-a") == nil && cache.lists("host-b") == nil && cache.lists("host-c") == nil)
    // Saving goes on afterwards.
    cache.save(lists(), for: "host-a")
    cache.flushNow()
    #expect(cache.lists("host-a") != nil)
  }
}
