import KettuKit
import Observation
import SwiftUI
import os

/// Where something shared from another app went, for the navigation to open.
enum SharedDestination {
  /// Its draft already holds the share.
  case session(SessionRef)
  case newSession(SharedNewSession)
  /// The Bot's chat; `text` goes into its first message when no chat holds a draft yet.
  case bot(BotRef, text: String?)
}

/// New session to open with what was shared to it: its host and project, and the draft.
struct SharedNewSession: Identifiable {
  let id: UUID
  let hostId: String
  let projectPath: String
  /// The agent picked in the share, else New session's own choice.
  let agentId: String?
  let draft: String
  /// The pictures and files, for the composer to add as it adds its own.
  let files: [SharedFile]
}

/// A shared picture or file, moved into the app's temporary folder.
struct SharedFile {
  let url: URL
  let kind: PendingShare.File.Kind
}

extension AppModel {
  /// Puts what was shared to Kettu in place, at launch and on each return to the foreground: a
  /// session's share into its draft, the latest share for New session into `shared`, and otherwise
  /// the last session shared to. A New session in `shared` stays until the navigation opens it.
  func receiveShares() {
    guard let store = PendingShareStore.appGroup else { return }
    // One read at a time, so none places a share twice.
    receivesSharesAgain = true
    guard !receivingShares else { return }
    receivingShares = true
    // The folder is read off the main actor, so its disk does not hold up the frame the app comes
    // forward in.
    Task {
      while receivesSharesAgain {
        receivesSharesAgain = false
        let pending = await Task.detached(priority: .userInitiated) { store.pending() }.value
        if !pending.isEmpty { place(pending, from: store) }
      }
      receivingShares = false
    }
  }

  private func place(_ pending: [PendingShare], from store: PendingShareStore) {
    let folder = FileManager.default.temporaryDirectory.appending(path: "Shared")
    // One New session at a time; the others wait for the next return to the foreground.
    let newSession = pending.last { if case .newSession = $0.destination { true } else { false } }
    for share in pending {
      guard let host = host(share.destination.hostId), !host.wasRemoved else {
        Logger.appGroup.notice("Dropped a share for a host this device no longer has")
        store.remove(share)
        continue
      }
      if case .newSession = share.destination, share.id != newSession?.id || isOpeningNewSession { continue }
      let files: [SharedFile]
      do {
        files = zip(try store.take(share, into: folder), share.files).map { SharedFile(url: $0, kind: $1.kind) }
      } catch {
        Logger.appGroup.error("Could not take a share: \(error.localizedDescription)")
        continue
      }
      switch share.destination {
      case .session(let hostId, let sessionId):
        host.session(sessionId).addShared(share.text, files: files)
        if !isOpeningNewSession { shared = .session(SessionRef(hostId: hostId, sessionId: sessionId)) }
      case .bot(let hostId, let botId):
        let bot = host.bot(botId)
        let chat = bot.flatMap { $0.mainSessionId ?? $0.defaultChat?.sessionId }
        if let chat { host.session(chat).addShared(share.text, files: files) }
        if !isOpeningNewSession {
          shared = .bot(BotRef(hostId: hostId, botId: botId), text: chat == nil ? share.text : nil)
        }
      case .newSession(let hostId, let projectPath, let agentId):
        shared = .newSession(
          SharedNewSession(
            id: share.id, hostId: hostId, projectPath: projectPath, agentId: agentId, draft: share.text, files: files))
      }
    }
  }

  private var isOpeningNewSession: Bool {
    if case .newSession = shared { true } else { false }
  }
}

extension SessionModel {
  /// Adds a share to the draft through the composer's own paths, its files once the host is
  /// connected; nothing is sent.
  func addShared(_ text: String, files: [SharedFile]) {
    if !text.isEmpty { draft = draft.isEmpty ? text : draft + "\n\n" + text }
    attachments.addShared(files)
  }
}
