import KettuKit
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Bot Panel · Space Detail View (DeskForm: Path Summary + Group Filter + Non-Empty Sections)

struct BotSpaceView: View {
  enum SpaceGroup: String, CaseIterable, Identifiable {
    case all, notes, inbox, temp

    var id: String { rawValue }

    var title: LocalizedStringKey {
      switch self {
      case .all: "All"
      case .notes: "Notes"
      case .inbox: "From you"
      case .temp: "Temp"
      }
    }
  }

  let host: HostModel
  let bot: BotView
  @Binding var importingFile: Bool

  @State private var space: BotSpaceList?
  @State private var query = ""
  @State private var group: SpaceGroup = .all
  @State private var loading = false
  @State private var uploading = false
  @State private var cleaningTemp = false
  @State private var previewEntry: BotWorkspaceEntry?
  @State private var failure: String?

  private var online: Bool { host.state.isConnected }

  private var trimmedQuery: String {
    query.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  private func filtered(_ items: [BotWorkspaceEntry]) -> [BotWorkspaceEntry] {
    let needle = trimmedQuery.lowercased()
    guard !needle.isEmpty else { return items }
    return items.filter {
      $0.name.lowercased().contains(needle) || $0.path.lowercased().contains(needle)
    }
  }

  var body: some View {
    Form {
      if let space {
        let isAllEmpty = space.notes.isEmpty && space.inbox.isEmpty && space.temp.isEmpty
        let notes = (group == .all || group == .notes) ? filtered(space.notes) : []
        let inbox = (group == .all || group == .inbox) ? filtered(space.inbox) : []
        let temp = (group == .all || group == .temp) ? filtered(space.temp) : []
        let hasMatches = !notes.isEmpty || !inbox.isEmpty || !temp.isEmpty

        // Compact path and storage overview card.
        Section {
          HStack(spacing: 11) {
            Image(icon: .folderOpen)
              .font(Typography.icon(17, .medium))
              .foregroundStyle(Palette.primaryInk)
              .frame(width: 34, height: 34)
              .background(Palette.primaryBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
              Text("\(space.totalFileCount) items · \(BotV2Labels.byteSizeText(space.totalBytes))")
                .font(Typography.scaled(14.5, .semibold, relativeTo: .callout))
                .foregroundStyle(Palette.ink)
                .monospacedDigit()
              if !space.displayPath.isEmpty {
                Text(verbatim: space.displayPath)
                  .font(Typography.mono(11.5, relativeTo: .caption2))
                  .foregroundStyle(Palette.ink3)
                  .lineLimit(1)
                  .truncationMode(.middle)
              }
            }
            Spacer(minLength: 4)
            if uploading {
              DotMatrix(phase: .chase, size: 13, tint: Palette.primaryInk)
            }
          }
          .padding(.vertical, 2)
        }

        if isAllEmpty {
          Section {
            BotDetailEmptyStage(
              icon: .folder,
              title: Text("No files yet"),
              description: Text("Notes \(bot.name) keeps and files you upload appear here.")
            ) {
              Button {
                importingFile = true
              } label: {
                Label("Add file", image: .plus)
              }
              .buttonStyle(.primary(.regular, pill: true))
              .disabled(!online || uploading)
            }
            .formBareRow()
          }
        } else {
          // 文件名搜索与原生分组筛选分段条
          Section {
            SearchField(prompt: Text("Search workspace"), text: $query, raised: true)
              .formBareRow()
            Picker("Workspace group", selection: $group) {
              ForEach(SpaceGroup.allCases) { item in
                Text(item.title).tag(item)
              }
            }
            .pickerStyle(.segmented)
            .padding(.top, 8)
            .formBareRow()
          }

          if !hasMatches {
            Section {
              VStack(spacing: 8) {
                Text(trimmedQuery.isEmpty ? "No files in this group" : "No matching files")
                  .font(Typography.scaled(14.5, .medium, relativeTo: .callout))
                  .foregroundStyle(Palette.ink2)
                if !trimmedQuery.isEmpty {
                  Button("Clear search") {
                    query = ""
                  }
                  .buttonStyle(.quiet(.small))
                } else if group != .all {
                  Button("Show all") {
                    group = .all
                  }
                  .buttonStyle(.quiet(.small))
                }
              }
              .frame(maxWidth: .infinity)
              .padding(.vertical, 14)
            }
          }

          // Only show non-empty sections to avoid placeholder clutter.
          if !notes.isEmpty {
            Section {
              ForEach(notes) { entry in
                fileRow(entry, defaultIcon: .doc, defaultTint: Palette.iconInk)
              }
            } header: {
              CountedHeader(title: Text("Notes"), count: notes.count)
            }
          }

          if !inbox.isEmpty {
            Section {
              ForEach(inbox) { entry in
                fileRow(entry, defaultIcon: .file, defaultTint: Palette.folder)
              }
            } header: {
              CountedHeader(title: Text("From you"), count: inbox.count)
            }
          }

          if !temp.isEmpty {
            Section {
              ForEach(temp) { entry in
                fileRow(entry, defaultIcon: .file, defaultTint: Palette.iconInk)
              }
            } header: {
              HStack {
                CountedHeader(title: Text("Temp"), count: temp.count)
                Spacer()
                Button(cleaningTemp ? "Cleaning…" : "Clean") {
                  cleanTemp()
                }
                .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
                .foregroundStyle(Palette.danger)
                .buttonStyle(.plain)
                .disabled(!online || cleaningTemp)
              }
            } footer: {
              Text(
                "Temporary outputs generated by \(bot.name). Clean anytime without touching Notes or your uploads."
              )
            }
          }
        }
      } else if loading {
        Section {
          HStack {
            Spacer()
            DotMatrix(phase: .chase, size: 18, tint: Palette.ink3)
            Spacer()
          }
          .padding(.vertical, 56)
          .formBareRow()
        }
      } else {
        Section {
          BotDetailEmptyStage(
            icon: .folder,
            title: Text("Bot workspace unavailable"),
            description: Text(online ? "Pull down to reload." : "\(host.displayName) is offline.")
          )
          .formBareRow()
        }
      }
    }
    .deskForm()
    .fileImporter(isPresented: $importingFile, allowedContentTypes: [.item]) { result in
      handleFileImport(result)
    }
    .navigationDestination(item: $previewEntry) { entry in
      BotSpaceFilePreview(host: host, bot: bot, entry: entry)
    }
    .task(id: "\(host.id)/\(bot.id)/\(online)") {
      await loadSpace()
    }
    .refreshable {
      await loadSpace()
    }
    .failureAlert($failure)
  }

  private func fileRow(_ entry: BotWorkspaceEntry, defaultIcon: ImageResource, defaultTint: Color) -> some View {
    Button {
      previewEntry = entry
    } label: {
      HStack(spacing: 11) {
        Image(icon: entry.kind == .folder ? .folder : defaultIcon)
          .font(Typography.icon(17))
          .foregroundStyle(entry.kind == .folder ? Palette.folder : defaultTint)
          .frame(width: 22, height: 22)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: entry.name)
            .font(Typography.scaled(15, .medium, relativeTo: .body))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
          HStack(spacing: 6) {
            if entry.kind == .folder, let count = entry.itemCount {
              Text("\(count) items")
            } else {
              Text(verbatim: BotV2Labels.byteSizeText(entry.size))
            }
            if entry.updatedAt > 0 {
              Text(verbatim: "· \(BotV2Labels.relativeTime(entry.updatedAt))")
            }
          }
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
        }
        Spacer()
        Image(icon: .chevronRight).font(Typography.icon(12)).foregroundStyle(.tertiary)
      }
      .padding(.vertical, 2)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
  }

