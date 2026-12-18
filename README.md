<div align="center">

<img src="docs/screenshots/anode-logo.svg" width="88" height="88" alt="Anode 标志" />

# Anode

**给 NodeSeek 社区的原生体验**

从一篇帖子，到一份测评。更顺手地阅读、交流与管理。

[![Android](https://img.shields.io/badge/Android-8.0%2B-287D6C?style=flat-square&logo=android&logoColor=white)](docs/android/README.md)
[![iOS](https://img.shields.io/badge/iOS-17.0%2B-2D637E?style=flat-square&logo=apple&logoColor=white)](docs/ios/README.md)
[![Native](https://img.shields.io/badge/Native-Kotlin%20%C2%B7%20Swift-53657A?style=flat-square)](#本地开发)
[![License](https://img.shields.io/badge/License-MIT-B17A36?style=flat-square)](LICENSE)

[**下载 Android**](https://github.com/learningdog1/Anode/releases) · [**构建 iOS**](docs/ios/BUILD.md) · [**浏览文档**](docs/README.md)

</div>

---

## 两个平台，各有所长

Anode 是面向 [NodeSeek](https://www.nodeseek.com) 主机与开发者社区的第三方开源客户端。Android 提供社区与主机工具；iOS 使用 SwiftUI 重写，当前聚焦「登录 → 浏览 → 阅读 → 回复」这条主路径。

| Android | iOS / iPadOS · 开发中 |
| :--- | :--- |
| **社区与主机工具，放在一起** | **专注社区，贴合系统习惯** |
| Kotlin · Jetpack Compose · Material 3 | Swift 6 · SwiftUI · Observation |
| 社区阅读、交易估值、探针、SSH / SFTP、邮箱与监控 | 首页、搜索、阅读、编辑器、多账号与本地收藏 |
| [功能与安装说明 →](docs/android/README.md) | [当前进展与功能边界 →](docs/ios/README.md) |

## 界面一览

<table>
  <tr>
    <td width="25%" align="center"><strong>Android · 社区</strong></td>
    <td width="25%" align="center"><strong>Android · 探针</strong></td>
    <td width="25%" align="center"><strong>iOS · 首页</strong></td>
    <td width="25%" align="center"><strong>iOS · 测评标签</strong></td>
  </tr>
  <tr>
    <td valign="top"><img src="docs/screenshots/01-explore-paper-light.png" width="100%" alt="Android 浅色社区信息流" /></td>
    <td valign="top"><img src="docs/screenshots/27-my-servers-probes.png" width="100%" alt="Android 哪吒与 Komari 服务器探针" /></td>
    <td valign="top"><img src="docs/ios/screenshots/navigation-2026-12-11/device-home-categories-navigation.jpg" width="100%" alt="iOS 真机首页只保留顶部分类，底部提供首页、搜索、发帖与我的" /></td>
    <td valign="top"><img src="docs/ios/screenshots/device-2026-12-11/tabs-live-single-thread.jpg" width="100%" alt="iOS 真机本地草稿预览中的单线程测速标签" /></td>
  </tr>
</table>

<sub>Android 为已有功能展示；iOS 两张均来自 2026-12-11 的真机验证，测评标签使用真实报告源码的临时本地草稿，未发布帖子。更多截图与验证见 <a href="docs/ios/TEST_REPORT.md">测试记录</a>。</sub>

## 能力速览

<table>
  <tr><th width="24%">能力</th><th width="34%">Android</th><th width="42%">iOS / iPadOS</th></tr>
  <tr><td>浏览与搜索</td><td>频道、搜索、阅读、收藏与历史</td><td>已实现；真实帖子 / 用户搜索，保留阅读位置</td></tr>
  <tr><td>帖子内容</td><td>Markdown、ANSI、表格、tabs、贴纸与分享</td><td>Markdown、ANSI、表格、原生 tabs；图片缩放与多图预览</td></tr>
  <tr><td>发帖与账号</td><td>编辑器、私信、多账号与社区工具</td><td>编辑器、草稿、多账号、消息与签到；真实写入待验收</td></tr>
  <tr><td>主机与资产</td><td>探针、SSH / SFTP、测机、估值、账本与域名</td><td>当前范围聚焦社区；工具源码已归档</td></tr>
  <tr><td>邮箱与监控</td><td>Seek 邮箱、补货、雷达与外部告警</td><td>当前范围未纳入</td></tr>
  <tr><td>本地数据</td><td>离线收藏、内容过滤、明文 / 加密备份</td><td>收藏、足迹、过滤、加密备份；可导入 Android 部分记录</td></tr>
</table>

完整细节：[Android 功能说明](docs/android/README.md) · [iOS 功能对照](docs/ios/FEATURE_PARITY.md) · [iOS 范围决策](docs/ios/SCOPE_DECISION.md)。

## iOS 这轮更新

- **首页更简洁**：顶部只保留分类；底部按“首页 / 搜索 / 发帖 / 消息 / 我的”排列，关闭编辑器后接着浏览。
- **测评报告读得完整**：支持 NodeSeek `:::: tabs` / `::: tab-item`，包括“单线程测速”；图片相册可遍历未选中的标签内容。
- **图片与排版更稳**：共用图片加载与缓存，支持常见位图及受限 SVG；保存图片宽高比用于二次排版，正文适配窄屏、iPad 与辅助大字号，代码和表格独立横向滚动。
- **返回首页接着读**：后台刷新会暂存新帖和已有帖子的变化，等列表在顶部停稳后再显示。再次点“首页”或点新帖提示可回顶刷新。
- **折叠内容**支持 `:::detail`、`:::details`、`:::spoiler` 与 HTML `<details>`，也能显示提示和警告块。
- **动画遵循系统设置**：统一局部过渡节奏，适配浅深色与 Reduce Motion，保留系统导航、Tab 和 Sheet。

**2026-12-18** 在 iPhone 17 Pro 模拟器上运行了 185 项单元测试，173 项通过、12 项跳过。首页回顶和阅读位置保持两项 UI 测试均通过。已在 iPhone 17 Pro 真机安装并启动。

以下为 **2026-12-11** 的历史验证记录。

| 验证范围 | 记录 |
| :--- | :--- |
| iPhone 模拟器完整回归 | **100 项：86 通过、14 条件跳过、0 失败** |
| iPad 模拟器完整回归 | **100 项：86 通过、14 条件跳过、0 失败** |
| iPhone 深色 / 辅助大字号 / Reduce Motion | **2 项通过、0 失败**；导航与阅读保位 |
| 首页滚动性能探针 | **5 次采样通过**；平均 2.573 秒，RSD 0.305% |
| iPhone 真机图片与布局组件 | **7 项通过**；真实 NQ / TQ、WebP、缩放与 tabs |
| iPhone 真机导航与只读 UI | **12 项：11 通过、1 条件跳过、0 失败**；发帖入口、搜索、置顶与过期重验证保位 |
| iPhone 真机临时草稿预览 | **1 项通过**；“单线程测速”与 7 / 7 相册 |
| 静态分析与构建诊断 | 本轮分析通过；iPhone / iPad 模拟器及真机构建均为 0 错误、0 警告 |

以上为本地工作区的分批记录，图片组件与临时草稿为此前专项；真机为 iPhone 17 Pro / iOS 27.3。最终版本已安装并正常启动，测试后恢复本地库、保留登录与设置。条件跳过的探针需要额外开关或样本；真实发帖、回复、互动、签到、私信发送与上传仍待验收。详见 [测试报告](docs/ios/TEST_REPORT.md) 与 [已知限制](docs/ios/IOS_LIMITATIONS.md)。

## 本地开发

### Android

准备 JDK 17 与 Android SDK Platform 37.1，配置 `local.properties` 或 `ANDROID_HOME`：

```sh
./gradlew :app:assembleDebug
./gradlew :app:testDebugUnitTest :app:lintDebug
```

APK 输出到 `app/build/outputs/apk/debug/`。Release 签名与完整技术栈见 [Android 开发说明](docs/android/README.md#本地构建与开发)。

### iOS / iPadOS

在 macOS 上使用 Xcode 打开主工程，选择 `Anode` scheme 与已安装的模拟器：

```sh
open ios/Anode.xcodeproj

# 查看可用的运行目标
xcodebuild -project ios/Anode.xcodeproj -scheme Anode -showdestinations
```

最低支持 iOS / iPadOS 17，使用 Swift 6，当前 SPM 依赖为 SwiftSoup。构建、测试、真机签名与可选探针见 [iOS 开发指南](docs/ios/BUILD.md)。

## 文档导航

| 想了解什么 | 从这里开始 |
| :--- | :--- |
| 安装与使用 Android | [Android 完整说明](docs/android/README.md) |
| 接着开发 iOS | [iOS 概览](docs/ios/README.md) · [构建与测试](docs/ios/BUILD.md) · [续开发记录](docs/ios/CONTINUATION_PLAN.md) |
| iOS 的实现与边界 | [架构](docs/ios/ARCHITECTURE.md) · [功能对照](docs/ios/FEATURE_PARITY.md) · [平台限制](docs/ios/IOS_LIMITATIONS.md) |
| 设计与渲染 | [iOS 设计系统](docs/ios/DESIGN_SYSTEM.md) · [图片、排版与刷新审计](docs/ios/RENDERING_REFRESH_ANIMATION_AUDIT.md) |
| 协议与全部资料 | [NodeSeek 协议参考](docs/nodeseek-protocol.md) · [文档索引](docs/README.md) |

## 隐私与致谢

Anode 与 NodeSeek 官方无从属或背书关系。登录、两步验证与站点安全校验由用户在内置网页中手动完成。Android 使用 Keystore 保护敏感凭据；iOS 使用 Keychain，账号之间隔离会话与本地记录。备份与自有 VPS 托管的具体边界见 [Android 隐私说明](docs/android/README.md#隐私安全与免责声明) 和 [iOS 架构](docs/ios/ARCHITECTURE.md)。

感谢 [learningdog1/Anode](https://github.com/learningdog1/Anode) 的 Android 原作。本仓库在其基础上持续开发原生 iOS 版本。代码遵循 [MIT License](LICENSE)。
