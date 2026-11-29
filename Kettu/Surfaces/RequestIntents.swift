import AppIntents
import Foundation
import KettuKit

/// What answers a request from the Live Activity, set by the app at launch: the intents run in the
/// app, as a notification's actions do, so the widgets never reach a host.
enum LiveAnswers {
  nonisolated(unsafe) static var answer: (@MainActor (PushNotice, Bool) async -> Void)?
  /// 灵动岛与锁屏快捷选项回调（支持单选提问索引提交与权限任意 optionId 提交）。
  nonisolated(unsafe) static var answerOption: (@MainActor (PushNotice, String, Bool, Bool) async -> Void)?

  /// The request as the intents carry it.
  nonisolated static func encode(_ notice: PushNotice) -> String {
    (try? JSONEncoder().encode(notice)).map { String(decoding: $0, as: UTF8.self) } ?? ""
  }

  @MainActor static func perform(_ text: String, allow: Bool) async {
    guard let notice = try? JSONDecoder().decode(PushNotice.self, from: Data(text.utf8)) else { return }
    await answer?(notice, allow)
  }

  @MainActor static func performOption(_ text: String, optionId: String, isQuestion: Bool, allows: Bool) async {
    guard let notice = try? JSONDecoder().decode(PushNotice.self, from: Data(text.utf8)) else { return }
    await answerOption?(notice, optionId, isQuestion, allows)
  }
}

/// Allow once, from the Live Activity; iOS unlocks the phone for it first.
struct AllowRequestIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Allow once"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Request") var request: String

  init() {}

  init(_ notice: PushNotice) {
    request = LiveAnswers.encode(notice)
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.perform(request, allow: true)
    return .result()
  }
}

/// Deny, from the Live Activity, without unlocking the phone.
struct DenyRequestIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Deny"
  static let isDiscoverable = false

  @Parameter(title: "Request") var request: String

  init() {}

  init(_ notice: PushNotice) {
    request = LiveAnswers.encode(notice)
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.perform(request, allow: false)
    return .result()
  }
}

/// 在灵动岛或锁屏实时活动中直接提交单选提问卡片的某个选项（无需打开 App）。
struct AnswerQuestionOptionIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Answer question"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Request") var request: String
  @Parameter(title: "Option") var optionId: String

  init() {}

  init(_ notice: PushNotice, optionId: String) {
    self.request = LiveAnswers.encode(notice)
    self.optionId = optionId
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.performOption(request, optionId: optionId, isQuestion: true, allows: false)
    return .result()
  }
}

/// 在灵动岛或锁屏实时活动中提交指定权限选项（如允许一次、本项目始终允许）；允许类操作要求系统解锁。
struct AnswerPermissionOptionIntent: LiveActivityIntent {
  static let title: LocalizedStringResource = "Answer permission"
  static let isDiscoverable = false
  static let authenticationPolicy = IntentAuthenticationPolicy.requiresAuthentication

  @Parameter(title: "Request") var request: String
  @Parameter(title: "Option") var optionId: String
  @Parameter(title: "Allows") var allows: Bool

  init() {}

  init(_ notice: PushNotice, optionId: String, allows: Bool) {
    self.request = LiveAnswers.encode(notice)
    self.optionId = optionId
    self.allows = allows
  }

  func perform() async throws -> some IntentResult {
    await LiveAnswers.performOption(request, optionId: optionId, isQuestion: false, allows: allows)
    return .result()
  }
}
