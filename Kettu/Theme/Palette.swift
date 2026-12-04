import SwiftUI
import UIKit

/// Kettu's colors, light and dark: the desktop renderer's tokens, as the 2026-11 hi-fi kit
/// (`kit.css`) lists them. Each name says which token it is; nothing else in the app defines a
/// color the kit has a token for. Colors carry meaning: fox orange is an agent working or waiting,
/// blue the controls and the primary action, green done, amber the user's own step and limits at
/// 70%, red failures and destruction, violet Auto; everything else is ink and gray.
enum Palette {
  // MARK: Grounds

  /// `--bg-app`: the neutral white page of Home, a session and every list.
  static let app = Color(light: 0xFFFFFF, dark: 0x141416)
  /// `--bg-desk`: the gray page behind white groups, such as Settings.
  static let desk = Color(light: 0xF6F6F7, dark: 0x0E0E10)
  /// `--bg-surface`: cards, groups, menus' rows and the composer's field.
  static let card = Color(light: 0xFFFFFF, dark: 0x212124)
  /// `--bg-subtle`: the sunk ground of a chip, a segmented track or a quiet button.
  static let subtle = Color(light: 0xF4F4F5, dark: 0x2A2A2D)
  /// `--bg-raised`: what lifts off a sunk ground, such as the chosen segment.
  static let raised = Color(light: 0xFFFFFF, dark: 0x333336)
  /// `--bg-hover`: a row while it is pressed.
  static let hover = Color(light: 0x000000, 0.04, dark: 0xFFFFFF, 0.06)
  /// `--bg-selected`: a chosen row or tab.
  static let selected = Color(light: 0x000000, 0.06, dark: 0xFFFFFF, 0.09)
  /// `--bg-code-block`: a code block, command bar, and sunken summary container.
  static let codeBlock = Color(light: 0xF5F5F7, dark: 0x1B1B1F)
  /// Subtle inner ring for sunken code blocks in dark mode; clear in light mode.
  static let codeBlockRing = Color(light: 0x000000, 0.0, dark: 0xFFFFFF, 0.05)
  /// Soft light paper backdrop for dark-ink SVGs in dark mode; clear in light mode.
  static let svgPaper = Color(light: 0x000000, 0.0, dark: 0xECECEF, 1.0)
  /// Muted control icon color on top of `svgPaper`.
  static let svgPaperMuted = Color(light: 0x000000, 0.52, dark: 0x5C5C63, 1.0)
  /// `--paper`: a plan or a document under review.
  static let planPaper = Color(light: 0xFBFAF7, dark: 0x1B1B1D)
  /// `--tray-fill`: the composer's gray tray.
  static let tray = Color(light: 0xF4F4F4, dark: 0x1D1D20)
  /// `--composer-card`: the composer's white card on its tray.
  static let composerCard = Color(light: 0xFFFFFF, dark: 0x1B1B1E)
  /// `--composer-queue`: the front card of the queued prompt stack tucked behind the composer.
  static let queueFront = Color(light: 0xF5F5F5, dark: 0x222226)
  /// Lifted surface for the focused card in an expanded queue stack.
  static let queueFocused = Color(light: 0xFFFFFF, dark: 0x28282D)
  /// `--scrim`: behind a sheet or an alert.
  static let scrim = Color(light: 0x10161E, 0.32, dark: 0x000000, 0.52)

  // MARK: Text and lines

