import AVFoundation
import KettuKit
import Observation
import UIKit

/// Quick keyboard macros offered in the Remote Desktop floating toolbar.
enum RemoteDesktopMacro: String, CaseIterable, Identifiable {
  case copy
  case paste
  case undo
  case switchApp

  var id: String { rawValue }
}

/// Manages one live Remote Desktop session for a paired desktop host:
/// - Opens and closes `remoteDesktop.*` streams and tracks single-controller mode changes.
/// - Decodes H.264 `avcC` + AVCC units via `DeviceDecoder` (`VideoToolbox` + `AVSampleBufferDisplayLayer`)
///   with baseline JPEG fallback.
/// - Measures client decode duration and sends coalesced `remoteDesktop.ack` messages so host
///   backpressure stays responsive over both LAN and relay connections.
/// - Pauses video delivery when the scene leaves `.active` and resumes with a fresh keyframe on return.
@Observable
final class RemoteDesktopStream {
  enum Phase: Equatable {
    case connecting
    case live
    case paused
    case closed(RemoteDesktopCloseReason, String)
    case failed(String)

    var isEnded: Bool {
      switch self {
      case .closed, .failed: true
      case .connecting, .live, .paused: false
      }
    }
  }

  struct Notice: Equatable, Identifiable {
    let id = UUID()
    let code: RemoteDesktopNoticeCode
    let rawCode: String
    let message: String
  }

  let host: HostModel
  @ObservationIgnored let decoder = DeviceDecoder()

  private(set) var phase: Phase = .connecting
  private(set) var viewerId: String?
  private(set) var mode: RemoteDesktopMode = .view
  private(set) var quality: RemoteDesktopQuality = .auto
  private(set) var codec: RemoteDesktopCodec = .h264
  private(set) var displays: [RemoteDesktopDisplay] = []
  private(set) var activeDisplayIndex = 0
  private(set) var activeController: RemoteDesktopControllerInfo?
  private(set) var cursor = RemoteDesktopCursorState(x: 0.5, y: 0.5, visible: true, shape: .arrow)
  private(set) var cursorIncluded = true
  private(set) var hardwareEncoded = false
  private(set) var pictureSize: CGSize?
  private(set) var fallbackImage: UIImage?
  private(set) var usingJpegFallback = false
  private(set) var hasRenderedFrame = false
  private(set) var averageDecodeMs: Double?
  private(set) var connectionState: ConnectionState
  private(set) var notice: Notice?
  private(set) var isTakingOver = false
  private(set) var isSwitchingDisplay = false
  /// Local sticky modifiers (`meta`, `ctrl`, `alt`, `shift`) applied to the next click or key.
  var stickyModifiers = RemoteDesktopStickyModifiers()
  /// Read-only touch lock toggled from the toolbar (separate from another device holding control).
  private(set) var touchLocked = false

  @ObservationIgnored private let client: RemoteDesktopClient
  @ObservationIgnored private var messagesTask: Task<Void, Never>?
  @ObservationIgnored private var openTask: Task<Void, Never>?
  @ObservationIgnored private var ackTask: Task<Void, Never>?
  @ObservationIgnored private var inputTask: Task<Void, Never>?
  @ObservationIgnored private var firstFrameWatchdogTask: Task<Void, Never>?
  @ObservationIgnored private var openBuffer = RemoteDesktopOpenEventBuffer()
  @ObservationIgnored private var gate = RemoteDesktopFrameGate()
  @ObservationIgnored private var acks = RemoteDesktopAcks()
  @ObservationIgnored private var inputs = RemoteDesktopInputQueue()
  @ObservationIgnored private var started = false
  @ObservationIgnored private var sceneActive = true
  @ObservationIgnored private var pausedByScene = false
  @ObservationIgnored private var resumingConnection = false
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var lastRecovery: ContinuousClock.Instant?
  @ObservationIgnored private var leftButtonHeld = false
  /// Timestamp of the last local trackpad move so stale cursor echoes don't visibly jump backwards.
  @ObservationIgnored private var lastLocalCursorMove: ContinuousClock.Instant?

