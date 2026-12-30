import AuthenticationServices
import KettuKit
import Observation
import SwiftUI
import Synchronization
import os

/// The signed-in account's id, which every connection's hello names, readable off the main thread.
/// When backed by `KettuAccount.currentAccountId`, reads reflect sign-out and account switches
/// synchronously before any status watcher wakes.
nonisolated final class SignedInAccountId: Sendable {
  private struct State {
    var id: String?
    var override: String??
  }

  private let state: Mutex<State>
  private let live: (@Sendable () -> String?)?

  init(_ id: String?, live: (@Sendable () -> String?)? = nil) {
    self.state = Mutex(State(id: id))
    self.live = live
  }

  var value: String? {
    let snapshot = state.withLock { $0 }
    if let overridden = snapshot.override { return overridden }
    if let live { return live() }
    return snapshot.id
  }

  func set(_ value: String?) {
    state.withLock { $0.id = value }
  }

  func setOverride(_ value: String?) {
    state.withLock { $0.override = .some(value) }
  }

  var read: @Sendable () -> String? { { [self] in self.value } }
}

/// Process-wide shared `KettuAccount` and `RelayRegionService` reused by `AccountModel` and
/// standalone background wakes (`BackgroundResponder`) so overlapping background and foreground
/// paths never create competing `KettuAccount` instances or skip relay-token activation.
@MainActor
final class SharedAccountRuntime {
  let services: CloudServices
  let core: KettuAccount
  let regions: RelayRegionService
  let relayAccess: RemoteChannel.RelayAccess
  let signedInId: SignedInAccountId
  private(set) var latestStatus: AccountStatus
  private var watching: Task<Void, Never>?

  private static var cached: SharedAccountRuntime?

  static func current(for services: CloudServices = .current) -> SharedAccountRuntime {
    if let cached, cached.services == services {
      return cached
    }
    let runtime = SharedAccountRuntime(services: services)
    if services == CloudServices.current {
      cached = runtime
    }
    return runtime
  }

  private init(services: CloudServices) {
    self.services = services
    let core = KettuAccount(
      service: AccountService(base: services.account), client: AccountModel.client,
      language: { AccountModel.language })
    self.core = core
    self.latestStatus = core.launchStatus
    let signedInId = SignedInAccountId(core.launchStatus.account?.profile.id, live: { core.currentAccountId })
    self.signedInId = signedInId
    let initialPreference = RelayPreference(
      rawValue: UserDefaults.standard.string(forKey: AccountModel.preferredRelayKey))
    let initialRelayOn = UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true
    let initialActive = core.launchStatus.account != nil && initialRelayOn
    let regions = RelayRegionService(
      main: services.relay, keys: services.regionKeys,
      file: (AppGroup.container ?? URL.applicationSupportDirectory).appending(path: "relay-regions.json"),
      accessToken: { await core.accessToken(refused: $0) }, exchange: { try await core.relayToken() },
      preference: initialPreference,
      active: initialActive)
    self.regions = regions
    self.relayAccess = RemoteChannel.RelayAccess(
      main: services.relay, token: { await regions.token(refused: $0) }, regions: regions,
      allowed: { UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true })
    self.watching = Task { [weak self] in
      var lastAccountId = core.launchStatus.account?.profile.id
      for await status in core.statuses() {
        guard let self else { return }
        let changed = status != self.latestStatus
        self.latestStatus = status
        let nextId = status.account?.profile.id
        if changed {
          self.signedInId.set(nextId)
        }
        if status != .signingIn && nextId != lastAccountId {
          lastAccountId = nextId
          await self.regions.clearRelayToken()
        }
        let relayOn = UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true
        await self.regions.setActive(status.account != nil && relayOn)
      }
    }
  }
}

/// The Kettu account as the screens show it. `status` is all a screen draws from: signed out
/// (with why, after a sign-in that did not finish or one the service ended), signing in, or signed
/// in with the account's name, email, avatar, plan and what it uses. The actions run the website's
/// sign-in in the system's web sign-in, read the account again, and sign out.
@Observable
final class AccountModel {
  private(set) var status: AccountStatus

  /// The signed-in account, nil while signed out or signing in.
  var account: SignedInAccount? { status.account }
  var isSignedIn: Bool { account != nil }
  var isSigningIn: Bool { status == .signingIn }

  /// Cloud relay groups authorized for this account (from active `kr1.` relay token or `/api/v1/me`).
  var entitledRelayGroups: [RelayGroup] {
    if let tokenGroups = regionStatus.snapshot.relayTokenGroups, !tokenGroups.isEmpty {
      return tokenGroups
    }
    return account?.effectiveRelayGroups ?? []
  }

  /// Whether this signed-in account is entitled to the paid Official Relay (Pro) tier.
  var hasOfficialRelayEntitlement: Bool {
    entitledRelayGroups.contains(.official)
  }

