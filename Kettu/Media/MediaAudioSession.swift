import AVFoundation
import Foundation
import KettuKit

/// Coordinates iOS `AVAudioSession` configuration and deactivation across voice clips, video
/// playback, system interruptions, route changes, and foreground notification cues.
final class MediaAudioSessionCoordinator {
  static let shared = MediaAudioSessionCoordinator()

  private var state = MediaAudioSessionState()
  private var preemptHandlers: [MediaAudioPlaybackOwner: () -> Void] = [:]
  private var interruptionBeganHandlers: [MediaAudioPlaybackOwner: () -> Void] = [:]
  private var interruptionEndedHandlers: [MediaAudioPlaybackOwner: (Bool) -> Void] = [:]
  private var routeUnavailableHandlers: [MediaAudioPlaybackOwner: () -> Void] = [:]
  private var observers: [NSObjectProtocol] = []

  var hasActivePlayback: Bool {
    state.hasActivePlayback
  }

  private init() {
    let center = NotificationCenter.default
    observers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        let rawOptions = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt
        MainActor.assumeIsolated {
          self?.handleInterruption(rawType: rawType, rawOptions: rawOptions)
        }
      })
    observers.append(
      center.addObserver(
        forName: AVAudioSession.routeChangeNotification,
        object: AVAudioSession.sharedInstance(),
        queue: .main
      ) { [weak self] notification in
        let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        MainActor.assumeIsolated {
          self?.handleRouteChange(rawReason: rawReason)
        }
      })
  }

  /// Registers interruption and route-change callbacks for a playback controller such as `AudioPlayback`.
  func registerLifecycleHandlers(
    for owner: MediaAudioPlaybackOwner,
    onInterruptionBegan: @escaping () -> Void,
    onInterruptionEnded: @escaping (_ shouldResume: Bool) -> Void,
    onRouteOldDeviceUnavailable: @escaping () -> Void
  ) {
    interruptionBeganHandlers[owner] = onInterruptionBegan
    interruptionEndedHandlers[owner] = onInterruptionEnded
    routeUnavailableHandlers[owner] = onRouteOldDeviceUnavailable
  }

  /// Marks `owner` as actively playing, activates `.playback` for its preferred mode, and preempts
  /// any other active foreground playback owner so voice clips and videos do not overlap.
  func beginPlayback(for owner: MediaAudioPlaybackOwner, onPreempt: (() -> Void)? = nil) {
    let othersToPreempt = state.activeOwners.filter { $0 != owner }.compactMap { preemptHandlers[$0] }
    if let onPreempt {
      preemptHandlers[owner] = onPreempt
    }
    let action = state.beginPlayback(for: owner)
    apply(action)
    for preempt in othersToPreempt {
      preempt()
    }
  }

  /// Marks `owner` as paused, finished, failed, or stopped, deactivating `AVAudioSession` with
  /// `.notifyOthersOnDeactivation` once no active playback owner remains.
  func endPlayback(for owner: MediaAudioPlaybackOwner) {
    preemptHandlers.removeValue(forKey: owner)
    let action = state.endPlayback(for: owner)
    apply(action)
  }

  /// Configures `.ambient` (`[.mixWithOthers]`) for foreground notification cues only when no
  /// voice clip or video is actively holding a `.playback` session.
  func prepareAmbientCue() {
    apply(state.actionForAmbientCue())
  }

  private func handleInterruption(rawType: UInt?, rawOptions: UInt?) {
    guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
    switch type {
    case .began:
      preemptHandlers.removeAll()
      let action = state.handleInterruptionBegan()
      apply(action)
      for handler in interruptionBeganHandlers.values {
        handler()
      }
    case .ended:
      let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions ?? 0)
      let shouldResume = options.contains(.shouldResume)
      for handler in interruptionEndedHandlers.values {
        handler(shouldResume)
      }
    @unknown default:
      break
    }
  }

  private func handleRouteChange(rawReason: UInt?) {
    guard let rawReason, let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason),
      reason == .oldDeviceUnavailable
    else { return }
    for handler in routeUnavailableHandlers.values {
      handler()
    }
  }

  private func apply(_ action: MediaAudioSessionAction) {
    let session = AVAudioSession.sharedInstance()
    switch action {
    case .none:
      break
    case .activatePlayback(let mode):
      let avMode: AVAudioSession.Mode = mode == .moviePlayback ? .moviePlayback : .default
      try? session.setCategory(.playback, mode: avMode)
      try? session.setActive(true)
    case .deactivate:
      try? session.setActive(false, options: .notifyOthersOnDeactivation)
    case .configureAmbient:
      try? session.setCategory(.ambient, options: [.mixWithOthers])
    }
  }
}