  init(host: HostModel) {
    self.host = host
    self.connectionState = host.state
    self.client = RemoteDesktopClient(channel: host.client.channel)
  }

  isolated deinit {
    messagesTask?.cancel()
    openTask?.cancel()
    ackTask?.cancel()
    inputTask?.cancel()
    firstFrameWatchdogTask?.cancel()
  }

  /// Active monitor metadata when reported by the host.
  var activeDisplay: RemoteDesktopDisplay? {
    displays.first { $0.index == activeDisplayIndex } ?? displays.first
  }

  /// Logical dimensions of the active monitor used for relative trackpad projection.
  var activeDisplayLogicalSize: (width: Double, height: Double) {
    if let display = activeDisplay, display.width > 0, display.height > 0 {
      return (display.logicalWidth, display.logicalHeight)
    }
    if let size = pictureSize, size.width > 0, size.height > 0 {
      return (Double(size.width), Double(size.height))
    }
    return (1920, 1080)
  }

  /// True when interactive inputs are currently permitted to be sent to the host.
  var canControl: Bool {
    mode == .control && !touchLocked && viewerId != nil && connectionState.isConnected && !pausedByScene
  }

  /// True when opened in view-only mode because another device holds exclusive control.
  var controlledByAnotherDevice: Bool {
    guard mode == .view, let controller = activeController else { return false }
    return controller.viewerId != viewerId
  }

  /// True when the connected host runs macOS (drives shortcut modifier defaults and keycaps).
  var hostIsMacOS: Bool {
    let raw = host.adminIfCreated?.details?.system ?? host.info.system ?? ""
    return DevicePlatform.hostOS(raw) == .macOS
  }

  // MARK: - Lifecycle

  /// Subscribes to `remoteDesktop.*` host events and opens the viewer stream.
  func start() {
    guard !started else { return }
    started = true
    connectionState = host.state
    let messages = host.remoteDesktopMessages()
    messagesTask = Task { [weak self] in
      for await message in messages {
        guard let self else { return }
        await self.handle(message)
      }
    }
    if host.state.isConnected {
      openStream()
    }
  }

  /// Tears down the viewer and closes the host session cleanly.
  func stop() {
    guard started || viewerId != nil else { return }
    started = false
    generation += 1
    messagesTask?.cancel()
    messagesTask = nil
    openTask?.cancel()
    openTask = nil
    ackTask?.cancel()
    ackTask = nil
    inputTask?.cancel()
    inputTask = nil
    firstFrameWatchdogTask?.cancel()
    firstFrameWatchdogTask = nil
    openBuffer.clear()
    inputs.clear()
    acks.reset()
    gate.lost()
    stickyModifiers.clear()
    leftButtonHeld = false
    decoder.reset()

    if let closingId = viewerId {
      viewerId = nil
      let client = client
      Task.detached(priority: .userInitiated) {
        try? await client.close(viewerId: closingId)
      }
    }
  }

  /// Retries opening a fresh viewer stream after a failure or host-side close.
  func reconnect() {
    guard started else {
      start()
      return
    }
    openStream()
  }

  /// Automatically pauses video delivery when the app leaves `.active` and resumes with a fresh
  /// keyframe upon returning to `.active`.
  func setSceneActive(_ active: Bool) {
    guard sceneActive != active else { return }
    sceneActive = active
    guard started else { return }

    if !active {
      releaseHeldButtonIfNeeded()
      inputs.clear()
      stickyModifiers.clear()
      gate.lost()
      guard let currentViewerId = viewerId, !pausedByScene else { return }
      pausedByScene = true
      if phase == .live { phase = .paused }
      let client = client
      Task {
        _ = try? await client.pause(viewerId: currentViewerId, paused: true)
      }
    } else {
      guard pausedByScene else { return }
      pausedByScene = false
      guard let currentViewerId = viewerId else {
        if connectionState.isConnected, !phase.isEnded { openStream() }
        return
      }
      gate.lost()
      acks.reset()
      if phase == .paused { phase = hasRenderedFrame ? .live : .connecting }
      let gen = generation
      Task { [weak self] in
        guard let self else { return }
        do {
          _ = try await self.client.pause(viewerId: currentViewerId, paused: false)
          guard self.generation == gen, self.viewerId == currentViewerId else { return }
          if !self.hasRenderedFrame {
            self.scheduleFirstFrameWatchdog(for: currentViewerId, generation: gen)
          }
        } catch {
          guard self.generation == gen else { return }
          if (error as? HostRequestError)?.code == "restricted" {
            self.failStream(with: error)
          } else {
            self.openStream()
          }
        }
      }
    }
  }

