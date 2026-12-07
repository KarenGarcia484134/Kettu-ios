import Foundation
import KettuKit
import Testing

@Suite("ComposerTrayPlace")
struct ComposerTrayPlaceTests {
  @Test func prioritizesProjectNameOverHostNameWhileKeepingMetricsIntact() {
    // Inside the leading place block, icons stay fixed, project name beats host name.
    #expect(ComposerTrayPlaceLayout.iconPriority > ComposerTrayPlaceLayout.projectNamePriority)
    #expect(ComposerTrayPlaceLayout.projectNamePriority > ComposerTrayPlaceLayout.hostNamePriority)

    // In the outer tray row, trailing status/metrics never clip to make room for leading text,
    // and Bot managed projects still outrank the host button.
    #expect(ComposerTrayPlaceLayout.connectionBadgePriority > ComposerTrayPlaceLayout.metricsPriority)
    #expect(ComposerTrayPlaceLayout.metricsPriority > ComposerTrayPlaceLayout.botProjectsPriority)
    #expect(ComposerTrayPlaceLayout.botProjectsPriority > ComposerTrayPlaceLayout.placePriority)
    #expect(ComposerTrayPlaceLayout.placePriority > ComposerTrayPlaceLayout.spacerPriority)
  }

  @Test func formatsAccessibilityLabelFromHostAndProjectNames() {
    #expect(
      ComposerTrayPlaceLayout.accessibilityLabel(hostName: "MacBook Pro", projectName: "KettuAI")
        == "MacBook Pro, KettuAI"
    )
    #expect(
      ComposerTrayPlaceLayout.accessibilityLabel(hostName: "  Studio  ", projectName: "  ios  ")
        == "Studio, ios"
    )
    #expect(
      ComposerTrayPlaceLayout.accessibilityLabel(hostName: "Mac mini", projectName: nil)
        == "Mac mini"
    )
    #expect(
      ComposerTrayPlaceLayout.accessibilityLabel(hostName: "Mac mini", projectName: "   ")
        == "Mac mini"
    )
    #expect(
      ComposerTrayPlaceLayout.accessibilityLabel(hostName: "", projectName: "KettuAI")
        == "KettuAI"
    )
    #expect(
      ComposerTrayPlaceLayout.accessibilityLabel(hostName: " ", projectName: "")
        == ""
    )
  }

  @Test func foldsTrayOnlyWhenDockedKeyboardIsVisible() {
    // 焦点仍停留在输入框但系统软键盘已被 Face ID 等弹窗收起时，不得折叠底部主机与项目栏。
    #expect(!ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: false, focused: true))
    #expect(!ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: false, focused: false))
    #expect(ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: true, focused: true))
    #expect(ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: true, focused: false))
    // 未挂载键盘观察器时回退到焦点态。
    #expect(ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: nil, focused: true))
    #expect(!ComposerTrayPlaceLayout.shouldFoldTray(keyboardVisible: nil, focused: false))
  }

  @Test func normalizesPosixWindowsAndUncPaths() {
    #expect(SessionLocationInfo.normalizePath("  /Users/dev/KettuAI///  ") == "/Users/dev/KettuAI")
    #expect(SessionLocationInfo.normalizePath("///") == "/")
    #expect(SessionLocationInfo.normalizePath("C:\\Users\\dev\\KettuAI\\") == "C:\\Users\\dev\\KettuAI")
    #expect(SessionLocationInfo.normalizePath("C:\\\\\\") == "C:\\")
    #expect(SessionLocationInfo.normalizePath("D:///") == "D:/")
    #expect(SessionLocationInfo.normalizePath("\\\\server\\share\\repo\\") == "\\\\server\\share\\repo")
    #expect(SessionLocationInfo.normalizePath("\\\\") == "\\\\")
    #expect(SessionLocationInfo.normalizePath("\\") == "\\")
    #expect(SessionLocationInfo.normalizePath("   ") == "")
  }

  @Test func resolvesFullWorkspaceDetailsAndDeduplicatesIdenticalFolderPath() {
    let regular = SessionLocationInfo.resolve(
      hostName: "Amigoer's MacBook Pro",
      projectName: "Kettu iOS",
      projectPath: "/Users/amigoer/DevProjects/KettuAI/ios/",
      folderPath: "/Users/amigoer/DevProjects/KettuAI/ios",
      branch: "dev"
    )
    #expect(regular.hostName == "Amigoer's MacBook Pro")
    #expect(regular.projectName == "Kettu iOS")
    #expect(regular.projectPath == "/Users/amigoer/DevProjects/KettuAI/ios")
    #expect(regular.worktreePath == nil)
    #expect(regular.branch == "dev")
    #expect(regular.hasAnyDetail)
    #expect(regular.showsProjectDetail)
    #expect(regular.showsSeparatePath)
  }

  @Test func keepsWorktreePathSeparateWhenSessionRunsInWorktree() {
    let worktree = SessionLocationInfo.resolve(
      hostName: "Build Mac",
      projectName: nil,
      projectPath: "/Users/dev/KettuAI/ios",
      folderPath: "/Users/dev/KettuAI/ios-worktrees/fix-48/",
      branch: "fix/48-composer-footer-project-name"
    )
    #expect(worktree.projectName == "ios")
    #expect(worktree.projectPath == "/Users/dev/KettuAI/ios")
    #expect(worktree.worktreePath == "/Users/dev/KettuAI/ios-worktrees/fix-48")
    #expect(worktree.branch == "fix/48-composer-footer-project-name")
    #expect(worktree.showsSeparatePath)
  }

  @Test func derivesWindowsBasenameAndAvoidsRedundantRootPathLine() {
    let windows = SessionLocationInfo.resolve(
      hostName: "Workstation",
      projectName: nil,
      projectPath: "C:\\Projects\\kettu-app\\",
      folderPath: nil,
      branch: nil
    )
    #expect(windows.projectName == "kettu-app")
    #expect(windows.projectPath == "C:\\Projects\\kettu-app")
    #expect(windows.showsSeparatePath)

    let root = SessionLocationInfo.resolve(
      hostName: "Linux Box",
      projectName: "/",
      projectPath: "///",
      folderPath: nil,
      branch: "  "
    )
    #expect(root.projectName == "/")
    #expect(root.projectPath == "/")
    #expect(!root.showsSeparatePath)
    #expect(root.branch == nil)
  }

  @Test func reportsEmptyLocationWhenAllFieldsAreBlank() {
    let empty = SessionLocationInfo.resolve(
      hostName: "  ",
      projectName: "",
      projectPath: " ",
      folderPath: nil,
      branch: nil
    )
    #expect(!empty.hasAnyDetail)
    #expect(!empty.showsProjectDetail)
    #expect(!empty.showsSeparatePath)
  }

  private func makePlanWindow(
    window: String = "five_hour",
    used: Double,
    resetsIn: Double,
    state: String = "ok",
    now: Double = 1_000_000_000.0
  ) throws -> CardWindow {
    let payload: [String: Any] = [
      "window": window,
      "label": window,
      "usedPercent": used,
      "resetsAt": now + resetsIn,
      "state": state,
      "observedAt": now,
    ]
    let data = try JSONSerialization.data(withJSONObject: payload)
    let limit = try JSONDecoder().decode(PlanLimit.self, from: data)
    return try #require([limit].cardWindows(now: now).first)
  }

  @Test func composerLimitGaugeFollowsUsedAndLeftDisplayModes() throws {
    let hour = 3_600_000.0

    // 常规 72% 已用窗口：used 与 left 模式下的百分比与圆环填充互补，告警级别保持不变。
    let active = try makePlanWindow(used: 72.4, resetsIn: 2 * hour)
    let activeUsed = ComposerLimitGaugePresentation(window: active, mode: .used)
    let activeLeft = ComposerLimitGaugePresentation(window: active, mode: .left)
    #expect(activeUsed.mode == .used)
    #expect(activeUsed.shownPercent == 72)
    #expect(activeUsed.formattedPercent == "72%")
    #expect(activeUsed.ringShare == 0.72)
    #expect(!activeUsed.showRemaining)
    #expect(activeUsed.level == .warn)

    #expect(activeLeft.mode == .left)
    #expect(activeLeft.shownPercent == 28)
    #expect(activeLeft.formattedPercent == "28%")
    #expect(activeLeft.ringShare == 0.28)
    #expect(activeLeft.showRemaining)
    #expect(activeLeft.level == .warn)

    // 90%+ 高用量窗口：used 显示 93%，left 显示 7%，且均维持 bad 级别。
    let warning = try makePlanWindow(used: 93, resetsIn: hour)
    let warningUsed = ComposerLimitGaugePresentation(window: warning, mode: .used)
    let warningLeft = ComposerLimitGaugePresentation(window: warning, mode: .left)
    #expect(warningUsed.shownPercent == 93)
    #expect(warningUsed.formattedPercent == "93%")
    #expect(warningUsed.level == .bad)
    #expect(warningLeft.shownPercent == 7)
    #expect(warningLeft.formattedPercent == "7%")
    #expect(warningLeft.ringShare == 0.07)
    #expect(warningLeft.showRemaining)
    #expect(warningLeft.level == .bad)

    // 已用完窗口（即使原始 usedPercent 未达 100）：used 固定 100%，left 固定 0%。
    let reached = try makePlanWindow(used: 96, resetsIn: hour, state: "reached")
    let reachedUsed = ComposerLimitGaugePresentation(window: reached, mode: .used)
    let reachedLeft = ComposerLimitGaugePresentation(window: reached, mode: .left)
    #expect(reachedUsed.shownPercent == 100)
    #expect(reachedUsed.formattedPercent == "100%")
    #expect(reachedUsed.ringShare == 1)
    #expect(reachedUsed.level == .bad)
    #expect(reachedLeft.shownPercent == 0)
    #expect(reachedLeft.formattedPercent == "0%")
    #expect(reachedLeft.ringShare == 0)
    #expect(reachedLeft.showRemaining)
    #expect(reachedLeft.level == .bad)

    // 已过重置时间的窗口：归零后 used 显示 0%，left 显示 100%。
    let stale = try makePlanWindow(used: 95, resetsIn: -hour)
    let staleUsed = ComposerLimitGaugePresentation(window: stale, mode: .used)
    let staleLeft = ComposerLimitGaugePresentation(window: stale, mode: .left)
    #expect(staleUsed.shownPercent == 0)
    #expect(staleUsed.formattedPercent == "0%")
    #expect(staleUsed.ringShare == 0)
    #expect(staleUsed.level == .ok)
    #expect(staleLeft.shownPercent == 100)
    #expect(staleLeft.formattedPercent == "100%")
    #expect(staleLeft.ringShare == 1)
    #expect(staleLeft.showRemaining)
    #expect(staleLeft.level == .ok)
  }

  @Test func extractsLastPathComponentAcrossPosixAndWindowsPaths() {
    #expect(SessionLocationInfo.lastPathComponent("C:\\Users\\feng\\AppData\\Roaming\\Kettu\\scratch-1") == "scratch-1")
    #expect(SessionLocationInfo.lastPathComponent("C:\\Projects\\kettu-app\\") == "kettu-app")
    #expect(SessionLocationInfo.lastPathComponent("D:/Work/MyRepo/") == "MyRepo")
    #expect(SessionLocationInfo.lastPathComponent("C:\\") == "C:\\")
    #expect(SessionLocationInfo.lastPathComponent("/Users/dev/KettuAI///") == "KettuAI")
    #expect(SessionLocationInfo.lastPathComponent("   ") == "")
  }

  @Test func allocatesPlaceWidthsWithoutStarvingHostName() {
    // 宽度充足时，主机名与项目名均保留完整自然宽度。
    let roomy = ComposerTrayPlaceLayout.allocatePlaceWidths(
      availableWidth: 260,
      spacing: 10,
      hostNaturalWidth: 90,
      projectNaturalWidth: 110
    )
    #expect(roomy.host == 90)
    #expect(roomy.project == 110)

    // 轻度拥挤时，优先压缩主机名，让项目名保持完整。
    let moderate = ComposerTrayPlaceLayout.allocatePlaceWidths(
      availableWidth: 210,
      spacing: 10,
      hostNaturalWidth: 110,
      projectNaturalWidth: 115
    )
    #expect(moderate.project == 115)
    #expect(moderate.host == 85)

    // 项目名极长时，仍为主机名保底合理宽度（默认 38% 预算），不压成残字。
    let tight = ComposerTrayPlaceLayout.allocatePlaceWidths(
      availableWidth: 210,
      spacing: 10,
      hostNaturalWidth: 120,
      projectNaturalWidth: 320
    )
    #expect(tight.host == 76)
    #expect(tight.project == 124)
  }
}
