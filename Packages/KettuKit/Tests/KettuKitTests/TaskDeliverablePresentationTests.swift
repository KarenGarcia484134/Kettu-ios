import CoreGraphics
import Foundation
import Testing

@testable import KettuKit

@Suite("TaskDeliverableDisplay")
struct TaskDeliverablePresentationTests {
  @Test func keepsLongChineseFileDetailAsSubtitle() {
    let longDetail =
      "该文件包含示例运行的完整输出、每个阶段的耗时、输入参数、结果摘要和验证记录。解压后打开示例目录，按说明检查各阶段的输出。"
    let display = TaskDeliverableDisplay.file(
      title: "example-run-output.zip",
      detail: "  \(longDetail)\n",
      path: "/workspace/artifacts/example-run-output.zip"
    )
    #expect(display.title == "example-run-output.zip")
    #expect(display.subtitle == longDetail)
  }

  @Test func fallsBackToFileNameWhenDetailIsMissingOrBlank() {
    let withDifferentTitle = TaskDeliverableDisplay.file(
      title: "完整运行归档",
      detail: "   ",
      path: "/workspace/very/long/output/path/example_run_archive_2026_12_07.tar.gz"
    )
    #expect(withDifferentTitle.title == "完整运行归档")
    #expect(withDifferentTitle.subtitle == "example_run_archive_2026_12_07.tar.gz")

    // 标题已经与文件名一致且无说明时，不重复展示相同副标题。
    let sameAsFileName = TaskDeliverableDisplay.file(
      title: "report.pdf",
      detail: nil,
      path: "/workspace/output/report.pdf"
    )
    #expect(sameAsFileName.title == "report.pdf")
    #expect(sameAsFileName.subtitle == nil)
  }

  @Test func fallsBackToFileNameWhenFileTitleIsEmpty() {
    let display = TaskDeliverableDisplay.file(
      title: "  ",
      detail: nil,
      path: "/workspace/output/summary.md"
    )
    #expect(display.title == "summary.md")
    #expect(display.subtitle == nil)

    let withDetail = TaskDeliverableDisplay.file(
      title: "",
      detail: "阶段汇总与验证日志",
      path: "/workspace/output/summary.md"
    )
    #expect(withDetail.title == "summary.md")
    #expect(withDetail.subtitle == "阶段汇总与验证日志")
  }

  @Test func formatsLinkDeliverablesWithDetailAndHostFallbacks() {
    let withDetail = TaskDeliverableDisplay.link(
      title: "Preview deployment",
      detail: "包含所有页面的交互预览与移动端布局对比，可直接在手机浏览器中核对。",
      url: "https://preview.example.com/builds/42"
    )
    #expect(withDetail.title == "Preview deployment")
    #expect(withDetail.subtitle == "包含所有页面的交互预览与移动端布局对比，可直接在手机浏览器中核对。")

    let hostFallback = TaskDeliverableDisplay.link(
      title: "Release notes",
      detail: nil,
      url: "https://docs.example.com/releases/v1"
    )
    #expect(hostFallback.title == "Release notes")
    #expect(hostFallback.subtitle == "docs.example.com")

    // 标题本身就是域名且无说明时，不重复展示副标题。
    let duplicateHost = TaskDeliverableDisplay.link(
      title: "docs.example.com",
      detail: nil,
      url: "https://docs.example.com/releases/v1"
    )
    #expect(duplicateHost.title == "docs.example.com")
    #expect(duplicateHost.subtitle == nil)

    let emptyTitle = TaskDeliverableDisplay.link(
      title: " ",
      detail: nil,
      url: "https://example.org/path"
    )
    #expect(emptyTitle.title == "example.org")
    #expect(emptyTitle.subtitle == nil)
  }

  @Test func decodesDeliverableAndMapsToDisplay() throws {
    let payload: JSONValue = [
      "kind": "file",
      "title": "验证报告",
      "detail": "包含三档竖屏宽度的布局核验记录与回归结果。",
      "path": "/tmp/run/verification-report.txt",
    ]
    let deliverable = try payload.decode(as: TaskDeliveryEntry.Deliverable.self)
    guard case .file(let title, let detail, let path) = deliverable else {
      Issue.record("预期解码为 .file 交付物")
      return
    }
    let display = TaskDeliverableDisplay.file(title: title, detail: detail, path: path)
    #expect(display == TaskDeliverableDisplay(title: "验证报告", subtitle: "包含三档竖屏宽度的布局核验记录与回归结果。"))
  }