  // MARK: - Viewer Controls

  /// Claims exclusive control of the host computer, demoting any other active controller to view-only.
  func takeOver() {
    guard let currentViewerId = viewerId, !isTakingOver else { return }
    isTakingOver = true
    touchLocked = false
    Task { [weak self] in
      guard let self else { return }
      defer { self.isTakingOver = false }
      do {
        let result = try await self.client.takeOver(viewerId: currentViewerId)
        guard self.viewerId == currentViewerId else { return }
        self.mode = result.mode
        self.activeController = result.activeController
      } catch {
        self.notice = Notice(
          code: .unknown,
          rawCode: "takeover_failed",
          message: error.localizedDescription
        )
      }
    }
  }

  /// Toggles read-only touch lock. Locking demotes to `view` mode on the host; unlocking restores
  /// `control` mode (or takes over if needed).
  func setTouchLocked(_ locked: Bool) {
    guard touchLocked != locked else { return }
    touchLocked = locked
    if locked {
      releaseHeldButtonIfNeeded()
      inputs.clear()
      stickyModifiers.clear()
    }
    guard let currentViewerId = viewerId else { return }
    Task { [weak self] in
      guard let self else { return }
      do {
        let result =
          if locked {
            try await self.client.setMode(viewerId: currentViewerId, mode: .view)
          } else {
            try await self.client.setMode(viewerId: currentViewerId, mode: .control)
          }
        guard self.viewerId == currentViewerId else { return }
        self.mode = result.mode
        self.activeController = result.activeController
      } catch {
        // Keep local touch lock intact even if the remote mode call fails transiently.
      }
    }
  }

  /// Switches the active captured monitor when the host has multiple displays.
  func selectDisplay(_ index: Int) {
    guard let currentViewerId = viewerId, index != activeDisplayIndex else { return }
    isSwitchingDisplay = true
    gate.lost()
    Task { [weak self] in
      guard let self else { return }
      defer { self.isSwitchingDisplay = false }
      do {
        let result = try await self.client.selectDisplay(viewerId: currentViewerId, displayIndex: index)
        guard self.viewerId == currentViewerId else { return }
        self.activeDisplayIndex = result.activeDisplayIndex
        if result.display.width > 0, result.display.height > 0 {
          self.pictureSize = CGSize(width: result.display.width, height: result.display.height)
        }
      } catch {
        self.notice = Notice(code: .unknown, rawCode: "display_failed", message: error.localizedDescription)
      }
    }
  }

  /// Updates the stream quality preset (`smooth`, `auto`, `crisp`, `native`).
  func setQuality(_ next: RemoteDesktopQuality) {
    guard quality != next else { return }
    quality = next
    guard let currentViewerId = viewerId else { return }
    Task { [weak self] in
      guard let self else { return }
      if let confirmed = try? await self.client.setQuality(viewerId: currentViewerId, quality: next),
        self.viewerId == currentViewerId
      {
        self.quality = confirmed
      }
    }
  }

  func dismissNotice() {
    notice = nil
  }

  // MARK: - Input Injection

