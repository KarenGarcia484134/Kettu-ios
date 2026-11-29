import AVKit
import KettuKit
import SwiftUI

/// The viewer's colors: dark in both themes, since pictures read best on dark, as the desktop's
/// viewer scrim is.
enum ViewerPalette {
  static let background = Color.black
  static let text = Color(hex: 0xEAEAEA)
  static let secondary = Color(hex: 0x979797)
}

/// Pictures and videos full screen, a conversation's or a folder's: swipe through them, pinch or
/// double-tap a picture to zoom, play a video and seek it, share a picture, or show a project's
/// file in Files.
struct MediaViewer: View {
  let host: HostModel
  let items: [MediaItem]
  /// Shows a project's file in the Files sheet, closing the viewer; nil where there is none.
  let showInFiles: ((String) -> Void)?
  /// 最初点击打开的条目，即便文件缺失也保留该页以便向用户明确反馈错误。
  private let initialSource: MediaItem.Source?
  /// 以 `MediaItem.Source` 作为翻页选中值，后台剔除前置不可用项时当前画面不跳动。
  @State private var current: MediaItem.Source?
  /// 后台探测确认为不存在/无权/非媒体的会话条目集合。
  @State private var gone: Set<MediaItem.Source> = []
  @State private var pictures: [MediaItem.Source: Picture] = [:]
  @State private var videos: [MediaItem.Source: VideoModel] = [:]
  /// 切离视频页时记录的播放进度，再次滑回时平滑恢复。
  @State private var videoTimes: [MediaItem.Source: CMTime] = [:]
  /// 记录本轮查看生成的分享临时目录，关闭查看器时一并清理。
  @State private var tempFolders: [URL] = []
  /// The screen's safe area and the bars' heights, so a video sits between the bars and its
  /// controls stay clear of them.
  @State private var safeArea = EdgeInsets()
  @State private var topBarHeight: CGFloat = 0
  @State private var bottomBarHeight: CGFloat = 0
  @State private var zoom: ZoomCommand?
  @Environment(\.dismiss) private var dismiss

  private enum Picture {
    case loading
    case ready(LoadedPicture, file: URL)
    case failed(MediaFailure?, String)
  }

  init(host: HostModel, items: [MediaItem], start: Int, showInFiles: ((String) -> Void)? = nil) {
    self.host = host
    self.items = items
    self.showInFiles = showInFiles
    let initial = items.indices.contains(start) ? items[start].source : items.first?.source
    self.initialSource = initial
    _current = State(initialValue: initial)
  }

  /// 当前可滑动浏览的条目列表，自动隐藏后台探测确认不存在的非当前会话条目。
  private var visibleItems: [MediaItem] {
    MediaViewerOrder.visibleItems(
      from: items, id: \.source, initial: initialSource, current: current, gone: gone)
  }

  private var currentIndex: Int {
    guard let current else { return 0 }
    return visibleItems.firstIndex { $0.source == current } ?? 0
  }

  private var item: MediaItem? {
    guard let current else { return visibleItems.first }
    return visibleItems.first { $0.source == current } ?? visibleItems.first
  }

