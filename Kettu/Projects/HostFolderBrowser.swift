import KettuKit
import SwiftUI

/// A computer's folders, one level a page from its home folder: going back is going up, the path
/// sits under each page's title, Git repositories are marked, and the foot names the folder the
/// button opens, the one picked or else the page's own. Open project uses it, and so does anything
/// else that takes a folder on the computer.
struct HostFolderBrowser: View {
  let host: HostModel
  /// What the button at the foot says.
  var action: LocalizedStringResource = "Open"
  /// What the foot says before the folder it names.
  var verb: LocalizedStringResource = "Opens"
  /// The line over each page's folders.
  var note: Text?
  /// What a folder's row says at its end from the folder's own entries, such as SKILL.md; each
  /// folder of a page is read for it.
  var mark: ((PathCompletion) -> LocalizedStringResource?)?
  /// A page the chosen folder opens in place of closing the sheet, given the way to close it.
  var next: ((String, @escaping () -> Void) -> AnyView)?
  /// Runs with the folder's path as the computer writes it; the sheet closes once it returns.
  let choose: (String) async throws -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var path: [String] = []
  @State private var chosen: ChosenFolder?
  /// The first page's folder: the home folder, or a folder above it once the user went up.
  @State private var root: String?
  /// The home folder as the computer writes it, once it said.
  @State private var home: String?

  var body: some View {
    NavigationStack(path: $path) {
      page(root ?? Self.homeListing(host))
        .navigationDestination(for: String.self) { folder in page(folder) }
        .navigationDestination(item: $chosen) { folder in
          next?(folder.path) { dismiss() }
        }
    }
    .presentationDetents([.large])
  }

  private func page(_ folder: String) -> some View {
    HostFolderPage(
      host: host, folder: folder, home: $home, action: action, verb: verb, note: note, mark: mark,
      isRoot: folder == (root ?? Self.homeListing(host)),
      goIn: { path.append($0) },
      goUp: { parent in
        root = parent
        path = []
      },
      cancel: { dismiss() },
      choose: { picked in
        try await choose(picked)
        if next != nil { chosen = ChosenFolder(path: picked) } else { dismiss() }
      })
  }

  /// The folder chosen, for the page it opens.
  struct ChosenFolder: Hashable, Identifiable {
    let path: String
    var id: String { path }
  }

  /// `~/`, or `~\` on Windows, which `paths.complete` reads as the home folder.
  static func homeListing(_ host: HostModel) -> String {
    host.info.system?.hasPrefix("Windows") == true ? "~\\" : "~/"
  }
}

/// One folder's subfolders on the computer. A tap picks a folder and its arrow goes into it.
private struct HostFolderPage: View {
  let host: HostModel
  let folder: String
  @Binding var home: String?
  let action: LocalizedStringResource
  let verb: LocalizedStringResource
  let note: Text?
  let mark: ((PathCompletion) -> LocalizedStringResource?)?
  let isRoot: Bool
  let goIn: (String) -> Void
  let goUp: (String) -> Void
  let cancel: () -> Void
  let choose: (String) async throws -> Void
  @State private var read: Read?
  @State private var attempt = 0
  @State private var picked: String?
  @State private var opening = false
  @State private var failure: String?
  @State private var showsNote = false
  /// What each folder's own entries say of it, by path, once read.
  @State private var marks: [String: LocalizedStringResource] = [:]

  private enum Read {
    case listed(PathCompletion)
    case failed(String)
  }

  private struct Folder: Identifiable {
    let name: String
    let path: String
    let repo: Bool
    var id: String { path }
  }

  private var completion: PathCompletion? {
    if case .listed(let completion) = read { return completion }
    return nil
  }

  /// The folder this page shows, absolute once the computer answered.
  private var shown: String { completion?.folder ?? folder }
  private var separator: Character { Self.separator(of: shown) }
  /// What the button opens: the folder picked, or this page's own.
  private var target: String? { picked ?? completion?.folder }

