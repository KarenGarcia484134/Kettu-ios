import KettuKit
import SwiftUI

/// Dedicated detail view for a single Bot panel section (`Tasks`, `Memory`, or `Space`),
/// pushed from the three overview tiles on `BotPage` or the chat menu without a redundant top switcher.
struct BotPanelView: View {
  let host: HostModel
  let botId: String
  let tab: BotPanelRoute.Tab

  @State private var showWorkRecord = false
  @State private var addingMemory = false
  @State private var importingSpaceFile = false

  @Environment(AppModel.self) private var app

  init(host: HostModel, botId: String, initialTab: BotPanelRoute.Tab = .tasks) {
    self.host = host
    self.botId = botId
    self.tab = initialTab
  }

  private var bot: BotView? { host.bot(botId) }
  private var online: Bool { host.state.isConnected }

  var body: some View {
    Group {
      if let bot {
        Group {
          switch tab {
          case .tasks:
            BotTasksView(host: host, bot: bot)
          case .memory:
            BotMemoryView(host: host, bot: bot, addingMemory: $addingMemory)
          case .space:
            BotSpaceView(host: host, bot: bot, importingFile: $importingSpaceFile)
          }
        }
        .background(Palette.desk.ignoresSafeArea())
        .kettuNavigationTitle(Text(tab.title), subtitle: bot.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          switch tab {
          case .tasks:
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                showWorkRecord = true
              } label: {
                Image(icon: .history)
              }
              .accessibilityLabel("Work record")
            }
          case .memory:
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                addingMemory = true
              } label: {
                Image(icon: .plus)
              }
              .disabled(!online)
              .accessibilityLabel("Add memory")
            }
          case .space:
            ToolbarItem(placement: .topBarTrailing) {
              Button {
                importingSpaceFile = true
              } label: {
                Image(icon: .plus)
              }
              .disabled(!online)
              .accessibilityLabel("Add file")
            }
          }
          ToolbarItem(placement: .topBarTrailing) {
            Button {
              app.open(.botSettings(BotSettingsRoute(hostId: host.id, botId: bot.id, tab: .brain)))
            } label: {
              Image(icon: .settings)
            }
            .accessibilityLabel("Bot settings")
          }
        }
        .navigationDestination(isPresented: $showWorkRecord) {
          BotWorkRecordView(host: host, bot: bot)
        }
      } else {
        ContentUnavailableView("Bot not found", image: .bot)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .background(Palette.desk.ignoresSafeArea())
      }
    }
  }
}

/// Centered empty-state stage shared across Bot detail deskForm pages (`Tasks`, `Memory`, `Space`).
/// Lives inline inside a bare form row so pull-to-refresh never collides with surrounding cards.
struct BotDetailEmptyStage<Action: View>: View {
  let icon: ImageResource
  let title: Text
  var description: Text? = nil
  var footnote: Text? = nil
  @ViewBuilder var action: Action

  var body: some View {
    VStack(spacing: 0) {
      VStack(spacing: 0) {
        Image(icon: icon)
          .font(Typography.icon(23, .regular))
          .foregroundStyle(Palette.ink3)
          .frame(width: 52, height: 52)
          .hairlineCard(radius: 16)
          .padding(.bottom, 14)

        title
          .font(Typography.scaled(17, .semibold, relativeTo: .headline))
          .foregroundStyle(Palette.ink)
          .multilineTextAlignment(.center)

        if let description {
          description
            .font(Typography.scaled(14, relativeTo: .subheadline))
            .foregroundStyle(Palette.ink3)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 272)
            .padding(.top, 6)
        }

        action
          .padding(.top, 16)
      }
      .padding(.top, 76)
      .padding(.bottom, 48)
      .padding(.horizontal, 20)

      if let footnote {
        footnote
          .font(Typography.scaled(12, relativeTo: .caption))
          .foregroundStyle(Palette.ink3)
          .multilineTextAlignment(.center)
          .padding(.top, 12)
          .padding(.bottom, 8)
      }
    }
    .frame(maxWidth: .infinity)
  }
}

extension BotDetailEmptyStage where Action == EmptyView {
  init(icon: ImageResource, title: Text, description: Text? = nil, footnote: Text? = nil) {
    self.init(icon: icon, title: title, description: description, footnote: footnote) {
      EmptyView()
    }
  }
}
