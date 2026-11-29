import KettuKit
import SwiftUI

/// The routines' runs that wait for the user, as Home's Needs you card answers them: each run's
/// session holds the request, read through the same `PendingAsks`.
enum RoutineNeeds {
  struct Waiting {
    let host: HostModel
    let routine: Routine
    let run: RoutineRun
    let sessionId: String
    /// When it began to wait, as the run says.
    let since: Double?
  }

  /// The routines whose run waits and has its session.
  static func waiting(_ routines: [(HostModel, Routine)]) -> [Waiting] {
    routines.compactMap { host, routine in
      guard case .waiting(let since) = routine.rowStatus, let run = routine.activeRun,
        let sessionId = run.sessionId
      else { return nil }
      return Waiting(host: host, routine: routine, run: run, sessionId: sessionId, since: since)
    }
  }

  /// The card's items, the newest wait first; each head opens its run's session.
  static func items(_ waiting: [Waiting], asks: PendingAsks, open: @escaping (RoutineRunRef) -> Void) -> [NeedItem] {
    waiting.map { item in
      let ref = RoutineRunRef(host: item.host, routine: item.routine, run: item.run, sessionId: item.sessionId)
      let need = RoutineNeed(routine: item.routine, run: item.run, sessionId: item.sessionId) { open(ref) }
      let at = asks.askedAt(item.host, item.sessionId) ?? item.since ?? item.run.startedAt ?? 0
      return NeedItem(host: item.host, node: nil, kind: .run(need), parentTitle: nil, askedAt: at)
    }
    .sorted { $0.askedAt > $1.askedAt }
  }

  /// The sessions whose requests are read, again whenever a run starts waiting anew.
  static func sources(_ waiting: [Waiting]) -> [AskSource] {
    waiting.map { AskSource(host: $0.host, sessionId: $0.sessionId, changedAt: $0.since ?? $0.run.startedAt ?? 0) }
  }
}
