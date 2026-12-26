<div align="center">

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/lockup-horizontal-dark.svg">
    <img src="./assets/readme/lockup-horizontal.svg" alt="Kettu" width="280">
  </picture>
  <br>
  iOS &amp; iPadOS 客户端
</h1>

<p>
  <a href="https://testflight.apple.com/join/zsbFyAPQ"><img src="https://img.shields.io/badge/TestFlight-%E5%85%AC%E5%BC%80%E6%B5%8B%E8%AF%95-fa5615?style=flat-square&labelColor=3f3f46" alt="TestFlight 公开测试"></a>
  <a href="#安装"><img src="https://img.shields.io/badge/%E5%B9%B3%E5%8F%B0-iOS%2018%2B%20%7C%20iPadOS-2563eb?style=flat-square&labelColor=3f3f46" alt="支持 iOS 18+ 与 iPadOS"></a>
  <a href="./docs/development.md"><img src="https://img.shields.io/badge/%E6%8A%80%E6%9C%AF%E6%A0%88-SwiftUI%20%7C%20Swift%206-0f766e?style=flat-square&labelColor=3f3f46" alt="SwiftUI 与 Swift 6"></a>
  <a href="./LICENSE"><img src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF%E8%AF%81-AGPL--3.0-71717a?style=flat-square&labelColor=3f3f46" alt="AGPL-3.0 开源许可证"></a>
</p>

<h3>颜值也是生产力。</h3>

<p>
  <b>Kettu</b> 原生 SwiftUI 移动客户端 —— 在手机与 iPad 上随时连接你电脑里的<br>
  <b>Claude Code</b>、<b>Codex</b>、<b>OpenCode</b>、<b>Pi</b> 等 48 款编码 Agent，全程端到端加密。
</p>

<p>
  <a href="#安装"><b>加入 TestFlight</b></a> ·
  <a href="https://github.com/KettuAI/Kettu">桌面端</a> ·
  <a href="https://github.com/KettuAI/android">Android 版</a> ·
  <a href="https://github.com/KettuAI/harmonyos">鸿蒙版</a> ·
  <a href="https://www.kettu.sh/zh-CN/">官网</a> ·
  <a href="https://www.kettu.sh/zh-CN/docs/">文档</a> ·
  <a href="https://github.com/KettuAI/relay">自建中继</a> ·
  <a href="https://kettu.sh/discord">Discord</a> ·
  <a href="https://t.me/KettuAI">Telegram 群</a> ·
  <a href="https://www.kettu.sh/zh-CN/community/">交流群</a> ·
  <a href="./README.md">English</a>
</p>

</div>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./assets/readme/mobile-dark.webp">
    <img src="./assets/readme/mobile-light.webp" width="100%" alt="原生运行在 iOS 与 Android 上的 Kettu：多电脑聚合会话收件箱、会话内代码 Diff 审批与移动端提问卡片">
  </picture>
</p>

<a id="安装"></a>

## 下载与安装

Kettu iOS & iPadOS 版开源免费。局域网或 VPN 内的全部功能**无需注册账号**即可直接使用。

