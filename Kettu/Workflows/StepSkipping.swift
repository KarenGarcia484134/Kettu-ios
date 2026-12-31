import KettuKit
import Observation
import SwiftUI

/// Whether a host can leave steps of a workflow out and end it early, asked once it is connected.
/// Until it said so, and on one that cannot, nothing offers either.
@Observable
@MainActor
final class StepSkipping {
  private(set) var supported = false
  @ObservationIgnored private var version: String?
  @ObservationIgnored private var asking = false

  private static let hosts = NSMapTable<HostModel, StepSkipping>.weakToStrongObjects()

  static func of(_ host: HostModel) -> StepSkipping {
    if let known = hosts.object(forKey: host) { return known }
    let made = StepSkipping()
    hosts.setObject(made, forKey: host)
    return made
  }

  /// Asks again while the answer was no, since the host may have been updated.
  func ask(_ host: HostModel) async {
    guard host.state.isConnected, !asking, !supported || version != host.info.version else { return }
    asking = true
    defer { asking = false }
    let asked = host.info.version
    guard let can = try? await host.client.canLeaveStepsOut() else { return }
    version = asked
    if supported != can { supported = can }
  }
}

extension HostModel {
  /// The host takes `tasks.skipStep` and `tasks.finishEarly`, and `skip` at a start.
  var leavesStepsOut: Bool { StepSkipping.of(self).supported }

  /// A step as the user reads it: by its workflow in the language shown, else as its task names it.
  func stepName(_ stepId: String, of task: TaskSummary, in workflow: Workflow?) -> String {
    if let workflow, workflow.stepIndex(stepId) != nil {
      return workflow.stepName(stepId, locale: TaskWords.locale)
    }
    return task.steps.first { $0.id == stepId }?.shownName ?? stepId
  }

  /// Leaves a step out of a running task, or brings it back; false when the host refused, with why
  /// in `actionError`.
  @discardableResult
  func skipStep(_ stepId: String, of taskId: String, skip: Bool) async -> Bool {
    do {
      let view = try await client.skipStep(taskId: taskId, stepId: stepId, skip: skip)
      applyTaskSummary(view.summary)
      return true
    } catch let error as HostRequestError where error.unknownMethod {
      return false
    } catch {
      actionError = words(for: error)
      return false
    }
  }

  /// Ends a running task here, as done.
  @discardableResult
  func finishEarly(_ taskId: String) async -> Bool {
    do {
      let view = try await client.finishTaskEarly(taskId)
      applyTaskSummary(view.summary)
      return true
    } catch let error as HostRequestError where error.unknownMethod {
      return false
    } catch {
      actionError = words(for: error)
      return false
    }
  }
}
