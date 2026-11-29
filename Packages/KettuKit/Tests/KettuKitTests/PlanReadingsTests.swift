import Foundation
import Testing

@testable import KettuKit

@Suite struct PlanReadingsTests {
  private func agent(
    _ id: String, kind: String = "account", email: String? = "me@example.com", label: String = "Claude Max",
    limits: [(window: String, used: Double, at: Double)]
  ) throws -> AgentStatus {
    let windows = limits.map {
      #"{"window":"\#($0.window)","label":"\#($0.window)","usedPercent":\#($0.used),"resetsAt":null,"state":"ok","observedAt":\#($0.at)}"#
    }
    let account = #"{"kind":"\#(kind)","label":"\#(label)","email":\#(email.map { "\"\($0)\"" } ?? "null")}"#
    let json = #"{"id":"\#(id)","name":"\#(id)","state":"ready","account":\#(account),"limits":[\#(windows.joined(separator: ","))]}"#
    return try JSONDecoder().decode(AgentStatus.self, from: Data(json.utf8))
  }

  @Test func oneAccountOnTwoComputersTakesTheNewestReadingWhole() throws {
    let older = try agent("claude-code~personal", limits: [("seven_day", 46, 100), ("seven_day_overage", 100, 100)])
    let newer = try agent("claude-code", email: "Me@Example.com", limits: [("seven_day", 65, 200)])
    let readings = PlanReadings(hosts: [("mason", [older]), ("friend", [newer])])
    #expect(older.accountKey == newer.accountKey)
    #expect(readings.limits(of: older).map(\.window) == ["seven_day"])
    #expect(readings.limits(of: older).first?.usedPercent == 65)
    #expect(readings.reading(try #require(older.accountKey))?.hostId == "friend")
  }

  @Test func accountsThatCannotBeToldKeepTheirOwn() throws {
    let key = try agent("claude-code", kind: "api_key", limits: [("seven_day", 10, 300)])
    let noEmail = try agent("codex", email: nil, label: "ChatGPT Plus", limits: [("seven_day", 20, 300)])
    let other = try agent("codex~work", email: nil, label: "ChatGPT Plus", limits: [("seven_day", 90, 400)])
    let readings = PlanReadings(hosts: [("a", [key, noEmail]), ("b", [other])])
    #expect(key.accountKey == nil && noEmail.accountKey == nil)
    #expect(readings.limits(of: noEmail).first?.usedPercent == 20)
  }

  @Test func anotherPlanOfTheSameEmailIsAnotherAccount() throws {
    let max = try agent("claude-code", limits: [("seven_day", 10, 100)])
    let team = try agent("claude-code~work", label: "Claude Team", limits: [("seven_day", 80, 200)])
    #expect(max.accountKey != team.accountKey)
    #expect(PlanReadings(hosts: [("a", [max, team])]).limits(of: max).first?.usedPercent == 10)
  }

  @Test func theWidgetsKeepAnAccountOnTwoComputersOnce() throws {
    let older = try agent("claude-code~personal", limits: [("seven_day", 46, 100)])
    let newer = try agent("claude-code", limits: [("seven_day", 65, 200)])
    let snapshot = UsageSnapshot(hosts: [("mason", [older]), ("friend", [newer])], previous: nil)
    #expect(snapshot.accounts.count == 1)
    #expect(snapshot.accounts.first?.hostId == "friend")
    #expect(snapshot.accounts.first?.limit.usedPercent == 65)
  }
}
