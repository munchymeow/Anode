# Anode iOS 架构

[← iOS 概览](README.md) · [协议映射](API_MAPPING.md) · [范围决策](SCOPE_DECISION.md)

当前工程使用 Swift 6、SwiftUI、Observation 与 Swift Concurrency，最低支持 iOS / iPadOS 17。唯一 SPM 依赖是 SwiftSoup 2.14.8。主工程为 [`Anode.xcodeproj`](../../ios/Anode.xcodeproj/)，配置源为 [`project.yml`](../../ios/project.yml)。

## 当前构建边界

| 目录 | 职责 |
| --- | --- |
| [`Anode/AnodeApp.swift`](../../ios/Anode/AnodeApp.swift) | 窗口、环境注入、原生 Tab 与应用锁入口 |
| [`Anode/Core/`](../../ios/Anode/Core/) | Workspace、账号、Keychain、论坛传输、设备认证与应用入口 |
| [`Anode/Community/`](../../ios/Anode/Community/) | 首页、搜索、正文、Markdown、编辑器、账号页面、消息与 NodeImage |
| [`Anode/Design/`](../../ios/Anode/Design/) | 设计 Token、通用组件、外观、日期与共用图片加载 |
| [`Anode/Backup/`](../../ios/Anode/Backup/) | Android 备份转换、iOS 加密导入 / 导出与预览 |
| [`Shared/`](../../ios/Shared/) · [`AnodeWidgets/`](../../ios/AnodeWidgets/) | 每日脉搏快照、WidgetKit 与 App Group |
| [`AnodeTests/`](../../ios/AnodeTests/) · [`AnodeUITests/`](../../ios/AnodeUITests/) | 协议、状态、渲染、布局与 UI 验证 |

`ios/Archived/` 内的 Assets、Terminal、Monitoring、Mail 等代码不参与当前构建，也不引入 Citadel / SwiftNIO 依赖。

## 状态与导航

`Workspace` 是 MainActor 上的共享可观察状态，按账号 UUID 管理凭据、Community、ImageLoader 与本地库。切换账号会替换仓库与视图树，取消旧网络会话；旧上下文的结果不能写回新账号。游客使用独立本地槽。

导航顺序为「首页 / 搜索 / 发帖 / 我的」，使用系统 Tab 与 NavigationStack；发帖是操作入口，打开原有编辑器 Sheet，关闭后保留先前 Tab 与查询状态，游客先登录。分类选择提升到 AppTabs，编辑器沿用当前分类；提交成功回到首页并触发重验证。首页顶部只显示分类条，固定采用新评论顺序；频道管理位于「我的 → 管理频道」，置顶开关保留在列表。

iPad 常规宽度使用 NavigationSplitView，阅读详情时保留浮动 Tab；手机详情隐藏底部 Tab。首页列表独立控制 inset，避免详情导航栏的显隐改变已保留的滚动位置。`FeedScrollPosition` 由 AppTabs 持有，而不是绑定在单次 FeedView 生命周期；Tab / 分栏转场结束、滚动容器重新挂载和最终布局完成后会再次校准 offset，账号 generation 变化时重置。新帖提示覆盖在列表右下方，不占用顶部分类或推移已有行。搜索与首页各自维护查询状态、取消任务和分页；视图使用系统文字样式并支持 Dynamic Type。

首页采用先展示缓存、再后台重验证的策略。查询缓存保持行标识、顺序、已加载页与滚动位置；60 秒后视为过期，10 秒内抑制重复尝试。从详情、其他 Tab 或后台返回时按生命周期检查，新帖在用户阅读列表下方时暂存。详见 [刷新专项](RENDERING_REFRESH_ANIMATION_AUDIT.md)。

## 会话与协议

`ForumTransport` 是 actor，使用独立临时 URLSession，关闭系统共享 Cookie、URL 缓存与自动重定向。论坛 Cookie 仅按 HTTPS 主机和匹配路径发送；公开 RSS 不携带论坛凭据。请求层区分站点验证、过期会话、HTTP 和网络错误。

登录使用独立 WebKit 临时数据仓，用户手动完成登录、2FA 与站点验证。接收 Cookie / User-Agent 后请求站点确认成员 ID，再保存到 Keychain。应用不保存密码。账号删除时清除对应凭据与本地文件。

`Community` 与 `ForumParser` 处理 NodeSeek HTML、Base64 页面配置、RSS 和 JSON。SwiftSoup 解析结构，SwiftUI 渲染原生内容。接口与对应入口见 [协议映射](API_MAPPING.md)。

## 正文与图片

`MarkdownParser` 生成块结构，`MarkdownViews` 渲染标题、列表、引用、代码、表格、ANSI 和原生 tabs。解析限制递归深度，对缺失围栏或异常容器降级；代码围栏内的冒号文本保持为代码。图片提取递归遍历全部标签，包括未选中的内容，供帖子与编辑预览共用相册。

`Design/RemoteImage.swift` 中的 ImageLoader 负责加载、并发合并、取消、下采样与解码。公开图片使用独立会话，允许受约束的 HTTPS 重定向，不改变论坛传输的重定向策略；站内头像等资源走受限论坛路径。内存缓存与上限 128 MiB 的公开图片磁盘缓存复用内容，支持 ETag / Last-Modified 条件请求并遵循缓存响应头。

支持 JPEG、PNG、WebP、GIF 与受限 SVG。SVG 经过限制后在隔离 WebKit 中栅格化，外部资源和字体受限；大 GIF 或 Reduce Motion 场景使用静态帧。已解码图片的宽高比保存在最多 512 项的本地布局元数据缓存中，正文再次出现时可直接预占高度；缺失或错误的 MIME 仅在 ImageIO/WebKit 验证字节确为图片后接受。图片预览使用原生缩放表面和分页，具体限制见 [平台差异](IOS_LIMITATIONS.md)。

代码与表格在各自容器横向滚动，正文按可用宽度排版。动画使用共享 Motion Token，响应 Reduce Motion；系统导航、Tab 与 Sheet 保持系统行为。

## 持久化、备份与系统共享

本地记录使用小型 JSON 文件，受系统数据保护，写入采用原子替换。收藏、足迹、草稿、离线页面、频道与过滤词属于本地库；会话与图床密钥留在 Keychain。公开图片缓存与账号数据分别管理。

备份采用 CryptoKit AES-256-GCM 和 CommonCrypto PBKDF2-HMAC-SHA256，v2 加密头作为 AAD。iOS 导出包含用户记录，排除会话与服务凭据；Android 导入只转换收藏、当前账号草稿和关键词，预览列出不支持项，验证后提交。

`Shared/WidgetSnapshot.swift` 仅通过 App Group 分享每日脉搏的计数与更新时间。WidgetKit 显示最近快照；切换账号清理旧快照。真机共享数据需要主 App 和 Widget 均具备匹配的签名与 App Group。
