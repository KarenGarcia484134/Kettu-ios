import KettuKit
import SwiftUI
import UIKit

/// What a workflow stop confirmation dialog names: the workflow's title and its active step (if any).
struct WorkflowStopPrompt: Equatable {
  var title: String
  var stepName: String?

  init(title: String, stepName: String? = nil) {
    self.title = title
    let trimmed = stepName?.trimmingCharacters(in: .whitespacesAndNewlines)
    self.stepName = trimmed?.isEmpty == false ? trimmed : nil
  }

  /// Resolves the title and current active step name from a full `TaskView`.
  @MainActor
  init(view: TaskView, preferredStepId: String? = nil) {
    let stepId =
      preferredStepId
      ?? view.steps.first(where: {
        $0.state == .running || $0.heldByUser != nil || $0.state == .needsYou || $0.state == .error
      })?.id
      ?? view.steps.first(where: { $0.state == .waiting })?.id
      ?? view.rounds.last(where: { $0.state != .done && $0.state != .stopped })?.stepId
    self.init(title: view.summary.title, stepName: stepId.map { TaskWords.step(view, $0) })
  }

  /// Resolves the title and current active step name from a `TaskSummary` (and optional `Workflow`
  /// for localized step names).
  @MainActor
  init(summary: TaskSummary, workflow: Workflow? = nil, preferredStepId: String? = nil) {
    let step =
      preferredStepId.flatMap { id in summary.steps.first(where: { $0.id == id }) }
      ?? summary.steps.first(where: {
        $0.state == .running || $0.heldByUser != nil || $0.state == .needsYou || $0.state == .error
      })
      ?? summary.steps.first(where: { $0.state == .waiting })
    let name: String? =
      if let step {
        workflow?.stepName(step.id, locale: TaskWords.locale) ?? step.shownName
      } else {
        preferredStepId.map { workflow?.stepName($0, locale: TaskWords.locale) ?? $0 }
      }
    self.init(title: summary.title, stepName: name)
  }

  var alertTitle: String {
    let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed.isEmpty {
      return String(localized: "Stop workflow?")
    }
    return String(localized: "Stop workflow \u{201C}\(trimmed)\u{201D}?")
  }

  var alertMessage: String {
    if let stepName {
      return String(
        localized:
          "\u{201C}\(stepName)\u{201D} stops, and the steps after it are not done. The changed files and every step's session stay."
      )
    }
    return String(
      localized:
        "The running step stops, and the steps after it are not done. The changed files and every step's session stay."
    )
  }
}

extension View {
  /// Confirmation alert for stopping a running workflow, presenting the native system alert with
  /// "Stop workflow" emphasized as the preferred (non-destructive) action.
  ///
  /// Uses `UIAlertController` directly (like `TextAlert`) instead of SwiftUI's `.alert` so the
  /// app's root `.tint(Palette.control)` does not override the preferred button's white-on-blue
  /// label contrast on iOS 26/27.
  func stopWorkflowAlert(
    isPresented: Binding<Bool>,
    prompt: WorkflowStopPrompt?,
    confirm: @escaping () -> Void
  ) -> some View {
    background(
      WorkflowStopSystemAlert(
        title: prompt?.alertTitle ?? String(localized: "Stop workflow?"),
        message: prompt?.alertMessage
          ?? String(
            localized:
              "The running step stops, and the steps after it are not done. The changed files and every step's session stay."
          ),
        isPresented: isPresented,
        confirm: confirm
      )
    )
  }
}

private struct WorkflowStopSystemAlert: UIViewControllerRepresentable {
  let title: String
  let message: String
  @Binding var isPresented: Bool
  let confirm: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIViewController(context: Context) -> UIViewController {
    let controller = UIViewController()
    controller.view.backgroundColor = .clear
    controller.view.isUserInteractionEnabled = false
    return controller
  }

  func updateUIViewController(_ controller: UIViewController, context: Context) {
    let coordinator = context.coordinator
    coordinator.onConfirm = confirm
    if !isPresented {
      if let presented = coordinator.presented, presented.presentingViewController != nil {
        coordinator.presented = nil
        presented.dismiss(animated: true)
      }
      return
    }
    guard coordinator.presented == nil, !coordinator.presenting, controller.presentedViewController == nil else {
      return
    }
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    let isPresentedBinding = $isPresented
    let keepAction = UIAlertAction(title: String(localized: "Keep running"), style: .cancel) { _ in
      coordinator.presented = nil
      isPresentedBinding.wrappedValue = false
    }
    let stopAction = UIAlertAction(title: String(localized: "Stop workflow"), style: .default) { _ in
      coordinator.presented = nil
      coordinator.onConfirm?()
      isPresentedBinding.wrappedValue = false
    }
    alert.addAction(keepAction)
    alert.addAction(stopAction)
    alert.preferredAction = stopAction
    coordinator.presenting = true
    DispatchQueue.main.async {
      coordinator.presenting = false
      guard isPresentedBinding.wrappedValue, coordinator.presented == nil,
        controller.presentedViewController == nil, controller.view.window != nil
      else { return }
      coordinator.presented = alert
      controller.present(alert, animated: true)
    }
  }

  final class Coordinator {
    weak var presented: UIAlertController?
    var presenting = false
    var onConfirm: (() -> Void)?
  }
}
