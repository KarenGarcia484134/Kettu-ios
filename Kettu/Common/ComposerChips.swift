import SwiftUI
import UIKit

extension NSAttributedString.Key {
  /// A mention or link the composer draws as a raised chip; its value is a `ComposerChip`.
  nonisolated static let composerChip = NSAttributedString.Key("KettuComposerChip")
}

/// What a chip in the composer draws besides its text: an icon, for a pull request or an issue the
/// "#" its number follows and its title once known, and for a long address "…" in place of its
/// path's middle. The characters it hides, such as `@`, `https://` or a path's middle, stay in the text,
/// so what is sent is what was typed.
nonisolated final class ComposerChip: NSObject {
  let icon: UIImage
  let mark: String?
  /// How many leading characters the icon stands in for.
  let hidden: Int
  /// Characters inside the token, from its start, drawn as "…" instead.
  let middle: NSRange?
  /// Where the address's path starts, from the token's start; it is drawn lighter than the host.
  let path: Int?
  /// Drawn after the text: a pull request's or issue's title.
  let trail: String?

  init(icon: UIImage, mark: String?, hidden: Int, middle: NSRange? = nil, path: Int? = nil, trail: String? = nil) {
    self.icon = icon
    self.mark = mark
    self.hidden = hidden
    self.middle = middle
    self.path = path
    self.trail = trail
  }

  static let ellipsis = "\u{2026}"

  static let padding: CGFloat = 8
  static let iconSide: CGFloat = 14
  static let gap: CGFloat = 5
  static let outset: CGFloat = 4
  static let radius: CGFloat = 9

  /// The chip for a token: a mention such as `@report.ts` or `@terminal:ab12cd34`, or a web
  /// address, which reads as its host and path and, on GitHub, as a pull request's or issue's number.
  @MainActor static func of(_ token: String, title: String? = nil) -> ComposerChip? {
    let ink = UIColor(Palette.ink3)
    func image(_ icon: ImageResource, _ color: UIColor = ink) -> UIImage {
      let config = UIImage.SymbolConfiguration(pointSize: iconSide - 1)
      return (UIImage(resource: icon).applyingSymbolConfiguration(config) ?? UIImage(resource: icon))
        .withTintColor(color, renderingMode: .alwaysOriginal)
    }
    if token.hasPrefix("@") {
      let icon: ImageResource =
        token.hasPrefix("@terminal:")
        ? .terminal
        : token.hasPrefix("@device:")
          ? .phone
          : token.hasPrefix("@page:")
            ? .browser
            : token.hasSuffix("/") ? .folder : .file
      return ComposerChip(icon: image(icon), mark: nil, hidden: 1)
    }
    guard let scheme = token.range(of: "://") else { return nil }
    let prefix = token.distance(from: token.startIndex, to: scheme.upperBound)
    if let match = token.firstMatch(of: /^https:\/\/github\.com\/[^\/]+\/[^\/]+\/(pull|issues)\/\d+/) {
      let head = token.distance(from: token.startIndex, to: match.range.upperBound)
      let number = token[..<match.range.upperBound].reversed().prefix { $0.isNumber }.count
      let pr = match.output.1 == "pull"
      return ComposerChip(
        icon: image(pr ? .pr : .dot, UIColor(Palette.ghOpen)), mark: "#",
        hidden: head - number, trail: title)
    }
    // "rfc-editor.org/…/rfc4180#section-2": the host and the path's last part, so it keeps one line.
    let text = token as NSString
    var lead = prefix
    if text.length > lead + 4, text.substring(with: NSRange(location: lead, length: 4)).lowercased() == "www." {
      lead += 4
    }
    let hostEnd = text.range(of: "/", range: NSRange(location: lead, length: text.length - lead)).location
    guard hostEnd != NSNotFound else { return ComposerChip(icon: image(.globe), mark: nil, hidden: lead) }
    let last = text.range(
      of: "/", options: .backwards, range: NSRange(location: hostEnd, length: text.length - hostEnd)
    )
    .location
    let middle = last > hostEnd + 1 ? NSRange(location: hostEnd + 1, length: last - hostEnd - 1) : nil
    return ComposerChip(icon: image(.globe), mark: nil, hidden: lead, middle: middle, path: hostEnd)
  }
}

