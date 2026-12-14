import Foundation

// A project's files as the host lists, reads and searches them. Paths are relative to the
// project's root, with `/` between segments on every platform.

public struct FileList: Codable, Hashable, Sendable {
  public var paths: [String]
  /// The project holds more files than the host lists; the list stops there.
  public var truncated: Bool

  public init(paths: [String], truncated: Bool) {
    self.paths = paths
    self.truncated = truncated
  }
}

public enum MediaKind: String, Codable, Sendable {
  case image, audio, video, document, other

  public init(from decoder: any Decoder) throws {
    self = MediaKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
  }
}

/// A media file as the host finds it for this device, which reads it with `media.read`.
public struct MediaFile: Codable, Hashable, Sendable {
  public var name: String
  public var kind: MediaKind
  /// From the file's first bytes, never its name.
  public var mimeType: String
  /// Bytes.
  public var size: Int
  /// Pixels, when the header holds them.
  public var width: Int?
  public var height: Int?

  public init(name: String, kind: MediaKind, mimeType: String, size: Int, width: Int? = nil, height: Int? = nil) {
    self.name = name
    self.kind = kind
    self.mimeType = mimeType
    self.size = size
    self.width = width
    self.height = height
  }
}

/// `media.read`: a part of a media file, or why the host reads none.
public enum MediaRead: Hashable, Sendable {
  /// `length` bytes from `offset`, fewer than asked when the file ends first; `media.size` is the
  /// whole file's.
  case granted(media: MediaFile, offset: Int, length: Int, bytes: Data)
  case notFound
  /// Outside the project, and not named by the session's thread.
  case forbidden
  /// Not named as media, or its bytes are none.
  case notMedia
  case unsupported(kind: String)

  init(json: JSONValue) throws {
    let kind = json["kind"]?.stringValue ?? ""
    switch kind {
    case "granted":
      guard let bytes = json["bytes"]?.bytesValue else {
        throw HostRequestError(code: "internal", message: t("The host sent a malformed answer."))
      }
      self = .granted(
        media: try (json["media"] ?? .null).decode(), offset: json["offset"]?.intValue ?? 0,
        length: json["length"]?.intValue ?? bytes.count, bytes: bytes)
    case "not_found": self = .notFound
    case "forbidden": self = .forbidden
    case "not_media": self = .notMedia
    default: self = .unsupported(kind: kind)
    }
  }
}

/// A file as `files.read` gives it. A kind this version does not know is `unsupported`.
public enum FileContent: Codable, Hashable, Sendable {
  /// `version` is the SHA-256 of the bytes; `editable` is false when they are not valid UTF-8.
  case text(path: String, size: Int, text: String, version: String, editable: Bool)
  /// Named as media, and its first bytes agree: not read here, but with `media.read`.
  case media(path: String, media: MediaFile)
  case binary(path: String, size: Int)
  /// Larger than `limit`; not read.
  case tooLarge(path: String, size: Int, limit: Int)
  case unsupported(kind: String)