  /// The account's page on the website, where the profile, sign-in methods, devices, subscription
  /// and deleting the account are managed.
  var manageURL: URL { core.page("/account/") }
  /// The website's list of the account's signed-in devices, where one can be signed out to make
  /// room after a sign-in stopped at the plan's device limit.
  var devicesURL: URL { core.page("/account/devices/") }
  /// The website's privacy policy.
  var privacyURL: URL { core.page("/privacy/") }
  /// The website's downloads of Kettu for computers.
  var downloadURL: URL { core.page("/download/") }
  /// Sends a problem report of this iPhone with the account; its id.
  func submitReport(bundle: Data, description: String) async throws -> String {
    try await core.submitReport(
      bundle: bundle, description: description, version: AboutView.versionAndBuild,
      platform: UIDevice.current.canonicalPlatform)
  }

  /// The Kettu website home page.
  var websiteURL: URL { core.page("/") }
  /// The website's documentation.
  var docsURL: URL { core.page("/docs/") }
  /// The website's list of releases.
  var changelogURL: URL { core.page("/changelog/") }

  /// How hosts are reached through the Kettu relay with this account's relay token.
  let relayAccess: RemoteChannel.RelayAccess
  nonisolated static let relayKey = "relayOn"
  nonisolated static let preferredRelayKey = "preferredRelay"
  /// Whether this iPhone uses the Kettu relay, kept on it; off, only its own network, VPN, or
  /// owner-hosted relays reach the computers.
  var relayOn = UserDefaults.standard.object(forKey: AccountModel.relayKey) as? Bool ?? true {
    didSet {
      UserDefaults.standard.set(relayOn, forKey: Self.relayKey)
      let active = isSignedIn && relayOn
      Task { await regions.setActive(active) }
    }
  }
  /// User-selected relay preference across automatic, official regions, and owner-hosted relays.
  var preferredRelay = RelayPreference(
    rawValue: UserDefaults.standard.string(forKey: AccountModel.preferredRelayKey)
  ) {
    didSet {
      UserDefaults.standard.set(preferredRelay.rawValue, forKey: Self.preferredRelayKey)
      let choice = preferredRelay
      Task { await regions.setPreference(choice) }
    }
  }
  /// The relay regions: the signed list, this device's round trips, the relay token and the
  /// day's report.
  let regions: RelayRegionService
  /// What Settings shows of the regions.
  let regionStatus: RelayRegionStatus
  /// The account's id for each hello, from the sign-in kept on this device until the account is read.
  let signedInId: SignedInAccountId

  @ObservationIgnored let services: CloudServices
  @ObservationIgnored private let core: KettuAccount
  @ObservationIgnored private var signing: Task<AccountStatus, Never>?
  @ObservationIgnored private var watching: Task<Void, Never>?

  init(services: CloudServices = .current) {
    self.services = services
    let runtime = SharedAccountRuntime.current(for: services)
    let core = runtime.core
    let regions = runtime.regions
    self.core = core
    // The kept sign-in at once, so the hosts of another account are folded from the first frame.
    status = runtime.latestStatus
    signedInId = runtime.signedInId
    self.regions = regions
    regionStatus = RelayRegionStatus(regions)
    relayAccess = runtime.relayAccess
    watching = Task { [weak self] in
      for await status in core.statuses() {
        #if DEBUG
          if self?.gallery != nil { continue }
        #endif
        self?.signedInId.set(status.account?.profile.id)
        self?.status = status
      }
    }
  }

  /// The status now, then each change, for what follows the account beside the screens.
  func statuses() -> AsyncStream<AccountStatus> { core.statuses() }

