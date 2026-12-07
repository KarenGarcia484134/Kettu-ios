import Testing

@testable import KettuKit

@Suite("ExternalNavigationPlan")
struct ExternalNavigationPlanTests {
  // MARK: 冷启动与跨上下文按归属合成栈

  @Test func regularProjectSessionSynthesizesProjectParent() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s1", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "s1", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.project(hostId: "mac", path: "/repo/ios"), .session(hostId: "mac", sessionId: "s1")],
          needsBackfill: false))
  }

  @Test func unknownOrRemovedProjectFallsBackToBareSession() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s1", origin: .user, projectPath: "/repo/deleted", projectKnown: false)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "s1", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.session(hostId: "mac", sessionId: "s1")],
          needsBackfill: false))
  }

  @Test func scratchSessionSynthesizesNoProjectParent() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s1", origin: .user, scratch: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "s1", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.noProject(hostId: "mac"), .session(hostId: "mac", sessionId: "s1")],
          needsBackfill: false))
  }

  @Test func botMainSessionOpensBotChatDirectlyUnderHome() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s-bot", origin: .botMain, botId: "bot-1", botKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "s-bot", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.bot(hostId: "mac", botId: "bot-1")],
          needsBackfill: false))
  }

  @Test func crossHostBotWorkSessionSynthesizesHomeBotParent() {
    let context = ExternalSessionContext(
      hostId: "linux", sessionId: "s-work", origin: .botWork, projectPath: "/srv/api",
      botId: "bot-1", botHomeHostId: "mac", projectKnown: true, botKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "linux", sessionId: "s-work", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.bot(hostId: "mac", botId: "bot-1"), .session(hostId: "linux", sessionId: "s-work")],
          needsBackfill: false))
  }

  @Test func deletedBotWorkSessionFallsBackWithoutProject() {
    let context = ExternalSessionContext(
      hostId: "linux", sessionId: "s-work", origin: .botWork, projectPath: "/srv/api",
      botId: "bot-gone", botHomeHostId: "mac", projectKnown: true, botKnown: false)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "linux", sessionId: "s-work", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.session(hostId: "linux", sessionId: "s-work")],
          needsBackfill: false))
  }

  @Test func workflowStepSynthesizesProjectAndTaskParents() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "step-1", origin: .task, projectPath: "/repo/kettu",
      taskId: "task-9", projectKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "step-1", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [
            .project(hostId: "mac", path: "/repo/kettu"),
            .task(hostId: "mac", taskId: "task-9"),
            .session(hostId: "mac", sessionId: "step-1"),
          ],
          needsBackfill: false))
  }

  @Test func routineSessionSwitchesToRoutinesTabWithRoutineParent() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "run-s1", origin: .routine, routineId: "r-1")
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "run-s1", context: context)
    #expect(
      action
        == .replace(
          tab: .routines,
          stack: [.routine(hostId: "mac", routineId: "r-1"), .routineRun(hostId: "mac", sessionId: "run-s1")],
          needsBackfill: false))
  }

  @Test func routineHintWithoutCachedSummaryOpensRoutinesTabAndRequestsBackfill() {
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "run-s2",
      context: nil, hintRoutine: true)
    #expect(
      action
        == .replace(
          tab: .routines,
          stack: [.routineRun(hostId: "mac", sessionId: "run-s2")],
          needsBackfill: true))
  }

  @Test func coldLaunchMissingSummaryOpensBareSessionAndRequestsBackfill() {
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .artifacts,
      currentStacks: [.artifacts: [.other]],
      hostId: "mac", sessionId: "brand-new", context: nil)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.session(hostId: "mac", sessionId: "brand-new")],
          needsBackfill: true))
  }

  // MARK: 热启动保栈与原地保活

  @Test func tappingNotificationForCurrentlyVisibleSessionKeepsStackUntouched() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s1", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [.sessions: [.other, .session(hostId: "mac", sessionId: "s1")]],
      hostId: "mac", sessionId: "s1", context: context)
    #expect(action == .keepCurrent)
  }

  @Test func tappingNotificationForVisibleBotMainKeepsCurrent() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s-bot", origin: .botMain, botId: "bot-1", botKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [.sessions: [.bot(hostId: "mac", botId: "bot-1")]],
      hostId: "mac", sessionId: "s-bot", context: context)
    #expect(action == .keepCurrent)
  }

  @Test func tappingSiblingSessionInSameProjectPreservesExistingProjectStack() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s2", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [
        .sessions: [.other, .project(hostId: "mac", path: "/repo/ios"), .session(hostId: "mac", sessionId: "s1")]
      ],
      hostId: "mac", sessionId: "s2", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [.other, .project(hostId: "mac", path: "/repo/ios"), .session(hostId: "mac", sessionId: "s2")],
          needsBackfill: false))
  }

  @Test func tappingSubSessionWhileViewingParentPreservesParentInStack() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "child-1", origin: .user, projectPath: "/repo/ios",
      parentId: "parent-1", projectKnown: true)
    let action = ExternalNavigationPlanner.planSession(
      currentTab: .sessions,
      currentStacks: [
        .sessions: [.project(hostId: "mac", path: "/repo/ios"), .session(hostId: "mac", sessionId: "parent-1")]
      ],
      hostId: "mac", sessionId: "child-1", context: context)
    #expect(
      action
        == .replace(
          tab: .sessions,
          stack: [
            .project(hostId: "mac", path: "/repo/ios"),
            .session(hostId: "mac", sessionId: "parent-1"),
            .session(hostId: "mac", sessionId: "child-1"),
          ],
          needsBackfill: false))
  }

  // MARK: Workflow Task 外部入口

  @Test func taskDeepLinkSynthesizesProjectAndKeepsCurrentWhenAlreadyOpen() {
    let synthesized = ExternalNavigationPlanner.planTask(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", taskId: "t1",
      projectPath: "/repo/ios", projectKnown: true)
    #expect(
      synthesized
        == .replace(
          tab: .sessions,
          stack: [.project(hostId: "mac", path: "/repo/ios"), .task(hostId: "mac", taskId: "t1")],
          needsBackfill: false))

    let kept = ExternalNavigationPlanner.planTask(
      currentTab: .sessions,
      currentStacks: [.sessions: [.other, .task(hostId: "mac", taskId: "t1")]],
      hostId: "mac", taskId: "t1", projectPath: "/repo/ios", projectKnown: true)
    #expect(kept == .keepCurrent)
  }

  // MARK: 冷启动异步补栈

  @Test func backfillInsertsProjectParentBeforeBareSession() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "s-new", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    let filled = ExternalNavigationPlanner.backfillSession(
      tab: .sessions,
      currentStack: [.session(hostId: "mac", sessionId: "s-new")],
      context: context)
    #expect(filled == [.project(hostId: "mac", path: "/repo/ios"), .session(hostId: "mac", sessionId: "s-new")])
  }

  @Test func backfillInsertsRoutineParentInRoutinesTab() {
    let context = ExternalSessionContext(
      hostId: "mac", sessionId: "run-s2", origin: .routine, routineId: "r-9")
    let filled = ExternalNavigationPlanner.backfillSession(
      tab: .routines,
      currentStack: [.routineRun(hostId: "mac", sessionId: "run-s2")],
      context: context)
    #expect(filled == [.routine(hostId: "mac", routineId: "r-9"), .routineRun(hostId: "mac", sessionId: "run-s2")])
  }

  @Test func backfillSkipsWhenUserAlreadyNavigatedOrRequiresCrossTabJump() {
    let projectContext = ExternalSessionContext(
      hostId: "mac", sessionId: "s-new", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    // 用户已经点进更深页面，不再改动栈。
    #expect(
      ExternalNavigationPlanner.backfillSession(
        tab: .sessions,
        currentStack: [.session(hostId: "mac", sessionId: "s-new"), .other],
        context: projectContext) == nil)

    // 当初在 Sessions 打开裸会话，后来发现是 Routine，不跨 Tab 闪跳打断阅读。
    let routineContext = ExternalSessionContext(
      hostId: "mac", sessionId: "s-new", origin: .routine, routineId: "r-1")
    #expect(
      ExternalNavigationPlanner.backfillSession(
        tab: .sessions,
        currentStack: [.session(hostId: "mac", sessionId: "s-new")],
        context: routineContext) == nil)
  }

  // MARK: Tab 筛选与项目外角标计数

  @Test func hostScopedTabPushOnlyWhenFilteredToDifferentHost() {
    #expect(!ExternalNavigationPlanner.needsHostScopedPush(targetHostId: "mac", currentHostFilter: nil))
    #expect(!ExternalNavigationPlanner.needsHostScopedPush(targetHostId: "mac", currentHostFilter: "mac"))
    #expect(ExternalNavigationPlanner.needsHostScopedPush(targetHostId: "mac", currentHostFilter: "linux"))
    #expect(!ExternalNavigationPlanner.needsHostScopedPush(targetHostId: nil, currentHostFilter: "linux"))
  }

  @Test func waitingPermissionCountElsewhereClampsAtZero() {
    #expect(ExternalNavigationPlanner.waitingPermissionCountElsewhere(totalCount: 3, excludedCount: 1) == 2)
    #expect(ExternalNavigationPlanner.waitingPermissionCountElsewhere(totalCount: 1, excludedCount: 1) == 0)
    #expect(ExternalNavigationPlanner.waitingPermissionCountElsewhere(totalCount: 0, excludedCount: 2) == 0)
    #expect(ExternalNavigationPlanner.waitingPermissionCountElsewhere(totalCount: 2, excludedCount: -1) == 2)
  }

  // MARK: 展开树模式外部导航栈与自动展开判定

  @Test func treeModeRegularProjectAndScratchSessionsLandDirectlyUnderHome() {
    let projectContext = ExternalSessionContext(
      hostId: "mac", sessionId: "s1", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    let projectAction = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "s1",
      context: projectContext, projectStyle: .tree)
    #expect(
      projectAction
        == .replace(
          tab: .sessions,
          stack: [.session(hostId: "mac", sessionId: "s1")],
          needsBackfill: false))
    #expect(
      ExternalNavigationPlanner.projectFoldKeyToExpand(context: projectContext, projectStyle: .tree)
        == "project:mac//repo/ios")
    #expect(ExternalNavigationPlanner.projectFoldKeyToExpand(context: projectContext, projectStyle: .drilldown) == nil)

    let scratchContext = ExternalSessionContext(
      hostId: "mac", sessionId: "s2", origin: .user, scratch: true)
    let scratchAction = ExternalNavigationPlanner.planSession(
      currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "s2",
      context: scratchContext, projectStyle: .tree)
    #expect(
      scratchAction
        == .replace(
          tab: .sessions,
          stack: [.session(hostId: "mac", sessionId: "s2")],
          needsBackfill: false))
    #expect(
      ExternalNavigationPlanner.projectFoldKeyToExpand(context: scratchContext, projectStyle: .tree)
        == "project:mac/:none")
  }

  @Test func treeModeKeepsBotWorkflowAndRoutineStacksUnchanged() {
    let botWork = ExternalSessionContext(
      hostId: "linux", sessionId: "bw-1", origin: .botWork, projectPath: "/srv/api",
      botId: "bot-1", botHomeHostId: "mac", projectKnown: true, botKnown: true)
    #expect(
      ExternalNavigationPlanner.planSession(
        currentTab: .sessions, currentStacks: [:], hostId: "linux", sessionId: "bw-1",
        context: botWork, projectStyle: .tree)
        == .replace(
          tab: .sessions,
          stack: [.bot(hostId: "mac", botId: "bot-1"), .session(hostId: "linux", sessionId: "bw-1")],
          needsBackfill: false))
    #expect(ExternalNavigationPlanner.projectFoldKeyToExpand(context: botWork, projectStyle: .tree) == nil)

    let taskStep = ExternalSessionContext(
      hostId: "mac", sessionId: "step-1", origin: .task, projectPath: "/repo/kettu",
      taskId: "task-9", projectKnown: true)
    #expect(
      ExternalNavigationPlanner.planSession(
        currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "step-1",
        context: taskStep, projectStyle: .tree)
        == .replace(
          tab: .sessions,
          stack: [
            .project(hostId: "mac", path: "/repo/kettu"),
            .task(hostId: "mac", taskId: "task-9"),
            .session(hostId: "mac", sessionId: "step-1"),
          ],
          needsBackfill: false))
    #expect(ExternalNavigationPlanner.projectFoldKeyToExpand(context: taskStep, projectStyle: .tree) == nil)

    let routine = ExternalSessionContext(
      hostId: "mac", sessionId: "run-1", origin: .routine, routineId: "r-1")
    #expect(
      ExternalNavigationPlanner.planSession(
        currentTab: .sessions, currentStacks: [:], hostId: "mac", sessionId: "run-1",
        context: routine, projectStyle: .tree)
        == .replace(
          tab: .routines,
          stack: [.routine(hostId: "mac", routineId: "r-1"), .routineRun(hostId: "mac", sessionId: "run-1")],
          needsBackfill: false))
    #expect(ExternalNavigationPlanner.projectFoldKeyToExpand(context: routine, projectStyle: .tree) == nil)
  }

  @Test func treeModeBackfillSkipsProjectParentForRegularSessions() {
    let regular = ExternalSessionContext(
      hostId: "mac", sessionId: "s-new", origin: .user, projectPath: "/repo/ios", projectKnown: true)
    #expect(
      ExternalNavigationPlanner.backfillSession(
        tab: .sessions,
        currentStack: [.session(hostId: "mac", sessionId: "s-new")],
        context: regular,
        projectStyle: .tree) == nil)
    #expect(
      ExternalNavigationPlanner.backfillSession(
        tab: .sessions,
        currentStack: [.session(hostId: "mac", sessionId: "s-new")],
        context: regular,
        projectStyle: .drilldown)
        == [.project(hostId: "mac", path: "/repo/ios"), .session(hostId: "mac", sessionId: "s-new")])
  }
}
