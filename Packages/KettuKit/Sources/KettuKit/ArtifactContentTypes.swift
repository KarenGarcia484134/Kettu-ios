import Foundation

/// The types Kettu shows with a viewer of its own: an artifact made from one holds only its
/// content, in the file the type names, with its pictures beside it.
public enum ArtifactTypeName: String, Sendable {
  case document, slides

  /// The newest format of each type's content this app can show.
  public var format: Int { 1 }

  /// The file holding the content.
  public var entry: String {
    switch self {
    case .document: "document.md"
    case .slides: "slides.json"
    }
  }
}

/// A deck, `slides.json`: each slide a layout and its text, with pictures under `images/`.
public struct SlideDeck: Decodable, Hashable, Sendable {
  public enum Theme: String, Decodable, Sendable {
    case light, dark
  }

  public var title: String?
  public var theme: Theme
  /// "16:9" or "4:3".
  public var aspect: String?
  public var slides: [Slide]

  enum CodingKeys: String, CodingKey { case title, theme, aspect, slides }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    title = try c.decodeIfPresent(String.self, forKey: .title)
    theme = try c.decodeIfPresent(Theme.self, forKey: .theme) ?? .light
    aspect = try c.decodeIfPresent(String.self, forKey: .aspect)
    slides = try c.decode([Slide].self, forKey: .slides)
  }

  public static func parse(_ data: Data) throws -> SlideDeck { try JSONDecoder().decode(SlideDeck.self, from: data) }

  /// A slide's size in CSS pixels, which it is laid out at and scaled from.
  public var size: (width: Double, height: Double) { aspect == "4:3" ? (960, 720) : (1280, 720) }
}

public struct Slide: Decodable, Hashable, Sendable {
  public enum Layout: Hashable, Sendable {
    case title(title: String, subtitle: String?)
    case section(title: String, subtitle: String?)
    case bullets(title: String, bullets: [Bullet], image: String?, alt: String?)
    case twoColumn(title: String?, left: Column, right: Column)
    case image(title: String?, image: String, alt: String, caption: String?)
    case quote(quote: String, attribution: String?)
    case stats(title: String?, stats: [Stat])
    case table(title: String?, columns: [String], rows: [[String]])
  }

  /// A point, with points of its own under it.
  public struct Bullet: Decodable, Hashable, Sendable {
    public var text: String
    public var bullets: [String]

    enum CodingKeys: String, CodingKey { case text, bullets }

    public init(from decoder: any Decoder) throws {
      if let text = try? decoder.singleValueContainer().decode(String.self) {
        self.text = text
        bullets = []
        return
      }
      let c = try decoder.container(keyedBy: CodingKeys.self)
      text = try c.decode(String.self, forKey: .text)
      bullets = try c.decodeIfPresent([String].self, forKey: .bullets) ?? []
    }
  }

  public struct Column: Decodable, Hashable, Sendable {
    public var heading: String?
    public var text: String?
    public var bullets: [Bullet]?
  }

  public struct Stat: Decodable, Hashable, Sendable {
    public var value: String
    public var label: String?
  }

  public var layout: Layout

  enum CodingKeys: String, CodingKey {
    case layout, title, subtitle, bullets, image, alt, left, right, caption, quote, attribution, stats, columns, rows
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    func text(_ key: CodingKeys) throws -> String? { try c.decodeIfPresent(String.self, forKey: key) }
    switch try c.decode(String.self, forKey: .layout) {
    case "title":
      layout = .title(title: try c.decode(String.self, forKey: .title), subtitle: try text(.subtitle))
    case "section":
      layout = .section(title: try c.decode(String.self, forKey: .title), subtitle: try text(.subtitle))
    case "bullets":
      layout = .bullets(
        title: try c.decode(String.self, forKey: .title), bullets: try c.decode([Bullet].self, forKey: .bullets),
        image: try text(.image), alt: try text(.alt))
    case "two-column":
      layout = .twoColumn(
        title: try text(.title), left: try c.decode(Column.self, forKey: .left),
        right: try c.decode(Column.self, forKey: .right))
    case "image":
      layout = .image(
        title: try text(.title), image: try c.decode(String.self, forKey: .image), alt: try text(.alt) ?? "",
        caption: try text(.caption))
    case "quote":
      layout = .quote(quote: try c.decode(String.self, forKey: .quote), attribution: try text(.attribution))
    case "stats":
      layout = .stats(title: try text(.title), stats: try c.decode([Stat].self, forKey: .stats))
    case "table":
      layout = .table(
        title: try text(.title), columns: try c.decode([String].self, forKey: .columns),
        rows: try c.decode([[String]].self, forKey: .rows))
    case let other:
      throw DecodingError.dataCorruptedError(forKey: .layout, in: c, debugDescription: "Unknown layout \(other)")
    }
  }

  /// The pictures it shows, by path.
  public var images: [String] {
    switch layout {
    case .bullets(_, _, let image?, _), .image(_, let image, _, _): [image]
    default: []
    }
  }
}
