import Foundation
import Testing

@testable import KettuKit

#if canImport(SwiftUI) && canImport(AppKit)
  import AppKit
  import SwiftUI
#endif

private func choice(_ label: String, description: String? = nil) -> PendingQuestion.Choice {
  PendingQuestion.Choice(label: label, description: description)
}

private func pendingQuestion(
  header: String = "",
  question: String,
  multiSelect: Bool = false,
  options: [PendingQuestion.Choice] = [],
  allowsText: Bool = true,
  secret: Bool = false
) -> PendingQuestion {
  PendingQuestion(
    header: header,
    question: question,
    multiSelect: multiSelect,
    options: options,
    allowsText: allowsText,
    secret: secret
  )
}

@Suite struct QuestionCardModelTests {
  @Test func singleSelectMutuallyExcludesOptionsAndCustomText() {
    let q = pendingQuestion(
      header: "数据迁移",
      question: "历史会话数据迁移应该采用哪种策略？",
      multiSelect: false,
      options: [
        choice("增量迁移脚本 (Recommended)", description: "保留旧表结构并兼容历史记录"),
        choice("全新建表并归档旧数据"),
      ],
      allowsText: true,
      secret: false
    )
    var draft = QuestionDraftState(questions: [q])
    #expect(!draft.anyGiven)
    #expect(draft.isLast)
    #expect(!draft.canGoBack)

    // 单选选中第一项
    draft.toggle(0)
    #expect(draft.choices[0] == [0])
    #expect(draft.given(0))
    #expect(draft.answerText(0, answeredLabel: "Answered") == "增量迁移脚本")

    // 输入纯空白不应清除已选项也不应视为有效自定义输入
    draft.setText("   \n  ")
    #expect(draft.choices[0] == [0])

    // 输入有效自定义回答后清空单选项
    draft.setText("通过双写开关在后台静默迁移历史数据")
    #expect(draft.choices[0] == [])
    #expect(draft.given(0))
    #expect(draft.answers == [QuestionAnswer(question: 0, choices: [], text: "通过双写开关在后台静默迁移历史数据")])

    // 重新点选第二项后清空自定义回答
    draft.toggle(1)
    #expect(draft.choices[0] == [1])
    #expect(draft.texts[0] == nil)
    #expect(draft.answers == [QuestionAnswer(question: 0, choices: [1], text: nil)])
  }

  @Test func multiSelectSupportsMultipleChoicesWithCustomTextAndStepNavigation() {
    let q1 = pendingQuestion(
      header: "导出列",
      question: "导出报告需要包含哪些字段？",
      multiSelect: true,
      options: [
        choice("会话标题"),
        choice("创建时间"),
        choice("Token 统计"),
      ],
      allowsText: true
    )
    let q2 = pendingQuestion(
      header: "敏感口令",
      question: "请输入用于签名校验的临时口令",
      multiSelect: false,
      options: [],
      allowsText: true,
      secret: true
    )
    let q3 = pendingQuestion(
      header: "",
      question: "是否同步更新文档？",
      multiSelect: false,
      options: [choice("立即更新 (Recommended)"), choice("稍后手动处理")],
      allowsText: false
    )

    var draft = QuestionDraftState(questions: [q1, q2, q3])
    #expect(draft.current == 0)
    #expect(!draft.isLast)
    #expect(!draft.canGoBack)

    // 多选题同时勾选多项并附带自定义输入
    draft.toggle(2)
    draft.toggle(0)
    draft.setText("  附加自定义备注说明  ")
    #expect(draft.choices[0] == [0, 2])
    #expect(draft.answerText(0, answeredLabel: "Answered") == "会话标题, Token 统计, 附加自定义备注说明")

    // 取消勾选第 0 项
    draft.toggle(0)
    #expect(draft.choices[0] == [2])

    // 切到第 2 题（保密题）
    draft.go(to: 1)
    #expect(draft.current == 1)
    #expect(draft.canGoBack)
    #expect(!draft.isLast)
    draft.setText("s3cr3t-token")
    #expect(draft.answerText(1, answeredLabel: "Answered") == "Answered")

    // 越界切换自动收敛到最后一题
    draft.go(to: 99)
    #expect(draft.current == 2)
    #expect(draft.isLast)
    #expect(draft.givenCount == 2)

    // 跳过第 3 题，保留前两题答案
    draft.skip()
    #expect(!draft.given(2))
    #expect(
      draft.answers == [
        QuestionAnswer(question: 0, choices: [2], text: "附加自定义备注说明"),
        QuestionAnswer(question: 1, choices: [], text: "s3cr3t-token"),
      ])