  private enum Keys: String, CodingKey {
    case kind, path, size, text, version, editable, media, limit
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: Keys.self)
    let kind = try c.decode(String.self, forKey: .kind)
    switch kind {
    case "text":
      self = .text(
        path: try c.decode(String.self, forKey: .path), size: try c.decode(Int.self, forKey: .size),
        text: try c.decode(String.self, forKey: .text), version: try c.decode(String.self, forKey: .version),
        editable: try c.decode(Bool.self, forKey: .editable))
    case "media":
      self = .media(
        path: try c.decode(String.self, forKey: .path), media: try c.decode(MediaFile.self, forKey: .media))
    case "binary":
      self = .binary(path: try c.decode(String.self, forKey: .path), size: try c.decode(Int.self, forKey: .size))
    case "too-large":
      self = .tooLarge(
        path: try c.decode(String.self, forKey: .path), size: try c.decode(Int.self, forKey: .size),
        limit: try c.decode(Int.self, forKey: .limit))
    default: self = .unsupported(kind: kind)
    }
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    switch self {
    case .text(let path, let size, let text, let version, let editable):
      try c.encode("text", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(size, forKey: .size)
      try c.encode(text, forKey: .text)
      try c.encode(version, forKey: .version)
      try c.encode(editable, forKey: .editable)
    case .media(let path, let media):
      try c.encode("media", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(media, forKey: .media)
    case .binary(let path, let size):
      try c.encode("binary", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(size, forKey: .size)
    case .tooLarge(let path, let size, let limit):
      try c.encode("too-large", forKey: .kind)
      try c.encode(path, forKey: .path)
      try c.encode(size, forKey: .size)
      try c.encode(limit, forKey: .limit)
    case .unsupported(let kind):
      try c.encode(kind, forKey: .kind)
    }
  }
}

public struct FileMatch: Codable, Hashable, Sendable {
  public var path: String
  /// 1-based.
  public var line: Int
  /// The line, cut to the host's limit.
  public var text: String

  public init(path: String, line: Int, text: String) {
    self.path = path
    self.line = line
    self.text = text
  }
}

public struct FileSearch: Codable, Hashable, Sendable {
  public var matches: [FileMatch]
  /// More lines match than the host returns.
  public var truncated: Bool

  public init(matches: [FileMatch], truncated: Bool) {
    self.matches = matches
    self.truncated = truncated
  }
}

/// The parts of a project-relative path.
public enum FilePath {
  public static func name(_ path: String) -> String {
    path.lastIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path
  }

  /// "" for a file at the root.
  public static func folder(_ path: String) -> String {
    path.lastIndex(of: "/").map { String(path[..<$0]) } ?? ""
  }

  /// Every folder above the path, outermost first, so revealing a file can open them.
  public static func foldersAbove(_ path: String) -> [String] {
    var folders: [String] = []
    var index = path.startIndex
    while let slash = path[index...].firstIndex(of: "/") {
      folders.append(String(path[..<slash]))
      index = path.index(after: slash)
    }
    return folders
  }

  /// Whether the name nominates the file as a picture; its first bytes decide.
  public static func isImage(_ path: String) -> Bool {
    ["png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "ico", "svg"].contains(extensionOf(path))
  }

  /// Whether the name nominates the file as sound or video.
  public static func isPlayable(_ path: String) -> Bool {
    ["mp3", "wav", "m4a", "aac", "ogg", "oga", "opus", "flac", "weba", "mp4", "m4v", "webm", "mov", "mkv"]
      .contains(extensionOf(path))
  }

  /// Whether the name nominates a document previewable natively via QuickLook (PDF / Office / iWork).
  public static func isDocument(_ path: String) -> Bool {
    ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf", "csv"]
      .contains(extensionOf(path))
  }

  private static func extensionOf(_ path: String) -> String {
    let name = name(path)
    return name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? ""
  }
}

/// A project's files as a tree: each folder's folders, then its files, each by name.
public struct FileTree: Sendable {
  public struct Row: Hashable, Sendable, Identifiable {
    public var path: String
    public var depth: Int
    public var isFolder: Bool
    public var id: String { path }
  }

  private struct Folder: Sendable {
    var folders: [String] = []
    var files: [String] = []
  }

  private var index: [String: Folder] = ["": Folder()]

  public init(paths: [String]) {
    for path in paths {
      addFile(path)
    }
    let byName = { (a: String, b: String) in FilePath.name(a).lowercased() < FilePath.name(b).lowercased() }
    for key in index.keys {
      index[key]?.folders.sort(by: byName)
      index[key]?.files.sort(by: byName)
    }
  }

  private mutating func addFile(_ path: String) {
    let parent = FilePath.folder(path)
    addFolder(parent)
    index[parent]?.files.append(path)
  }

  private mutating func addFolder(_ path: String) {
    guard index[path] == nil else { return }
    index[path] = Folder()
    let parent = FilePath.folder(path)
    addFolder(parent)
    index[parent]?.folders.append(path)
  }

  /// The rows on screen: the root's folders and files, and the insides of the open folders.
  public func rows(open: Set<String>) -> [Row] {
    var rows: [Row] = []
    func walk(_ path: String, _ depth: Int) {
      guard let folder = index[path] else { return }
      for child in folder.folders {
        rows.append(Row(path: child, depth: depth, isFolder: true))
        if open.contains(child) { walk(child, depth + 1) }
      }
      for file in folder.files {
        rows.append(Row(path: file, depth: depth, isFolder: false))
      }
    }
    walk("", 0)
    return rows
  }
}

/// The filter's fuzzy match of a path, as the desktop ranks it.
public struct PathMatch: Hashable, Sendable {
  public var path: String
  public var score: Double
  /// Offsets into the path's unicode scalars of the matched characters, for marking them.
  public var positions: [Int]
}

public enum PathFilter {
  private static let separators: Set<Unicode.Scalar> = ["/", "-", "_", ".", " "]

  /// Whether the query's characters appear in the path in order, ignoring case, and how well:
  /// consecutive characters, characters at the start of a word and characters in the file name
  /// count for more, and a shorter path wins a tie. Nil when they do not appear.
  public static func match(_ query: String, _ path: String) -> PathMatch? {
    let q = normalize(query)
    if q.isEmpty { return PathMatch(path: path, score: 0, positions: []) }
    let scalars = Array(path.unicodeScalars)
    let lower = scalars.map(lowercase)
    // As fzf's first algorithm: forward to the end of the first full match, then back from there,
    // which settles on the shortest stretch that ends there.
    var at = 0
    for char in q {
      guard let found = lower[at...].firstIndex(of: char) else { return nil }
      at = found + 1
    }
    at -= 1
    var positions = [Int](repeating: 0, count: q.count)
    for i in stride(from: q.count - 1, through: 0, by: -1) {
      while lower[at] != q[i] { at -= 1 }
      positions[i] = at
      at -= 1
    }
    let nameStart = (scalars.dropLast().lastIndex(of: "/") ?? -1) + 1
    var score = 0.0
    for (i, index) in positions.enumerated() {
      score += 1
      if i > 0 && positions[i - 1] == index - 1 { score += 5 }
      if index == 0 || separators.contains(scalars[index - 1]) { score += 4 }
      if index >= nameStart { score += 2 }
    }
    return PathMatch(path: path, score: score - Double(scalars.count) / 1000, positions: positions)
  }

  /// The paths that match, best first, at most `limit` of them, and how many matched in all.
  public static func filter(_ query: String, _ paths: [String], limit: Int) -> (matches: [PathMatch], total: Int) {
    let matches = paths.compactMap { match(query, $0) }.sorted {
      $0.score != $1.score ? $0.score > $1.score : $0.path < $1.path
    }
    return (Array(matches.prefix(limit)), matches.count)
  }

  private static func normalize(_ query: String) -> [Unicode.Scalar] {
    query.unicodeScalars.filter { !$0.properties.isWhitespace }.map(lowercase)
  }

  private static func lowercase(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    scalar.properties.lowercaseMapping.unicodeScalars.first ?? scalar
  }
}
