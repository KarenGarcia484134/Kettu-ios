import UIKit

/// 管理 iPhone 端的动态屏幕方向权限：App 其余页面锁定竖屏，仅在允许横屏的查看器内解锁横屏，
/// 并支持在系统开启竖排方向锁定时由用户手动触发横竖屏切换。
@MainActor
enum OrientationLock {
  /// 当前声明允许横屏的视图令牌集合，避免页面切换时的竞态覆盖。
  private static var landscapeTokens: Set<UUID> = []

  /// 当前 iPhone 允许的界面方向掩码。
  static var allowed: UIInterfaceOrientationMask {
    landscapeTokens.isEmpty ? .portrait : .allButUpsideDown
  }

  /// 当前主窗口是否处于横屏状态。
  static var isLandscape: Bool {
    activeScene?.effectiveGeometry.interfaceOrientation.isLandscape ?? false
  }

  /// 允许指定视图使用横屏方向。
  static func allowLandscape(_ token: UUID) {
    let wasEmpty = landscapeTokens.isEmpty
    landscapeTokens.insert(token)
    if wasEmpty { notifyOrientationUpdate() }
  }

  /// 撤销指定视图的横屏权限；若已无任何页面需要横屏，则自动恢复竖屏。
  static func disallowLandscape(_ token: UUID) {
    landscapeTokens.remove(token)
    guard landscapeTokens.isEmpty else { return }
    notifyOrientationUpdate()
    if UIDevice.current.userInterfaceIdiom == .phone, isLandscape {
      request(.portrait)
    }
  }

  /// 手动在横屏与竖屏之间切换（仅在 iPhone 且已解锁横屏时生效）。
  static func toggleOrientation() {
    guard UIDevice.current.userInterfaceIdiom == .phone, !landscapeTokens.isEmpty else { return }
    request(isLandscape ? .portrait : .landscapeRight)
  }

  private static var activeScene: UIWindowScene? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .first { $0.activationState == .foregroundActive }
      ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
  }

  private static func notifyOrientationUpdate() {
    guard let scene = activeScene else { return }
    for window in scene.windows {
      window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
    }
  }

  private static func request(_ mask: UIInterfaceOrientationMask) {
    guard let scene = activeScene else { return }
    scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
  }
}