  /// Sends a relative trackpad pointer delta with smooth nonlinear acceleration and immediate
  /// local cursor pin projection.
  func sendTrackpadMove(dx: Double, dy: Double, dt: Double, sensitivity: Double = 1.0) {
    guard canControl else { return }
    let accelerated = RemoteDesktopTrackpadMath.acceleratedDelta(dx: dx, dy: dy, dt: dt, sensitivity: sensitivity)
    guard accelerated.dx != 0 || accelerated.dy != 0 else { return }
    let logical = activeDisplayLogicalSize
    let projected = RemoteDesktopTrackpadMath.advanceCursor(
      x: cursor.x,
      y: cursor.y,
      dx: accelerated.dx,
      dy: accelerated.dy,
      logicalWidth: logical.width,
      logicalHeight: logical.height
    )
    cursor.x = projected.x
    cursor.y = projected.y
    cursor.visible = true
    lastLocalCursorMove = ContinuousClock.now
    enqueueInput(.mouseMoveRel(dx: accelerated.dx, dy: accelerated.dy))
  }

  /// Moves the host pointer to normalized `[0, 1]` coordinates (used by Direct Touch mode).
  func sendDirectMove(x: Double, y: Double) {
    guard canControl else { return }
    let nx = x.isFinite ? min(1, max(0, x)) : 0.5
    let ny = y.isFinite ? min(1, max(0, y)) : 0.5
    cursor.x = nx
    cursor.y = ny
    cursor.visible = true
    lastLocalCursorMove = ContinuousClock.now
    enqueueInput(.mouseMove(x: nx, y: ny))
  }

  /// Sends a mouse button action, automatically applying and consuming armed sticky modifiers on
  /// press/click actions.
  func sendMouseButton(
    _ button: RemoteDesktopInputEvent.MouseButton,
    action: RemoteDesktopInputEvent.MouseAction,
    x: Double? = nil,
    y: Double? = nil,
    applyStickyModifiers: Bool = true
  ) {
    guard canControl else { return }
    if button == .left {
      if action == .down { leftButtonHeld = true }
      if action == .up || action == .click || action == .doubleClick { leftButtonHeld = false }
    }
    let modifiers: [RemoteDesktopModifier] =
      if applyStickyModifiers, action == .click || action == .doubleClick || action == .down {
        stickyModifiers.consumeForInput()
      } else {
        []
      }
    if let x, let y {
      cursor.x = min(1, max(0, x))
      cursor.y = min(1, max(0, y))
      cursor.visible = true
      lastLocalCursorMove = ContinuousClock.now
    }
    enqueueInput(.mouseButton(button: button, action: action, x: x, y: y, modifiers: modifiers))
  }

  /// Sends a two-finger scroll wheel delta.
  func sendWheel(deltaX: Double, deltaY: Double, x: Double? = nil, y: Double? = nil) {
    guard canControl else { return }
    guard deltaX != 0 || deltaY != 0 else { return }
    enqueueInput(.wheel(deltaX: deltaX, deltaY: deltaY, x: x, y: y))
  }

  /// Sends a W3C `KeyboardEvent.code` key action, merging active sticky modifiers.
  func sendKey(
    code: String,
    action: RemoteDesktopInputEvent.KeyAction = .press,
    extraModifiers: [RemoteDesktopModifier] = [],
    applyStickyModifiers: Bool = true
  ) {
    guard canControl else { return }
    var merged = extraModifiers
    if applyStickyModifiers, action == .press || action == .down {
      for mod in stickyModifiers.consumeForInput() where !merged.contains(mod) {
        merged.append(mod)
      }
    }
    enqueueInput(.key(code: code, action: action, modifiers: merged))
  }

  /// Sends atomic Unicode text (e.g. multi-character IME sentences or dictation) via `.text`.
  func sendText(_ text: String) {
    guard canControl, !text.isEmpty else { return }
    // When sticky modifiers are armed for a single ASCII character (e.g. Cmd+C via soft keyboard),
    // dispatch as a modified key event if representable; otherwise inject Unicode text atomically.
    if stickyModifiers.hasActiveModifiers, text.count == 1, let code = Self.keyCode(forSingleCharacter: text) {
      let mods = stickyModifiers.consumeForInput()
      enqueueInput(.key(code: code, action: .press, modifiers: mods))
      return
    }
    let pieces = MobileDeviceFlow.textPieces(text)
    if pieces.isEmpty {
      enqueueInput(.text(text))
    } else {
      for piece in pieces {
        enqueueInput(.text(piece))
      }
    }
  }

