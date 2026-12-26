<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/lockup-horizontal-dark.svg">
    <img src="./assets/readme/lockup-horizontal.svg" alt="Kettu" width="280">
  </picture>
  <br>
  for iOS &amp; iPadOS
</h1>

<p>
  <a href="https://testflight.apple.com/join/zsbFyAPQ"><img src="https://img.shields.io/badge/TestFlight-public%20beta-fa5615?style=flat-square&labelColor=3f3f46" alt="TestFlight public beta"></a>
  <a href="#install"><img src="https://img.shields.io/badge/platform-iOS%2018%2B%20%7C%20iPadOS-2563eb?style=flat-square&labelColor=3f3f46" alt="iOS 18+ and iPadOS"></a>
  <a href="./docs/development.md"><img src="https://img.shields.io/badge/built%20with-SwiftUI%20%7C%20Swift%206-0f766e?style=flat-square&labelColor=3f3f46" alt="Built with SwiftUI and Swift 6"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/license-AGPL--3.0-71717a?style=flat-square&labelColor=3f3f46" alt="AGPL-3.0 License"></a>
</p>

<h3>Beauty is productivity.</h3>

<p>
  Native SwiftUI companion for <b>Kettu</b> — reach <b>Claude Code</b>, <b>Codex</b>, <b>OpenCode</b>, <b>Pi</b>,<br>
  and 44 more coding agents on your own computers, end-to-end encrypted.
</p>

<p>
  <a href="#install"><b>Install on TestFlight</b></a> ·
  <a href="https://github.com/KettuAI/Kettu">Desktop App</a> ·
  <a href="https://github.com/KettuAI/android">Android App</a> ·
  <a href="https://github.com/KettuAI/harmonyos">HarmonyOS App</a> ·
  <a href="https://www.kettu.sh">Website</a> ·
  <a href="https://www.kettu.sh/docs/">Docs</a> ·
  <a href="https://github.com/KettuAI/relay">Self-Hosted Relay</a> ·
  <a href="https://kettu.sh/discord">Discord</a> ·
  <a href="https://t.me/KettuAI">Telegram</a> ·
  <a href="https://www.kettu.sh/community/">Community</a> ·
  <a href="./README.zh-CN.md">简体中文</a>
</p>

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/mobile-dark.webp">
    <img src="./assets/readme/mobile-light.webp" width="100%" alt="Kettu running natively on iOS and Android: multi-computer session inbox, inline code diff approval, and structured agent questions on mobile">
  </picture>
</p>

<a id="install"></a>

## Install

Kettu for iOS & iPadOS is free and open source. Everything on your own local network or VPN works **without an account**.