  /// `--text-primary`.
  nonisolated static let ink = Color(light: 0x1F1F1F, dark: 0xE9E9EA)
  /// `--text-secondary`.
  static let ink2 = Color(light: 0x5C5C5C, dark: 0xABABAD)
  /// `--text-tertiary`: facts, notes and section titles.
  static let ink3 = Color(light: 0x6E6E6E, dark: 0x98989B)
  /// `--text-faint`: placeholders, chevrons and the quietest text.
  static let faint = Color(light: 0x9A9A9A, dark: 0x77777A)
  /// `--text-disabled`.
  static let disabled = Color(light: 0xB0B0B0, dark: 0x5E5E62)
  /// `--icon-default`: a line icon at rest.
  static let iconInk = Color(light: 0x636363, dark: 0xA5A5A7)
  /// `--thread-prose`: an agent's reply, a shade softer than the interface's ink.
  static let prose = Color(light: 0x000000, 0.80, dark: 0xFFFFFF, 0.84)
  /// `--thread-ink`: a reply's headings and bold words.
  static let threadInk = Color(light: 0x000000, 0.88, dark: 0xFFFFFF, 0.90)
  /// `--thread-text`: a folded run of work and its steps.
  static let threadText = Color(light: 0x000000, 0.64, dark: 0xFFFFFF, 0.66)
  /// `--thread-muted`: events and status lines in the thread.
  static let threadMuted = Color(light: 0x000000, 0.52, dark: 0xFFFFFF, 0.54)
  /// `--thread-faint`: times and the quietest marks in the thread.
  static let threadFaint = Color(light: 0x000000, 0.42, dark: 0xFFFFFF, 0.42)
  /// `--thread-rail`: the opened timeline's track and dots.
  static let threadRail = Color(light: 0x7FAFEF, dark: 0x3F6FB8)
  /// `--border-default`: hairlines, separators and a card's edge.
  static let line = Color(light: 0x000000, 0.10, dark: 0xFFFFFF, 0.12)
  /// `--border-subtle`.
  static let lineSubtle = Color(light: 0x000000, 0.06, dark: 0xFFFFFF, 0.08)
  /// `--border-strong`: a radio's ring, the tree's lines, a tag's outline.
  static let lineStrong = Color(light: 0x000000, 0.16, dark: 0xFFFFFF, 0.18)
  /// `--folder`: the desktop's blue folder mark.
  static let folder = Color(light: 0x47A5F5, dark: 0x4AA3F0)
  /// `--project-icon-*`: theme-adapted preset colors for custom built-in project icons.
  static let projectIconRed = Color(light: 0xCF4237, dark: 0xF07B72)
  static let projectIconOrange = Color(light: 0xD45E16, dark: 0xF5904C)
  static let projectIconYellow = Color(light: 0xB07908, dark: 0xE6B84C)
  static let projectIconGreen = Color(light: 0x2A854E, dark: 0x5CC185)
  static let projectIconBlue = Color(light: 0x246FD1, dark: 0x68A6F8)
  static let projectIconPurple = Color(light: 0x7A56C4, dark: 0xA98BE8)
  static let projectIconPink = Color(light: 0xC44474, dark: 0xEB7CA4)
  static let projectIconSlate = Color(light: 0x626D7C, dark: 0x9AA4B2)
  /// Selected text in a reply.
  static let selection = Color(light: 0x0060E2, 0.18, dark: 0x5B9AFF, 0.30)
  /// `--mark`: a search's words marked in a result.
  static let searchMark = Color(light: 0xFACC15, 0.45, dark: 0xFACC15, 0.30)

  // MARK: Ink fill, the one dark control

  /// `--ink-fill`: Stop in the composer and first-run Continue, nothing else.
  static let inkFill = Color(light: 0x1B1C1F, dark: 0xECECEE)
  /// `--on-fill`: text and marks on the ink fill.
  static let onFill = Color(light: 0xFFFFFF, dark: 0x141416)
  /// `--toast`, `--toast-fg`.
  static let toast = Color(light: 0x161C24, dark: 0x2B2B2F)
  static let toastInk = Color(light: 0xE9EDF2, dark: 0xE9EDF2)

  // MARK: Controls, blue

  /// `--control-on`: a chosen radio or checkbox, the unread dot, the plan step at work.
  static let control = Color(light: 0x0060E2, dark: 0x5B9AFF)
  /// `--control-on-tint`: the ground of a chosen option.
  static let controlTint = Color(light: 0x0060E2, 0.07, dark: 0x5B9AFF, 0.11)
  /// `--primary-bg`, `--primary-fg`: the primary button's blue tint and its text.
  static let primaryBg = Color(light: 0x0060E2, 0.09, dark: 0x5B9AFF, 0.16)
  static let primaryInk = Color(light: 0x0A59CC, dark: 0xA3C6FF)
  /// `--switch-on`, `--track`: the switch.
  static let switchOn = Color(light: 0x3C85E9, dark: 0x4D8DFF)
  static let track = Color(light: 0xD5DAE1, dark: 0x3A424D)

  // MARK: Attention, fox orange

  /// `--fox`: graphics only, such as the running dots.
  static let fox = Color(hex: 0xF2581B)
  /// `--attention`: waiting text and tags.
  static let att = Color(light: 0xC2410C, dark: 0xFB8A55)
  /// `--attention-dot`: the waiting dot and the count badge.
  static let attDot = Color(light: 0xFA5615, dark: 0xFA6E28)
  /// `--attention-tint`.
  static let attTint = Color(light: 0xFFF4EE, dark: 0x2E211B)
  /// The ring of a card or a dock that waits for the user.
  static let attRing = Color(light: 0xFA5615, 0.30, dark: 0xFA6E28, 0.34)

  // MARK: States