  private func loadSpace() async {
    guard online else { return }
    loading = space == nil
    defer { loading = false }
    do {
      space = try await host.botSpaceList(bot.id)
    } catch {
      failure = host.words(for: error)
    }
  }

  private func handleFileImport(_ result: Result<URL, any Error>) {
    switch result {
    case .failure(let err):
      failure = err.localizedDescription
    case .success(let url):
      uploading = true
      Task {
        defer { uploading = false }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
          let data = try Data(contentsOf: url)
          _ = try await host.botSpaceAdd(botId: bot.id, name: url.lastPathComponent, bytes: data)
          await loadSpace()
        } catch {
          failure = host.words(for: error)
        }
      }
    }
  }

  private func cleanTemp() {
    cleaningTemp = true
    Task {
      defer { cleaningTemp = false }
      do {
        _ = try await host.botWorkspaceClean(bot.id, path: "tmp")
        await loadSpace()
      } catch {
        failure = host.words(for: error)
      }
    }
  }
}

/// Bot 工作区单文件原地预览页（Markdown 默认富文本渲染，支持源码切换、一键复制与系统分享）。
struct BotSpaceFilePreview: View {
  let host: HostModel
  let bot: BotView
  let entry: BotWorkspaceEntry

  @Environment(AppModel.self) private var app: AppModel?
  @State private var fileContent: BotWorkspaceFileContent?
  @State private var showSource = false
  @State private var loading = false
  @State private var failure: String?

