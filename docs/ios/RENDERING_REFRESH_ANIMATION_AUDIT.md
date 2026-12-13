# 图片、文本、首页刷新与动画专项审计

日期：2026-12-11。审计基于 `feature/ios-port` 当前工作区；保留接管前的全部未提交文件。

以下保留初始审计与分阶段修复证据；设备恢复连接后的最新补验见文末。

## 图片来源与链路

- 头像来自 NodeSeek `/avatar/<member>.png`，经 `Workspace.images` → `ImageLoader` → 带当前账号会话的 `ForumTransport.asset`。站点传输关闭自动 Cookie 存储，拒绝重定向；该路径要求响应为可解码图片且不超过 3 MB。
- Markdown 图片由 `MarkdownParser` 解析为 HTTPS URL，再经 `PostImage` → `RemoteImage` → 共用 `ImageLoader`。NodeImage 与第三方 CDN URL 使用无 Cookie 的独立外部会话；设置 NodeSeek Referer 和图片 Accept 头。
- 原加载器用 ImageIO 解码首帧并按最长边缩图，NSCache 限额 400 项/96 MB，重复请求在同一 actor 内合并，失败缓存 60 秒；下载保存在临时文件。没有持久磁盘图片缓存。
- 外部会话拒绝所有 HTTP 重定向；响应仅接受 `image/*`，并拒绝 `image/svg+xml`。这直接导致观测到的 TQ SVG 与 302 后的 TQ PNG 无法显示。`image/webp` 被允许进入 ImageIO，但尚无项目测试证明当前目标系统的实际解码行为。
- 真实只读页面样本：NodeSeek `post-1098915-1` 的 TQ 报告包含 `tcpquality.org/.../svg/ipv4.svg`，浏览器测得 815×970；GET 返回 200、`image/svg+xml`、109,219 字节、`private, no-cache`。
- 另一真实帖子 post-1097777-1 包含 `tcpquality.ibsgss.uk/r/7TvMz2r5jX.png?section=intl`，浏览器测得初始 302 到 `reports.ibsgss.uk/r/7TvMz2r5jX.intl.png`，最终 200、`image/png`、1,264,477 字节、`max-age=14400`。这是现有拒绝重定向规则造成的确定失败。
- NQ 留档样本 `post-931806-1` 中可见 Check.Place SVG 和 NQ 报告链接；图片响应为 `image/svg+xml`、`max-age=14400`，SVG 使用 `133ch × 108em` 和外部字体引用。NQ/TQ 表示报告/脚本来源，不是固定 MIME 或固定图片尺寸。
- 2026-12-11 复验时，曾用作 NQ WebP 样本的 111666 URL 已从原图片改为 302 到查看器，最终 935×590 PNG 只是查看器画面，不再属于报告内容；该 URL 已退出 NQ 比例断言。WebP 格式验证改用稳定公开样本，避免把第三方图床链接变化误报为解码失败。
- 初始 SVG CSP 计划仅放行内嵌 data 图片和样式，阻止 SVG 的脚本与外部资源；Check.Place 可继续用系统回退字体渲染。跨域跳转仅 HTTPS、有限次数、无凭据/非标准端口且跳转目标通过主机校验；会话不启用 Cookie 存储。
- 上述稳定 NQ/TQ 样本在复验时无需 Cookie 或 Referer 即可返回图片；应用仍为第三方图片发送 NodeSeek Referer 作为兼容头。TQ 的 302 是正常跳转，不做人机验证绕过；旧 111666 查看器跳转则表明第三方链接内容可能改变，不能把扩展名当作格式保证。

## 文本宽度

- `PostRow` 使用头像加垂直文本列，标题最多三行，摘要最多两行；作者元数据用 `ViewThatFits` 在同行统计与下一行统计之间切换。窄屏最可能被挤压的是元数据组合及长作者名。
- 详情正文共享父宽度，段落允许多行；代码块与表格各自使用横向滚动，不应扩展帖子整体宽度。引用和列表有嵌套容器；需避免递归容器对正文施加固定设备宽度。
- 已强化帖子行正文列宽/优先级、作者和多行高度约束。320pt 实际渲染表明系统 Text 可将连续英文和完整 URL 换行，因此保留原始可选文本与链接目标，不插入零宽字符；代码块保持等宽和独立横向滚动。

## 首页数据与刷新

