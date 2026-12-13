# Anode iOS 原生移植计划（历史归档）

> **历史资料，不作为当前交付计划。** 本文保留最初的完整移植基线、选型与 M0–M5 里程碑。随后产品范围收敛到社区阅读与账号核心，SSH、探针、邮箱、资产等实现已移至 `ios/Archived/`，不参与当前构建。当前范围、架构与开发入口分别见 [范围决策](SCOPE_DECISION.md)、[当前架构](ARCHITECTURE.md) 和 [iOS 概览](README.md)；最新验证见 [测试报告](TEST_REPORT.md)。

## 基线与源码证据

基线为 `fbb329c5f6105f6d4e48dbf789761c6113ec3ed6`（上游 main 与 v3.2.0-rc.4）。正式版 v3.1.0 为 `7ad093cb6a3d874499e01c164e30ef3452bf1e7a`。两者相差 85 个文件，预发布版包含 VPS 补货托管、探针终端部署、SSH 复用、Telegram 守护、头像缓存和应用内消息弹窗修复。用正式版建立回归对照，用预发布版定义产品范围。

Android 为单 Gradle 应用模块。Compose 由 `NodePulseNavHost` 驱动，ViewModel 依赖 `DefaultAppContainer`，纯 Kotlin domain 通过 repository 契约调用 OkHttp、Jsoup、Room、DataStore、Keystore、WebKit、JSch 和 WorkManager。功能与源包关联见 [功能矩阵](FEATURE_PARITY.md)。审计证据包括 manifest、Gradle 与 Room schema、导航/注入入口、协议/设计规范以及数据和测试目录。矩阵按功能域记录，逐个 Android 测试向量的复核随对应里程碑验收。

## 架构

- iOS 17 起使用 SwiftUI、Observation、Swift Concurrency。视图模型由 MainActor 隔离。可取消的 URLSession 任务由每个账户上下文拥有，切换账户后废弃旧上下文结果。
- `ios/Anode/Core` 管理传输、凭据、持久化和路由。按功能拆分 `Community`、`Assets`、`Benchmarks`、`Terminal`、`Monitoring`、`Mail`。依赖由 App 入口注入，UI 测试用本地受控环境。
- 保留 Kotlin 算法定义与测试向量，使用 Swift 重写。KMP 需要先拆 Android 单模块并增加 Gradle/Xcode 编译和跨语言并发边界，用例集中于少量算法和协议契约，当前选择 Swift。
- URLSession 保留系统 TLS 验证。按账户构造会话，按服务域隔离令牌，阻止敏感请求跳转到其他 origin。HTML 使用 SwiftSoup，JSON 使用 Codable 或显式兼容解码。对 IP、域名及公开 URL 做协议级输入验证，对云守护的所有动态出站入口做 DNS/IP 和逐跳校验。
- WebKit 独立临时数据仓完成手动登录，含用户完成 2FA 和安全验证。登录域 Cookie 和 User-Agent 经账户验证后写入 Keychain，凭据在账户移除时删除。账户的本地记录使用独立标识，缓存、收藏、草稿、消息和设置不可跨槽读取。
- 首批少量低关系数据采用可版本化、原子写入的保护文件。带索引的消息、记录和资产集合迁移至 SQLite 或 SwiftData，采用显式版本/迁移测试。密钥留在 Keychain，CryptoKit 用于 AES-256-GCM，CommonCrypto 用于 Android v2 PBKDF2-HMAC-SHA256 兼容。备份默认排除会话、SSH 密钥和外部 Token，仅对显式选择且加密的字段提供恢复。恢复先验证后事务提交。
- iOS 前台轮询受 scene 生命周期约束。BGTaskScheduler 机会性刷新，UserNotifications 处理本地提醒，持续监控优先由用户自有 VPS 运行。APNs 依赖签名配置及服务端。WidgetKit 通过 App Group 读取脱敏快照，App Intents 暴露打开频道、检查状态等短操作。
- SSH 评估 libssh2（C XCFramework，支持 SFTP / known-hosts）与 SwiftNIO SSH（Swift API，需要另配 SFTP）。统一 PTY、SFTP、转发和指纹契约。接入前验证实际设备架构、许可、私钥格式、跳板、拒绝变更指纹、取消和中断。不由 UI 实现协议。
- 测机通过 Network.framework 测 TCP，用系统支持的 ICMP/UDP 路径实测验证。保留用户主动选择的远端 traceroute 与 iperf3，系统网络策略无法保证绕过 VPN 时标明实际路径。

