import Foundation

/// Core link classification and context-menu security policy for links rendered inside selectable
/// replies (`UITextView`). Ensures `http://` and `https://` links never trigger UIKit's unconfirmed
/// live web preview or bypass `LinkConfirmation`.
public enum ReplyLinkSafety {
  public enum LinkMenuPolicy: Equatable, Sendable {
    /// Suppress context menu and preview completely (e.g. artifact links, unresolved internal links,
    /// unknown schemes, or hostless web URLs).
    case suppress
    /// Custom menu for local file-path links (`Open`, `Copy path`) with no automatic web preview.
    case localFile
    /// Custom menu for `http`/`https` web links (`Open` via `LinkConfirmation`, `Copy link`) with
    /// `preview: nil` so long-pressing never initiates an unconfirmed network preview fetch.
    case confirmedWebLink
    /// System mail actions with `preview: nil` for `mailto:` links.
    case systemMail
  }

  /// Whether `url` uses the `http` or `https` scheme (case-insensitive).
  public static func isWebScheme(_ url: URL) -> Bool {
    guard let scheme = url.scheme?.lowercased() else { return false }
    return scheme == "http" || scheme == "https"
  }

  /// Whether `url` is an `http`/`https` web link with a non-empty host that must route through
  /// `LinkConfirmation` before opening.
  public static func isConfirmableWebLink(_ url: URL) -> Bool {
    guard isWebScheme(url), let host = url.host(), !host.isEmpty else { return false }
    return true
  }

  /// Whether a reply may open `url` as a standard link (confirmable web URL, `mailto:`, or local
  /// file-path reference). Internal `kettu://` thread references and artifact links are handled
  /// separately when `threadRefs` is present.
  public static func isReplyOpenable(_ url: URL) -> Bool {
    if isConfirmableWebLink(url) { return true }
    let scheme = url.scheme?.lowercased() ?? ""
    if scheme == "mailto" || scheme == LocalFileLink.scheme { return true }
    return LocalFileLink.isLocalURL(url)
  }

  /// Determines which context-menu configuration `ReplyTextCoordinator` should present for a link
  /// that does not have an in-app `ThreadRefCard` preview.
  public static func menuPolicy(for url: URL) -> LinkMenuPolicy {
    if Artifacts.id(link: url.absoluteString) != nil { return .suppress }
    if ThreadRefs.parse(link: url.absoluteString) != nil { return .suppress }
    if LocalFileLink.isLocalURL(url) { return .localFile }
    if isConfirmableWebLink(url) { return .confirmedWebLink }
    if url.scheme?.lowercased() == "mailto" { return .systemMail }
    return .suppress
  }
}