  /// Sends one of the toolbar's quick macros using the target host OS's primary shortcut modifier.
  func sendMacro(_ macro: RemoteDesktopMacro) {
    guard canControl else { return }
    let primary: RemoteDesktopModifier = hostIsMacOS ? .meta : .ctrl
    switch macro {
    case .copy:
      sendKey(code: "KeyC", action: .press, extraModifiers: [primary], applyStickyModifiers: false)
    case .paste:
      sendKey(code: "KeyV", action: .press, extraModifiers: [primary], applyStickyModifiers: false)
    case .undo:
      sendKey(code: "KeyZ", action: .press, extraModifiers: [primary], applyStickyModifiers: false)
    case .switchApp:
      let switcher: RemoteDesktopModifier = hostIsMacOS ? .meta : .alt
      sendKey(code: "Tab", action: .press, extraModifiers: [switcher], applyStickyModifiers: false)
    }
  }

  /// Releases a left button drag if one is currently held (e.g. on backgrounding or touch cancel).
  func releaseHeldButtonIfNeeded() {
    guard leftButtonHeld else { return }
    leftButtonHeld = false
    guard mode == .control, let currentViewerId = viewerId else { return }
    let client = client
    Task {
      try? await client.input(
        viewerId: currentViewerId,
        event: .mouseButton(button: .left, action: .up)
      )
    }
  }

  // MARK: - Internal Open & Event Handling

  private func openStream() {
    generation += 1
    let gen = generation
    openTask?.cancel()
    ackTask?.cancel()
    ackTask = nil
    inputTask?.cancel()
    inputTask = nil
    firstFrameWatchdogTask?.cancel()
    firstFrameWatchdogTask = nil
    openBuffer.reset()
    inputs.clear()
    acks.reset()
    gate.lost()
    decoder.reset()
    lastRecovery = nil
    leftButtonHeld = false
    if let oldId = viewerId {
      viewerId = nil
      let client = client
      Task.detached(priority: .utility) {
        try? await client.close(viewerId: oldId)
      }
    }
    phase = .connecting
    hasRenderedFrame = false
    usingJpegFallback = false
    fallbackImage = nil
    notice = nil

    let desiredMode: RemoteDesktopMode = touchLocked ? .view : .control
    let desiredQuality = quality
    let desiredDisplay: Int? = displays.isEmpty ? nil : activeDisplayIndex

    openTask = Task { [weak self] in
      guard let self else { return }
      do {
        let result = try await self.client.open(
          mode: desiredMode,
          takeOver: false,
          quality: desiredQuality,
          codec: .h264,
          displayIndex: desiredDisplay,
          mapPrimaryModifier: true
        )
        guard self.generation == gen else {
          // Superseded before open completed; close the orphaned viewer cleanly.
          let orphan = result.viewerId
          let client = self.client
          Task.detached(priority: .utility) { try? await client.close(viewerId: orphan) }
          return
        }
        self.viewerId = result.viewerId
        self.mode = result.mode
        self.displays = result.displays
        self.activeDisplayIndex = result.activeDisplayIndex
        self.codec = result.codec
        self.hardwareEncoded = result.hardwareEncoder
        self.activeController = result.activeController
        if result.width > 0, result.height > 0 {
          self.pictureSize = CGSize(width: result.width, height: result.height)
        }
        if !self.sceneActive {
          self.pausedByScene = true
          self.phase = .paused
          _ = try? await self.client.pause(viewerId: result.viewerId, paused: true)
        } else {
          self.scheduleFirstFrameWatchdog(for: result.viewerId, generation: gen)
        }
        self.openBuffer.resolve(viewerId: result.viewerId) { event in
          self.apply(event)
        }
      } catch is CancellationError {
      } catch {
        guard self.generation == gen else { return }
        self.openBuffer.clear()
        self.phase = .failed(self.host.words(for: error) ?? error.localizedDescription)
      }
    }
  }

