import KettuKit
import SwiftUI

/// 双区删除确认与 `.zip` 导出 Sheet：
/// - 清晰拆分「Will be deleted」（对话、记忆、空间、Webhook 与独立渠道凭据）与「Will stay」（项目中的工作会话）；
/// - 支持先导出 `.zip` 归档并通过系统分享表保存，再执行删除。
struct BotDeleteSheet: View {
  let host: HostModel
  let bot: BotView
  let onDeleted: () -> Void

  @Environment(\.dismiss) private var dismiss
  @State private var keepSessions = true
  @State private var exporting = false
  @State private var exportedFileURL: URL?
  @State private var deleting = false
  @State private var failure: String?

  private var online: Bool { host.state.isConnected }

  private var workSessionsCount: Int {
    host.requests(forBot: bot.id).count { $0.sessionId != nil }
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          HStack(spacing: 12) {
            BotAvatarView(
              avatar: bot.avatar, size: 46, host: host, botId: bot.id,
              fallbackName: bot.name, ground: Palette.card)
            VStack(alignment: .leading, spacing: 2) {
              Text("Delete \(bot.name)?")
                .font(Typography.scaled(17, .semibold, relativeTo: .headline))
                .foregroundStyle(Palette.ink)
              Text(verbatim: "@\(bot.handle) · \(host.displayName)")
                .font(Typography.scaled(13, relativeTo: .footnote))
                .foregroundStyle(Palette.ink3)
            }
          }
          .padding(.vertical, 4)
        }

        // Will be deleted
        Section("Will be deleted") {
          bulletRow(
            icon: .chat, color: Palette.danger,
            text: String(localized: "All \(bot.allChats.count) chats with \(bot.name)"))
          bulletRow(
            icon: .brain, color: Palette.danger, text: String(localized: "\(bot.memoryCount) shared memory entries"))
          bulletRow(
            icon: .folder, color: Palette.danger,
            text: String(localized: "All files in \(bot.name)’s workspace and ROLE.md"))
          bulletRow(
            icon: .plug, color: Palette.danger,
            text: String(localized: "Attached webhooks and per-Bot channel credentials"))
        }

        // Will stay
        Section {
          Toggle(isOn: $keepSessions) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Keep project work sessions")
                .font(Typography.scaled(15, .medium, relativeTo: .body))
              Text(
                workSessionsCount > 0
                  ? String(localized: "\(workSessionsCount) work sessions stay in their projects as regular sessions.")
                  : String(localized: "Past project work sessions stay in their projects as your own.")
              )
              .font(Typography.scaled(12.5, relativeTo: .caption))
              .foregroundStyle(Palette.ink3)
            }
          }
          .tint(Palette.control)
        } header: {
          Text("Will stay")
        }

        // 先导出 .zip
        Section {
          if let exportedFileURL {
            ShareLink(item: exportedFileURL) {
              Label("Share exported archive (\(exportedFileURL.lastPathComponent))", image: .share)
                .foregroundStyle(Palette.primaryInk)
            }
          } else {
            Button {
              exportArchive()
            } label: {
              HStack {
                if exporting {
                  DotMatrix(phase: .chase, size: 14, tint: Palette.primaryInk)
                } else {
                  Image(icon: .download)
                }
                Text(exporting ? "Building .zip archive…" : "Export .zip backup first")
              }
              .foregroundStyle(Palette.primaryInk)
            }
            .disabled(!online || exporting)
          }
        } footer: {
          Text("Includes definition, ROLE.md, chats, memory, and workspace files.")
        }

        Section {
          Button(role: .destructive) {
            performDelete()
          } label: {
            HStack {
              Spacer()
              if deleting {
                DotMatrix(phase: .chase, size: 15, tint: Palette.danger)
              } else {
                Text("Delete \(bot.name)")
                  .fontWeight(.semibold)
              }
              Spacer()
            }
          }
          .disabled(!online || deleting)
        }
      }
      .listStyle(.insetGrouped)
      .navigationTitle("Delete Bot")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
      }
      .failureAlert($failure)
    }
    .presentationDetents([.large])
  }

  private func bulletRow(icon: ImageResource, color: Color, text: String) -> some View {
    HStack(spacing: 10) {
      Image(icon: icon).font(Typography.icon(15)).foregroundStyle(color).frame(width: 20)
      Text(verbatim: text)
        .font(Typography.scaled(14, relativeTo: .footnote))
        .foregroundStyle(Palette.ink)
    }
  }

  private func exportArchive() {
    exporting = true
    Task {
      defer { exporting = false }
      do {
        let exported = try await host.exportBot(bot.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(exported.fileName)
        try exported.data.write(to: url, options: .atomic)
        exportedFileURL = url
      } catch {
        failure = host.words(for: error)
      }
    }
  }

  private func performDelete() {
    deleting = true
    Task {
      defer { deleting = false }
      do {
        try await host.deleteBot(bot.id, keepSessions: keepSessions)
        dismiss()
        onDeleted()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}
