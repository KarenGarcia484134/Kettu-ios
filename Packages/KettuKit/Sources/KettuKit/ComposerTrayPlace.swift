import Foundation

/// Layout priority tiers and accessibility formatting for the composer footer's leading place row.
///
/// Within the outer tray row, status and metric pills keep higher priority than the flexible place
/// block so context usage and cache alerts never clip. Inside the place block, the project folder
/// name takes precedence over the host name so narrow widths and cache-alert states truncate the
/// computer name first and keep the project folder readable.
public enum ComposerTrayPlaceLayout {
  /// Priority of the flexible gap separating the leading place block from trailing status items.
  public static let spacerPriority: Double = -1
  /// Priority of the leading place block inside the outer tray row.
  public static let placePriority: Double = 0
  /// Priority of the Bot managed-projects button inside the outer tray row (above host, below metrics).
  public static let botProjectsPriority: Double = 0.5
  /// Priority of the trailing online metrics group (plan limits, cache alert, context usage).
  public static let metricsPriority: Double = 1
  /// Priority of the trailing offline/reconnecting connection badge.
  public static let connectionBadgePriority: Double = 2

  /// Priority of the computer name inside the leading place block (truncates first when tight).
  public static let hostNamePriority: Double = 0
  /// Priority of the project folder name inside the leading place block (stays readable over host name).
  public static let projectNamePriority: Double = 1
  /// Priority of fixed-size host and folder icons so they never compress.
  public static let iconPriority: Double = 2

  /// Formats a concise VoiceOver label combining the computer name and project name.
  public static func accessibilityLabel(hostName: String, projectName: String?) -> String {
    let trimmedHost = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedProject = projectName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    switch (trimmedHost.isEmpty, trimmedProject.isEmpty) {
    case (false, false):
      return "\(trimmedHost), \(trimmedProject)"
    case (false, true):
      return trimmedHost
    case (true, false):
      return trimmedProject
    case (true, true):
      return ""
    }
  }
}

/// Resolved full workspace location details displayed in the Session info sheet.
public struct SessionLocationInfo: Equatable, Sendable {
  public let hostName: String
  public let projectName: String?
  public let projectPath: String?
  public let worktreePath: String?
  public let branch: String?

  public init(
    hostName: String,
    projectName: String?,
    projectPath: String?,
    worktreePath: String?,
    branch: String?
  ) {
    self.hostName = hostName
    self.projectName = projectName
    self.projectPath = projectPath
    self.worktreePath = worktreePath
    self.branch = branch
  }

  /// Whether any location row has content worth displaying.
  public var hasAnyDetail: Bool {
    !hostName.isEmpty || projectName != nil || projectPath != nil || worktreePath != nil || branch != nil
  }

  /// Whether the project name or full project path should be shown.
  public var showsProjectDetail: Bool {
    projectName != nil || projectPath != nil
  }

  /// Whether the full project path adds detail beyond `projectName` and should render on its own line.
  public var showsSeparatePath: Bool {
    guard let projectPath, let projectName else { return false }
    return projectName != projectPath
  }

  /// Normalizes a session path for display in Session info while preserving full POSIX, Windows
  /// drive, and UNC paths and stripping redundant trailing separators outside roots.
  public static func normalizePath(_ rawPath: String) -> String {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "" }

    if trimmed.allSatisfy({ $0 == "/" }) { return "/" }
    if trimmed.allSatisfy({ $0 == "\\" }) { return trimmed.count >= 2 ? "\\\\" : "\\" }
    if trimmed.allSatisfy({ $0 == "/" || $0 == "\\" }) { return String(trimmed.first!) }

    if isWindowsDriveRoot(trimmed) {
      return String(trimmed.prefix(3))
    }

    var end = trimmed.endIndex
    while end > trimmed.startIndex {
      let prev = trimmed.index(before: end)
      let ch = trimmed[prev]
      if ch == "/" || ch == "\\" {
        end = prev
      } else {
        break
      }
    }
    return String(trimmed[..<end])
  }

  /// Resolves clean host, project, worktree, and branch values for the Session info sheet.
  public static func resolve(
    hostName: String,
    projectName: String?,
    projectPath: String?,
    folderPath: String?,
    branch: String?
  ) -> SessionLocationInfo {
    let cleanHost = hostName.trimmingCharacters(in: .whitespacesAndNewlines)
    let normalizedProjectPath = projectPath.map(normalizePath).flatMap { $0.isEmpty ? nil : $0 }

    let explicitProjectName = projectName?.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedProjectName: String?
    if let explicitProjectName, !explicitProjectName.isEmpty {
      resolvedProjectName = explicitProjectName
    } else if let normalizedProjectPath {
      resolvedProjectName = pathBasename(normalizedProjectPath)
    } else {
      resolvedProjectName = nil
    }

    let normalizedFolderPath = folderPath.map(normalizePath).flatMap { $0.isEmpty ? nil : $0 }
    let resolvedWorktreePath: String?
    if let normalizedFolderPath, normalizedFolderPath != normalizedProjectPath {
      resolvedWorktreePath = normalizedFolderPath
    } else {
      resolvedWorktreePath = nil
    }

    let cleanBranch = branch?.trimmingCharacters(in: .whitespacesAndNewlines)
    return SessionLocationInfo(
      hostName: cleanHost,
      projectName: resolvedProjectName,
      projectPath: normalizedProjectPath,
      worktreePath: resolvedWorktreePath,
      branch: cleanBranch?.isEmpty == false ? cleanBranch : nil
    )
  }

  /// Matches a Windows drive root such as `C:\`, `C:/`, or `D:\\\` with no trailing path segment.
  private static func isWindowsDriveRoot(_ path: String) -> Bool {
    guard path.count >= 3 else { return false }
    let chars = Array(path)
    guard chars[0].isASCII && chars[0].isLetter, chars[1] == ":" else { return false }
    return chars.dropFirst(2).allSatisfy { $0 == "/" || $0 == "\\" }
  }

  /// Extracts the last path component across both POSIX and Windows separators.
  private static func pathBasename(_ normalizedPath: String) -> String {
    if normalizedPath == "/" || normalizedPath == "\\" || normalizedPath == "\\\\" || isWindowsDriveRoot(normalizedPath)
    {
      return normalizedPath
    }
    if let index = normalizedPath.lastIndex(where: { $0 == "/" || $0 == "\\" }) {
      let tail = normalizedPath[normalizedPath.index(after: index)...]
      if !tail.isEmpty { return String(tail) }
    }
    return normalizedPath
  }
}
