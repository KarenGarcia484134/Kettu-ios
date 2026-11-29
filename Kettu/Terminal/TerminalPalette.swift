import KettuTerminal
import SwiftUI
import UIKit

/// The terminal's colors: the desktop terminal's dark ANSI palette on a near-black ground in both
/// appearances, with the fox orange cursor.
enum TerminalPalette {
  /// Black, red, green, yellow, blue, magenta, cyan, white, then their bright forms.
  private static let darkANSI: [UInt32] = [
    0x3A3A3A, 0xF07167, 0x5BB98A, 0xD9A441, 0x7FA8E8, 0xD88BD0, 0x6CC0D2, 0xD4D4D4,
    0x6B6B6B, 0xF4948C, 0x7FCCA4, 0xE5BD6A, 0x9FBFF0, 0xE3A9DD, 0x90D2E0, 0xECECEC,
  ]

  /// The selection: the info blue, see-through.
  static let selection = Color(hex: 0x7FA8E8)
  static let selectionOpacity = 0.28

  /// The terminal's page and its text.
  static let ground = Color(hex: 0x111214)
  static let text = Color(hex: 0xD7DAE0)
  /// Over the output while the terminal is locked.
  static let lockVeil = Color(light: 0xFFFFFF, 0.30, dark: 0x000000, 0.30)

  /// Puts the theme's colors on a terminal for its current appearance.
  static func apply(to view: TerminalView) {
    view.installColors(darkANSI.map(terminalColor))
    let background = UIColor(ground)
    let foreground = UIColor(text)
    view.nativeBackgroundColor = background
    view.backgroundColor = background
    view.nativeForegroundColor = foreground
    view.caretColor = UIColor(Palette.fox)
    view.caretTextColor = .white
    view.selectedTextBackgroundColor = UIColor(selection).withAlphaComponent(selectionOpacity)
  }

  private static func terminalColor(_ hex: UInt32) -> SwiftTerm.Color {
    // SwiftTerm takes 16-bit channels.
    SwiftTerm.Color(
      red: UInt16((hex >> 16) & 0xFF) * 257, green: UInt16((hex >> 8) & 0xFF) * 257, blue: UInt16(hex & 0xFF) * 257)
  }
}