  private func handle(_ message: ChannelMessage) async {
    switch message {
    case .state(let state):
      connectionState = state
      guard state == .connected else {
        releaseHeldButtonIfNeeded()
        inputs.clear()
        return
      }
      if resumingConnection {
        resumingConnection = false
        if viewerId != nil, sceneActive, !pausedByScene {
          requestKeyframeRecovery()
        }
        return
      }
      if started, viewerId == nil || phase.isEnded || !hasRenderedFrame {
        openStream()
      } else if started {
        // Non-resumed reconnect dropped previous server-side viewer state; open a fresh viewer.
        openStream()
      }

    case .resumed:
      resumingConnection = true

    case .event(let json):
      // Decode frame JSON (including base64 payload when sent over JSON channel) off the main actor
      // while awaiting serially to preserve strict arrival ordering.
      let event = await Task.detached(priority: .userInitiated) {
        try? RemoteDesktopEvent(json: json)
      }.value
      guard let event else { return }
      openBuffer.push(event) { event in
        apply(event)
      }

    case .closing, .deviceName, .host, .features, .terminal, .terminalsRestarted, .resync, .reach, .waiting:
      break
    }
  }

  private func apply(_ event: RemoteDesktopEvent) {
    switch event {
    case .status(let status):
      if !status.displays.isEmpty, displays.isEmpty {
        displays = status.displays
      }
      activeController = status.activeController

    case .frame(let frame):
      guard frame.viewerId == viewerId else { return }
      receiveFrame(frame)

    case .cursor(let eventViewerId, let nextCursor):
      guard eventViewerId == viewerId else { return }
      // Avoid rubber-banding cursor position during active local trackpad drags; still update shape/visibility.
      if let lastMove = lastLocalCursorMove, ContinuousClock.now - lastMove < .milliseconds(120) {
        cursor.shape = nextCursor.shape
        cursor.visible = nextCursor.visible
      } else {
        cursor = nextCursor
      }

    case .displays(let eventViewerId, let nextDisplays, let nextIndex):
      guard eventViewerId == viewerId else { return }
      displays = nextDisplays
      activeDisplayIndex = nextIndex
      if let active = activeDisplay, active.width > 0, active.height > 0 {
        pictureSize = CGSize(width: active.width, height: active.height)
      }

    case .modeChanged(let eventViewerId, let nextMode, let controller):
      guard eventViewerId == viewerId else { return }
      if mode == .control && nextMode == .view {
        leftButtonHeld = false
        inputs.clear()
        stickyModifiers.clear()
      }
      mode = nextMode
      activeController = controller
      if nextMode == .control { touchLocked = false }

    case .notice(let eventViewerId, let code, let rawCode, let message):
      guard eventViewerId == viewerId else { return }
      notice = Notice(code: code, rawCode: rawCode, message: message)

    case .closed(let eventViewerId, let reason, let rawReason):
      guard eventViewerId == viewerId else { return }
      viewerId = nil
      firstFrameWatchdogTask?.cancel()
      firstFrameWatchdogTask = nil
      openBuffer.clear()
      leftButtonHeld = false
      inputs.clear()
      acks.reset()
      gate.lost()
      decoder.reset()
      phase = .closed(reason, rawReason)

    case .other:
      break
    }
  }

