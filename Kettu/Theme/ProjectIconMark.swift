import KettuKit
import SwiftUI

extension ProjectIconColor {
  /// Theme-adapted preset color matching the desktop `--project-icon-*` tokens.
  var paletteColor: Color {
    switch self {
    case .red: Palette.projectIconRed
    case .orange: Palette.projectIconOrange
    case .yellow: Palette.projectIconYellow
    case .green: Palette.projectIconGreen
    case .blue: Palette.projectIconBlue
    case .purple: Palette.projectIconPurple
    case .pink: Palette.projectIconPink
    case .slate: Palette.projectIconSlate
    }
  }

  /// Localized accessible name for the preset swatch.
  nonisolated var localizedName: String {
    switch self {
    case .red: String(localized: "Red")
    case .orange: String(localized: "Orange")
    case .yellow: String(localized: "Yellow")
    case .green: String(localized: "Green")
    case .blue: String(localized: "Blue")
    case .purple: String(localized: "Purple")
    case .pink: String(localized: "Pink")
    case .slate: String(localized: "Slate")
    }
  }
}

extension ProjectIconName {
  /// Custom SF Symbol resource generated from Hugeicons for this built-in project icon.
  var imageResource: ImageResource {
    switch self {
    case .folder: .folder
    case .code: .code
    case .terminal: .terminal
    case .gitBranch: .branch
    case .bug: .bug
    case .wrench: .wrench
    case .settings: .settings
    case .globe: .globe
    case .server: .serverStack
    case .database: .databaseCylinder
    case .cloud: .cloud
    case .cpu: .cpu
    case .smartphone: .phone
    case .laptop: .laptop
    case .sparkles: .sparkles
    case .brain: .brain
    case .robot: .robotic
    case .flask: .flask
    case .rocket: .rocket
    case .bolt: .bolt
    case .palette: .paint
    case .layers: .layers
    case .cube: .cube
    case .package: .package
    case .file: .file
    case .book: .bookOpen
    case .notebook: .notebook
    case .briefcase: .briefcase
    case .chart: .chartLine
    case .shield: .shield
    case .lock: .padlock
    case .compass: .compass
    case .home: .home
    case .star: .star
    case .heart: .heart
    case .flame: .flame
    case .bulb: .bulb
    case .coffee: .coffee
    case .gamepad: .gamepad
    case .music: .music
    case .camera: .camera
    case .bookmark: .bookmark
    }
  }

  /// Localized accessible name for the built-in icon.
  nonisolated var localizedName: String {
    switch self {
    case .folder: String(localized: "Folder")
    case .code: String(localized: "Source code")
    case .terminal: String(localized: "Terminal")
    case .gitBranch: String(localized: "Git branch")
    case .bug: String(localized: "Bug")
    case .wrench: String(localized: "Tools")
    case .settings: String(localized: "Settings")
    case .globe: String(localized: "Web")
    case .server: String(localized: "Server")
    case .database: String(localized: "Database")
    case .cloud: String(localized: "Cloud")
    case .cpu: String(localized: "CPU")
    case .smartphone: String(localized: "Mobile")
    case .laptop: String(localized: "Desktop")
    case .sparkles: String(localized: "AI")
    case .brain: String(localized: "Brain")
    case .robot: String(localized: "Robot")
    case .flask: String(localized: "Lab")
    case .rocket: String(localized: "Rocket")
    case .bolt: String(localized: "Bolt")
    case .palette: String(localized: "Design")
    case .layers: String(localized: "Layers")
    case .cube: String(localized: "Module")
    case .package: String(localized: "Package")
    case .file: String(localized: "Document")
    case .book: String(localized: "Book")
    case .notebook: String(localized: "Notes")
    case .briefcase: String(localized: "Work")
    case .chart: String(localized: "Analytics")
    case .shield: String(localized: "Security")
    case .lock: String(localized: "Private")
    case .compass: String(localized: "Explore")
    case .home: String(localized: "Home")
    case .star: String(localized: "Favorite")
    case .heart: String(localized: "Heart")
    case .flame: String(localized: "Flame")
    case .bulb: String(localized: "Idea")
    case .coffee: String(localized: "Coffee")
    case .gamepad: String(localized: "Game")
    case .music: String(localized: "Music")
    case .camera: String(localized: "Media")
    case .bookmark: String(localized: "Bookmark")
    }
  }
}