  private var folders: [Folder] {
    guard let completion else { return [] }
    return completion.entries
      .filter { $0.kind == "folder" && !$0.name.hasPrefix(".") }
      .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
      .map { Folder(name: $0.name, path: Self.join(completion.folder, $0.name), repo: $0.repo == true) }
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        if let note {
          note.font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 6)
        }
        HStack(spacing: 6) {
          Text("Folders")
          if completion != nil { Text(folders.count, format: .number).monospacedDigit() }
          Button {
            showsNote = true
          } label: {
            Image(icon: .info).font(Typography.icon(16)).foregroundStyle(.tertiary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(Text("Only folders are listed, with paths as \(host.displayName) writes them."))
          .popover(isPresented: $showsNote) {
            Text("Only folders are listed, with paths as \(host.displayName) writes them.")
              .font(.subheadline)
              .padding()
              .presentationCompactAdaptation(.popover)
          }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.top, 6)
        list
      }
      .padding(.horizontal, 16)
      .padding(.top, 8)
      .padding(.bottom, 24)
    }
    .background(Palette.app.ignoresSafeArea())
    .safeAreaInset(edge: .bottom, spacing: 0) { foot }
    .kettuNavigationTitle(Text(verbatim: title), subtitle: shortPath(shown))
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if isRoot {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel", image: .close, action: cancel)
        }
        if let parent = Self.parent(of: shown) {
          ToolbarItem(placement: .primaryAction) {
            Button("Up one folder", image: .arrowUp) { goUp(parent) }
          }
        }
      }
    }
    .task(id: attempt) { await list() }
  }

  @ViewBuilder private var list: some View {
    switch read {
    case nil:
      VStack(spacing: 0) {
        ForEach(0..<6, id: \.self) { index in
          HStack(spacing: 11) {
            ProjectFolderMark(size: 24).frame(width: 26)
            Text(verbatim: String(repeating: "x", count: 8 + index * 3)).redacted(reason: .placeholder)
            Spacer(minLength: 0)
          }
          .padding(.horizontal, 12)
          .frame(height: 46)
        }
      }
      .padding(4)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      .accessibilityLabel("Loading")
    case .failed(let message):
      VStack(alignment: .leading, spacing: 8) {
        Text(verbatim: message).foregroundStyle(Palette.dangerStrong)
        Text("You can go up, or try again.").font(.subheadline).foregroundStyle(.secondary)
        Button("Try again") {
          read = nil
          attempt += 1
        }
        .buttonStyle(.secondary(.small))
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    case .listed:
      if folders.isEmpty {
        VStack(spacing: 4) {
          Text("No folders here.").foregroundStyle(.secondary)
          Text("You can still open this folder.").font(.subheadline).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      } else {
        VStack(spacing: 0) {
          ForEach(folders) { row($0) }
        }
        .padding(4)
        .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
      }
    }
  }

  private func row(_ item: Folder) -> some View {
    let on = item.path == picked
    return HStack(spacing: 0) {
      Button {
        picked = on ? nil : item.path
      } label: {
        HStack(spacing: 11) {
          ProjectFolderMark(size: 24, repo: item.repo).frame(width: 26)
          Text(verbatim: item.name)
            .font(.body.weight(on ? .medium : .regular))
            .foregroundStyle(.primary)
            .lineLimit(1)
          Spacer(minLength: 6)
          if let mark = marks[item.path] {
            Text(mark).font(.footnote).foregroundStyle(.tertiary).lineLimit(1)
          } else if item.repo {
            Text("Git repository").font(.footnote).foregroundStyle(.tertiary).lineLimit(1)
          }
        }
        .padding(.leading, 12)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityAddTraits(on ? .isSelected : [])
      Button {
        goIn(item.path)
      } label: {
        Image(icon: .chevronRight)
          .font(Typography.icon(15))
          .foregroundStyle(.tertiary)
          .frame(width: 40)
          .frame(maxHeight: .infinity)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(Text("Go into \(item.name)"))
    }
    .frame(height: 46)
    .background {
      if on {
        Color.clear.raised(.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
      }
    }
    .animation(.snappy(duration: 0.2), value: on)
  }

  private var foot: some View {
    VStack(alignment: .leading, spacing: 10) {
      if let failure {
        Label {
          Text(verbatim: failure).lineLimit(2)
        } icon: {
          Image(icon: .alertCircle)
        }
        .font(.footnote)
        .foregroundStyle(Palette.dangerStrong)
      } else {
        HStack(spacing: 8) {
          Text(verb).font(.subheadline).foregroundStyle(.secondary)
          targetChip
          Spacer(minLength: 0)
        }
      }
      Button {
        open()
      } label: {
        HStack(spacing: 8) {
          if opening { ProgressView().tint(Palette.primaryInk) }
          Text(action)
        }
      }
      .buttonStyle(.primary(.large, fill: true))
      .disabled(target == nil || opening || completion == nil)
    }
    .padding(.horizontal, 20)
    .padding(.top, 12)
    .padding(.bottom, 4)
    .background(.bar)
  }

  /// The folder's own name in ink, the path above it quiet and cut at its start.
  private var targetChip: some View {
    let path = shortPath(target ?? shown)
    let cut = path.dropLast().lastIndex(of: separator).map { path.index(after: $0) } ?? path.startIndex
    let head = String(path[..<cut])
    let tail = String(path[cut...])
    let repo = folders.first { $0.path == picked }?.repo ?? false
    return HStack(spacing: 5) {
      ProjectFolderMark(size: 15, repo: repo)
      Text("\(Text(verbatim: head).foregroundStyle(.secondary))\(Text(verbatim: tail).foregroundStyle(.primary))")
        .font(Typography.mono(13.5, relativeTo: .footnote))
        .lineLimit(1)
        .truncationMode(.head)
    }
    .padding(.horizontal, 9)
    .frame(height: 28)
    .background(Palette.subtle, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    .opacity(target == nil ? 0.5 : 1)
  }

  private var title: String {
    let trimmed = shown.hasSuffix(String(separator)) && shown.count > 1 ? String(shown.dropLast()) : shown
    if let home, trimmed == home { return String(localized: "Home") }
    let name = trimmed.split(separator: separator).last.map(String.init) ?? trimmed
    return name.isEmpty ? trimmed : name
  }

  /// "~/Developer" for a folder in the home folder.
  private func shortPath(_ path: String) -> String {
    guard let home, path == home || path.hasPrefix(home + String(separator)) else { return path }
    return "~" + path.dropFirst(home.count)
  }

  private func list() async {
    let listing =
      folder.hasSuffix(String(Self.separator(of: folder))) ? folder : folder + String(Self.separator(of: folder))
    do {
      let completion = try await host.client.completePath(listing)
      if folder.hasPrefix("~") { home = completion.folder }
      read = .listed(completion)
      await readMarks()
    } catch {
      read = .failed(error.localizedDescription)
    }
  }

  private func open() {
    guard let target, !opening else { return }
    opening = true
    failure = nil
    Task {
      do {
        try await choose(target)
      } catch {
        failure = error.localizedDescription
      }
      opening = false
    }
  }

  /// Reads each folder of the page for its mark, all at once; a page of many folders is not read.
  private func readMarks() async {
    guard let mark, folders.count <= 80 else { return }
    let client = host.client
    let separator = String(separator)
    await withTaskGroup(of: (String, PathCompletion?).self) { group in
      for folder in folders {
        group.addTask { (folder.path, try? await client.completePath(folder.path + separator)) }
      }
      for await (path, completion) in group {
        if let completion, let found = mark(completion) { marks[path] = found }
      }
    }
  }

  /// A Windows path is written with backslashes, any other with slashes.
  static func separator(of path: String) -> Character {
    path.contains("\\") && !path.contains("/") ? "\\" : "/"
  }

  static func join(_ folder: String, _ name: String) -> String {
    let separator = separator(of: folder)
    return folder.hasSuffix(String(separator)) ? folder + name : folder + String(separator) + name
  }

  /// The folder above, or nil at a root such as `/` or `C:\`.
  static func parent(of folder: String) -> String? {
    let separator = separator(of: folder)
    var trimmed = folder
    while trimmed.count > 1 && trimmed.hasSuffix(String(separator)) { trimmed.removeLast() }
    guard let cut = trimmed.lastIndex(of: separator) else { return nil }
    let parent = String(trimmed[...cut])
    if parent == trimmed || parent.isEmpty { return nil }
    // `C:\` is a root; `C:` alone would be the drive's working folder.
    return parent.count > 1 && !parent.hasSuffix(":\\") ? String(parent.dropLast()) : parent
  }
}