  private func receiveFrame(_ frame: RemoteDesktopFrame) {
    if frame.width > 0, frame.height > 0 {
      let announced = CGSize(width: frame.width, height: frame.height)
      if pictureSize == nil { pictureSize = announced }
    }
    if cursorIncluded != frame.cursorIncluded { cursorIncluded = frame.cursorIncluded }
    if hardwareEncoded != frame.hardwareEncoded { hardwareEncoded = frame.hardwareEncoded }

    let gen = generation
    let seq = frame.seq
    switch gate.admit(frame.kind) {
    case .configure:
      decoder.configure(record: frame.data, codec: .h264) { [weak self] size in
        guard let self, self.generation == gen else { return }
        if let size, size.width > 0, size.height > 0 {
          if self.pictureSize != size { self.pictureSize = size }
        } else if size == nil {
          self.gate.lost()
          self.requestKeyframeRecovery()
        }
        self.recordAck(seq: seq, decodeMs: nil)
      }

    case .jpeg:
      let data = frame.data
      let startedAt = ContinuousClock.now
      Task { [weak self] in
        let image = await Task.detached(priority: .userInitiated) {
          UIImage(data: data)?.preparingForDisplay()
        }.value
        guard let self, self.generation == gen else { return }
        let decodeMs = (ContinuousClock.now - startedAt) / .milliseconds(1)
        if let image {
          self.fallbackImage = image
          self.usingJpegFallback = true
          self.codec = .jpeg
          self.hasRenderedFrame = true
          self.firstFrameWatchdogTask?.cancel()
          self.firstFrameWatchdogTask = nil
          self.updateAverageDecodeMs(decodeMs)
          let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
          if pixelSize.width > 0, pixelSize.height > 0, self.pictureSize != pixelSize {
            self.pictureSize = pixelSize
          }
          if !self.pausedByScene, self.phase != .live {
            self.phase = .live
          }
        }
        self.recordAck(seq: seq, decodeMs: decodeMs)
      }

    case .skip:
      recordAck(seq: seq, decodeMs: nil)
      requestKeyframeRecovery()

    case .decode:
      let startedAt = ContinuousClock.now
      decoder.decode(frame.data) { [weak self] outcome in
        guard let self, self.generation == gen else { return }
        let decodeMs = (ContinuousClock.now - startedAt) / .milliseconds(1)
        switch outcome {
        case .shown(let size):
          self.updateAverageDecodeMs(decodeMs)
          if !self.hasRenderedFrame {
            self.hasRenderedFrame = true
            self.firstFrameWatchdogTask?.cancel()
            self.firstFrameWatchdogTask = nil
          }
          if self.usingJpegFallback {
            self.usingJpegFallback = false
            self.fallbackImage = nil
          }
          self.codec = .h264
          if size.width > 0, size.height > 0, self.pictureSize != size {
            self.pictureSize = size
          }
          if !self.pausedByScene, self.phase != .live {
            self.phase = .live
          }
        case .failed:
          self.gate.lost()
          self.requestKeyframeRecovery()
        }
        self.recordAck(seq: seq, decodeMs: decodeMs)
      }
    }
  }

  private func updateAverageDecodeMs(_ decodeMs: Double) {
    guard decodeMs.isFinite, decodeMs >= 0 else { return }
    if let current = averageDecodeMs {
      averageDecodeMs = current * 0.8 + decodeMs * 0.2
    } else {
      averageDecodeMs = decodeMs
    }
  }

  /// Sends coalesced per-frame ACKs: fires immediately when idle, and coalesces newer decoded
  /// frames into a single follow-up ACK while one is in flight.
  private func recordAck(seq: Int, decodeMs: Double?) {
    guard acks.done(seq: seq, decodeMs: decodeMs) else { return }
    guard ackTask == nil else { return }
    let gen = generation
    ackTask = Task { [weak self] in
      defer { self?.ackTask = nil }
      while let self, self.generation == gen, let pending = self.acks.take() {
        guard let currentViewerId = self.viewerId else { break }
        do {
          try await self.client.ack(viewerId: currentViewerId, seq: pending.seq, decodeMs: pending.decodeMs)
        } catch {
          guard self.generation == gen else { break }
          let code = (error as? HostRequestError)?.code
          if code == "restricted" {
            self.failStream(with: error)
          } else if code == "unavailable" {
            self.requestKeyframeRecovery()
          }
          break
        }
      }
    }
  }

