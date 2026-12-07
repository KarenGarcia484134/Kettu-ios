import KettuKit
import Testing

@Suite("KeyboardInsetState")
struct KeyboardInsetStateTests {
  // MARK: Geometry Calculations

  @Test func computesPortraitFullScreenOverlapMinusHomeIndicator() {
    let container = KeyboardRect(x: 0, y: 0, width: 393, height: 852)
    let keyboard = KeyboardRect(x: 0, y: 516, width: 393, height: 336)

    let inset = KeyboardInsetState.additionalBottomInset(
      keyboardFrame: keyboard,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34
    )
    #expect(inset == 302)
  }

  @Test func computesOverlapOnDevicesWithoutBottomSafeArea() {
    let container = KeyboardRect(x: 0, y: 0, width: 375, height: 667)
    let keyboard = KeyboardRect(x: 0, y: 407, width: 375, height: 260)

    let inset = KeyboardInsetState.additionalBottomInset(
      keyboardFrame: keyboard,
      containerFrame: container,
      windowHeight: 667,
      windowBottomSafeArea: 0
    )
    #expect(inset == 260)
  }

  @Test func computesHardwareKeyboardShortcutBarInset() {
    let container = KeyboardRect(x: 0, y: 0, width: 393, height: 852)
    let shortcutBar = KeyboardRect(x: 0, y: 797, width: 393, height: 55)

    let inset = KeyboardInsetState.additionalBottomInset(
      keyboardFrame: shortcutBar,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34
    )
    #expect(inset == 21)
  }