  /// `--success`, `--success-strong`, `--success-tint`, `--success-edge`: done and allowed.
  static let success = Color(light: 0x2E7550, dark: 0x6FBF8F)
  static let ok = Color(light: 0x22A06B, dark: 0x3FBF86)
  static let successTint = Color(light: 0xEAF1ED, dark: 0x1C2B25)
  static let successEdge = Color(light: 0x2E7550, 0.22, dark: 0x6FBF8F, 0.26)
  /// `.dot.ok`: a computer that is online.
  static let online = Color(hex: 0x2FB26A)
  /// `--warning`, `--warning-tint`: the user's own step and warnings.
  static let warning = Color(light: 0x936600, dark: 0xD9B463)
  static let warningTint = Color(light: 0xF9F4E6, dark: 0x2D281C)
  /// `--danger`, `--danger-strong`, `--danger-tint`, `--danger-border`: failures and destruction;
  /// the strong red for marks, Stop and destructive rows.
  static let danger = Color(light: 0xAC3B2D, dark: 0xEA8A7D)
  static let dangerStrong = Color(light: 0xDC3F3A, dark: 0xE5605A)
  static let dangerTint = Color(light: 0xFAF3F2, dark: 0x2D2022)
  static let dangerBorder = Color(light: 0xF0DCD9, dark: 0x4A3034)
  /// `--violet`, `--violet-tint`: Auto, picked when a step starts.
  static let violet = Color(light: 0x7A5CC0, dark: 0xA78DF0)
  static let violetTint = Color(light: 0xF2EEFA, dark: 0x29243A)
  /// `--merged`, `--merged-tint`.
  static let merged = Color(light: 0x6F4C8E, dark: 0xB798D4)
  static let mergedTint = Color(light: 0xF3EFF6, dark: 0x2A2333)
  /// `--info`, `--info-tint`: a neutral pill.
  static let info = Color(light: 0x48525F, dark: 0xAEB6C1)
  static let infoTint = Color(light: 0xF1F2F4, dark: 0x26292E)
  /// Ultracode's word while it is on.
  static let ultra = Color(light: 0x7C3AED, dark: 0xB79CFF)

  // MARK: Code and diffs

  /// `--bg-code-inline`, `--code-inline`: inline code in a reply, a pale fox orange.
  static let codeInlineBg = Color(light: 0xF2581B, 0.10, dark: 0xFF6A2B, 0.14)
  static let codeInline = Color(light: 0xA8431C, dark: 0xF2A27C)
  /// `--thread-add`, `--thread-del`: added and removed line counts.
  static let added = Color(light: 0x1A7F4B, dark: 0x5CC08E)
  static let removed = Color(light: 0xDC2626, dark: 0xF87171)
  /// `--diff-add`, `--diff-del`: a diff's rows; the bars at their edge are the GitHub colors.
  static let diffAdd = Color(light: 0x1A7F4B, 0.09, dark: 0x3FB978, 0.13)
  static let diffDel = Color(light: 0xCF222E, 0.07, dark: 0xF85149, 0.11)
  static let diffAddWord = Color(light: 0x1A7F4B, 0.22, dark: 0x3FB978, 0.28)
  static let diffDelWord = Color(light: 0xCF222E, 0.20, dark: 0xF85149, 0.28)
  /// GitHub's state colors: an open, merged, closed or draft pull request or issue.
  static let ghOpen = Color(light: 0x1A7F37, dark: 0x3FB950)
  static let ghMerged = Color(light: 0x8250DF, dark: 0xA371F7)
  static let ghClosed = Color(light: 0xCF222E, dark: 0xF85149)
  static let ghDraft = Color(light: 0x6E7781, dark: 0x8B949E)

  // MARK: Who is operating a surface

  /// `--pane-agent`, `--pane-asks`, `--pane-you` and their inks.
  static let paneAgent = Color(light: 0xF2581B, dark: 0xFF6A2B)
  static let paneAgentInk = Color(light: 0xB33F0E, dark: 0xFFA47A)
  static let paneAsks = Color(light: 0xA855F7, dark: 0xC084FC)
  static let paneAsksInk = Color(light: 0x7E22CE, dark: 0xE4C8FF)
  static let paneYou = Color(light: 0x0EA5E9, dark: 0x38BDF8)
  static let paneYouInk = Color(light: 0x0369A1, dark: 0xA5E0FB)

  // MARK: Usage, as on the desktop

