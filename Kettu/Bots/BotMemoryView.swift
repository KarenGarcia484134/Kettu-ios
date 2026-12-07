import KettuKit
import SwiftUI
import UIKit

/// Bot panel · Memory detail view:
/// - Unified Kettu `deskForm` styling matching `HostMemoryPage` (gray desk ground + 18pt hairline cards);
/// - Pending outside proposals awaiting owner approval at the top;
/// - Bot's shared memory (`MemoryScope.bot(bot.id)`) with raised search bar (hidden when empty),
///   swipe edit/delete, context menu, and clean empty stage.
struct BotMemoryView: View {
  let host: HostModel
  let bot: BotView
  @Binding var addingMemory: Bool

  @State private var query = ""
  @State private var editingEntryId: String?
  @State private var pendingDelete: MemoryEntry?
  @State private var busyProposalId: String?
  @State private var failure: String?
  @Environment(AppModel.self) private var app: AppModel?

  private var memory: HostMemory { HostMemory.of(host) }
  private var scope: MemoryScope { .bot(bot.id) }
  private var online: Bool { host.state.isConnected }

  private var proposals: [BotMemoryProposal] {
    host.botMemoryProposals[bot.id] ?? []
  }

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private var rawEntries: [MemoryEntry]? {
    memory.entries(scope)
  }

  private var entries: [MemoryEntry] {
    let raw = rawEntries ?? []
    let needle = trimmedQuery.lowercased()
    guard !needle.isEmpty else { return raw }
    return raw.filter {
      $0.title.lowercased().contains(needle)
        || $0.description.lowercased().contains(needle)
        || $0.body.lowercased().contains(needle)
    }
  }

  private var isCompletelyEmpty: Bool {
    guard let raw = rawEntries else { return false }
    return raw.isEmpty && proposals.isEmpty && trimmedQuery.isEmpty && memory.layerError(scope) == nil
  }