  @Test func returnsZeroWhenKeyboardIsOffScreenOrEmpty() {
    let container = KeyboardRect(x: 0, y: 0, width: 393, height: 852)

    let dismissed = KeyboardRect(x: 0, y: 852, width: 393, height: 336)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: dismissed,
        containerFrame: container,
        windowHeight: 852,
        windowBottomSafeArea: 34
      ) == 0
    )

    let empty = KeyboardRect(x: 0, y: 516, width: 393, height: 0)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: empty,
        containerFrame: container,
        windowHeight: 852,
        windowBottomSafeArea: 34
      ) == 0
    )

    let nonFinite = KeyboardRect(x: 0, y: .nan, width: 393, height: 336)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: nonFinite,
        containerFrame: container,
        windowHeight: 852,
        windowBottomSafeArea: 34
      ) == 0
    )
  }

  @Test func ignoresFloatingAndSplitWindowKeyboards() {
    let container = KeyboardRect(x: 0, y: 0, width: 500, height: 1024)

    // Floating iPad keyboard hovering far above the bottom edge.
    let floating = KeyboardRect(x: 80, y: 420, width: 320, height: 260)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: floating,
        containerFrame: container,
        windowHeight: 1024,
        windowBottomSafeArea: 20
      ) == 0
    )

    // Docked keyboard in a separate horizontal split window.
    let otherSplit = KeyboardRect(x: 520, y: 704, width: 500, height: 320)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: otherSplit,
        containerFrame: container,
        windowHeight: 1024,
        windowBottomSafeArea: 20
      ) == 0
    )
  }

  @Test func accountsForCenteredSheetWithoutDoubleSubtractingWindowSafeArea() {
    // Centered iPad form sheet that does not touch the bottom hardware safe area.
    let sheet = KeyboardRect(x: 150, y: 120, width: 540, height: 760)
    let keyboard = KeyboardRect(x: 0, y: 704, width: 1024, height: 320)

    #expect(
      KeyboardInsetState.effectiveBottomSafeArea(
        containerFrame: sheet,
        windowHeight: 1024,
        windowBottomSafeArea: 20
      ) == 0
    )
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: keyboard,
        containerFrame: sheet,
        windowHeight: 1024,
        windowBottomSafeArea: 20
      ) == 176
    )

    // If UIKit shifted the sheet completely above the keyboard, additional inset is 0.
    let shiftedSheet = KeyboardRect(x: 150, y: 40, width: 540, height: 660)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        keyboardFrame: keyboard,
        containerFrame: shiftedSheet,
        windowHeight: 1024,
        windowBottomSafeArea: 20
      ) == 0
    )
  }

  @Test func convertsGuideOverlapHeightToAdditionalInset() {
    let container = KeyboardRect(x: 0, y: 0, width: 393, height: 852)

    let lifted = KeyboardInsetState.additionalBottomInset(
      guideOverlapHeight: 336,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34
    )
    #expect(lifted == 302)

    // Guide heights at or below the hardware safe area yield zero additional inset.
    let atSafeArea = KeyboardInsetState.additionalBottomInset(
      guideOverlapHeight: 34,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34
    )
    #expect(atSafeArea == 0)
  }

  // MARK: Show, Hide, and Animation Lock

  @Test func standardShowAndHideLifecycleIgnoresStaleGuideDuringHideAnimation() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)

    let showAnim = KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7)
    let shown = state.keyboardWillChange(inset: 302, animation: showAnim, isLocal: true, now: 10.0)
    #expect(shown.changed)
    #expect(shown.bottomInset == 302)
    #expect(shown.isVisible)
    #expect(shown.animation == showAnim)

    // Stale zero guide read mid-show animation must not cancel the animated lift.
    let midShowGuide = state.guideDidUpdate(inset: 0, hasTextInputFirstResponder: true, now: 10.05)
    #expect(!midShowGuide.changed)
    #expect(state.bottomInset == 302)

    _ = state.keyboardDidChange(inset: 302, isLocal: true)
    #expect(state.notificationLockUntil == nil)

    // Hide starts with keyboard animation; stale 302pt guide readings during dismissal are ignored.
    let hideAnim = KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7)
    let hiding = state.keyboardWillHide(animation: hideAnim, now: 20.0)
    #expect(hiding.changed)
    #expect(hiding.bottomInset == 0)
    #expect(!hiding.isVisible)
    #expect(hiding.animation == hideAnim)

    let staleGuideDuringHide = state.guideDidUpdate(inset: 302, hasTextInputFirstResponder: false, now: 20.05)
    #expect(!staleGuideDuringHide.changed)
    #expect(state.bottomInset == 0)
    #expect(!state.isKeyboardVisible)

    let hidden = state.keyboardDidHide()
    #expect(!hidden.changed)
    #expect(state.bottomInset == 0)
    #expect(!state.isKeyboardVisible)
  }

  // MARK: Interactive Scroll Dismissal and Ghost Guide Rejection

  @Test func tracksInteractiveDismissalAndRejectsGhostGuideAfterDismissal() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)
    _ = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 1.0
    )
    _ = state.keyboardDidChange(inset: 302, isLocal: true)

    // Interactive drag pulls the keyboard down frame by frame while the responder is still active.
    let drag1 = state.guideDidUpdate(inset: 220, hasTextInputFirstResponder: true, now: 5.0)
    #expect(drag1.changed)
    #expect(drag1.bottomInset == 220)
    #expect(drag1.animation == .immediate)

    let drag2 = state.guideDidUpdate(inset: 0, hasTextInputFirstResponder: true, now: 5.1)
    #expect(drag2.changed)
    #expect(drag2.bottomInset == 0)
    #expect(!drag2.isVisible)

    // Cancelling the interactive dismissal while responder stays active lifts smoothly again.
    let rebound = state.guideDidUpdate(inset: 120, hasTextInputFirstResponder: true, now: 5.2)
    #expect(rebound.changed)
    #expect(rebound.bottomInset == 120)
    #expect(rebound.isVisible)

    // Completing dismissal clears state and rejects any subsequent ghost guide value.
    _ = state.keyboardDidHide()
    #expect(state.bottomInset == 0)

    let ghost = state.guideDidUpdate(inset: 302, hasTextInputFirstResponder: false, now: 6.0)
    #expect(!ghost.changed)
    #expect(state.bottomInset == 0)
    #expect(!state.isKeyboardVisible)
  }

  @Test func reconcileClearsStuckInsetWhenHideNotificationWasMissed() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)
    _ = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 1.0
    )
    _ = state.keyboardDidChange(inset: 302, isLocal: true)

    // Suppose keyboardWillHide/keyboardDidHide were lost and even keyboardLayoutGuide is stuck at 302,
    // but the text field resigned first responder. Reconciliation must unconditionally reset to 0.
    let reconciled = state.reconcile(
      guideInset: 302,
      hasTextInputFirstResponder: false,
      isCoveredByModal: false,
      now: 2.0
    )
    #expect(reconciled.changed)
    #expect(reconciled.bottomInset == 0)
    #expect(!reconciled.isVisible)
    #expect(reconciled.animation == .immediate)
  }

  // MARK: Background / Foreground, Navigation Detach, and Modals

  @Test func clearsInsetOnBackgroundAndForegroundWithoutActiveResponder() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)
    _ = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 1.0
    )
    _ = state.keyboardDidChange(inset: 302, isLocal: true)

    // Entering background clears immediately.
    let bg = state.sceneStateChanged(inForeground: false, isActive: false, hasTextInputFirstResponder: true)
    #expect(bg.changed)
    #expect(bg.bottomInset == 0)

    // Foreign keyboard notifications while backgrounded are ignored.
    let foreign = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: false,
      now: 10.0
    )
    #expect(!foreign.changed)
    #expect(state.bottomInset == 0)

    // Returning to foreground without an active responder keeps inset strictly at 0.
    let fg = state.sceneStateChanged(inForeground: true, isActive: true, hasTextInputFirstResponder: false)
    #expect(!fg.changed)
    #expect(state.bottomInset == 0)

    // Returning while a local keyboard is restored in foreground-inactive still allows it.
    _ = state.sceneStateChanged(inForeground: true, isActive: false, hasTextInputFirstResponder: true)
    let restored = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 12.0
    )
    #expect(restored.changed)
    #expect(restored.bottomInset == 302)
  }

  @Test func clearsInsetOnWindowDetachAndIgnoresKeyboardOnPushedScreen() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)
    _ = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 1.0
    )

    // Pushing another view detaches the session screen from its window.
    let detached = state.windowAttachmentChanged(attached: false)
    #expect(detached.changed)
    #expect(detached.bottomInset == 0)
    #expect(!detached.isVisible)

    // Keyboard opened on the pushed screen must not pollute the detached session screen.
    let pushedShow = state.keyboardWillChange(
      inset: 320,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 3.0
    )
    #expect(!pushedShow.changed)
    #expect(state.bottomInset == 0)

    // Popping back re-attaches with zero gap.
    let reattached = state.windowAttachmentChanged(attached: true)
    #expect(!reattached.changed)
    #expect(state.bottomInset == 0)
  }

  @Test func ignoresKeyboardWhileCoveredByModalSheet() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)

    // Modal sheet opens (e.g. SideChatSheet) and lifts its own keyboard.
    _ = state.modalCoverageChanged(covered: true)
    let modalShow = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 2.0
    )
    #expect(!modalShow.changed)
    #expect(state.bottomInset == 0)

    // Even if keyboard was open before the modal presented, covering clears the underlying screen.
    _ = state.modalCoverageChanged(covered: false)
    _ = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 4.0
    )
    #expect(state.bottomInset == 302)

    let covered = state.modalCoverageChanged(covered: true)
    #expect(covered.changed)
    #expect(covered.bottomInset == 0)
  }

  @Test func reconcilePreservesActiveShowAnimationUntilLockExpires() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)
    _ = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 10.0
    )

    // While the show animation is still in progress and the text view is active, a 0pt guide
    // snapshot must not snap the inset back to 0.
    let midShow = state.reconcile(
      guideInset: 0,
      hasTextInputFirstResponder: true,
      isCoveredByModal: false,
      now: 10.1
    )
    #expect(!midShow.changed)
    #expect(state.bottomInset == 302)

    // Once the lock expires, if the guide truly shows a resized height (e.g. QuickType bar toggled),
    // reconciliation converges to the live guide height.
    let settled = state.reconcile(
      guideInset: 260,
      hasTextInputFirstResponder: true,
      isCoveredByModal: false,
      now: 10.5
    )
    #expect(settled.changed)
    #expect(settled.bottomInset == 260)
  }

  @Test func validatesGuideFrameDockingAndRejectsDetachedTransitionFrames() {
    // Compact outer display (466 x 678) with 21 pt home indicator safe area.
    let outerContainer = KeyboardRect(x: 0, y: 0, width: 466, height: 678)

    // Docked software keyboard at the bottom of the outer screen.
    let dockedGuide = KeyboardRect(x: 0, y: 418, width: 466, height: 260)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: dockedGuide,
        containerFrame: outerContainer,
        windowHeight: 678,
        windowBottomSafeArea: 21
      ) == 239
    )

    // Transient mid-transition or floating guide hovering well above the bottom edge must not push
    // the composer halfway up the screen.
    let detachedGuide = KeyboardRect(x: 0, y: 260, width: 466, height: 180)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: detachedGuide,
        containerFrame: outerContainer,
        windowHeight: 678,
        windowBottomSafeArea: 21
      ) == 0
    )

    // Horizontally disjoint guide frame yields zero inset.
    let disjointGuide = KeyboardRect(x: 480, y: 418, width: 466, height: 260)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: disjointGuide,
        containerFrame: outerContainer,
        windowHeight: 678,
        windowBottomSafeArea: 21
      ) == 0
    )

    // Partial-height sheet whose docked guide aligns to the sheet's own bottom edge still lifts.
    let sheet = KeyboardRect(x: 150, y: 120, width: 540, height: 760)
    let sheetDockedGuide = KeyboardRect(x: 0, y: 584, width: 540, height: 176)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: sheetDockedGuide,
        containerFrame: sheet,
        windowHeight: 1024,
        windowBottomSafeArea: 20
      ) == 176
    )

    // Interactive scroll dismissal moving the docked keyboard partway below the container edge
    // keeps tracking the remaining overlap smoothly.
    let dismissingGuide = KeyboardRect(x: 0, y: 518, width: 466, height: 260)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: dismissingGuide,
        containerFrame: outerContainer,
        windowHeight: 678,
        windowBottomSafeArea: 21
      ) == 139
    )

    // Fully dismissed off-screen guide and non-finite coordinates yield zero inset.
    let offScreenGuide = KeyboardRect(x: 0, y: 678, width: 466, height: 260)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: offScreenGuide,
        containerFrame: outerContainer,
        windowHeight: 678,
        windowBottomSafeArea: 21
      ) == 0
    )
    let invalidGuide = KeyboardRect(x: .nan, y: 418, width: 466, height: 260)
    #expect(
      KeyboardInsetState.additionalBottomInset(
        guideFrame: invalidGuide,
        containerFrame: outerContainer,
        windowHeight: 678,
        windowBottomSafeArea: 21
      ) == 0
    )
  }

  @Test func reconcileLiftsAfterModalDismissEvenDuringStaleHideLock() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)

    // 模拟相册/文件选择器弹出前触发键盘隐藏动画，进入 hide 动画锁定期
    _ = state.keyboardWillHide(
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      now: 10.0
    )
    #expect(state.bottomInset == 0)
    #expect(!state.isKeyboardVisible)

    // 选择器关闭后底层输入框立刻恢复聚焦且 guide 已上报真实键盘高度，即使仍在旧 hide 锁期内也必须立即抬起
    let lifted = state.reconcile(
      guideInset: 302,
      hasTextInputFirstResponder: true,
      isCoveredByModal: false,
      now: 10.08
    )
    #expect(lifted.changed)
    #expect(lifted.bottomInset == 302)
    #expect(lifted.isVisible)

    // 若此时并无活跃文本焦点，则仍严格保持 0，防止残留空白
    _ = state.keyboardWillHide(
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      now: 20.0
    )
    let keptHidden = state.reconcile(
      guideInset: 302,
      hasTextInputFirstResponder: false,
      isCoveredByModal: false,
      now: 20.08
    )
    #expect(!keptHidden.changed)
    #expect(state.bottomInset == 0)
    #expect(!state.isKeyboardVisible)
  }

  @Test func reconcileRecoversInsetWhenModalCoverageDroppedShowNotification() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)

    // 模态选择器遮挡期间到达的键盘通知会被安全归零
    _ = state.modalCoverageChanged(covered: true)
    let dropped = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: true,
      now: 30.0
    )
    #expect(!dropped.changed)
    #expect(state.bottomInset == 0)

    // 模态完全退场后执行兜底对账，必须恢复真实键盘垫高
    let recovered = state.reconcile(
      guideInset: 302,
      hasTextInputFirstResponder: true,
      isCoveredByModal: false,
      now: 30.2
    )
    #expect(recovered.changed)
    #expect(recovered.bottomInset == 302)
    #expect(recovered.isVisible)
  }

  @Test func phoneToleratesMinorThirdPartyBottomOffsetWhileRejectingDetachedFrames() {
    let container = KeyboardRect(x: 0, y: 0, width: 393, height: 852)
    // 模拟 iPhone 上第三方输入法或缩放偏差导致键盘底边略高于窗口底边 24pt
    let slightlyOffsetKeyboard = KeyboardRect(x: 0, y: 492, width: 393, height: 336)

    // iPhone 模式（不支持浮动键盘）必须正常抬起，避免输入框被埋在输入法下方
    let phoneInset = KeyboardInsetState.additionalBottomInset(
      keyboardFrame: slightlyOffsetKeyboard,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34,
      allowsFloatingKeyboard: false
    )
    #expect(phoneInset == 326)

    // iPad 模式仍将其视为浮动键盘归零
    let ipadInset = KeyboardInsetState.additionalBottomInset(
      keyboardFrame: slightlyOffsetKeyboard,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34,
      allowsFloatingKeyboard: true
    )
    #expect(ipadInset == 0)

    // iPhone 上半空悬浮的异常过渡 guide 依然会被拒绝
    let detachedMidScreenGuide = KeyboardRect(x: 0, y: 260, width: 393, height: 180)
    let rejected = KeyboardInsetState.additionalBottomInset(
      guideFrame: detachedMidScreenGuide,
      containerFrame: container,
      windowHeight: 852,
      windowBottomSafeArea: 34,
      allowsFloatingKeyboard: false
    )
    #expect(rejected == 0)
  }

  @Test func guideUpdateWithActiveResponderBreaksStaleHideLock() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)

    // 模拟输入法切换内部面板或模态过渡触发的瞬态 hide 动画锁
    _ = state.keyboardWillHide(
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      now: 40.0
    )
    #expect(state.isNotificationLocked(at: 40.05))

    // 无活跃焦点时仍严格拦截残留 guide，防止收起留白
    let staleWithoutResponder = state.guideDidUpdate(
      inset: 302,
      hasTextInputFirstResponder: false,
      now: 40.05
    )
    #expect(!staleWithoutResponder.changed)
    #expect(state.bottomInset == 0)

    // 若输入框明确处于编辑态且实时 guide 非零，必须立刻打破旧隐藏锁抬起输入栏
    let liftedWithResponder = state.guideDidUpdate(
      inset: 302,
      hasTextInputFirstResponder: true,
      now: 40.06
    )
    #expect(liftedWithResponder.changed)
    #expect(liftedWithResponder.bottomInset == 302)
    #expect(liftedWithResponder.isVisible)
  }

  @Test func activeResponderAcceptsForeignKeyboardDuringInactiveTransition() {
    var state = KeyboardInsetState()
    state.windowAttachmentChanged(attached: true)
    _ = state.sceneStateChanged(inForeground: true, isActive: false, hasTextInputFirstResponder: true)

    // 无活跃焦点时，非激活态仍拒绝外部键盘
    let ignored = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: false,
      now: 50.0,
      hasTextInputFirstResponder: false
    )
    #expect(!ignored.changed)
    #expect(state.bottomInset == 0)

    // 窗口内有活跃文本焦点时（如跨进程选择器刚关闭或第三方输入法切换），必须正常抬起
    let lifted = state.keyboardWillChange(
      inset: 302,
      animation: KeyboardInsetAnimation(duration: 0.25, curveRawValue: 7),
      isLocal: false,
      now: 50.1,
      hasTextInputFirstResponder: true
    )
    #expect(lifted.changed)
    #expect(lifted.bottomInset == 302)
    #expect(lifted.isVisible)
  }

  @Test func computesClosedBottomBarSinkAndKeyboardSpacerCompensation() {
    // 带 Home 指示条的全面屏 iPhone（34pt 安全区）：收起态温和下沉 16pt，叠加 2pt 托盘底距后距屏底 20pt。
    #expect(KeyboardInsetState.closedBottomBarSink(effectiveBottomSafeArea: 34) == 16)
    // 横屏 iPhone（21pt）与 iPad 贴底页（20pt）：分别下沉 3pt 与 2pt。
    #expect(KeyboardInsetState.closedBottomBarSink(effectiveBottomSafeArea: 21) == 3)
    #expect(KeyboardInsetState.closedBottomBarSink(effectiveBottomSafeArea: 20) == 2)
    // 无 Home 指示条设备或未贴底的 iPad 居中弹窗（0pt）：绝不下沉越界。
    #expect(KeyboardInsetState.closedBottomBarSink(effectiveBottomSafeArea: 0) == 0)
    #expect(KeyboardInsetState.closedBottomBarSink(effectiveBottomSafeArea: 14) == 0)

    // 键盘收起时占位高度为 0，由外层负底部内边距自然下沉 16pt。
    #expect(
      KeyboardInsetState.effectiveSpacerHeight(keyboardInset: 0, isKeyboardVisible: false, bottomSink: 16) == 0
    )
    // 键盘弹出或拖拽过程中补回 16pt，保证净高度仍严格等于硬件安全区 + 键盘抬升量。
    #expect(
      KeyboardInsetState.effectiveSpacerHeight(keyboardInset: 302, isKeyboardVisible: true, bottomSink: 16) == 318
    )
    #expect(
      KeyboardInsetState.effectiveSpacerHeight(keyboardInset: 10, isKeyboardVisible: true, bottomSink: 16) == 26
    )
  }
}
