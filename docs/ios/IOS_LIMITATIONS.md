# iOS 平台差异与待验收项

- **持续后台监控**。探针和补货监控在各自界面前台更新。本地通知用于资产到期及补货状态变化。另有 Telegram 测试通知入口。后台任务、APNs 服务端和 Android 自托管守护的 iOS 管理接口仍待移植。目标终态为用户自有 VPS 持续运行，iOS 检查状态并展示通知。Apple 在系统调度下给予有限后台运行时间。[Apple 后台策略](https://developer.apple.com/documentation/BackgroundTasks/choosing-background-strategies-for-your-app)
- **站点安全验证**。当前网络环境直接访问 NodeSeek 主站及 RSS 返回 HTTP 403。实现提供 WebKit 手动登录与验证入口。真实账号登录、私信、回帖、发帖、签到及 NodeImage 操作需在能正常访问的网络和测试账号上验收。协议样本测试覆盖解析及传输隔离。
- **探测能力**。当前 TCPing 使用系统 TCP 连接及系统选路。ICMP、iperf3、去程/回程 traceroute、物理网卡选路、IP 鉴定与报告还待实现。不能将 TCPing 数字解释成 ICMP RTT 或 VPN 旁路测量。
- **SSH 与 SFTP**。当前终端提供逐行输入、交互 PTY、OpenSSH Ed25519/RSA、多跳和目录读写。终端目前使用文本视图，完整 ANSI/VT 画面、键盘、自适应尺寸、测机预设、探针终端、恢复连接仍待处理。SFTP 有 32 MiB 单文件上限。
- **备份**。AES-GCM 容器遵循 Android v2 加密头的字段与认证数据结构，iOS 导出使用自身的资料载荷。导入 Android 加密备份时只转换收藏、资产、补货监控、探针面板和全局关键词过滤，其余类别逐项提示后丢弃。Android 明文 v1 备份、完整备份导出、自动 iCloud 同步仍待实现。当前加密文件可由用户经系统「文件」选择 iCloud Drive 手动保存。
- **小组件、应用锁、发布**。小组件使用最近一次前台快照，实际更新时间取决于 WidgetKit。真机 Widgets/App Group 需要 Apple Developer Team 配置，Face ID/Touch ID 也需真机验收。目前交付为模拟器 Debug。[Apple 小组件更新策略](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date/)
- **产品功能差距**。社区深层能力、完整测机、提醒与守护、第三方聚合、活动聚合、抽奖发布等按 [功能矩阵](FEATURE_PARITY.md) 跟踪。

- **补货地址的网络防护**。请求前通过系统解析器检查域名，任何一个答案落在本机、内网、链路本地、组播或保留段即拒绝。IPv6-only 网络的 NAT64 地址按内嵌的 IPv4 判断。198.18.0.0/15 保持放行，因为常见 VPN 的 fake-IP DNS 使用该段。连接完成后再按 URLSession 指标核对远端地址，命中非公网地址则丢弃响应。解析与连接之间域名换答案的情况只能事后发现，不能在连接前阻止。经代理的连接无法核对最终远端地址。