  var body: some View {
    Form {
      if isCompletelyEmpty {
        Section {
          BotDetailEmptyStage(
            icon: .brain,
            title: Text("No memories yet"),
            description: Text("Notes you save here are shared with \(bot.name) across every chat."),
            footnote: Text("Priority: Project › \(bot.name) › Global")
          ) {
            Button {
              addingMemory = true
            } label: {
              Label("Add memory", image: .plus)
            }
            .buttonStyle(.primary(.regular, pill: true))
            .disabled(!online)
          }
          .formBareRow()
        }
      } else {
        // Raised search field matching HostMemoryPage when entries or proposals exist.
        if !(rawEntries ?? []).isEmpty || !trimmedQuery.isEmpty {
          Section {
            SearchField(prompt: Text("Search memory"), text: $query, raised: true)
              .formBareRow()
          }
        }

        // Pending memory proposals from external chats awaiting user approval.
        if !proposals.isEmpty {
          Section {
            ForEach(proposals) { proposal in
              VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: proposal.title)
                  .font(Typography.scaled(15, .semibold, relativeTo: .callout))
                  .foregroundStyle(Palette.ink)
                if !proposal.description.isEmpty {
                  Text(verbatim: proposal.description)
                    .font(Typography.scaled(13, relativeTo: .footnote))
                    .foregroundStyle(Palette.ink2)
                }
                HStack(spacing: 8) {
                  Button("Remember") {
                    answer(proposal, remember: true)
                  }
                  .buttonStyle(.primary(.regular, fill: true))
                  .disabled(!online || busyProposalId == proposal.id)

                  Button("Skip") {
                    answer(proposal, remember: false)
                  }
                  .buttonStyle(.quiet(.regular, fill: true))
                  .disabled(!online || busyProposalId == proposal.id)
                }
                .padding(.top, 4)
              }
              .padding(.vertical, 3)
            }
          } header: {
            HStack(spacing: 6) {
              Circle().fill(Palette.attDot).frame(width: 6.5, height: 6.5)
              CountedHeader(title: Text("Waiting for you"), count: proposals.count)
                .foregroundStyle(Palette.att)
            }
          } footer: {
            Text(
              "Proposed by external channel or group chats. Nothing enters \(bot.name)\u{2019}s memory until you approve."
            )
          }
        }

        // Bot's shared memory entries.
        Section {
          if rawEntries == nil {
            MemoryStatusRow(host: host, error: memory.layerError(scope)) {
              Task { await memory.readLayer(scope) }
            }
          } else {
            if let error = memory.layerError(scope) {
              MemoryStatusRow(host: host, error: error) {
                Task { await memory.readLayer(scope) }
              }
            }
            if entries.isEmpty {
              VStack(spacing: 8) {
                Text(trimmedQuery.isEmpty ? "No shared memories yet" : "No matching memories")
                  .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink2)
                if !trimmedQuery.isEmpty {
                  Button("Clear search") {
                    query = ""
                  }
                  .buttonStyle(.quiet(.small))
                }
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 14)
            } else {
              ForEach(entries) { entry in
                NavigationLink {
                  MemoryEntryPage(host: host, scope: scope, id: entry.id)
                } label: {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.title)
                      .font(Typography.scaled(15, .medium, relativeTo: .body))
                      .foregroundStyle(Palette.ink)
                      .lineLimit(1)
                    if !entry.description.isEmpty {
                      Text(verbatim: entry.description)
                        .font(Typography.scaled(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.ink2)
                        .lineLimit(2)
                    }
                    HStack(spacing: 5) {
                      MemoryWriterMark(agentId: entry.source.agentId, size: 11)
                      Text(verbatim: MemoryText.writer(entry, on: host))
                      Text(verbatim: "·")
                      Text(verbatim: BotV2Labels.relativeTime(entry.updatedAt))
                    }
                    .font(Typography.scaled(11.5, relativeTo: .caption2))
                    .foregroundStyle(Palette.ink3)
                  }
                  .padding(.vertical, 2)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                  Button {
                    pendingDelete = entry
                  } label: {
                    Label("Delete", image: .trash)
                  }
                  .tint(Palette.danger)
                  .disabled(!online)

                  Button {
                    editingEntryId = entry.id
                  } label: {
                    Label("Edit", image: .edit)
                  }
                  .tint(Palette.primaryInk)
                  .disabled(!online)
                }
                .contextMenu {
                  Button("Edit", image: .edit) {
                    editingEntryId = entry.id
                  }
                  .disabled(!online)

                  Button("Copy Markdown", image: .copy) {
                    copyMarkdown(entry)
                  }

                  Divider()

                  Button("Delete\u{2026}", image: .trash, role: .destructive) {
                    pendingDelete = entry
                  }
                  .destructiveMenuIcon()
                  .disabled(!online)
                }
              }
            }
          }
        } header: {
          if !entries.isEmpty {
            CountedHeader(title: Text("Shared memory"), count: entries.count)
          } else {
            Text("Shared memory")
          }
        }

        // Layer precedence explanation and direct link to host memory settings.
        Section {
          NavigationLink {
            HostMemoryPage(host: host)
          } label: {
            Label("Manage all in Settings › Memory", image: .layers)
          }
        } header: {
          Text("Memory layers")
        } footer: {
          Text(
            "Priority: Project › \(bot.name) › Global. Higher-priority memory wins when layers disagree."
          )
        }
      }
    }
    .deskForm()
    .navigationDestination(item: $editingEntryId) { entryId in
      MemoryEntryPage(host: host, scope: scope, id: entryId, startEditing: true)
    }
    .sheet(isPresented: $addingMemory) {
      NavigationStack {
        MemoryEntryPage(host: host, scope: scope, id: nil)
      }
    }
    .alert(
      pendingDelete.map { String(localized: "Delete \u{201C}\($0.title)\u{201D}?") } ?? "",
      isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
      presenting: pendingDelete
    ) { entry in
      Button("Delete", role: .destructive) { remove(entry) }
      Button("Cancel", role: .cancel) {}
    } message: { _ in
      Text("It is removed from \(bot.name)\u{2019}s memory, and won\u{2019}t be used in future chats.")
    }
    .task {
      await memory.follow()
    }
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      guard online else { return }
      await memory.want(scope)
      await host.refreshBotMemoryProposals(bot.id)
    }
    .refreshable {
      await memory.readLayer(scope)
      await host.refreshBotMemoryProposals(bot.id)
    }
    .failureAlert($failure)
  }

  private func answer(_ proposal: BotMemoryProposal, remember: Bool) {
    busyProposalId = proposal.id
    Task {
      defer { busyProposalId = nil }
      do {
        try await host.answerBotMemoryProposal(botId: bot.id, proposal: proposal, remember: remember)
        if remember { await memory.readLayer(scope) }
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func copyMarkdown(_ entry: MemoryEntry) {
    UIPasteboard.general.string = MemoryText.markdown(for: entry)
    UINotificationFeedbackGenerator().notificationOccurred(.success)
    app?.toast = Toast(
      message: String(localized: "Copied memory"),
      action: String(localized: "OK"),
      seconds: 2.5
    ) {}
  }

  private func remove(_ entry: MemoryEntry) {
    Task {
      do {
        try await memory.remove(scope, id: entry.id)
      } catch {
        failure = MemoryText.failure(error)
      }
    }
  }
}