  private func scheduleFirstFrameWatchdog(for targetViewerId: String, generation gen: Int) {
    firstFrameWatchdogTask?.cancel()
    firstFrameWatchdogTask = Task { [weak self] in
      let delays: [Duration] = [.milliseconds(1500), .milliseconds(2500)]
      for delay in delays {
        try? await Task.sleep(for: delay)
        guard !Task.isCancelled, let self else { return }
        guard self.generation == gen, self.viewerId == targetViewerId, !self.hasRenderedFrame else { return }
        if self.started, self.sceneActive, !self.pausedByScene, self.connectionState.isConnected {
          self.requestKeyframeRecovery()
        }
      }
    }
  }

  private func failStream(with error: any Error) {
    generation += 1
    openTask?.cancel()
    openTask = nil
    ackTask?.cancel()
    ackTask = nil
    inputTask?.cancel()
    inputTask = nil
    firstFrameWatchdogTask?.cancel()
    firstFrameWatchdogTask = nil
    openBuffer.clear()
    viewerId = nil
    leftButtonHeld = false
    inputs.clear()
    acks.reset()
    gate.lost()
    decoder.reset()
    phase = .failed(host.words(for: error) ?? error.localizedDescription)
  }

  /// Rate-limited keyframe recovery using `remoteDesktop.requestKeyframe`, falling back to a
  /// pause/resume cycle for older hosts so fresh `H264_CONFIG` + `H264_KEY` arrive without tearing
  /// down the viewer session.
  private func requestKeyframeRecovery() {
    guard started, sceneActive, !pausedByScene, let currentViewerId = viewerId else { return }
    let now = ContinuousClock.now
    if let lastRecovery, now - lastRecovery < .milliseconds(1200) { return }
    lastRecovery = now
    let gen = generation
    Task { [weak self] in
      guard let self else { return }
      do {
        try await self.client.requestKeyframe(viewerId: currentViewerId)
      } catch {
        guard self.generation == gen, self.viewerId == currentViewerId else { return }
        let code = (error as? HostRequestError)?.code
        if code == "restricted" {
          self.failStream(with: error)
          return
        }
        if code == "unavailable" {
          self.openStream()
          return
        }
        // Older hosts without `remoteDesktop.requestKeyframe` re-emit config + keyframe on resume.
        do {
          _ = try await self.client.pause(viewerId: currentViewerId, paused: true)
          guard self.generation == gen, self.viewerId == currentViewerId else { return }
          _ = try await self.client.pause(viewerId: currentViewerId, paused: false)
        } catch {
          guard self.generation == gen, self.viewerId == currentViewerId else { return }
          let fallbackCode = (error as? HostRequestError)?.code
          if fallbackCode == "restricted" {
            self.failStream(with: error)
          } else if fallbackCode == "unavailable" {
            self.openStream()
          }
        }
      }
    }
  }

  private func enqueueInput(_ event: RemoteDesktopInputEvent) {
    inputs.add(event)
    guard inputTask == nil else { return }
    let gen = generation
    inputTask = Task { [weak self] in
      defer { self?.inputTask = nil }
      while let self, self.generation == gen, let next = self.inputs.next() {
        guard self.canControl, let currentViewerId = self.viewerId else {
          self.inputs.clear()
          break
        }
        try? await self.client.input(viewerId: currentViewerId, event: next)
      }
    }
  }

  private static func keyCode(forSingleCharacter text: String) -> String? {
    guard let scalar = text.unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
    switch scalar.value {
    case 0x61...0x7A:  // a-z
      return "Key\(Character(UnicodeScalar(scalar.value - 32)!))"
    case 0x41...0x5A:  // A-Z
      return "Key\(Character(scalar))"
    case 0x30...0x39:  // 0-9
      return "Digit\(Character(scalar))"
    case 0x20:
      return "Space"
    case 0x09:
      return "Tab"
    case 0x0A, 0x0D:
      return "Enter"
    default:
      return nil
    }
  }
}