- `Workspace.library.feed` 已持久化首页第一页，`FeedView` 也在 `@State` 中保存全部已加载行；NavigationStack 返回时列表有内存数据。
- 当前刷新路径 `load(reset:)` 会在重置时把分页状态归回第一页的语义不完整：既有更多页和排序/筛选可被刷新覆盖；无缓存的切换会清空列表。缺少最近成功刷新时间、前后台/Tab 激活的过期判断，用户返回首页时无按需后台重验证。
- 初始缓存填充与请求共用 `busy` 状态，加载指示器显示在列表末端；刷新失败以通用错误状态占据首行，未区分“有旧内容可读”。
- 修复方案：首次显示优先读取已存第一页，再请求服务器；已有行时刷新保留当前数据、滚动、页码、分页和筛选，只合并第一页新结果；按时间防抖后在首页重新出现、Tab 激活或应用回前台刷新；网络错误保留内容并提供轻量重试。仅对新增行启用局部列表动画。

## 动画与导航

- App 使用原生 `TabView`、`NavigationStack`、`NavigationSplitView`、系统 Sheet/fullScreenCover，无根视图全局动画，详情返回和系统手势由平台管理。图片预览使用分页 TabView、缩放 ScrollView、双击缩放；频道选择和楼层展开已有 Reduce Motion 检查。
- 已有动画使用方式不统一且 Token 不完整。本轮会新增轻量状态/列表动画 Token，按值限定到首页内容插入、频道选择和置顶切换；Reduce Motion 下关闭自定义动画，不自定义替换原生页面转场或 Sheet。

## 验收缺口

首页没有真实滚动位置/分页保留和 stale refresh 的回归测试；图片链路没有有效重定向、SVG 安全、WebP 解码测试。真实报告页面只读取得上述公开示例，尚未证明每个报告托管域名均可从真机网络访问。截图巡检需覆盖首页返回、NQ/TQ 图片、长文/代码/表格和 Reduce Motion。


## 最终实施与核验（2026-12-11）

### 图片

统一入口仍为 Workspace.images / ImageLoader，头像继续走账号隔离的 ForumTransport.asset，外部图片使用独立可复用的无 Cookie/凭据会话；没有放宽论坛 API 的 RejectRedirects。外部跳转最多 5 次，每跳重新验证 HTTPS、DNS 名称、无用户信息与标准端口，并重新构造无凭据 GET。下载按流累计，12 MiB 上限；SVG 另有 2 MiB 上限。

JPEG/PNG/WebP 由 ImageIO 在 utility task 解码。长图按宽度决定清晰度，单帧最多约 800 万像素/最长边 16384；小 GIF 支持动画（最多 40 帧/解码总量 16 MiB），更大动画使用首帧，Reduce Motion 使用静态首帧。96 MiB NSCache 保存有效期内的已解码结果。共享请求按消费者计数取消；某个页面退出不会取消其他消费者仍在使用的请求。

解码成功后还会保存 URL 到宽高比的布局元数据，内存与 `UserDefaults` 合计最多 512 项、在解码 utility task 中更新。正文第二次出现时可直接按真实比例占位；首次全新图片仍用受约束的 3:4 默认占位，避免超大长图预占一个不可控高度。响应 MIME 为 `application/octet-stream` 或缺失时只进入候选阶段，最终仍必须由 ImageIO/SVG 解析成功。

外部原始图片使用 128 MiB LRU 磁盘缓存，原子保存，遵守 no-store、no-cache、max-age、Expires、Age；过期使用 ETag/Last-Modified 条件验证，304 保留原缓存规则。只有成功解码的数据进入缓存。测试发现 URLSession.bytes 未复用原 URLCache，因此改为显式磁盘响应缓存，跨加载器命中测试通过。

SVG 在关闭 JavaScript 的临时 WKWebView 中，以 data 图片渲染；CSP 禁止外部资源、脚本、字体和连接。拒绝实体/DOCTYPE，保留系统字体回退。NQ 的 ch/em 尺寸按实际报告字体作保守换算。2026-12-11 复验实际取得 NQ SVG（133ch × 108em）、TQ SVG（815×970）、TQ 302 后 PNG（1840×4432）与稳定 WebP（550×368）；均由同一 ImageLoader 真实只读请求解码并检查比例。预览使用原生 UIScrollView，支持 1–6 倍缩放、双击、拖动和 TabView 多图分页；1 倍释放拖动给图库翻页。

### 文本

正文段落/标题限定父容器宽度，帖子文本列获得剩余宽度与布局优先级。代码、表格保持各自横向滚动。320pt 默认及辅助大字号、768pt 大字号测试保留完整 URL 字符和目标，截图显示自然换行，无整页横向撑开。作者名中间截断，详情标题完整多行。消息、搜索、编辑器继续复用已有约束，未作无关业务改造。

### 首页 SWR

FeedSnapshot 保存查询对应的全部已载行、页码、more/rss 与时间戳，最多保留约 16 个查询快照。成功后 60 秒内重入直接显示旧内容；最近尝试 10 秒内防抖，激活等待 250ms。详情返回、Tab 激活、前台恢复走同一判断；下拉刷新强制重验证。请求去重、查询切换取消、离页取消、UUID/账号 generation 防止过期覆盖。