/// A project's default folder in the system's two blues, as the tray and project headers draw it.
struct ProjectFolderMark: View {
  var size: CGFloat = 16
  /// A Git repository's folder carries a white branch, as in the desktop's folder browser.
  var repo = false

  private static let tab = SVGPath.parse(
    "M2.5 6.6A2.6 2.6 0 0 1 5.1 4h3.6c.7 0 1.4.3 1.9.8l.9.9c.2.2.5.3.8.3h6.1A2.6 2.6 0 0 1 21 8.6V12H2.5V6.6Z")
  private static let body = SVGPath.parse(
    "M2 11.6A2.6 2.6 0 0 1 4.6 9h14.8a2.6 2.6 0 0 1 2.6 2.6v4.8a3.6 3.6 0 0 1-3.6 3.6H5.6A3.6 3.6 0 0 1 2 16.4v-4.8Z")

  var body: some View {
    let box = CGRect(x: 0, y: 0, width: 24, height: 24)
    ZStack {
      VectorShape(path: Self.tab, viewBox: box).fill(Color(hex: 0x1A8CF0))
      VectorShape(path: Self.body, viewBox: box).fill(Color(hex: 0x45B6FF))
      if repo {
        Image(icon: .branch)
          .font(.system(size: size * 0.5))
          .foregroundStyle(.white)
          .offset(y: size * 0.12)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

/// Renders a project's custom icon (built-in linear icon with optional preset color, or single
/// emoji) or falls back to the caller's default folder appearance when unconfigured.
struct ProjectIconMark: View {
  enum Fallback {
    /// Linear folder symbol tinted with `color` (defaults to `Palette.iconInk` when `nil`).
    case line(Color? = nil)
    /// Two-tone blue folder mark, with an optional Git branch emblem.
    case folder(repo: Bool = false)
  }

  let icon: ProjectIcon?
  private let baseSize: CGFloat
  let fallback: Fallback
  /// Tint used for a custom built-in icon when no preset color is chosen.
  let defaultIconTint: Color
  let dynamicType: Bool
  @ScaledMetric private var scaledSize: CGFloat

  init(
    icon: ProjectIcon?,
    size: CGFloat = 18,
    fallback: Fallback = .line(),
    defaultIconTint: Color = Palette.iconInk,
    dynamicType: Bool = true,
    relativeTo textStyle: Font.TextStyle = .body
  ) {
    self.icon = icon
    self.baseSize = size
    self.fallback = fallback
    self.defaultIconTint = defaultIconTint
    self.dynamicType = dynamicType
    _scaledSize = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
  }

  private var resolvedSize: CGFloat {
    dynamicType ? min(scaledSize, baseSize * IconGrowth.largest) : baseSize
  }

  var body: some View {
    Group {
      switch icon {
      case nil:
        switch fallback {
        case .line(let tint):
          Image(icon: .folder)
            .font(.system(size: resolvedSize))
            .foregroundStyle(tint ?? Palette.iconInk)
        case .folder(let repo):
          ProjectFolderMark(size: resolvedSize, repo: repo)
        }
      case .icon(let name, let color):
        Image(icon: name.imageResource)
          .font(.system(size: resolvedSize))
          .foregroundStyle(color?.paletteColor ?? defaultIconTint)
      case .emoji(let emoji):
        Text(verbatim: emoji)
          .font(.system(size: max(10, resolvedSize * 0.84)))
          .lineLimit(1)
          .minimumScaleFactor(0.75)
          .frame(width: resolvedSize, height: resolvedSize)
      }
    }
    .accessibilityHidden(true)
  }
}