  private var isMarkdown: Bool {
    let ext = (entry.name as NSString).pathExtension.lowercased()
    return ext == "md" || ext == "mdx" || ext == "markdown"
  }

  var body: some View {
    Group {
      if loading {
        DotMatrix(phase: .chase, size: 18, tint: Palette.ink3)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else if let fileContent {
        if fileContent.binary {
          ContentUnavailableView(
            "Binary file",
            image: .file,
            description: Text(
              "\(entry.name) (\(BotV2Labels.byteSizeText(fileContent.size))) cannot be previewed as text.")
          )
        } else {
          ScrollView {
            VStack(alignment: .leading, spacing: 12) {
              if fileContent.truncated {
                Text("Showing the first portion of this large file.")
                  .font(Typography.scaled(12, relativeTo: .caption))
                  .foregroundStyle(Palette.warning)
              }
              if isMarkdown && !showSource {
                MarkdownText(markdown: fileContent.content)
              } else {
                Text(verbatim: fileContent.content)
                  .font(Typography.mono(13, relativeTo: .footnote))
                  .foregroundStyle(Palette.ink)
                  .textSelection(.enabled)
                  .frame(maxWidth: .infinity, alignment: .leading)
              }
            }
            .padding(16)
          }
        }
      } else {
        ContentUnavailableView("Couldn't read file", image: .alert)
      }
    }
    .background(Palette.app)
    .navigationTitle(entry.name)
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if let text = fileContent?.content, !(fileContent?.binary ?? true) {
        if isMarkdown {
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              showSource.toggle()
            } label: {
              Image(icon: showSource ? .eye : .code)
            }
            .accessibilityLabel(showSource ? "Preview" : "Source")
          }
        }
        ToolbarItem(placement: .topBarTrailing) {
          Button {
            UIPasteboard.general.string = text
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            app?.toast = Toast(
              message: String(localized: "Copied file content"),
              action: String(localized: "OK"),
              seconds: 2.0
            ) {}
          } label: {
            Image(icon: .copy)
          }
          .accessibilityLabel("Copy content")
        }
        ToolbarItem(placement: .topBarTrailing) {
          ShareLink(item: text, subject: Text(verbatim: entry.name)) {
            Image(icon: .share)
          }
        }
      }
    }
    .task {
      loading = true
      defer { loading = false }
      do {
        fileContent = try await host.botWorkspaceRead(bot.id, path: entry.path)
      } catch {
        failure = host.words(for: error)
      }
    }
    .failureAlert($failure)
  }
}

// MARK: - Bot 全量工作记录（Work record）

struct BotWorkRecordView: View {
  enum SourceFilter: String, CaseIterable {
    case all, chat, channel, webhook, routine, handoff

    var title: String {
      switch self {
      case .all: String(localized: "All sources")
      case .chat: String(localized: "Chat")
      case .channel: String(localized: "Channels")
      case .webhook: String(localized: "Webhooks")
      case .routine: String(localized: "Routines")
      case .handoff: String(localized: "Handoffs")
      }
    }
  }

  enum ResultFilter: String, CaseIterable {
    case all, done, failed, active

    var title: String {
      switch self {
      case .all: String(localized: "All results")
      case .done: String(localized: "Done")
      case .failed: String(localized: "Failed")
      case .active: String(localized: "Active")
      }
    }
  }

  let host: HostModel
  let bot: BotView

  @State private var query = ""
  @State private var sourceFilter: SourceFilter = .all
  @State private var resultFilter: ResultFilter = .all
  @State private var selectedRequest: BotRequest?