    // 回到第 1 题检查步骤标题与去重逻辑
    draft.go(to: -5)
    #expect(draft.current == 0)
    #expect(QuestionDraftState.stepTitle(for: q1, fallback: "Question 1") == "导出列")
    #expect(QuestionDraftState.stepTitle(for: q3, fallback: "Question 3") == "Question 3")
    #expect(QuestionDraftState.headerNote(for: q1) == "导出列")
    let duplicateHeader = pendingQuestion(header: "同一段话", question: "同一段话")
    #expect(QuestionDraftState.headerNote(for: duplicateHeader) == nil)
  }

  @Test func splitsRecommendedSuffixAndIdentifiesInlineSessionQuestions() {
    let rec = QuestionDraftState.splitOptionLabel("保持流内统一卡片并自动折行 (Recommended)")
    #expect(rec.label == "保持流内统一卡片并自动折行")
    #expect(rec.recommended)

    let plain = QuestionDraftState.splitOptionLabel("普通选项（无推荐标记）")
    #expect(plain.label == "普通选项（无推荐标记）")
    #expect(!plain.recommended)

    let questionPermission = PendingPermission(
      requestId: "req-q",
      options: [],
      questions: [pendingQuestion(question: "请选择方案")],
      plan: nil,
      elicitation: nil
    )
    let commandPermission = PendingPermission(
      requestId: "req-cmd",
      options: [],
      questions: nil,
      plan: nil,
      elicitation: nil
    )
    let emptyQuestionsPermission = PendingPermission(
      requestId: "req-empty",
      options: [],
      questions: [],
      plan: nil,
      elicitation: nil
    )
    #expect(questionPermission.answeredInlineInSession)
    #expect(!commandPermission.answeredInlineInSession)
    #expect(!emptyQuestionsPermission.answeredInlineInSession)
  }

  @Test func summarizesAnsweredQuestionsMatchingDesktopHierarchySemantics() {
    let longStem =
      "在窄屏设备与超大无障碍字号下，当智能体提出多道中文选择题并附带长选项说明时，应该如何确保题干与作答控件完整呈现且已答卡片展开不横向溢出？"
    let longAnswer =
      "将待答提问的题干、多题切换条、选项列表、自定义输入框与提交按钮统一收敛到消息流内的单张可交互卡片中，展开已答卡片时采用上问下答的垂直配对结构并对超长无空格中文自然换行"

    let mixed = AnsweredQuestionSummary(questions: [
      AnsweredQuestion(question: longStem, answered: true, answer: longAnswer),
      AnsweredQuestion(question: "请输入发布密钥", answered: true, answer: nil),
      AnsweredQuestion(question: "是否同步发送通知？", answered: false, answer: nil),
    ])
    #expect(mixed.totalCount == 3)
    #expect(mixed.answeredCount == 2)
    #expect(!mixed.allSkipped)
    #expect(!mixed.isSingle)
    #expect(mixed.rows[0].answer == .text(longAnswer))
    #expect(mixed.rows[1].answer == .secret)
    #expect(mixed.rows[2].answer == .skipped)

    let single = AnsweredQuestionSummary(questions: [
      AnsweredQuestion(question: "确认继续？", answered: true, answer: "继续执行")
    ])
    #expect(single.isSingle)
    #expect(!single.allSkipped)

    let allSkipped = AnsweredQuestionSummary(questions: [
      AnsweredQuestion(question: "问题一", answered: false, answer: nil),
      AnsweredQuestion(question: "问题二", answered: false, answer: nil),
    ])
    #expect(allSkipped.allSkipped)
    #expect(allSkipped.answeredCount == 0)
  }

  @Test func adaptiveButtonPairMetricsArrangesSymmetricallyProportionallyOrStacked() {
    // 两个短按钮时对称平分
    let equal = AdaptiveButtonPairMetrics.arrange(
      availableWidth: 320, spacing: 8, secondaryIdealWidth: 72, primaryIdealWidth: 96)
    #expect(equal == .horizontal(secondaryWidth: 156, primaryWidth: 156))

    // 一短一长且总宽能放下时，按各自理想宽度分配，保证不截断长文案
    let weighted = AdaptiveButtonPairMetrics.arrange(
      availableWidth: 320, spacing: 8, secondaryIdealWidth: 80, primaryIdealWidth: 200)
    #expect(weighted == .horizontal(secondaryWidth: 96, primaryWidth: 216))

    // 窄屏或超大字号下单行总宽超限时，切换竖排堆叠
    let stacked = AdaptiveButtonPairMetrics.arrange(
      availableWidth: 260, spacing: 8, secondaryIdealWidth: 110, primaryIdealWidth: 170)
    #expect(stacked == .stacked)

    // 极端窄屏（room <= 0）也稳定回落竖排
    let extreme = AdaptiveButtonPairMetrics.arrange(
      availableWidth: 6, spacing: 8, secondaryIdealWidth: 40, primaryIdealWidth: 40)
    #expect(extreme == .stacked)

    // Non-finite widths and spacing never propagate NaN or negative dimensions.
    let nanProposal = AdaptiveButtonPairMetrics.arrange(
      availableWidth: .nan, spacing: 8, secondaryIdealWidth: .nan, primaryIdealWidth: 96)
    #expect(nanProposal == .horizontal(secondaryWidth: 0, primaryWidth: 96))

    let negativeProposal = AdaptiveButtonPairMetrics.arrange(
      availableWidth: -20, spacing: .nan, secondaryIdealWidth: 60, primaryIdealWidth: 80)
    #expect(negativeProposal == .stacked)
  }
}