已有列表不清空。第一页响应只原位更新已存在行，保留后续页游标及数据；顶部阅读时插入新行并使用局部动画，中部阅读时在导航栏提示新帖，点击后再插入并滚动至顶部，避免顶部 inset 变化推移当前行。未变化响应不启动列表动画。失败保留内容与分页，提供轻量重试。原 ID 用于 ForEach，置顶与过滤逻辑保持。

真实公开 RSS 首页 UI 测试覆盖详情、搜索 Tab、前后台往返的同一行坐标，容差 8pt。另一次测试在搜索 Tab 等待 61 秒并返回，重验证完成后坐标仍保持（整项 95.4 秒，通过）。合并、页码、重复项、时间判断和失败保留有独立单元测试。未在本轮模拟真实网络断连或服务器删帖。

### 动画

Motion.feedback/content/list 分别为 0.16/0.22/0.24 秒。频道滚动、楼层跳转、展开收起、私信自动滚底和置顶/新帖均使用局部 Token；Reduce Motion 返回 nil。图片完成后直接落定尺寸，避免长图高度改变被动画扩散到正文。导航、Sheet、Tab 与图片全屏继续使用系统转场，没有根视图全局 animation。

### 视觉证据与边界

本轮最终截图位于 screenshots/completion-2026-12-11，另保留此前 screenshots/rendering-2026-12-11 的深色大字号 Reduce Motion 证据；JPEG 质量 65、最长边 1024。本轮目录包含真实解码 NQ/TQ 预览、320/768pt 排版、首页分类和保位、搜索状态。截图代表终态。已加入 5 次滚动/减速性能采样；Animation Hitches Instrument 在 Simulator 上不支持，因此未声称已完成真机 hitch/frame-rate 基准。

未承诺支持所有第三方图床、防盗链或验证页。SVG 外部字体/资源故意不加载，可能与网站字体有细微差异；完全没有本地宽高记录的首次网络图片仍会从受约束的 3:4 占位调整一次，这是不预先读取完整图片内容时无法消除的边界，后续访问使用持久比例。首页数据与 RSS 当前没有帖子缩略图字段，因此没有用假图或协议外字段补造缩略图；现有场景统一复用头像、正文、Markdown 和预览图片层。该阶段真机连接出现 CoreDevice 4016，结果以模拟器为准；后续恢复连接后的真机证据见文末与 TEST_REPORT。

## 追加修复：NodeSeek 测评标签容器（2026-12-11）

用户报告 `:::: tabs` / `::: tab-item 单线程测速` 无法显示。根因是 iOS MarkdownBlock 模型、解析器与渲染器均未实现这类容器，原先将声明当作普通段落；Android 已有专用解析。

通过 ego-browser 只读取得真实帖子 `https://www.nodeseek.com/post-1097777-1`（【NQ+TQ】hkcloudx intel 200M）的原始 Markdown。该正文包含 4 标签 NQ 报告和 7 标签 TQ 报告，TQ 最后一项正是“单线程测速”，内容为 `https://tcpquality.ibsgss.uk/r/7TvMz2r5jX.png?section=speedtest` 图片。这验证了用户语法对应的实际用法，而非从标签名称假设内容为代码。

### 解析和渲染

- 新增 tabs / MarkdownTab 块；兼容标准及无空格的紧凑写法、较长冒号围栏、嵌套容器、引用与列表内标签。正文长度和递归深度限制沿用现有实现。
- 容器扫描复用代码围栏开闭判断，代码中的 `:::`、`::::` 和假 tab-item 保留原文。缺少结束围栏仍显示已读内容；没有 tab-item 的容器回退为正文；标签前后游离内容不丢失。
- 原生标签按钮独立维护选择，默认第一项，仅挂载当前内容；内部复用原 MarkdownBlocksView、ANSI、表格和 PostImage。普通字号可横向滚动；辅助字号改为纵向列表，让长标题完整换行；选中状态提供颜色、下划线和 VoiceOver selected trait。
- 自定义动画只用于标签条滚动，复用 Motion.feedback 并尊重 Reduce Motion；没有给整个帖子加隐式高度动画。
- imageURLs 递归遍历所有标签及其引用、列表，选中第七项后相册仍含全部七张图，图片点击/缩放继续走现有实现。

### 实际验证与截图

真实源码解析为 4 / 7 两组，实际测速图片经 ImageLoader 下载解码后在 SwiftUI 显示。原生 UI 测试将真实七标签源码放入模拟器临时本地草稿，只打开预览：横向找到并点击“单线程测速”、确认 selected trait、点击图片进入 7 / 7 相册、关闭后切回第一项均通过。未提交帖子。测试后重新定位模拟器数据容器并逐字节恢复原访客 library，确认无测试草稿残留。

