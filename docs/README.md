# Anode 文档

[← 项目首页](../README.md)

Android 与 iOS 的产品范围不同。使用说明从平台入口阅读，开发与验收以当前源码、范围决策和测试记录为准。

## 平台入口

| 平台 | 内容 | 入口 |
| --- | --- | --- |
| Android | 安装、完整功能、开发环境与隐私边界 | [Android 使用与开发](android/README.md) |
| iOS / iPadOS | 社区核心、近期进展、开发与验证状态 | [iOS 项目概览](ios/README.md) |

## iOS 开发资料

| 文档 | 用途 |
| --- | --- |
| [范围决策](ios/SCOPE_DECISION.md) | 当前保留、归档与暂未纳入的功能 |
| [构建与测试](ios/BUILD.md) | 主工程、模拟器、真机签名、CI 与可选测试开关 |
| [架构](ios/ARCHITECTURE.md) | 状态、会话、渲染、持久化和 Widget 的边界 |
| [协议映射](ios/API_MAPPING.md) | 当前使用的接口与 Swift 入口 |
| [功能对照](ios/FEATURE_PARITY.md) | Android 对应实现与 iOS 验证覆盖 |
| [测试记录](ios/TEST_REPORT.md) | 按阶段保留的结果、截图与验证限制 |
| [平台差异与待验收项](ios/IOS_LIMITATIONS.md) | 登录、真实写入、签名和格式支持限制 |
| [续开发记录](ios/CONTINUATION_PLAN.md) | 工作区交接、已完成事项与后续关注点 |

## 设计与专项审计

| 文档 | 用途 |
| --- | --- |
| [iOS 设计系统](ios/DESIGN_SYSTEM.md) | 色彩、字号、间距、组件和动效规范 |
| [图片、排版、刷新与动画审计](ios/RENDERING_REFRESH_ANIMATION_AUDIT.md) | 问题根因、实现取舍、真实图片和 tabs 验证 |
| [iOS UI / UX 审计](ios/UI_UX_AUDIT.md) | 接管阶段的界面问题清单与整改证据 |
| [iOS 界面改进计划](ios/UI_REDESIGN_PLAN.md) | 接管阶段的改进顺序与验收设计 |
| [Android 设计规范](design-spec.md) | Compose 界面和组件规范 |
| [NodeSeek 协议参考](nodeseek-protocol.md) | 原始 Web / API 契约参考；接口实现以源码为准 |

## 历史资料

[原始完整移植计划](ios/PORTING_PLAN.md) 保留早期基线和里程碑，不代表当前承诺范围。当前 iOS 范围由 [范围决策](ios/SCOPE_DECISION.md) 定义；SSH、资产、探针、邮箱等旧实现位于 [`ios/Archived/`](../ios/Archived/)，不参与主工程构建。

## 阅读验证记录

- 日期相同的多轮验收按章节顺序保留，较后的专项结果覆盖较早的测试统计。
- 模拟器、真实设备、真实站点只读与真实写入分别记录，不能互相替代。
- 文档中的 `/tmp/` 路径是本机临时证据；仓库内的截图与文字记录可直接阅读，复现命令见 [构建指南](ios/BUILD.md)。