#if canImport(SwiftUI) && canImport(AppKit)
  /// 镜像 `QuestionCardLayout` 的跨平台测试视图原语，在 macOS SwiftUI 下真实测量窄屏与大字号下的宽度稳定性。
  private struct TestAdaptiveHeaderRow<Leading: View, Trailing: View>: View {
    let spacing: CGFloat
    let stackedSpacing: CGFloat
    let trailingIndent: CGFloat
    let leading: () -> Leading
    let trailing: () -> Trailing

    var body: some View {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .center, spacing: spacing) {
          leading().fixedSize(horizontal: true, vertical: false)
          Spacer(minLength: spacing)
          trailing().fixedSize(horizontal: true, vertical: false)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

        VStack(alignment: .leading, spacing: stackedSpacing) {
          leading()
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          trailing()
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .padding(.leading, trailingIndent)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
  }

  private struct TestAdaptiveKeyValueRow<Label: View, Value: View>: View {
    let label: () -> Label
    let value: () -> Value

    var body: some View {
      ViewThatFits(in: .horizontal) {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
          label().fixedSize(horizontal: true, vertical: false)
          Spacer(minLength: 10)
          value().fixedSize(horizontal: true, vertical: false)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

        VStack(alignment: .leading, spacing: 3) {
          label()
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          value()
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
  }

  private struct TestAdaptiveButtonPairLayout: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
      guard subviews.count == 2 else { return .zero }
      let maxWidth = proposal.width ?? .infinity
      let w0 = Double(subviews[0].sizeThatFits(.unspecified).width)
      let w1 = Double(subviews[1].sizeThatFits(.unspecified).width)
      switch AdaptiveButtonPairMetrics.arrange(
        availableWidth: Double(maxWidth), spacing: Double(spacing), secondaryIdealWidth: w0, primaryIdealWidth: w1
      ) {
      case .horizontal(let sw, let pw):
        let h0 = subviews[0].sizeThatFits(ProposedViewSize(width: CGFloat(sw), height: nil)).height
        let h1 = subviews[1].sizeThatFits(ProposedViewSize(width: CGFloat(pw), height: nil)).height
        return CGSize(width: maxWidth.isFinite ? maxWidth : CGFloat(sw + pw) + spacing, height: max(h0, h1))
      case .stacked:
        let sw = maxWidth.isFinite ? maxWidth : nil
        let hp = subviews[1].sizeThatFits(ProposedViewSize(width: sw, height: nil)).height
        let hs = subviews[0].sizeThatFits(ProposedViewSize(width: sw, height: nil)).height
        return CGSize(width: maxWidth.isFinite ? maxWidth : CGFloat(max(w0, w1)), height: hp + spacing + hs)
      }
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
      guard subviews.count == 2 else { return }
      let w0 = Double(subviews[0].sizeThatFits(.unspecified).width)
      let w1 = Double(subviews[1].sizeThatFits(.unspecified).width)
      switch AdaptiveButtonPairMetrics.arrange(
        availableWidth: Double(bounds.width), spacing: Double(spacing), secondaryIdealWidth: w0, primaryIdealWidth: w1
      ) {
      case .horizontal(let sw, let pw):
        subviews[0].place(
          at: CGPoint(x: bounds.minX, y: bounds.minY),
          proposal: ProposedViewSize(width: CGFloat(sw), height: bounds.height))
        subviews[1].place(
          at: CGPoint(x: bounds.minX + CGFloat(sw) + spacing, y: bounds.minY),
          proposal: ProposedViewSize(width: CGFloat(pw), height: bounds.height))
      case .stacked:
        let hp = subviews[1].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        let hs = subviews[0].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        subviews[1].place(
          at: CGPoint(x: bounds.minX, y: bounds.minY),
          proposal: ProposedViewSize(width: bounds.width, height: hp))
        subviews[0].place(
          at: CGPoint(x: bounds.minX, y: bounds.minY + hp + spacing),
          proposal: ProposedViewSize(width: bounds.width, height: hs))
      }
    }
  }

  @Suite @MainActor struct QuestionCardLayoutWidthTests {
    private let longChineseStem =
      "请确认在窄屏设备与无障碍超大字体环境下，历史会话数据迁移、多题提问交互以及长文本自定义回答的完整兼容方案应该优先按哪种策略落地执行？"
    private let longChineseOption =
      "完整保留原有本地数据库表结构并通过增量迁移脚本兼容所有历史会话记录和已归档项目同时允许在设置页一键回退且不截断任何中文描述文案"
    private let longChineseCustomAnswer =
      "这是一段完全没有任何空格分隔符的超长中文自定义回答用于验证在窄屏宽度和超大动态字号下已答卡片展开与折叠时整个会话流宽度绝对不会发生横向溢出也不会裁切头部按钮"

    /// 在给定可用宽度和 Dynamic Type 字号下测量 SwiftUI 视图的实际布局尺寸。
    private func measure<V: View>(
      _ view: V,
      width: CGFloat,
      dynamicType: DynamicTypeSize
    ) -> CGSize {
      let wrapped =
        view
        .environment(\.dynamicTypeSize, dynamicType)
        .frame(width: width, alignment: .leading)
      let host = NSHostingView(rootView: wrapped)
      host.frame = CGRect(x: 0, y: 0, width: width, height: 10)
      host.layoutSubtreeIfNeeded()
      return host.fittingSize
    }

    @Test func expandedAndCollapsedAnsweredCardStayWithinNarrowWidthAcrossDynamicTypeSizes() {
      let summary = AnsweredQuestionSummary(questions: [
        AnsweredQuestion(question: longChineseStem, answered: true, answer: longChineseOption),
        AnsweredQuestion(question: "请填写你的自定义补充说明（无空格超长中文）", answered: true, answer: longChineseCustomAnswer),
        AnsweredQuestion(question: "临时校验口令", answered: true, answer: nil),
        AnsweredQuestion(question: "是否同步清理历史缓存文件？", answered: false, answer: nil),
      ])

      let widths: [CGFloat] = [288, 343, 361]  // 对应 320pt / 375pt / 393pt 屏幕扣除左右 16pt 边距
      let typeSizes: [DynamicTypeSize] = [.large, .xxLarge, .accessibility1, .accessibility3]

      for availableWidth in widths {
        for typeSize in typeSizes {
          let collapsed = makeAnsweredCardFixture(summary: summary, expanded: false)
          let expanded = makeAnsweredCardFixture(summary: summary, expanded: true)

          let collapsedSize = measure(collapsed, width: availableWidth, dynamicType: typeSize)
          let expandedSize = measure(expanded, width: availableWidth, dynamicType: typeSize)

          #expect(
            collapsedSize.width <= availableWidth + 0.5,
            "折叠态在宽度 \(availableWidth) / 字号 \(typeSize) 下发生横向溢出：\(collapsedSize.width)")
          #expect(
            expandedSize.width <= availableWidth + 0.5,
            "展开态在宽度 \(availableWidth) / 字号 \(typeSize) 下发生横向溢出：\(expandedSize.width)")
          #expect(
            abs(expandedSize.width - collapsedSize.width) <= 0.5,
            "展开前后卡片宽度必须保持一致（宽度 \(availableWidth) / 字号 \(typeSize)）：\(collapsedSize.width) vs \(expandedSize.width)")
          #expect(
            expandedSize.height > collapsedSize.height + 60,
            "展开后长中文问答必须正常换行并撑开垂直高度（宽度 \(availableWidth) / 字号 \(typeSize)）")
        }
      }
    }

    @Test func adaptiveKeyValueRowWrapsLongChineseWithoutOverflow() {
      let row = TestAdaptiveKeyValueRow {
        Text(verbatim: longChineseStem)
      } value: {
        Text(verbatim: longChineseCustomAnswer).fontWeight(.medium)
      }
      for width in [CGFloat(260), CGFloat(320)] {
        for typeSize in [DynamicTypeSize.large, .accessibility2] {
          let size = measure(row, width: width, dynamicType: typeSize)
          #expect(size.width <= width + 0.5, "AdaptiveKeyValueRow 在宽度 \(width) 下横向溢出：\(size.width)")
          #expect(size.height > 40, "长中文键值对应当自动折行展开高度")
        }
      }
    }

    @Test func pendingUnifiedQuestionComponentsStayWithinNarrowWidthAndStackButtonsWhenNeeded() {
      let optionRow = HStack(alignment: .top, spacing: 10) {
        Circle().strokeBorder(Color.accentColor, lineWidth: 1.5).frame(width: 18, height: 18)
        VStack(alignment: .leading, spacing: 3) {
          ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text(verbatim: longChineseOption)
                .font(.callout.weight(.medium))
                .fixedSize(horizontal: true, vertical: false)
              Text(verbatim: "Recommended")
                .font(.caption2.weight(.semibold))
                .fixedSize(horizontal: true, vertical: false)
              Spacer(minLength: 0)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 4) {
              Text(verbatim: longChineseOption)
                .font(.callout.weight(.medium))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
              Text(verbatim: "Recommended")
                .font(.caption2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          }
          Text(verbatim: longChineseCustomAnswer)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
      }
      .padding(11)
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

      for width in [CGFloat(288), CGFloat(343)] {
        for typeSize in [DynamicTypeSize.large, .accessibility2] {
          let size = measure(optionRow, width: width, dynamicType: typeSize)
          #expect(size.width <= width + 0.5, "选项行在宽度 \(width) / 字号 \(typeSize) 下横向溢出：\(size.width)")
        }
      }

      // 验证底部双按钮在宽屏并排、窄屏大字号自动竖排且均不溢宽
      let actions = TestAdaptiveButtonPairLayout(spacing: 8) {
        Text(verbatim: "跳过当前问题")
          .font(.callout.weight(.medium))
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: 36)
        Text(verbatim: "提交 3 个回答并继续")
          .font(.callout.weight(.medium))
          .padding(.horizontal, 12)
          .frame(maxWidth: .infinity, minHeight: 36)
      }

      let wideSize = measure(actions, width: 380, dynamicType: .large)
      let narrowLargeTypeSize = measure(actions, width: 220, dynamicType: .accessibility2)
      #expect(wideSize.width <= 380.5)
      #expect(narrowLargeTypeSize.width <= 220.5)
      #expect(
        narrowLargeTypeSize.height > wideSize.height + 20,
        "窄屏大字号下双操作按钮应当自动切换为竖排堆叠：wide=\(wideSize.height), narrow=\(narrowLargeTypeSize.height)")
    }

    private func makeAnsweredCardFixture(summary: AnsweredQuestionSummary, expanded: Bool) -> some View {
      VStack(alignment: .leading, spacing: 6) {
        TestAdaptiveHeaderRow(spacing: 8, stackedSpacing: 4, trailingIndent: 23) {
          HStack(spacing: 7) {
            Circle().fill(Color.green).frame(width: 16, height: 16)
            Text(verbatim: "已回答 \(summary.answeredCount)/\(summary.totalCount)")
              .font(.subheadline.weight(.medium))
              .lineLimit(2)
              .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: "· MacBook Pro")
              .font(.footnote)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        } trailing: {
          Text(verbatim: expanded ? "收起回答 ⌃" : "查看回答 ⌄")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        if expanded {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(summary.rows.enumerated()), id: \.offset) { offset, row in
              if offset > 0 {
                Rectangle()
                  .fill(Color.gray.opacity(0.25))
                  .frame(height: 0.5)
                  .padding(.vertical, 8)
              }
              VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: row.question)
                  .font(.caption)
                  .foregroundStyle(.secondary)
                  .multilineTextAlignment(.leading)
                  .fixedSize(horizontal: false, vertical: true)
                  .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                switch row.answer {
                case .text(let text):
                  Text(verbatim: text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                case .secret:
                  Text(verbatim: "已保密回答")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                case .skipped:
                  Text(verbatim: "已跳过")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
              }
              .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
          }
          .padding(.horizontal, 12)
          .padding(.top, 9)
          .padding(.bottom, 10)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
          .padding(.leading, 23)
          .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
      }
      .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }
  }
#endif
