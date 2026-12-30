import KettuKit
import SwiftUI

/// Compact archived-session banner shown above the composer so the user sees whether the session
/// was auto-archived or manually archived, and can restore, delete, or reply directly below.
struct ArchivedBar: View {
  let model: SessionModel
  /// 触发永久删除二次确认；未提供时（如静态预览画廊）仅显示恢复按钮。
  var onDelete: (() -> Void)? = nil

  var body: some View {
    let connected = model.host.state.isConnected
    let autoArchived = model.summary?.autoArchived != nil
    NoComposerBar(icon: .archive) {
      if autoArchived {
        Text("Summary sent to Inbox, session archived")
      } else {
        Text("This session is archived.")
      }
    } action: {
      HStack(spacing: 6) {
        if let onDelete {
          Button(action: onDelete) {
            let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
            Image(icon: .trash)
              .font(Typography.icon(15.5))
              .foregroundStyle(Palette.danger)
              .frame(width: 32, height: 30)
              .background(Palette.dangerTint, in: shape)
              .overlay(shape.strokeBorder(Palette.dangerBorder, lineWidth: 0.5))
              .contentShape(shape)
          }
          .buttonStyle(.plain)
          .disabled(!connected)
          .opacity(connected ? 1 : 0.45)
          .accessibilityLabel(Text("Delete"))
        }
        Button("Restore") { model.host.unarchive(model.id) }
          .buttonStyle(.primary(.small))
          .disabled(!connected)
      }
    }
  }
}

/// Read-only bottom bar replacing the composer when the session's owning project is archived.
struct ArchivedProjectBar: View {
  let host: HostModel
  let project: Project

  var body: some View {
    let connected = host.state.isConnected
    NoComposerBar(icon: .archive) {
      Text("This session's project (\(project.name)) is archived and no longer takes messages.")
    } action: {
      Button("Restore project") { host.unarchiveProject(project.path) }
        .buttonStyle(.primary(.small))
        .disabled(!connected)
    }
  }
}
