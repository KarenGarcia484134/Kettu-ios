import Foundation
import Testing

@testable import KettuKit

struct FleetUpdateCoordinatorTests {
  private func status(
    state: HostUpdateStatus.State = .available(version: "0.1.43", mode: "install", downloadURL: nil),
    current: String = "0.1.41",
    mode: String = "install",
    phase: HostUpdateStatus.Phase? = .available,
    confirmation: HostUpdateStatus.ConfirmationRequest? = nil,
    restartWhenIdle: HostUpdateStatus.RestartWhenIdle? = nil
  ) -> HostUpdateStatus {
    HostUpdateStatus(
      state: state,
      current: current,
      mode: mode,
      restartWhenIdle: restartWhenIdle,
      phase: phase,
      confirmation: confirmation)
  }

  @Test func neverAutoConfirmsWhenUnsavedFilesExist() {
    let conf = HostUpdateStatus.ConfirmationRequest(
      requestId: "req-1",
      version: "0.1.43",
      initiator: .init(kind: .remote, deviceId: "iphone-1", deviceName: "iPhone"),
      busy: .init(sessions: 1, waitableSessions: 0, terminals: 0, unsavedFiles: 2),
      choices: [.now, .cancel])

    #expect(FleetUpdateCoordinator.autoConfirmAction(for: conf, strategy: .now, inBatch: true) == nil)
    #expect(FleetUpdateCoordinator.autoConfirmAction(for: conf, strategy: .whenIdle, inBatch: true) == nil)
  }

  @Test func autoConfirmsAccordingToStrategyWhenSafe() {
    let conf = HostUpdateStatus.ConfirmationRequest(
      requestId: "req-2",
      version: "0.1.43",
      initiator: .init(kind: .remote, deviceId: "iphone-1", deviceName: "iPhone"),
      busy: .init(sessions: 2, waitableSessions: 2, terminals: 0, unsavedFiles: 0),
      choices: [.now, .whenIdle, .cancel])

    #expect(FleetUpdateCoordinator.autoConfirmAction(for: conf, strategy: .whenIdle, inBatch: true) == .whenIdle)
    #expect(FleetUpdateCoordinator.autoConfirmAction(for: conf, strategy: .now, inBatch: true) == .now)
    #expect(FleetUpdateCoordinator.autoConfirmAction(for: conf, strategy: .downloadOnly, inBatch: true) == nil)
    #expect(FleetUpdateCoordinator.autoConfirmAction(for: conf, strategy: .whenIdle, inBatch: false) == nil)
  }

  @Test func classifiesOnlineOfflineAndLegacyDaemonsCleanly() {
    let now = Date(timeIntervalSince1970: 2000)
    var studioTracker = HostUpdateTracker()
    studioTracker.apply(status: status(), now: now)

    let offline = FleetHostInput(
      id: "imac", name: "Home iMac", currentVersion: "0.1.39", isConnected: false,
      supportsUpdates: true, tracker: HostUpdateTracker())
    let legacyDaemon = FleetHostInput(
      id: "devbox", name: "dev-box", currentVersion: "0.1.38", isConnected: true,
      supportsUpdates: false, tracker: HostUpdateTracker())
    let studio = FleetHostInput(
      id: "studio", name: "Mac Studio", currentVersion: "0.1.41", isConnected: true,
      supportsUpdates: true, tracker: studioTracker, runningSessions: 2)

    let summary = FleetUpdateCoordinator.summarize([studio, legacyDaemon, offline], checkingAll: false, now: now)
    #expect(summary.overallPhase == .available)
    #expect(summary.triggerableCount == 1)
    #expect(summary.primaryHosts.map(\.id) == ["studio"])
    #expect(summary.skippedHosts.count == 2)
    let daemonRow = summary.skippedHosts.first(where: { $0.id == "devbox" })
    #expect(daemonRow?.skipReason == .manualDaemon)
    #expect(daemonRow?.manualCommand == "kettu update")
  }

  @Test func preservesRestartingStateAcrossDisconnectAndFlagsTimeoutPast90s() {
    let started = Date(timeIntervalSince1970: 1000)
    var tracker = HostUpdateTracker()
    tracker.apply(
      status: status(state: .ready(version: "0.1.43", notes: [:]), phase: .restarting),
      now: started)
    tracker.connectionChanged(connected: false, now: started.addingTimeInterval(5))

    let input = FleetHostInput(
      id: "studio", name: "Mac Studio", currentVersion: "0.1.41", isConnected: false,
      supportsUpdates: true, tracker: tracker, inBatch: true)

    let early = FleetUpdateCoordinator.summarize([input], checkingAll: false, now: started.addingTimeInterval(20))
    #expect(early.overallPhase == .running)
    #expect(early.primaryHosts.first?.phase == .restarting)
    #expect(early.primaryHosts.first?.restartTimedOut == false)

    let late = FleetUpdateCoordinator.summarize([input], checkingAll: false, now: started.addingTimeInterval(95))
    #expect(late.overallPhase == .attention)
    #expect(late.primaryHosts.first?.restartTimedOut == true)
  }
}