320pt 默认字号、320pt 深色 accessibility2、768pt 深色 accessibility2 的布局拟合和截图已核对。第一次辅助字号截图暴露横向容器裁切多行标签的问题，最终改为上述纵向列表；验收截图来自修正后通过的测试。

截图仍在 screenshots/rendering-2026-12-11：tabs-captured-single-thread.jpg、tabs-live-single-thread.jpg、tabs-live-gallery.jpg、tabs-320-default.jpg、tabs-320-large-dark.jpg、tabs-768-large-dark.jpg。均为质量 65 JPEG、最长边不超过 1024、单张低于 700 KiB。测试统计及结果路径见 TEST_REPORT 的追加修复节。

## 真机补验（2026-12-11）

设备恢复连接且用户完成登录后，在 iPhone 17 Pro / iOS 27.3 分批验证：图片与布局组件 **7 项通过**；只读 UI 最终复跑 **4 项通过**；临时本地草稿 tabs UI 最终复跑 **1 项通过**。初批存在系统弹窗中断，最终复跑结果与早先失败分别保留，详见 [真机测试记录](TEST_REPORT.md#2026-12-11-真机补验)。

真实 NQ / TQ SVG、重定向 PNG、WebP、浅深色预览、缩放复位、320pt / 768pt 组件拟合与辅助字号验证通过。首页覆盖详情 / Tab / 前后台往返；在搜索 Tab 等待 61 秒后返回并重验证，同一行 Y 坐标保持在 8pt 容差内，新帖暂存提示正常。768pt 组件拟合不代表 iPad 真机验收。

真实七标签报告在当前账号的临时本地草稿预览中显示“单线程测速”，进入 **7 / 7** 相册并返回成功。首次脚本因登录后草稿入口在屏外失败，补充滚动定位后通过；只修改测试文件。原 library 已逐字节恢复，未发布帖子或执行其他站点写操作，会话与设置保留。

本次截图位于 `screenshots/device-2026-12-11/`。README 与 iOS 概览现使用该目录的 `home-retained-scroll.jpg`、`tabs-live-single-thread.jpg` 与 `tabs-live-gallery.jpg`；其余浅深色图片、辅助字号与搜索截图见测试记录。图片均为质量 65 JPEG、最长边 ≤1024、单张 <700 KiB。

本次真机构建 0 错误、0 警告、0 分析警告；未重跑静态分析。系统 Reduce Motion 开关下完整交互、应用锁、匹配签名后的 Widget App Group、全部图床、真实断网与 Instruments 性能仍待验收。

## iPad 分栏 / Tab 保位回归（2026-12-13）

GitHub Actions 在 Xcode 26.6 的 iPad 任务中复现了首页阅读位置回归：`testHomeRetainsVisibleRowsAcrossDetailTabsAndForeground` 记录目标行原始 `minY = 260 pt`，详情返回通过，但搜索 Tab 往返和前后台恢复后均变为 `488 pt`，位移 228 pt，远超 8 pt 容差。该结果说明系统转场本身没有丢失列表内容，问题发生在 Tab / 分栏重新布局后的滚动偏移恢复。

修复不再只依赖 `FeedView` 内部的一次性状态：

- `FeedScrollPosition` 由 `AppTabs` 持有，跨普通 Tab 切换保持同一控制器；`CommunityHome` 将它传给窄屏 `NavigationStack` 与 iPad `NavigationSplitView` 侧栏。
- 首次 suspend 时读取当前 `UIScrollView.contentOffset`，避免沿用更早的拖动值。滚动容器重新挂载时通过 `needsRestore` 再次恢复。
- 转场完成后在三个时点复核偏移：首个主队列回合、150 ms、400 ms。仅在用户没有拖动、减速或追踪时设置 offset，避免与新的手势竞争。
- 账号 generation 变化时重置位置，避免登录账号切换后把旧 feed 的 offset 应用到新内容。

本地 Xcode 27.2 / iOS 26.2 下，iPhone 17 Pro 与 iPad Air 11-inch (M3) 的完整 UI 测试均为 26 项、8 通过、18 条件跳过、0 失败；iPad 保位专项 35.311 秒通过，iPhone 同项 37.383 秒通过。GitHub Actions 运行 49084191233 在 Xcode 26.6 / iOS 26.5 下也确认 iPad 保位专项通过，整条任务失败来自另一项搜索键盘断言与 iPhone 公开 RSS 加载。

为避免网络波动再次阻断保位验证，首页专项新增 Debug-only `--ui-fixture-feed`：隔离 Workspace 注入 24 条固定帖子，并跳过自动 revalidate。保位语义不变，但测试不再依赖真实 RSS。详细测量、两次托管结果和测试稳定性修复见 [测试记录](TEST_REPORT.md#2026-12-13--ci-超时与-ipad-首页保位回归)。