  /// `--limit-ok`, `--limit-warn`, `--limit-bad`: a plan limit under 70% used, to 89%, and from 90%.
  static let limitOk = Color(light: 0x2A78D6, dark: 0x3987E5)
  static let limitWarn = Color(light: 0xE5A000, dark: 0xD4A017)
  static let limitBad = Color(light: 0xDC3F3A, dark: 0xE5605A)
  /// A limit's figure at 70% and at 90%: the rings' colors are too light for text.
  static let planWarnText = warning
  static let planBadText = danger
  /// `--ring-track`: the unfilled part of every ring and bar.
  static let ringTrack = Color(light: 0x000000, 0.09, dark: 0xFFFFFF, 0.12)
  /// The charts' one blue.
  static let chart = Color(light: 0x2A78D6, dark: 0x3987E5)
  /// `--tod-bar`, `--tod-peak`: the time-of-day chart's bars and its busiest hour.
  static let todBar = Color(light: 0xF8AD88, dark: 0x8F4320)
  static let todPeak = attDot
  /// `--heat-0` to `--heat-4`: the activity grid, from no use to the most.
  static let activity: [Color] = [
    Color(light: 0x141A22, 0.06, dark: 0x2A2A2D, 1), Color(light: 0xFBD9C8, dark: 0x5A2F1D),
    Color(light: 0xF8AD88, dark: 0x8F4320), Color(light: 0xF47F47, dark: 0xC9571C),
    Color(light: 0xE8540F, dark: 0xFF6A2B),
  ]
  /// `--chart-1` to `--chart-6`: the usage charts' agents, in the host's agent order.
  static let chartSeries: [Color] = [
    Color(light: 0x2A78D6, dark: 0x3987E5), Color(light: 0xEB6834, dark: 0xD95926),
    Color(light: 0x1BAF7A, dark: 0x199E70), Color(light: 0xEDA100, dark: 0xC98500),
    Color(light: 0x7E8792, dark: 0x8A939E), Color(light: 0xA3AAB3, dark: 0x69727D),
  ]
  /// `--series-1` to `--series-6`: a breakdown's parts, the same in both modes.
  static let series: [Color] = [
    Color(hex: 0x2F6BFF), Color(hex: 0x8B5CF6), Color(hex: 0x14B8A6), Color(hex: 0xF59E0B), Color(hex: 0xEC4899),
    Color(hex: 0x64748B),
  ]
  /// `series` as hex, for mixing a hue with the ground, as the Marketplace's tiles do.
  static let seriesHex: [UInt32] = [0x2F6BFF, 0x8B5CF6, 0x14B8A6, 0xF59E0B, 0xEC4899, 0x64748B]
  /// `--share-1` to `--share-5`: a breakdown by model or project, the largest in the deepest fox
  /// orange; `--share-rest` its folded rest.
  static let share: [Color] = [
    Color(light: 0xC14B24, dark: 0xFA8F62), attDot, Color(light: 0xFF9370, dark: 0xAF5630),
    Color(light: 0xFFBBA3, dark: 0x7A442F), Color(light: 0xFFDACD, dark: 0x50342C),
  ]
  static let rest = Color(light: 0xBEBEBE, dark: 0x5A5A5E)
  /// `--part-*`: what the tokens are made of, in steps of ink: cache read, cache write, input,
  /// output and reasoning.
  static let tokenParts: [Color] = [
    Color(light: 0xB9B9B9, dark: 0x525255), Color(light: 0xDCDCDC, dark: 0x39393C),
    Color(light: 0x414141, dark: 0xC1C1C2), Color(light: 0x6B6B6B, dark: 0x969698),
    Color(light: 0x949494, dark: 0x717174),
  ]
  /// `--chart-1` to `--chart-6` and the buffer's gray: the Context sheet's sources, in the
  /// report's order.
  static let contextSources: [Color] = chartSeries + [Color(light: 0xC5CAD1, dark: 0x4F5761)]
  /// `--usage-*`: the context pie's four levels, below 50% used, to 79%, to 94%, and from 95%.
  static let usageGreen = Color(light: 0x2B9A3F, dark: 0x4CC15A)
  static let usageBlue = Color(light: 0x2A78D6, dark: 0x3987E5)
  static let usageOrange = Color(light: 0xD46A00, dark: 0xF2A03D)
  static let usageRed = Color(light: 0xDC3F3A, dark: 0xE5605A)
}

// SwiftUI resolves dynamic colors off the main thread, so none of this may be main-actor isolated.
nonisolated extension Color {
  init(hex: UInt32) {
    self.init(uiColor: UIColor(hex: hex))
  }

  init(light: UInt32, dark: UInt32) {
    self.init(light: light, 1, dark: dark, 1)
  }

  /// A color with its own opacity in each mode, as the kit's `rgb(… / n%)` tokens are.
  init(light: UInt32, _ lightOpacity: Double, dark: UInt32, _ darkOpacity: Double) {
    self.init(
      uiColor: UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark
          ? UIColor(hex: dark).withAlphaComponent(darkOpacity) : UIColor(hex: light).withAlphaComponent(lightOpacity)
      })
  }
}

nonisolated extension UIColor {
  convenience init(hex: UInt32) {
    self.init(
      red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
  }
}