  var body: some View {
    let shown = visibleItems
    ZStack {
      ViewerPalette.background.ignoresSafeArea()
      TabView(selection: $current) {
        ForEach(shown, id: \.source) { entry in
          page(entry)
            .tag(Optional(entry.source))
            .task {
              if entry.kind != .video { await loadPicture(entry) }
            }
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .never))
      .ignoresSafeArea()
    }
    .overlay(alignment: .top) {
      topBar.onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        topBarHeight = $0
      }
    }
    .overlay(alignment: .bottom) {
      bottomBar(shown: shown).onGeometryChange(for: CGFloat.self) {
        $0.size.height
      } action: {
        bottomBarHeight = $0
      }
    }
    .onGeometryChange(for: EdgeInsets.self) {
      $0.safeAreaInsets
    } action: {
      safeArea = $0
    }
    .environment(\.colorScheme, .dark)
    .task {
      await probeConversationFiles()
    }
    // 仅激活当前页视频，滑离时保存进度并停止流读取，避免未展示视频占用主机流配额或请求挂死。
    .onChange(of: current, initial: true) {
      syncActiveVideo()
      pruneDistantPictures()
    }
    .onDisappear {
      videos.values.forEach { $0.stop() }
      videos = [:]
      videoTimes = [:]
      let folders = tempFolders
      tempFolders = []
      if !folders.isEmpty {
        Task.detached(priority: .utility) {
          for folder in folders { try? FileManager.default.removeItem(at: folder) }
        }
      }
    }
  }

  @ViewBuilder private func page(_ item: MediaItem) -> some View {
    if item.kind == .video {
      if let video = videos[item.source] {
        if let failure = video.failure {
          VStack(spacing: 14) {
            message(failure.message)
            if failure.retries {
              Button("Try again") {
                retryVideo(item)
              }
              .foregroundStyle(ViewerPalette.text)
            }
          }
        } else {
          VideoPlayer(player: video.player)
            .padding(.top, safeArea.top + topBarHeight + 8)
            .padding(.bottom, safeArea.bottom + bottomBarHeight)
            .accessibilityLabel(Text(item.name))
        }
      } else {
        ProgressView().tint(ViewerPalette.text)
      }
    } else {
      switch pictures[item.source] {
      case .ready(let picture, _):
        // Between the bars, as a video is, so a light picture never hides their controls.
        ZoomableImage(image: picture.image, label: item.name, command: item.source == self.item?.source ? zoom : nil)
          .padding(.top, safeArea.top + topBarHeight + 8)
          .padding(.bottom, safeArea.bottom + bottomBarHeight)
      case .failed(let failure, let text):
        VStack(spacing: 14) {
          message(text)
          if failure?.retries ?? true {
            Button("Try again") {
              MediaLoading.invalidateAvailability(for: item, host: host)
              pictures[item.source] = nil
              Task { await loadPicture(item) }
            }
            .foregroundStyle(ViewerPalette.text)
          }
        }
      case .loading, nil:
        ProgressView().tint(ViewerPalette.text)
      }
    }
  }

  private func message(_ text: String) -> some View {
    Text(text)
      .font(.subheadline)
      .foregroundStyle(ViewerPalette.secondary)
      .multilineTextAlignment(.center)
      .padding(32)
  }

  private var topBar: some View {
    HStack(spacing: 8) {
      VStack(alignment: .leading, spacing: 1) {
        if let item {
          Text(item.name)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(ViewerPalette.text)
            .lineLimit(1)
            .truncationMode(.middle)
          if let details = details(item) {
            Text(verbatim: details)
              .font(.system(size: 12.5).monospacedDigit())
              .foregroundStyle(ViewerPalette.secondary)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if let item, case .ready(_, let file) = pictures[item.source] {
        ShareLink(item: file) {
          Image(icon: .share).font(Typography.icon(20)).frame(width: 40, height: 40)
        }
        .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
        .accessibilityLabel("Share")
      }
      Button {
        dismiss()
      } label: {
        Image(icon: .close).font(Typography.icon(20)).frame(width: 40, height: 40)
      }
      .kettuGlass(in: Circle(), interactive: true, fallback: .darkOverlay)
      .accessibilityLabel("Close")
    }
    .foregroundStyle(ViewerPalette.text)
    .padding(.leading, 20)
    .padding(.trailing, 12)
    .padding(.top, 6)
  }

  /// Show in Files for a project's picture, then one strip: the previous and next item with the
  /// count, and a picture's zoom.
  private func bottomBar(shown: [MediaItem]) -> some View {
    let index = currentIndex
    return VStack(spacing: 10) {
      if let showInFiles, let path = item?.projectFile {
        Button {
          showInFiles(path)
        } label: {
          HStack(spacing: 6) {
            Image(icon: .folder).font(Typography.icon(16)).accessibilityHidden(true)
            Text("Show in Files").font(.callout.weight(.medium))
          }
          .padding(.horizontal, 16)
          .frame(minHeight: 40)
        }
        .kettuGlass(in: Capsule(), interactive: true, fallback: .darkOverlay)
        .foregroundStyle(ViewerPalette.text)
      }
      let picture = item.map { if case .ready = pictures[$0.source] { true } else { false } } ?? false
      if shown.count > 1 || picture {
        HStack(spacing: 2) {
          if shown.count > 1 {
            stripButton(.chevronLeft, Text("Previous")) {
              if index > 0 { current = shown[index - 1].source }
            }
            .disabled(index == 0)
            Text(verbatim: "\(index + 1) / \(shown.count)")
              .font(.system(size: 13, weight: .medium).monospacedDigit())
              .frame(minWidth: 44)
              .accessibilityLabel(Text("\(index + 1) of \(shown.count)"))
            stripButton(.chevronRight, Text("Next")) {
              if index + 1 < shown.count { current = shown[index + 1].source }
            }
            .disabled(index >= shown.count - 1)
          }
          if shown.count > 1 && picture {
            Rectangle().fill(.white.opacity(0.2)).frame(width: 0.5, height: 20).padding(.horizontal, 6)
          }
          if picture {
            stripButton(.zoomOut, Text("Zoom out")) { zoom = ZoomCommand(action: .zoomOut) }
            Button {
              zoom = ZoomCommand(action: .fit)
            } label: {
              Text("Fit").font(.system(size: 13, weight: .medium)).frame(minWidth: 44, minHeight: 40)
            }
            .buttonStyle(.plain)
            stripButton(.zoomIn, Text("Zoom in")) { zoom = ZoomCommand(action: .zoomIn) }
          }
        }
        .foregroundStyle(ViewerPalette.text)
        .padding(.horizontal, 6)
        .kettuGlass(in: Capsule(), fallback: .darkOverlay)
      }
    }
    .padding(.bottom, 12)
  }

  private func stripButton(_ icon: ImageResource, _ label: Text, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(icon: icon).font(Typography.icon(19)).frame(width: 40, height: 40).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
  }

  /// "1280 × 800 · 214 KB" for a picture, the size for a video.
  private func details(_ item: MediaItem) -> String? {
    if item.kind == .video { return videos[item.source]?.size.map(FilePreview.bytes) }
    guard case .ready(let picture, _) = pictures[item.source] else { return nil }
    let image = picture.image
    let width = picture.media?.width ?? Int(image.size.width * image.scale)
    let height = picture.media?.height ?? Int(image.size.height * image.scale)
    return "\(width) × \(height) · \(FilePreview.bytes(picture.media?.size ?? picture.data.count))"
  }

  /// 同步当前页的视频播放器：切离时保存进度并完全停止旧流，切入时按需创建并恢复进度。
  private func syncActiveVideo() {
    let activeSource = item?.source
    for (source, video) in Array(videos) where source != activeSource {
      let time = video.player.currentTime()
      if time.isNumeric && time.seconds > 0 { videoTimes[source] = time }
      video.stop()
      videos.removeValue(forKey: source)
    }
    guard let active = item, active.kind == .video, videos[active.source] == nil else { return }
    videos[active.source] = VideoModel(item: active, client: host.client, resumeAt: videoTimes[active.source])
  }

  /// 重试失败的视频：清掉可用性缓存并重建播放器实例。
  private func retryVideo(_ item: MediaItem) {
    MediaLoading.invalidateAvailability(for: item, host: host)
    videos.removeValue(forKey: item.source)?.stop()
    videos[item.source] = VideoModel(item: item, client: host.client, resumeAt: videoTimes[item.source])
  }

  /// 滑出当前页一定距离后主动回收远离的解码位图，防止长媒体列表撑爆内存。
  private func pruneDistantPictures() {
    let shown = visibleItems
    guard !shown.isEmpty else { return }
    let index = currentIndex
    let keepPicture = Set(
      (max(0, index - 3)...min(shown.count - 1, index + 3)).compactMap { i in
        shown.indices.contains(i) ? shown[i].source : nil
      })
    for source in Array(pictures.keys) where !keepPicture.contains(source) {
      pictures.removeValue(forKey: source)
    }
  }

  /// 跨并发任务传递的纯值探测目标，确保严格并发检查下不捕获非 Sendable UI 状态。
  private struct ProbeTarget: Sendable {
    let index: Int
    let projectPath: String
    let path: String
    let sessionId: String
  }

  /// 对会话列表中的其他文件条目按由近及远顺序做轻量 `length = 0` 探测（最多 4 并发），
  /// 静默剔除已删除临时文件与不存在的文本提及（如聊天中顺嘴提到的文件名）。
  private func probeConversationFiles() async {
    guard items.count > 1 else { return }
    let startIndex = initialSource.flatMap { source in items.firstIndex { $0.source == source } } ?? 0
    let ordered = MediaViewerOrder.probeOrder(in: items, around: startIndex)
    var toProbe: [ProbeTarget] = []
    for (orderedIndex, entry) in ordered.enumerated() {
      guard case .file(let projectPath, let path, let sessionId?) = entry.source else { continue }
      if let cached = MediaLoading.cachedAvailability(for: entry, host: host) {
        if cached == .gone { gone.insert(entry.source) }
        continue
      }
      toProbe.append(ProbeTarget(index: orderedIndex, projectPath: projectPath, path: path, sessionId: sessionId))
    }
    guard !toProbe.isEmpty else { return }
    let client = host.client
    await MediaViewerOrder.probeAvailability(
      items: toProbe,
      maxConcurrency: 4,
      probe: { target in
        do {
          let read = try await client.readMediaWithFallback(
            projectPath: target.projectPath, path: target.path, sessionId: target.sessionId, length: 0)
          return MediaAvailability(read)
        } catch {
          return .unknown
        }
      },
      onResult: { target, availability in
        await MainActor.run {
          let entry = ordered[target.index]
          MediaLoading.recordAvailability(availability, for: entry, host: host)
          if availability == .gone {
            gone.insert(entry.source)
          }
        }
      })
  }

  private func loadPicture(_ item: MediaItem) async {
    switch pictures[item.source] {
    case .ready, .loading: return
    default: break
    }
    pictures[item.source] = .loading
    do {
      let picture = try await MediaLoading.picture(item, host: host)
      // 在后台写入原名分享临时文件，不阻塞主线程。
      let file = try await MediaLoading.shareableAsync(picture, name: item.name)
      guard !Task.isCancelled else {
        let folder = file.deletingLastPathComponent()
        Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: folder) }
        return
      }
      tempFolders.append(file.deletingLastPathComponent())
      pictures[item.source] = .ready(picture, file: file)
    } catch is CancellationError {
      pictures[item.source] = nil
    } catch {
      pictures[item.source] = .failed(error as? MediaFailure, error.localizedDescription)
    }
  }
}
