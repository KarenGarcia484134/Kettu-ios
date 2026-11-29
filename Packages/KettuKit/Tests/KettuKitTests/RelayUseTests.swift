import Foundation
import Testing

@testable import KettuKit

@Suite struct RelayUseTests {
  private let main = "https://relay.kettu.sh"
  private let hk = "https://hk.relay.kettu.sh"
  private let shanghaiIP = "https://203.0.113.10:7443"
  private let ownA = "https://relay.example.com"
  private let ownB = "https://203.0.113.7:7443"
  private let lan = DirectAddress(host: "192.168.1.8", port: 51760)

  @Test func ownRelayActiveWhileSignedInAndKettuRelayOn() {
    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: ownA)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.kettuOrigins.isEmpty)
    #expect(use.ownOrigins == [ownA])
    #expect(use.hasOwnRelay)
    #expect(use.summary == .own([ownA]))
    #expect(use.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])
  }

  @Test func ownRelayActiveEvenWhenKettuRelayToggleIsOff() {
    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: ownA)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.summary == .own([ownA]))
    #expect(use.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])
  }

  @Test func ownRelayActiveWhileSignedOutOrLocalOnly() {
    let use = RelayUse(
      isSignedIn: false,
      kettuRelayOn: false,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownB, region: nil), ownRelay: ownB)
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.summary == .own([ownB]))
    #expect(use.ownRelays == [OwnRelayStatus(origin: ownB, state: .inUse)])
    #expect(use.ownRelays.first?.name == "203.0.113.7:7443")
  }

  @Test func officialKettuRelayActiveIncludesMainDomainAndIPRegions() {
    let use = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: main, region: nil), ownRelay: nil),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: hk, region: "Hong Kong"), ownRelay: nil),
        // 中国大陆等裸 IP 官方区域节点携带非空 region，不应被误判为自建中继。
        RelayHostSnapshot(state: .connected, reach: .relay(origin: shanghaiIP, region: "Shanghai"), ownRelay: nil),
      ],
      main: main)

    #expect(use.isConnected)
    #expect(use.ownOrigins.isEmpty)
    #expect(!use.hasOwnRelay)
    #expect(use.kettuOrigins == [main, hk, shanghaiIP])
    #expect(use.summary == .kettu([shanghaiIP, hk, main].sorted()))
  }

  @Test func directOnLANWithAndWithoutOwnRelayConfigured() {
    // 已登录 + 官方开 + 直连（配置了自建中继）：中继确实未在使用。
    let directWithOwnSignedIn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownA)],
      main: main)
    #expect(!directWithOwnSignedIn.isConnected)
    #expect(directWithOwnSignedIn.hasOwnRelay)
    #expect(directWithOwnSignedIn.summary == .standby)
    #expect(directWithOwnSignedIn.ownRelays == [OwnRelayStatus(origin: ownA, state: .standby)])

    // 未登录 + 直连（配置了自建中继）：不需要账号，处于未在中继状态。
    let directWithOwnSignedOut = RelayUse(
      isSignedIn: false,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownA)],
      main: main)
    #expect(directWithOwnSignedOut.summary == .standby)

    // 已登录 + 官方关 + 直连（配置了自建中继）：自建中继仍待命，而非全部关闭。
    let directWithOwnToggleOff = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownA)],
      main: main)
    #expect(directWithOwnToggleOff.summary == .standby)

    // 未配置自建中继 + 直连：按登录和开关状态准确反映 standby / off / signedOut。
    let directOfficialOn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil)],
      main: main)
    #expect(directOfficialOn.summary == .standby)

    let directOfficialOff = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil)],
      main: main)
    #expect(directOfficialOff.summary == .off)

    let directSignedOut = RelayUse(
      isSignedIn: false,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil)],
      main: main)
    #expect(directSignedOut.summary == .signedOut)
  }

  @Test func offlineNoHostsAndReconnectingStates() {
    // 无主机
    #expect(RelayUse(isSignedIn: true, kettuRelayOn: true, hosts: [], main: main).summary == .standby)
    #expect(RelayUse(isSignedIn: true, kettuRelayOn: false, hosts: [], main: main).summary == .off)
    #expect(RelayUse(isSignedIn: false, kettuRelayOn: true, hosts: [], main: main).summary == .signedOut)

    // 仅自建中继主机处于重连/离线状态时，不应误判为正在使用。
    let reconnectingOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .reconnecting, reach: .relay(origin: ownA, region: nil), ownRelay: ownA),
        RelayHostSnapshot(state: .hostOffline(since: nil), reach: .missed(relay: .hostOffline), ownRelay: ownB),
      ],
      main: main)
    #expect(!reconnectingOwn.isConnected)
    #expect(!reconnectingOwn.ownUnreachable)
    #expect(reconnectingOwn.summary == .standby)
    #expect(
      reconnectingOwn.ownRelays == [
        OwnRelayStatus(origin: ownB, state: .standby),
        OwnRelayStatus(origin: ownA, state: .standby),
      ])
  }

  @Test func unreachableSeparatesOwnAndKettuRelays() {
    // 自建中继不可达，不应污染官方中继的 kettuUnreachable 标记。
    let ownUnreachable = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA)],
      main: main)
    #expect(!ownUnreachable.kettuUnreachable)
    #expect(ownUnreachable.ownUnreachable)
    #expect(ownUnreachable.summary == .unreachable)
    #expect(ownUnreachable.ownRelays == [OwnRelayStatus(origin: ownA, state: .unreachable)])

    // 未登录且官方开关关闭时，自建中继不可达仍应报告 unreachable。
    let ownUnreachableSignedOut = RelayUse(
      isSignedIn: false,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA)],
      main: main)
    #expect(ownUnreachableSignedOut.summary == .unreachable)

    // 官方中继不可达且开关开启 -> unreachable。
    let kettuUnreachable = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: nil)],
      main: main)
    #expect(kettuUnreachable.kettuUnreachable)
    #expect(!kettuUnreachable.ownUnreachable)
    #expect(kettuUnreachable.summary == .unreachable)

    // 官方开关关闭时，官方不可达不应覆盖 off 状态。
    let kettuUnreachableWhileOff = RelayUse(
      isSignedIn: true,
      kettuRelayOn: false,
      hosts: [RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: nil)],
      main: main)
    #expect(kettuUnreachableWhileOff.summary == .off)
  }

  @Test func multiHostCombinationsAndDeduplication() {
    // 1 台走自建中继 + 1 台直连 + 1 台离线 -> 依然显示自建中继在用。
    let ownPlusDirectAndOffline = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: ownA),
        RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: nil),
        RelayHostSnapshot(state: .hostOffline(since: nil), reach: nil, ownRelay: nil),
      ],
      main: main)
    #expect(ownPlusDirectAndOffline.summary == .own([ownA]))

    // 2 台走同一个自建中继（带不同尾斜杠写法）-> 自动规范化去重。
    let duplicateOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: ownA + "/"),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA + "/", region: nil), ownRelay: ownA),
      ],
      main: main)
    #expect(duplicateOwn.summary == .own([ownA]))
    #expect(duplicateOwn.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])

    // 1 台走官方区域 + 1 台走自建中继 -> both，且不互相污染集合。
    let mixed = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .relay(origin: hk, region: "Hong Kong"), ownRelay: nil),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: ownA),
      ],
      main: main)
    #expect(mixed.kettuOrigins == [hk])
    #expect(mixed.ownOrigins == [ownA])
    #expect(mixed.summary == .both(kettu: [hk], own: [ownA]))

    // 多个自建中继状态排序：在用 > 不可达 > 待命。
    let ownC = "https://z-relay.example.com"
    let orderedOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .connected, reach: .direct(lan), ownRelay: ownB),
        RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA),
        RelayHostSnapshot(state: .connected, reach: .relay(origin: ownC, region: nil), ownRelay: ownC),
      ],
      main: main)
    #expect(orderedOwn.summary == .own([ownC]))
    #expect(
      orderedOwn.ownRelays == [
        OwnRelayStatus(origin: ownC, state: .inUse),
        OwnRelayStatus(origin: ownA, state: .unreachable),
        OwnRelayStatus(origin: ownB, state: .standby),
      ])
  }

  @Test func recognizesOwnReachWithoutMisclassifyingOfficialIPOrGalleryRegions() {
    #expect(!RelayUse.isOwnReach(origin: main, region: nil, main: main))
    #expect(!RelayUse.isOwnReach(origin: hk, region: "Hong Kong", main: main))
    #expect(!RelayUse.isOwnReach(origin: shanghaiIP, region: "Shanghai", main: main))
    #expect(!RelayUse.isOwnReach(origin: "https://jp.relay.example", region: "jp", main: main))
    #expect(RelayUse.isOwnReach(origin: ownA, region: nil, main: main))
    #expect(RelayUse.isOwnReach(origin: ownB, region: nil, main: main))
    #expect(RelayUse.isOwnReach(origin: "http://127.0.0.1:8799", region: nil, main: "http://127.0.0.1:8798"))
    // 即使 HostInfo.ownRelay 尚未同步，仅凭 reach 仍可识别自建中继连接。
    let fallbackOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [RelayHostSnapshot(state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: nil)],
      main: main)
    #expect(fallbackOwn.summary == .own([ownA]))
    #expect(fallbackOwn.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])
  }

  @Test func dualRelayHostTracksBothOfficialAndOwnStates() {
    let viaOfficial = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: hk, region: "Hong Kong"), ownRelay: ownA, usesKettuRelay: true)
      ],
      main: main)
    #expect(viaOfficial.summary == .kettu([hk]))
    #expect(viaOfficial.ownRelays == [OwnRelayStatus(origin: ownA, state: .standby)])
    #expect(!viaOfficial.kettuUnreachable && !viaOfficial.ownUnreachable)

    let viaOwn = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(
          state: .connected, reach: .relay(origin: ownA, region: nil), ownRelay: ownA, usesKettuRelay: true)
      ],
      main: main)
    #expect(viaOwn.summary == .own([ownA]))
    #expect(viaOwn.ownRelays == [OwnRelayStatus(origin: ownA, state: .inUse)])

    let bothUnreachable = RelayUse(
      isSignedIn: true,
      kettuRelayOn: true,
      hosts: [
        RelayHostSnapshot(state: .unreachable, reach: .missed(relay: .unreachable), ownRelay: ownA, usesKettuRelay: true)
      ],
      main: main)
    #expect(bothUnreachable.ownUnreachable)
    #expect(bothUnreachable.kettuUnreachable)
    #expect(bothUnreachable.summary == .unreachable)
  }
}