  @Test func capsOversizedChildWidthsWithinIPhonePortraitBounds() {
    // 模拟 375pt / 390pt / 430pt iPhone 竖屏下卡片内部可用宽度，确保超宽文本始终受限于容器上限。
    for screenWidth: CGFloat in [375, 390, 430] {
      let cardContentWidth = screenWidth - 32 - 28
      #expect(GeometrySafety.cappedDimension(980, max: cardContentWidth) == cardContentWidth)
      #expect(GeometrySafety.cappedDimension(120, max: cardContentWidth) == 120)
    }
  }
}

#if canImport(AppKit) && canImport(SwiftUI)
  import AppKit
  import SwiftUI

  @Suite("TaskDeliverableLayoutWidth")
  @MainActor
  struct TaskDeliverableLayoutWidthTests {
    private let longChineseDetail =
      "该文件包含示例运行的完整输出、每个阶段的耗时、输入参数、结果摘要和验证记录。解压后打开示例目录，按说明检查各阶段的输出。"
    private let longEnglishPath =
      "/workspace/projects/workflow-outputs/very-long-unbroken-segment-2026-12-07/full_stage_verification_bundle_archive_final_v2.tar.gz"

    /// 模拟新版 TaskDeliveredRow 的无 .fixedSize() 双行/副标题布局结构，用于测量真实 SwiftUI 拟合尺寸。
    private struct DeliveredRowFixture: View {
      let title: String
      let subtitle: String?
      let end: String?
      let block: Bool

      var body: some View {
        let iconWidth: CGFloat = 18
        let spacing: CGFloat = block ? 9 : 10
        HStack(alignment: subtitle != nil ? .top : .center, spacing: spacing) {
          Color.clear.frame(width: iconWidth, height: subtitle != nil ? (block ? 20 : 21) : 18)
          VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              Text(verbatim: title)
                .font(.system(size: block ? 14.5 : 15, weight: .medium))
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, alignment: .leading)
              if let end {
                Text(verbatim: end)
                  .font(.system(size: block ? 12.5 : 13))
                  .lineLimit(1)
                  .truncationMode(.tail)
              }
            }
            if let subtitle {
              Text(verbatim: subtitle)
                .font(.system(size: block ? 12.5 : 13))
                .lineSpacing(2)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, block ? 9 : 11)
        .frame(maxWidth: .infinity, minHeight: block ? 40 : 46, alignment: .leading)
      }
    }

    private func measure<V: View>(_ view: V, width: CGFloat) -> CGSize {
      let host = NSHostingView(rootView: view.frame(width: width, alignment: .leading))
      host.frame = CGRect(x: 0, y: 0, width: width, height: 10)
      host.layoutSubtreeIfNeeded()
      return host.fittingSize
    }

    @Test func longChineseAndEnglishDeliverablesStayWithinIPhonePortraitWidths() {
      let fileDisplay = TaskDeliverableDisplay.file(
        title: "example-run-output.zip",
        detail: longChineseDetail,
        path: longEnglishPath
      )
      let pathDisplay = TaskDeliverableDisplay.file(
        title: "完整运行输出包",
        detail: nil,
        path: longEnglishPath
      )

      // 覆盖 375pt / 390pt / 430pt 三档 iPhone 竖屏宽度（含左右 16pt 外边距 + 14pt 卡片内边距）。
      for screenWidth: CGFloat in [375, 390, 430] {
        let timelineBody = VStack(alignment: .leading, spacing: 0) {
          VStack(spacing: 0) {
            DeliveredRowFixture(title: fileDisplay.title, subtitle: fileDisplay.subtitle, end: nil, block: false)
            DeliveredRowFixture(title: pathDisplay.title, subtitle: pathDisplay.subtitle, end: nil, block: false)
            DeliveredRowFixture(
              title: "Architecture & Delivery Verification Report",
              subtitle: nil,
              end: "Document · Version 12",
              block: false
            )
          }
          .padding(.horizontal, 14)
          .padding(.vertical, 2)
          .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)

        let measured = measure(timelineBody, width: screenWidth)
        #expect(
          measured.width <= screenWidth + 0.5,
          "Timeline 交付物卡片在 \(screenWidth)pt 竖屏下发生横向溢出：\(measured.width)")

        let singleLine = measure(
          DeliveredRowFixture(title: "report.pdf", subtitle: nil, end: nil, block: false),
          width: screenWidth - 60
        )
        let wrapped = measure(
          DeliveredRowFixture(title: fileDisplay.title, subtitle: fileDisplay.subtitle, end: nil, block: false),
          width: screenWidth - 60
        )
        #expect(wrapped.width <= screenWidth - 60 + 0.5)
        #expect(wrapped.height > singleLine.height + 16, "长说明副标题应自然折行展开垂直高度")
      }
    }
  }
#endif
