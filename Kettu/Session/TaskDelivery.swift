import KettuKit
import SwiftUI

/// Where a task this conversation started came back: how it ended, what it delivered and its steps, in
/// the card of its workflow. Nothing where the workflow's own card further up shows it.
struct TaskDeliveryCard: View {
  let entry: TaskDeliveryEntry
  let model: SessionModel

  var body: some View {
    if !model.workflowPlaces.hidden.contains(entry.id) {
      let workflow = SuggestionCards.of(model.host, session: model.id).workflow(of: entry.taskId)
      WorkflowRunCard(
        model: model, taskId: entry.taskId, workflow: workflow, entry: entry,
        title: model.host.tasks[entry.taskId]?.title ?? entry.title, written: entry.written != nil, result: true)
    }
  }
}