/// A paragraph of the composer that draws its chips' raised boxes and icons under the text.
nonisolated final class ComposerChipFragment: NSTextLayoutFragment {
  override var renderingSurfaceBounds: CGRect {
    super.renderingSurfaceBounds.insetBy(dx: -2, dy: -ComposerChip.outset - 2)
  }

  override func draw(at point: CGPoint, in context: CGContext) {
    for line in textLineFragments {
      let string = line.attributedString
      let origin = CGPoint(x: point.x + line.typographicBounds.minX, y: point.y + line.typographicBounds.minY)
      string.enumerateAttribute(.composerChip, in: line.characterRange) { value, range, _ in
        guard let chip = value as? ComposerChip,
          let font = string.attribute(.font, at: NSMaxRange(range) - 1, effectiveRange: nil) as? UIFont
        else { return }
        // The whole token in the paragraph, of which this line may hold a part.
        var token = NSRange()
        _ = string.attribute(
          .composerChip, at: range.location, longestEffectiveRange: &token,
          in: NSRange(location: 0, length: string.length))
        let endsHere = NSMaxRange(range) == NSMaxRange(token)
        let start = line.locationForCharacter(at: range.location).x
        // Measured from the last character's own end, so the room kerned after it is the chip's.
        let lastIndex = NSMaxRange(range) - 1
        let lastText = (string.string as NSString).substring(with: NSRange(location: lastIndex, length: 1))
        let lastFont = string.attribute(.font, at: lastIndex, effectiveRange: nil) as? UIFont ?? font
        let textEnd =
          line.locationForCharacter(at: lastIndex).x
          + (lastText as NSString).size(withAttributes: [.font: lastFont]).width
        let room = string.attribute(.kern, at: lastIndex, effectiveRange: nil) as? CGFloat ?? 0
        let end = textEnd + (endsHere ? room : 0)
        let baseline = origin.y + line.glyphOrigin.y
        let box = CGRect(
          x: origin.x + start, y: baseline - font.ascender - ComposerChip.outset, width: end - start,
          height: font.ascender - font.descender + ComposerChip.outset * 2)
        let path = UIBezierPath(roundedRect: box, cornerRadius: ComposerChip.radius).cgPath
        context.saveGState()
        context.setShadow(
          offset: CGSize(width: 0, height: 0.5), blur: 1.5, color: UIColor.black.withAlphaComponent(0.08).cgColor)
        context.setFillColor(UIColor(Palette.card).cgColor)
        context.addPath(path)
        context.fillPath()
        context.restoreGState()
        context.setStrokeColor(UIColor(Palette.line).cgColor)
        context.setLineWidth(0.5)
        context.addPath(path)
        context.strokePath()
        let side = ComposerChip.iconSide
        let iconRect = CGRect(x: box.minX + ComposerChip.padding, y: box.midY - side / 2, width: side, height: side)
        UIGraphicsPushContext(context)
        chip.icon.draw(in: iconRect)
        if let mark = chip.mark {
          let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Palette.ink)]
          (mark as NSString).draw(
            at: CGPoint(x: iconRect.maxX + ComposerChip.gap, y: baseline - font.ascender), withAttributes: attributes)
        }
        let light: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor(Palette.ink3)]
        if let middle = chip.middle {
          // Drawn up to the path's last "/", which is shown, in the room left before it.
          let at = token.location + NSMaxRange(middle)
          if NSLocationInRange(at, line.characterRange) {
            let width = (ComposerChip.ellipsis as NSString).size(withAttributes: light).width
            (ComposerChip.ellipsis as NSString).draw(
              at: CGPoint(x: origin.x + line.locationForCharacter(at: at).x - width, y: baseline - font.ascender),
              withAttributes: light)
          }
        }
        if let trail = chip.trail, endsHere {
          (trail as NSString).draw(
            at: CGPoint(x: origin.x + textEnd + ComposerChip.gap, y: baseline - font.ascender), withAttributes: light)
        }
        UIGraphicsPopContext()
      }
    }
    super.draw(at: point, in: context)
  }
}

extension ComposerChip {
  /// Lays a chip out over `range` of `storage`: the hidden lead shrunk to nothing, room for the
  /// icon and padding at both ends.
  @MainActor static func apply(_ chip: ComposerChip, to storage: NSTextStorage, range: NSRange, font: UIFont) {
    guard range.length > chip.hidden else { return }
    storage.addAttribute(.composerChip, value: chip, range: range)
    storage.addAttribute(.foregroundColor, value: UIColor(Palette.ink), range: range)
    if let path = chip.path, path < range.length {
      storage.addAttribute(
        .foregroundColor, value: UIColor(Palette.ink3),
        range: NSRange(location: range.location + path, length: range.length - path))
    }
    hide(NSRange(location: range.location, length: chip.hidden), in: storage, font: font)
    var lead = padding + iconSide + gap
    if let mark = chip.mark { lead += (mark as NSString).size(withAttributes: [.font: font]).width }
    storage.addAttribute(.kern, value: lead, range: NSRange(location: range.location + chip.hidden - 1, length: 1))
    if let middle = chip.middle, middle.location > chip.hidden, NSMaxRange(middle) < range.length {
      hide(NSRange(location: range.location + middle.location, length: middle.length), in: storage, font: font)
      let width = (ellipsis as NSString).size(withAttributes: [.font: font]).width
      storage.addAttribute(
        .kern, value: width, range: NSRange(location: range.location + middle.location - 1, length: 1))
    }
    var end = padding
    if let trail = chip.trail { end += gap + (trail as NSString).size(withAttributes: [.font: font]).width }
    storage.addAttribute(.kern, value: end, range: NSRange(location: NSMaxRange(range) - 1, length: 1))
  }

  @MainActor private static func hide(_ range: NSRange, in storage: NSTextStorage, font: UIFont) {
    storage.addAttribute(.font, value: font.withSize(0.01), range: range)
    storage.addAttribute(.foregroundColor, value: UIColor.clear, range: range)
  }

  /// The web addresses in `text`, as whole words.
  static func links(in text: String) -> [String] {
    text.split(whereSeparator: \.isWhitespace).map(String.init).filter {
      ($0.hasPrefix("https://") || $0.hasPrefix("http://")) && $0.count > 10
    }
  }
}