  /// Opens the website's sign-in in the system's web sign-in from `session`, the view's
  /// `webAuthenticationSession`, and returns how it ended.
  @discardableResult
  func signIn(using session: WebAuthenticationSession) async -> AccountStatus {
    if let signing { return await signing.value }
    let core = core
    let web: KettuAccount.WebSignIn = { @MainActor url in
      do {
        return try await session.authenticate(
          using: url, callback: .customScheme(AccountService.callbackScheme), preferredBrowserSession: .shared,
          additionalHeaderFields: [:])
      } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
        throw SignInCancelled()
      }
    }
    let client = Self.client
    let task = Task {
      await core.describe(client)
      return await core.signIn(with: web)
    }
    signing = task
    defer { signing = nil }
    let result = await task.value
    signedInId.set(result.account?.profile.id)
    await regions.setActive(result.account != nil && relayOn)
    return result
  }

  /// Closes a sign-in in progress; the app stays signed out.
  func cancelSignIn() {
    guard let signing else { return }
    signing.cancel()
    Task { await core.cancelSignIn() }
  }

  /// Reads the account again, as when a screen showing it opens or the app comes back to the
  /// front; a sign-in the service ended turns signed out with its reason.
  func refresh() async {
    #if DEBUG
      if gallery != nil { return }
    #endif
    await core.check()
  }

  /// Reads the kept sign-in again when the launch could not, as before the first unlock; true when
  /// that brought it back.
  func readStored() async -> Bool {
    await core.describe(Self.client)
    let restored = await core.readStored()
    if restored {
      let current = await core.status
      signedInId.set(current.account?.profile.id)
      await regions.setActive(current.account != nil && relayOn)
    }
    return restored
  }

  /// The clients signed in to the account, this device's marked as `current`.
  func clients() async throws -> [AccountClient] {
    #if DEBUG
      if let gallery { return gallery }
    #endif
    return try await core.clients()
  }

  /// 为当前登录账号的未登录 daemon 代签发独立设备凭证。
  func delegateDaemon(
    clientInfo: DaemonClientInfo,
    mode: DaemonDelegationMode = .new
  ) async throws -> DelegatedDaemon {
    try await core.delegateDaemon(clientInfo: clientInfo, mode: mode)
  }

  /// 回收已代签发但未成功挂载到 daemon 的 refresh token（后台非取消任务执行，不阻塞调用方）。
  func revokeDaemonInBackground(_ refreshToken: String) {
    let core = core
    Task.detached { try? await core.revokeDaemon(refreshToken) }
  }

  #if DEBUG
    /// A gallery's account and the apps signed in to it, in place of the service's; nothing is
    /// asked of the service while it shows.
    @ObservationIgnored private var gallery: [AccountClient]?

    func showGallery(_ account: SignedInAccount?, clients: [AccountClient]) {
      gallery = clients
      signedInId.setOverride(account?.profile.id)
      status = account.map { .signedIn($0) } ?? .signedOut(reason: nil, failure: nil)
    }
  #endif

  /// Signs one of the account's clients out; a computer keeps its pairings and its own network.
  func signOutClient(_ id: String) async throws {
    try await core.signOutClient(id)
  }

  /// Signs out at the service and here; hosts added directly stay on this device.
  func signOut() async {
    await regions.setActive(false)
    await core.signOut()
    signedInId.set(nil)
  }

  /// Stable installation identifier persisted in UserDefaults so re-sign-ins replace this device's entry.
  nonisolated private static let deviceIdKey = "accountDeviceId"
  /// Set once the identifier could not be read, so this launch makes none in its place.
  private static var deviceIdUnread = false

  private static var deviceId: String? {
    if let existing = AccountClientInfo.normalizedDeviceId(UserDefaults.standard.string(forKey: deviceIdKey)) {
      return existing
    }
    // Before the first unlock the one kept cannot be read, and is not to be written over.
    if !UIApplication.shared.isProtectedDataAvailable { deviceIdUnread = true }
    if deviceIdUnread { return nil }
    let created = UUID().uuidString.lowercased()
    UserDefaults.standard.set(created, forKey: deviceIdKey)
    return created
  }

  /// How the account page lists this device.
  static var client: AccountClientInfo {
    let device = UIDevice.current
    #if arch(arm64)
      let arch = "arm64"
    #else
      let arch = "x86_64"
    #endif
    return AccountClientInfo(
      name: device.model, os: device.canonicalPlatform, arch: arch,
      version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
      deviceId: deviceId)
  }

  /// The language the website's pages and the plan's name come in, as the app shows its own; a
  /// computer is told it too.
  nonisolated static var language: String {
    (ShownLanguage.code ?? Bundle.main.preferredLocalizations.first)?.hasPrefix("zh") == true ? "zh-CN" : "en"
  }
}

/// Where the app finds Kettu's services: the project's own, or in a Debug build the copies run
/// locally, named by a launch argument (`-KettuAccountURL http://localhost:47870`,
/// `-KettuRelayURL http://localhost:47871`) or the environment (`KETTU_ACCOUNT_URL`,
/// `KETTU_RELAY_URL`), with the keys of the local relay's region list
/// (`-KettuRegionKeys id=key` or `KETTU_REGION_KEYS`), which the project's relay never takes.
struct CloudServices: Equatable, Sendable {
  /// The website and its API.
  var account: URL
  /// The main relay's origin.
  var relay: String
  /// The keys the relay's region list may be signed with.
  var regionKeys = RelayRegions.keys

  static let production = CloudServices(account: AccountService.production, relay: Relay.main)

  static var current: CloudServices {
    #if DEBUG
      let given = { (argument: String, variable: String) in
        UserDefaults.standard.string(forKey: argument) ?? ProcessInfo.processInfo.environment[variable]
      }
      var services = production
      if let text = given("KettuAccountURL", "KETTU_ACCOUNT_URL") {
        if let url = AccountService.base(from: text) { services.account = url } else { invalid(text) }
      }
      if let text = given("KettuRelayURL", "KETTU_RELAY_URL") {
        if let origin = Relay.origin(of: text) { services.relay = origin } else { invalid(text) }
      }
      services.regionKeys = RelayRegions.keys(
        main: services.relay, extra: given("KettuRegionKeys", "KETTU_REGION_KEYS"))
      return services
    #else
      return production
    #endif
  }

  private static func invalid(_ text: String) {
    Logger(subsystem: "sh.kettu.ios", category: "account").error(
      "\(text, privacy: .public) is no http or https URL; using the project's service")
  }
}