## 原生体验

手机使用系统 TabView、NavigationStack、搜索和下拉刷新，平板使用自适应导航与主从内容。浅色与深色沿用钢蓝色调，系统字体支持 Dynamic Type，技术输出使用等宽字体。阅读和工具操作使用系统菜单、Sheet、滑动操作与 ShareLink，考虑 VoiceOver、合适的点击面积、减少动态效果和 iPad 多任务窗口尺寸。

## 顺序与完成条件

| 里程碑 | 依赖与交付 | 验收 |
| --- | --- | --- |
| M0 审计与仓库 | 固定基线，配置 fork/upstream 和 feature/ios-port，提交 docs/ios | 基线 hash、功能矩阵、协议和 Android 差异可追溯 |
| M1 社区核心 | Core、Community、Anode.xcodeproj。RSS/HTML、帖子、搜索、手动登录、多账号、草稿/读史。再接内容操作、图片、消息和社区工具 | URLProtocol、解析回归、会话隔离、真实站点手测和 iPhone/iPad UI 测试 |
| M2 资产与测机 | Assets 和 Benchmarks 依赖 Core。移植估值/汇率、账本、RDAP/TLS、探针、测机与分享 | 对照 Kotlin 金额和日期向量、独立探针协议样本、受控 iperf/路由与 TLS 服务 |
| M3 高级服务 | Terminal、Mail、Monitoring 依赖 Core 与 Assets。先 TOFU/PTY/SFTP，再部署守护。邮箱、活动、海外情报可独立并行 | 本地测试 SSH 服务、主机轮换、多跳、SFTP。受控邮件与推送。部署/停止/回滚和本地兜底 |
| M4 安全与系统能力 | Backup、Widgets、Intents、AppLock、Notifications。CI、文档与真实设备签名 | 跨平台备份样本、密码错误/篡改回滚、iPhone/iPad UI、授权撤销与小组件刷新 |
| M5 联调 | 补齐功能矩阵并发布 Simulator Debug 构件 | 按矩阵逐项确认，记录 live、fixture、平台替代和外部阻塞。确认 Android 未变且原构建链可用 |

关注账户切换、并发重试、前后台状态、网络离线、过期会话、站点格式变化、第三方配额、远端命令取消和敏感信息脱敏。各里程碑完成独立提交。GitHub Actions 只在 iOS 路径变化时构建和运行 XCTest 与代码检查。

## 后续对齐的代码落点

| 缺口 | 改动位置与前置依赖 | 验收方式 |
| --- | --- | --- |
| 社区创作与资料 | 在 `Community` 补齐 NodeImage 账户相册、图像马赛克、多草稿和 Android 社区工具。账户会话可用后接入账簿、邀请码与内容操作 | 双账户测试环境比较写入结果、幂等与权限错误。使用真实 NodeImage 相册和附件回环 |
| 测机与资产 | 在 `Assets` 实现 iperf3 控制/数据通道和基线，受控 VPS 提供回程 traceroute，再接流量模型和 PNG 分享 | Android 向量与已知 iperf3 服务对照，检查取消后释放套接字、并发功耗、报告脱敏 |
| SSH 终端 | 在 `Terminal` 接入 VT 网格渲染、终端尺寸同步、多跳实际测试、探针终端适配 | 对照终端录制数据，使用独立哪吒 v1/Komari 面板验证鉴权、断线和重连 |
| 邮箱与聚合 | 在 `Mail` 补齐附件、批量与本地标签，再接 OTP 短期监听和账单入库。建立独立活动/LET 客户端，复用 Android DTO、签名契约、ETag | 真实服务测试账号加离线响应样本，检查标签和缓存分槽、附件上限与写入账本的一致性 |
| 云端监控 | 在 `Monitoring` 以已验证 SSH/SFTP 为传输，映射两套守护状态与管理协议。实现显式部署、更新和卸载。前台刷新保留系统站点验证流程 | 用用户授权 VPS 覆盖部署失败清理、启停、断线、重复事件、重回本机后的抑制解除与秘密轮换 |
| 备份与系统 | 在 `Backup` 添加 Android v1/v2 载荷迁移与报告，默认不导入凭据。用签名后的真机配置 APNs、App Group 和 iCloud | 独立的跨平台样本和恢复回滚测试。真机检查推送注册、权限撤销与小组件更新 |
