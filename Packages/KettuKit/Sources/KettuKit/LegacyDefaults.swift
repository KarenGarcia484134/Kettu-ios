import Foundation

/// What older builds kept in the app's defaults and this one no longer reads.
public enum LegacyDefaults {
  /// Whether the demo was on; the demo and its sample hosts are gone.
  static let keys = ["demo"]

  public static func remove(from defaults: UserDefaults) {
    for key in keys { defaults.removeObject(forKey: key) }
  }
}