  private var grouped: (rows: [BotRequest], earlier: [String: [BotRequest]]) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let raw = host.requests(forBot: bot.id).sorted { $0.createdAt > $1.createdAt }
    let folded = BotRequest.groupedAttempts(raw)
    let filtered = folded.rows.filter { req in
      if !trimmed.isEmpty {
        let hit =
          req.title.lowercased().contains(trimmed)
          || req.projectName.lowercased().contains(trimmed)
          || (req.summary?.lowercased().contains(trimmed) ?? false)
        if !hit { return false }
      }
      switch sourceFilter {
      case .all: break
      case .chat: if req.source.kind != .main && req.source.kind != .mention { return false }
      case .channel: if req.source.kind != .channel { return false }
      case .webhook: if req.source.kind != .webhook { return false }
      case .routine: if req.source.kind != .routine { return false }
      case .handoff: if req.source.kind != .handoff { return false }
      }
      switch resultFilter {
      case .all: break
      case .done: if req.status != .delivered { return false }
      case .failed: if req.status != .failed && req.status != .expired && req.status != .cancelled { return false }
      case .active: if req.status.isTerminal { return false }
      }
      return true
    }
    return (filtered, folded.earlier)
  }

  var body: some View {
    let data = grouped
    Form {
      Section {
        SearchField(prompt: Text("Search work record"), text: $query, raised: true)
          .formBareRow()
        HStack(spacing: 8) {
          Menu {
            ForEach(SourceFilter.allCases, id: \.self) { f in
              Button {
                sourceFilter = f
              } label: {
                if sourceFilter == f {
                  Label(f.title, image: .check)
                } else {
                  Text(verbatim: f.title)
                }
              }
            }
          } label: {
            filterPill(sourceFilter.title)
          }

          Menu {
            ForEach(ResultFilter.allCases, id: \.self) { f in
              Button {
                resultFilter = f
              } label: {
                if resultFilter == f {
                  Label(f.title, image: .check)
                } else {
                  Text(verbatim: f.title)
                }
              }
            }
          } label: {
            filterPill(resultFilter.title)
          }

          Spacer()
          Text(verbatim: "\(data.rows.count)")
            .font(Typography.facts)
            .foregroundStyle(Palette.ink3)
            .monospacedDigit()
        }
        .padding(.top, 8)
        .formBareRow()
      }

      if data.rows.isEmpty {
        Section {
          BotDetailEmptyStage(
            icon: .history,
            title: Text("No matching records")
          )
          .formBareRow()
        }
      } else {
        Section {
          ForEach(data.rows) { req in
            let badge = BotV2Labels.requestStatusLabel(req.status)
            let retries = data.earlier[req.id] ?? []
            Button {
              selectedRequest = req
            } label: {
              VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                  Text(verbatim: req.title.isEmpty ? req.projectName : req.title)
                    .font(Typography.scaled(15, .medium, relativeTo: .body))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                  if !retries.isEmpty {
                    BotMiniTag(verbatim: "\(retries.count + 1) tries")
                  }
                  Spacer(minLength: 4)
                  Text(verbatim: badge.text)
                    .font(Typography.scaled(11, .semibold, relativeTo: .caption2))
                    .foregroundStyle(badge.ink)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(badge.tint, in: Capsule())
                }
                HStack(spacing: 6) {
                  BotSourceBadge(kind: req.source.kind, label: req.source.badgeLabel, compact: true)
                  Text(verbatim: req.projectName.isEmpty ? host.displayName : req.projectName)
                    .lineLimit(1)
                  Spacer()
                  Text(verbatim: BotV2Labels.relativeTime(req.createdAt))
                }
                .font(Typography.scaled(12, relativeTo: .caption))
                .foregroundStyle(Palette.ink3)
              }
              .padding(.vertical, 2)
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
          }
        }
      }
    }
    .deskForm()
    .kettuNavigationTitle(Text("Work record"), subtitle: bot.name)
    .navigationBarTitleDisplayMode(.inline)
    .navigationDestination(item: $selectedRequest) { req in
      BotTaskDetailView(host: host, bot: bot, requestId: req.id)
    }
  }

  private func filterPill(_ title: String) -> some View {
    HStack(spacing: 4) {
      Text(verbatim: title)
      Image(icon: .chevronDown).font(Typography.icon(10, .semibold))
    }
    .font(Typography.scaled(12.5, .medium, relativeTo: .caption))
    .foregroundStyle(Palette.ink)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(Palette.card, in: Capsule())
    .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 0.5) }
  }
}