- **Join Public Beta**: [**Install via TestFlight**](https://testflight.apple.com/join/zsbFyAPQ)
- **Requirements**: iOS 18 or later (native Liquid Glass on iOS 26+ with frosted fallbacks on iOS 18) and [Kettu on your computer](https://github.com/KettuAI/Kettu/releases/latest) (macOS, Windows, Linux desktop app, or headless daemon on a server)
- **Pair in seconds**: Open **Settings › Remote access › Add device** on your computer and scan the QR code (or tap the pairing link)

## Highlights

### Every Computer, One Inbox — Built for Quick Decisions

- **Needs-you first**: Sessions across all your computers and dev servers land in one place, and every permission approval or agent question waits in a bar above the tab bar on every tab, answered in a sheet without leaving the page.
- **Live streaming & inline approvals**: Watch replies, tool steps, syntax-highlighted code diffs, and interactive in-session GenUI cards stream in real time. Approve or deny commands, answer multi-step questions, or approve plans with one tap.
- **Desktop-grade composer**: Pick models, reasoning effort, and permission modes, track remaining context, attach photos and files, queue follow-ups, steer a running turn, or fork from any reply.

### Bots, Workflows & Full Session Workbench

- **Bots workbench**: Tap a Bot on Home to land in its main chat, follow the jobs it handed out, and set its role, memory, access and channels such as Telegram, Feishu / Lark, and GitHub from its name.
- **Visual workflows**: Follow multi-stage agent pipelines on a timeline or interactive flowchart canvas and step in at human review gates.
- **Panels beside the thread**: Browse project files, inspect Git diffs, open an interactive VT100 terminal (`SwiftTerm`), preview remote device screens, and check sub-sessions without leaving the conversation.
- **Library, Routines & Usage**: Open sandboxed interactive artifacts, workflow tasks and the Marketplace on the **Library** tab, manage scheduled runs on the **Routines** tab, and check plan quota, token spend and daily cost on the **Usage** page.
- **Computers**: Each computer has its own page on the **Computers** tab with its load, connection, agents, models, storage and settings.

### Native Apple Platform Integration

- **Liquid Glass & Dynamic Type**: Built with pure SwiftUI, custom SF Symbols, light and dark modes, layouts of their own for iPad and iPhone Duo, and instant English / Simplified Chinese localization.
- **Notifications & lock-screen actions**: End-to-end encrypted push notifications sealed to your device key let you respond directly from the lock screen.
- **Live Activities, Widgets & Share Extension**: Answer waiting requests from a Live Activity or the Dynamic Island and follow a Bot, project or session there, pin widgets for Bots, projects, sessions and plan limits to your Home Screen or Lock Screen, and share text, links, images, or files from other apps to a Bot, a project or a session draft.

## Privacy & End-to-End Encryption

- **Local-first, zero telemetry**: Your code, sessions, files, and agent credentials stay on your own computers.
- **End-to-end encrypted transport**: All remote sessions use Noise_IK / IKpsk1 authenticated encryption over direct LAN/VPN TCP or relay WebSockets — neither the official relay nor any third party can decrypt your traffic.
- **Hardware-backed identity & optional account**: Device keys stay in the iOS Keychain, and each computer only admits a phone after explicit confirmation on that computer. Use direct pairing over Wi-Fi / Tailscale with no Kettu account, sign in for Kettu's relay, or point to your own self-hosted [`KettuAI/relay`](https://github.com/KettuAI/relay).

## Development

Requires **Xcode 26+** targeting **iOS 18+**. See [docs/development.md](./docs/development.md) for full setup, simulator pairing, asset generators, and TestFlight release instructions, and [docs/performance.md](./docs/performance.md) for session benchmarks.

```sh
# Run KettuKit core protocol, crypto, relay, push, and highlighting tests
swift test --package-path Packages/KettuKit

# Format Swift sources
swift format -i -r Kettu KettuWidgets KettuShare KettuNotifications Packages/KettuKit
```

## Open-Source Ecosystem

| Repository                                                      | Description                                                                                    |
| :-------------------------------------------------------------- | :--------------------------------------------------------------------------------------------- |
| [**KettuAI/Kettu**](https://github.com/KettuAI/Kettu)           | Desktop workbench (macOS, Windows, Linux), headless daemon, and web client                     |
| [**KettuAI/ios**](https://github.com/KettuAI/ios)               | Native SwiftUI app for iPhone and iPad (iOS 18+) — _this repository_                           |
| [**KettuAI/android**](https://github.com/KettuAI/android)       | Native Kotlin & Jetpack Compose app for Android (Android 8.0+)                                 |
| [**KettuAI/harmonyos**](https://github.com/KettuAI/harmonyos)   | Community-driven native ArkTS & ArkUI app for HarmonyOS NEXT (API 12+)                         |
| [**KettuAI/relay**](https://github.com/KettuAI/relay)           | Lightweight Go self-hosted relay server (`kettu-relay`) for end-to-end encrypted remote access |
| [**KettuAI/plugins**](https://github.com/KettuAI/plugins)       | Official sandboxed plugins published to the Kettu Marketplace (`@kettu-labs`)                  |
| [**KettuAI/workflows**](https://github.com/KettuAI/workflows)   | Official multi-agent workflow definitions for the Kettu Marketplace                            |
| [**KettuAI/themes**](https://github.com/KettuAI/themes)         | Community and official color themes catalog                                                    |

## Community & Contributing

- **Issues & feedback**: Open an [issue](https://github.com/KettuAI/ios/issues/new) in any language, or use **Settings › Report a Problem…** inside the app.
- **Community**: Join [Discord (`kettu.sh/discord`)](https://kettu.sh/discord), the [Telegram group (`@KettuAI`)](https://t.me/KettuAI), or get the latest WeChat group QR code at [kettu.sh/community](https://www.kettu.sh/community/).
- **Security**: Report vulnerabilities privately as described in [SECURITY.md](./SECURITY.md).

## License

[AGPL-3.0](./LICENSE) (with the Apple App Store distribution and platform SDK exception in [LICENSE-EXCEPTION](./LICENSE-EXCEPTION)).
