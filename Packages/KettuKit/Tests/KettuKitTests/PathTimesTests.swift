import Foundation
import Testing

@testable import KettuKit

@Suite struct PathRanking {
  private let direct = PathRef(key: "direct 192.168.1.20 47123", relay: false)
  private let relay = PathRef(key: "relay https://relay.kettu.sh", relay: true)
  private let region = PathRef(key: "relay https://hk-1.relay.kettu.sh", relay: true)

  @Test func takesTheMedianOfTheLastFiveSamples() {
    var times = PathTimes()
    #expect(times.rtt(relay.key) == nil)
    for ms in [10, 20, 30, 40, 50, 60] { times.sample(relay.key, .milliseconds(ms)) }
    #expect(times.rtt(relay.key) == 40)
    var even = PathTimes()
    even.sample(direct.key, .milliseconds(10))
    even.sample(direct.key, .milliseconds(30))
    #expect(even.rtt(direct.key) == 20)
  }

  @Test func saysWhenASampleIsOverTwiceTheMedian() {
    var times = PathTimes()
    #expect(times.sample(relay.key, .milliseconds(40)) == false)
    #expect(times.sample(relay.key, .milliseconds(80)) == false)
    #expect(times.sample(relay.key, .milliseconds(121)) == true)
  }

  @Test func doublesARecentFailureUpToThreeTimes() {
    let now = ContinuousClock.now
    var times = PathTimes()
    times.sample(relay.key, .milliseconds(10))
    times.failed(relay.key, at: now)
    #expect(times.score(relay, at: now) == 20)
    for _ in 0..<4 { times.failed(relay.key, at: now) }
    #expect(times.score(relay, at: now) == 80)
    // Failures older than ten minutes no longer count.
    #expect(times.score(relay, at: now + .seconds(601)) == 10)
  }

  @Test func ranksAPathWithoutARelayFirstWhenRoundTripsAreClose() {
    var times = PathTimes()
    times.sample(relay.key, .milliseconds(100))
    times.sample(direct.key, .milliseconds(115))
    #expect(times.rank([relay, direct]) == [direct, relay])
    var slower = PathTimes()
    slower.sample(relay.key, .milliseconds(100))
    slower.sample(direct.key, .milliseconds(130))
    #expect(slower.rank([direct, relay]) == [relay, direct])
  }

  @Test func ranksPathsWithoutARoundTripLastInTheirOrder() {
    var times = PathTimes()
    times.sample(region.key, .milliseconds(50))
    #expect(times.rank([direct, relay, region]) == [region, direct, relay])
  }

  @Test func movesOnlyToAClearlyFasterPathOrOffAFailingOne() {
    var times = PathTimes()
    times.sample(relay.key, .milliseconds(100))
    times.sample(region.key, .milliseconds(71))
    #expect(!times.shouldMove(from: relay, to: region, failing: false))
    #expect(times.shouldMove(from: relay, to: region, failing: true))
    times.sample(direct.key, .milliseconds(70))
    #expect(times.shouldMove(from: relay, to: direct, failing: false))
    #expect(!times.shouldMove(from: relay, to: relay, failing: true))
    // Without a round trip for the best path there is nothing to compare; without one for the
    // current, any measured path is better.
    let unknown = PathRef(key: "direct 10.0.0.2 47123", relay: false)
    #expect(!times.shouldMove(from: relay, to: unknown, failing: false))
    #expect(times.shouldMove(from: unknown, to: relay, failing: false))
  }

  @Test func enforcesTwoMinuteCooldownAfterLastCompareOnlyForSlowPing() {
    let t0 = ContinuousClock.now
    var schedule = CompareSchedule()
    #expect(schedule.slowGap == .seconds(120))
    // 从未比较过时，首次慢 ping 立即触发
    #expect(schedule.slowPingDelay(at: t0) == .zero)

    // 一次比较在 t0 开始后，30 秒内再次慢 ping 必须延迟到满 120 秒（即剩余 90 秒）
    schedule.started(at: t0)
    #expect(schedule.slowPingDelay(at: t0 + .seconds(30)) == .seconds(90))
    #expect(schedule.slowPingDelay(at: t0 + .seconds(119)) == .seconds(1))
    // 达到或超过 120 秒后立刻允许再次比较
    #expect(schedule.slowPingDelay(at: t0 + .seconds(120)) == .zero)
    #expect(schedule.slowPingDelay(at: t0 + .seconds(180)) == .zero)

    // 切网、回到前台、路径失败等主动事件始终零等待，不受 2 分钟冷却限制
    #expect(schedule.immediateDelay() == .zero)
  }

  @Test func identifiesPrivateLANAndPublicDirectAddressesForCellularFiltering() {
    // 私有 IPv4、链路本地、回环、ULA IPv6、链路本地 IPv6、IPv4 映射私网与 .local 域名均跳过
    for host in [
      "10.0.0.1", "172.16.0.5", "172.31.255.254", "192.168.1.20", "169.254.10.2", "127.0.0.1",
      "fd12:3456:789a::1", "fc00::1", "fe80::1%en0", "[fd00::42]", "::1", "::ffff:192.168.1.8",
      "studio.local", "Studio.LOCAL.", "localhost",
    ] {
      #expect(DirectAddress(host: host, port: 47123).isPrivateLAN == true, "预期 \(host) 被识别为私有局域网地址")
    }

    // 公网 IPv4、非私有 172 段、公网 IPv6、公网域名均保留直连尝试
    for host in [
      "203.0.113.7", "172.15.0.1", "172.32.0.1", "1.1.1.1", "2606:4700:4700::1111", "frp.example.com",
    ] {
      #expect(DirectAddress(host: host, port: 47123).isPrivateLAN == false, "预期 \(host) 保留为公网地址")
    }
  }
}
