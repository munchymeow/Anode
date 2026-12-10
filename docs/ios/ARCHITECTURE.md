# Anode iOS 架构

> **范围已缩小。** iOS 版现在只保留社区阅读与账号核心，见 [范围决策](SCOPE_DECISION.md)。本文中涉及 SSH、探针、补货、邮箱、资产与测机工具、小组件服务器状态的内容属于已放弃的规划，对应源码在 `ios/Archived/`。

- `ios/Anode/AnodeApp.swift` 负责窗口、原生标签导航和设备认证入口。社区在 iPad 常规宽度使用 `NavigationSplitView`，在紧凑宽度使用 `NavigationStack`。SwiftUI 界面使用系统文字样式。
- `Core/Workspace.swift` 是窗口共享的 MainActor 状态。账户以 UUID 索引，本地收藏、足迹、草稿、工具配置各自分槽。账户切换替换仓库和视图树，取消旧的网络会话。
- `Core/ForumTransport.swift` 使用独立的临时 URLSession，关闭系统共享 Cookie、缓存与重定向。论坛 Cookie 只用于 NodeSeek HTTPS 主机和匹配的路径。WebKit 临时会话供用户完成站点登录与安全验证。登录成功以服务端会话中的成员 ID 确认。
- `Community` 解码 NodeSeek HTML、Base64 配置、RSS 和 JSON。SwiftSoup 负责 HTML 结构，SwiftUI 负责本地渲染。图片上传使用独立 HTTP 会话，ImageIO 重新编码，原始图片元数据不会进入上传内容。
- `Assets` 使用 Decimal 计算 VPS 残值，IANA 引导查找 RDAP 服务，Network.framework 测量 TCP 建连时间。账本中的可选续费提醒由 UserNotifications 调度。
- `Monitoring` 以可取消前台任务读取哪吒与 Komari 探针。令牌与面板元数据分开存储，更换地址时清理旧地址的凭据。
- `Terminal` 使用 Citadel / SwiftNIO SSH 连接用户配置的服务器和跳板。连接首次遇到主机键时返回 SHA-256 指纹，用户核对并保存后才能登录。连接工作流依次验证各跳板，主机键变化时终止。SFTP 只在已认证的连接上开启，上传使用排他的创建方式。密钥和密码使用独立 Keychain 服务。
- `Mail` 独立访问 Seek 邮箱 API。正文按纯文本显示，HTML 在本地解析后提取文本，页面不会运行脚本或加载追踪资源。复制验证码使用本机剪贴板及到期时间。
- `Backup` 使用 CryptoKit AES-256-GCM 和 CommonCrypto PBKDF2-HMAC-SHA256。文件里的 v2 加密头作为 AAD 参与鉴别。逻辑载荷标记 iOS 格式与所属账号，预览确认后用原子写入替换当前槽。备份包含用户记录，不包含会话、图床/邮箱/探针 Token 或 SSH 凭据。
- `Shared` 与 `AnodeWidgets` 使用 App Group 分享计数与时间戳。WidgetKit 通过 timeline 显示最近刷新结果，App Intents 只打开应用入口。

持久化目前使用小型 JSON 文件与系统数据保护。文件写入以原子替换提交，索引不承载秘密。系统 Keychain 为设备内存储，App Group 仅共享展示需要的数值快照。TCPing 和 SSH 通过用户输入的目标直接连接，RDAP 的服务来源是 IANA HTTPS bootstrap。