- **加入公开测试**：[**前往 TestFlight 安装**](https://testflight.apple.com/join/zsbFyAPQ)
- **运行要求**：iOS 18 及以上系统（iOS 26+ 原生 Liquid Glass 质感，iOS 18 自动适配磨砂玻璃），并配合电脑端 [Kettu 桌面应用](https://github.com/KettuAI/Kettu/releases/latest)或服务器无头 Daemon 使用
- **扫码即连**：在电脑端打开 **设置 › 远程访问 › 添加设备**，手机扫码（或直接点击配对链接）即可完成配对

## 核心体验

### 所有电脑聚合收件箱，随时拍板不卡壳

- **待你处理随时可答**：聚合名下所有电脑与开发机的会话；等待的权限审批和结构化提问都在每个标签页底栏上方的一条里，点开就在弹出的卡片里回答，不用离开当前页面。
- **实时流式会话与内联审批**：回复、工具执行步骤、语法高亮代码 Diff 与交互式 GenUI 卡片实时呈现；允许/拒绝命令、回答多步提问、批准执行计划一键搞定。
- **与桌面端一致的输入托盘**：切换模型、推理强度与权限模式，查看剩余上下文，附加照片与文件，支持运行中消息排队、即时插话或从任意回复分叉（Fork）。

### Bots、工作流与完整移动端工作台

- **Bot 点开就聊**：在首页点一个 Bot，直接进入它的主会话，查看它派出去的任务；点它的名字，可以设置角色、记忆、权限，以及 Telegram、飞书 / Lark、GitHub 等渠道。
- **多阶段可视化工作流**：以时间线或交互式流程图实时追踪 Workflows 推进状态，在人工把关节点随时审阅放行。
- **会话旁完整面板**：无需离开对话即可浏览项目文件、查阅 Git 变更、打开交互式 VT100 终端（`SwiftTerm`）、查看远程设备画面与子会话。
- **资料库、定时任务与用量**：在 **资料库（Library）** 标签页打开沙箱隔离的产物、工作流任务和市场，在 **定时任务（Routines）** 标签页管理定时运行，在 **用量（Usage）** 页查看套餐额度、Token 消耗与每日费用。
- **电脑**：在 **电脑（Computers）** 标签页，每台电脑都有自己的页面，集中显示负载、连接、智能体、模型、存储和设置。

### 深度融入苹果生态

- **原生 SwiftUI 与 Liquid Glass**：原生手势与动效、自定义 SF Symbols、动态字号（Dynamic Type）、深浅色主题、完整 iPad 布局以及中英文即时切换。
- **端到端加密推送与锁屏交互**：主机向设备密钥封装推送内容，锁屏状态即可直接审批命令或回复。
- **实时活动、小组件与系统分享**：在实时活动（Live Activities）和灵动岛里回答待处理请求，关注某个 Bot、项目或会话；在主屏幕与锁屏添加 Bot、项目、会话和套餐额度小组件；从任意 App 把文字、链接、图片与文件分享给 Bot、项目或会话草稿。

## 隐私与端到端加密

- **本地优先、零遥测**：你的会话、代码、文件与 Agent 凭据始终保存在你自己的电脑上。
- **全程端到端加密**：所有远程通信均采用 Noise_IK / IKpsk1 认证加密，无论是局域网/VPN 直连还是经过中继转发，中继服务器都只能看到无法解密的密文。
- **钥匙串保护与自主可控**：设备私钥保存在系统钥匙串（Keychain），每台电脑须经本机确认后才会放行；支持局域网免账号直连、官方中继，或无缝接入你自己的开源自建中继 [`KettuAI/relay`](https://github.com/KettuAI/relay)。

## 源码构建与开发

构建需要 **Xcode 26+**（目标系统 **iOS 18+**）。完整环境搭建、模拟器配对、共享资源生成与 TestFlight 发布流程见 [docs/development.md](./docs/development.md)，性能基准测试见 [docs/performance.md](./docs/performance.md)。

```sh
# 运行 KettuKit 核心测试（协议、加密、中继、推送与语法高亮）
swift test --package-path Packages/KettuKit

# 格式化 Swift 源码
swift format -i -r Kettu KettuWidgets KettuShare KettuNotifications Packages/KettuKit
```

## 开源生态

| 仓库                                                            | 说明                                                                 |
| :-------------------------------------------------------------- | :------------------------------------------------------------------- |
| [**KettuAI/Kettu**](https://github.com/KettuAI/Kettu)           | 桌面工作台（macOS、Windows、Linux）、服务端无头 Daemon 与 Web 客户端 |
| [**KettuAI/ios**](https://github.com/KettuAI/ios)               | 原生 SwiftUI iPhone & iPad 应用（iOS 18+）—— _本仓库_                |
| [**KettuAI/android**](https://github.com/KettuAI/android)       | 原生 Kotlin & Jetpack Compose Android 应用（Android 8.0+）           |
| [**KettuAI/harmonyos**](https://github.com/KettuAI/harmonyos)   | 社区共建纯血鸿蒙原生 ArkTS & ArkUI 应用（HarmonyOS NEXT）            |
| [**KettuAI/relay**](https://github.com/KettuAI/relay)           | 轻量级 Go 自建中继服务（`kettu-relay`），用于端到端加密远程连接      |
| [**KettuAI/plugins**](https://github.com/KettuAI/plugins)       | 发布于 Kettu Marketplace（`@kettu-labs`）的官方沙箱插件源码          |
| [**KettuAI/workflows**](https://github.com/KettuAI/workflows)   | 发布于 Kettu Marketplace 的官方多 Agent 工作流模板                   |
| [**KettuAI/themes**](https://github.com/KettuAI/themes)         | 官方与社区配色主题库                                                 |

## 社区与参与贡献

- **问题反馈**：欢迎用任意语言提交 [Issue](https://github.com/KettuAI/ios/issues/new)，或在 App 内通过「设置 › 报告问题…」发送诊断报告。
- **用户交流群**：加入 [Discord（`kettu.sh/discord`）](https://kettu.sh/discord)、[Telegram 群（`@KettuAI`）](https://t.me/KettuAI)，或访问 [kettu.sh/zh-CN/community](https://www.kettu.sh/zh-CN/community/) 获取最新微信交流群二维码。
- **安全漏洞**：请按 [SECURITY.md](./SECURITY.md) 私密上报。

## 许可证

采用 [AGPL-3.0](./LICENSE) 开源许可（含 [LICENSE-EXCEPTION](./LICENSE-EXCEPTION) 中的 Apple App Store 分发与平台 SDK 附加许可）。
