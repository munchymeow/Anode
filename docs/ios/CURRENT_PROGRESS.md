# iOS 内容兼容性进度 · 2026-12-13

工程 ios/Anode.xcodeproj，scheme Anode，分支 feature/ios-port。接手时 git status 有 60 项，已跟踪 33 文件 +3223/-883，含先前未提交与未跟踪实现。保留它们，不重置、不提交。真机已登录，若需要登录由用户操作，禁止站点写入。原始日志放在 /tmp/anode-iphone-20261212-kGA3ot。截图只保留缩小版。

## 1 · 只读审计

| 能力 | 接手时状态及依据 | 后续处理 |
| --- | --- | --- |
| 表情 | Android NodeSeekStickerAndAnsiSupport.kt 有目录，iOS MarkdownInline 无。网页 post-825927-1 的 Markdown 中 :xhj005: / :xhj010: 对应 img.sticker | 同步实际四组目录，正文、标题、消息与编辑器共用 |
| 格式 | MarkdownParser 已有标题、列表、引用、代码、表格、tabs 和独立图片，行内代码会被裸 URL 检测命中，HTML 和混排图片处理不完整 | 按块保护代码，受限 HTML 转换，不执行脚本 |
| 链接 | MarkdownBody 仅投票和系统打开，Android 支持提及和楼层。网页实际为 @姓名 [#3](/post-825927-1#3) | 统一站内路由、Universal Links 和网页降级 |
| 网页卡片 | 无元数据服务 | 按需读取，隔离 Cookie，限制目标、字节与并发 |
| 用户资料 | AccountServices 仅基础资料及网站入口。浏览器只读验证 getInfo/51198?readme=1 的 detail，以及 list-discussions / list-comments 的 discussions、comments、post_id、floor_id、text，每页 15 条 | 保留权限，添加公开字段及原生分页活动 |

核对网页 markdownEditor-DE42L09T.js 与 Android 目录一致。AC 娘 149、洋葱头 22、小黄鸡 32、Fluent 49。真实会话下 001.png 和 013.gif 均 200，后者声明 GIF 但字节为 PNG。Fluent 有 WebM、HEVC MOV 和静态 PNG。匿名终端请求 403，沿用站内会话，不能绕过验证。此前真机首批 19 通过、1 源码探针跳过、2 UI 中断，待复跑。下一步实现 2 至 5，再做模拟器及真机验收。

## 2 · 内容渲染

在原分支增量修改工程引用、ForumSticker、MarkdownParser / Views、RemoteImage、PostRow、ThreadComponents、AccountServices、ComposerView。四组目录与站点资源核验完成。SwiftUI 原生文字嵌图、受限 MOV 解码、最近使用、iOS 18+ 选区插入与 iOS 17 末尾插入，未知或失败保留原文。初次编译发现 Image 无障碍修饰改变类型，已移到文本层。待单测、真机验收及站内路由。

## 3 · 链接

同一分支新增 ContentLinks，接入 MarkdownViews、ThreadView、AccountServices、ComposerView、SearchView 与 CommunityHome。帖子、楼层、用户、频道、搜索、jump 包装均从链接解析，外链仅在用户点击后尝试 Universal Link，失败使用系统浏览器组件。前一条测试过滤器未匹配用例，已更正为 MarkdownTests 重新运行。下一步为隐私可控的网页卡片和用户活动。

## 4 · 卡片

MarkdownTests 16 项通过，LinkPreviewCard 编译通过。每组块只把第一条独立 URL 转卡片，正文锚文本和行内链接保留。LPMetadataProvider 无法对每次重定向、Cookie 和读取上限逐项控制，因此采用 SwiftSoup 解析公开元数据，手动按需加载，禁用重定向、共享凭据和 Cookie。下一步验收资料与测试网络队列。

## 5 · 资料

在同一分支添加 PublicProfile 和活动解析，接入 AccountServices。公开字段按返回值显示，帖子 / 回复从现有站点读取并分栏分页，头像可预览，UID 可复制。未查询账户设置或私有签名字段。下一步测试模拟器和用户已登录的 iPhone。

## 6 · 设备验证与恢复

- 工作区仍在 feature/ios-port，保留已有改动，未提交。增量测试文件为 ContentCompatibilityTests、AnodeUITests 和 DeviceSearchUITests。签名复用原本机设置，命令行不携带 App Group，不改工程签名。
- 登录会话已在真机核实。devicefinal.xcresult 27/27 通过，realui.xcresult 3/3 通过。用户搜索 → 主页及帖子 / 回复均可点击加载。资料截图暴露日期本地化与 UID 千位分隔问题，均已修复并复测。signed2.xcresult 10 通过、1 失败，唯一失败为外网 GitHub 探针因保留地址受阻。不能取消地址检查。
- 首页详情、搜索停留 61 秒、前后台往返保位通过。滚动采样 5 轮合计一次 hitch。返回过程另外采集 return.trace 21.388 秒，hitches 表为空。真机已重新正常启动。没有写入站点，也没有改动账号草稿。
- iPhone 17 Pro 默认模拟器全量 109 项中 93 通过、16 条件跳过、0 失败。静态分析成功。多模拟器同时启动曾导致超时，使用 /tmp/anode-iphone-20261212-kGA3ot/sim-sequence.sh 逐台回归。汇总和可复现条件见 TEST_REPORT。图片在 screenshots/content-2026-12-12。

## 7 · 继续开发（2026-12-12，模拟器）

- 接手续保 feature/ios-port 的全部未提交内容，基线摘要在 /tmp/anode-continuation-20261212/git-start.txt 和 diff-start.txt。未连接/操作真机；上一节为历史证据，不能当作本轮验收。
- 只读核实旧 iPad 结果包未完成（缺 Info.plist），因此重做模拟器回归。当前基础 ContentCompatibilityTests + MarkdownTests **22 通过**：content.xcresult。
- 已增补 Android 对齐的 .html / comment- / 分类页 / 多层 jump 路由、楼层优先定位，Universal Link 调用可测试且页面退出取消网页降级；预览读取遇超限直接失败而非接受截断 HTML。
- 新增 LinkRoutingRegressionTests 和 OfflineContentVisualTests；四组真实资源仅加入 AnodeTests/Fixtures/ContentAssets，Workspace 允许注入现有 ImageLoader，正式默认路径不变。尚待统一构建。
- 正在并行补 Markdown 代码/实体/HTML/任务列表边界及公开资料 DTO 别名/活动分页；两位修改者完成后统一编译、修复、跑全量和四尺寸视觉验证。首次 link.xcresult 编译读到资料修改中间态失败，不计通过。

## 8 · 实现与首轮回归已完成

- MarkdownCompatibilityAuditTests 已接入：多反引号/跨行/缩进代码、实体/属性、任务、表格、预算和安全文字后备共 11 项。新增 Fluent HTML video 转表情，普通视频安全链接后备。
- PublicProfileAuditTests 19 项对齐 Android DTO；AccountServices / PublicProfile 补别名、公开头像、真实统计、日期、活动元数据与失败页重试状态。资料截图发现头像内嵌重试按钮，已去掉。
- LinkRoutingRegressionTests 4 项覆盖 Android 路由兼容、Universal Link 成功/降级、传输隔离/大小/错误、最后观察者取消后重试。资源仅在测试包，Workspace 默认行为不变，新增可选依赖用于隔离测试。
- unit3.xcresult：126 项，120 通过、6 条件跳过，0 失败。随后增加视频用例，ipad-full.xcresult：144 项，128 通过、16 条件跳过，0 失败（127 单元+17 UI）。新增资料视觉测试单独 ipad-profiles.xcresult 2/2 通过。iPad 截图已按 <=1024 / <700KB 导出并检查。
- 当前 /tmp/anode-continuation-20261212/iphone-full.xcresult 正在跑常规 iPhone 全量，analyze.log 正在分析最终修正；之后依次跑 Compact、大屏以及系统深色/辅助字号/Reduce Motion，并更新最终测试表。此阶段未提交、未碰真机、未向站点写入。

## 9 · 消息提升为主 Tab 与未读修复（进行中）

- 用户新增要求：底栏顺序「首页 / 搜索 / 发帖 / 消息 / 我的」，允许真机验证；最新反馈为打开未读消息后状态不更新。保持 feature/ios-port 的全部原有未提交改动，未提交或推送。
- 已实现独立 NavigationStack 消息 Tab，移除个人中心重复入口；游客使用登录提示。新增 InboxState.swift（已入主工程），按账号/分类保存内存缓存、60 秒过期、取消与旧请求防护，真实 unread-count 角标。AccountServices.swift / Workspace.swift / AnodeApp.swift 接入。增加 InboxStateTests.swift 和 UI 用例。
- 查明未读根因：回复/提及 NavigationLink 没有 markViewed，私信会话写入后没同步列表/角标。现统一由 InboxState.markRead 处理，服务端成功后更新列表与角标；失败保留未读并提示。按 ID 去重，旧计数响应不能恢复红点，旧列表响应不能覆盖已确认的已读；系统通知亦同步。最新用户要求明确涉及此只读状态写入，实机专项只标记一条现有通知，不发送内容/互动。
- 新 16 项消息状态测试通过：/tmp/anode-unread-20261212/unit.xcresult。包括写入失败重试、重复/重叠打开、跨账号响应、旧列表/角标保护、私信/系统消息。测试不向真实站点写入。
- 上一轮 /tmp/anode-message-device-20261212/device-unit.xcresult：iPhone 17 Pro / iOS 27.3，138 项中 133 通过、5 条件跳过、0 失败；这是最新未读修复前的证据。默认模拟器 messages-first.xcresult 12/12 通过。
- 真机消息三分类正常加载并保留 Tab/搜索状态；旧 UI 用例误断言楼层跳转后一定可见标题，已改为检查原生帖子操作。实机 UI Runner 多次遇系统签名/信任启动拒绝，手动重新安装并 launch 后曾恢复；失败结果保留，不计为通过。
- Universal Link 实机专项调用系统：当前 GitHub、YouTube、Discord 三个公开 URL 均返回 declined；未验证安装 App 接管成功。应用内 Safari 的成功/降级分支已做单元测试。不得称三者已接管。
- 首页大屏详情返回约 49pt 偏移确实复现。已将滚动探针移入 List 行内，修复同查询重新出现时误清除保存位置；当前方案待最终回归，不能声明已修复。多个失败结果及记录在 /tmp/anode-message-device-20261212/*return*.xcresult。
- /tmp/anode-unread-20261212/device-build.log 正在为实机重新构建；max-full.xcresult 正在跑最终全量。已再次备份当前真机 Library/Application Support/Anode 至该目录 device-before，不能用早期匿名备份覆盖。
- 上一阶段最终模拟器结果：/tmp/anode-continuation-20261212/iphone-full.xcresult 129通过/16跳过/0失败；iPad 128/16/0，Compact 与 Max 各4/0/0；静态分析成功。Max 截图已缩小导出并检查。此为消息改动前的版本证据。
- 下一步：完成当前构建/全量结果；实机单条未读通知打开→返回→重启持久化；复核实机登录、草稿与偏好；继续修复首页保位；跑必要尺寸/辅助功能回归；更新 TEST_REPORT、FEATURE_PARITY、DESIGN_SYSTEM 和最终截图。所有 .xcresult / 大日志 / 原图只存 /tmp，文档截图 <=1024px 且 <700KB。


## 10 · 最新未读同步验收与设备离线

- /tmp/anode-unread-20261212/max-full.xcresult 已完成：146通过/19条件跳过/0失败，0构建诊断。device-ui.xcresult 2通过/1跳过/0失败：实机首页保位与消息三分类/搜索/发帖返回通过；单条未读专项因现有账号无未读回复跳过。
- 日志只读核实：2026-12-12 17:41:02 上海时间，reply-to-me/markViewed HTTP200，success=true。随后暂无未读回复。另增 testConfirmedReadNoticePersistsAfterRelaunch，仅用环境变量传当前账号已有通知ID做两次启动检查，不在业务代码硬编码；运行前设备转为 unavailable，未完成此补测。
- Native InboxView 新增测试夹具走正式 Community/ForumTransport，截图未读→已读→深色辅助字号。首次夹具缺测试凭据，正式传输正确拒绝，已仅修正夹具。final-max.xcresult 正在跑后续全量。
- 最后补齐快速返回：markRead 内独立完成用户发起的写请求，不让 SwiftUI 详情 task 取消中断；账号 epoch 仍防跨账号回写。新增 testQuickBackDoesNotCancelUserRequestedReadAcknowledgement。最后生产源码新增 ThreadView 初始楼层决定页码、通知 read/楼层别名保护，尚待最终批次覆盖。
- 实机当前 unavailable；不要声称最终版本重新安装/重启已读专项通过。之前的登录与数据备份仍保留，未恢复任何旧数据。此时继续模拟器最终测试、截图、静态分析及文档收尾。


## 11 · 未读阶段最终矩阵已收取

- 收取 /tmp/anode-unread-20261212/matrix.log，四步 exit=0。final-iphone.xcresult 与 final-ipad.xcresult 各 **149通过 / 20条件跳过 / 0失败**；final-compact.xcresult **25通过 / 0跳过 / 0失败**；final-analyze 成功。覆盖最终的快速返回独立任务、通知别名及楼层页码修改，替代第9、10节中的待完成状态。
- final-max.xcresult **148通过 / 20条件跳过 / 0失败**，时间早于快速返回最后调整，不替代上述两套全量证据。消息离线视觉截图已导出至 screenshots/messages-2026-12-12。
- 真机两次重启验证已读状态仍因设备 unavailable 未完成；没有将跳过当作通过。当前工作保留全部已有修改，没有提交或推送。

## 12 · 帖子阅读等级遗漏修复（模拟器验收完成）

- 最新用户反馈：列表没有等级限制提示，打开后只显示404。对照 Android NodeSeekHtmlParser.kt / TempScriptParser.kt 与其站点结构测试，确认普通列表从 .post-title use[href=#lock] 的外层span提取等级，置顶轮播从 rank 读取，255为作者私有。iOS此前均遗漏；现新增 Topic.requiredRank，旧缓存缺该字段仍可解码。
- 改动：ForumContent.swift（列表、搜索、轮播去重补值、正文、权限提示分类、404后备），PostRow.swift（共享等级标记与VoiceOver），ThreadComponents.swift / ThreadView.swift（详情标记、站点返回新等级、加载失败禁用回复、登录/重试），ForumTransport.swift（仅站内帖子GET的403/404检查明确站点权限说明，保留Cloudflare/API/普通404），PublicProfile.swift（活动携带等级进入详情）。
- 不根据404臆测等级，不比较未知的当前账号等级而阻止作者访问，不改变Cookie、草稿、Session或已有保位策略。
- AnodeTests.swift 新增 TopicAccessTests，首轮8/8通过；其后补充端到端Community路径与详情新等级覆盖，正在跑最终iPhone全量。OfflineContentVisualTests.swift 新增正式原生列表/详情的隔离404截图，不接入正式业务，不向站点写入。
- 日志与结果保存 /tmp/anode-rank-20261212/。实机重新检查仍 unavailable，继续模拟器；后续为最终结果、窄屏/iPad视觉、静态分析和截图检查，随后更新本节与 TEST_REPORT。


### 第12阶段最终结果

- /tmp/anode-rank-20261212/iphone-full.xcresult：**158通过 / 20条件跳过 / 0失败**，构建0 error / warning / analyzer warning。新增8项权限测试及原生权限页视觉测试全部通过；已有消息、搜索、首页保位与内容回归保持通过。
- compact.xcresult、ipad.xcresult 各 **10通过 / 0跳过 / 0失败**，含原8pt首页返回保位UI；max.xcresult **9通过 / 0跳过 / 0失败**。analyze.xcresult 静态分析成功；device-build.log 真机目标签名构建成功。
- 16张浅/深色辅助字号的原生列表/详情截图导出到 screenshots/rank-2026-12-12，最长边<=1024，最大75,766字节。已检查普通iPhone、SE、iPad与Max代表图：标记正确、未裁切，详情从列表Lv3更新为站点明确返回Lv4，未开放失败页回复。原图/日志/结果包仅在/tmp。
- 本轮源代码改动为 ForumContent、ForumTransport、PostRow、ThreadComponents、ThreadView、PublicProfile 六文件，测试改动为 AnodeTests、OfflineContentVisualTests；同步四份交付文档，新增16张截图。全量Git差异仍包含之前多轮改动，不全部归入本次。git diff --check通过；未提交或推送。
- 已有RSS源不提供等级时不虚构标记；加载后以站点明确权限提示补充。没有用本地未知的账号等级禁止进入。实机当前仍unavailable，安装/真实受限帖子检查及之前的两次启动已读持久化仍待连接后完成，未计入通过。
- 下一步若继续：先检查真机连接状态；连接恢复后安装已构建版本，只读核实真实受限帖子提示和正常帖阅读，补做已读状态两次启动确认，不执行发帖/回复/点赞等操作。不必重跑已完成的全套模拟器矩阵。


## 13 · 刷新与切换时滑动卡顿优化（模拟器回归完成，实机待测）

- 用户新增反馈：刷新数据或切换页面时上下滑动明显卡顿。保留全部未提交代码，不reset/commit/push。当前真机仍unavailable，使用iPhone17Pro模拟器iOS26.2。性能证据保存在 /tmp/anode-performance-20261212。
- 原因审计：Workspace.updateLibrary在主线程编码/原子写整份资料（含最多30份收藏正文），首页刷新及ThreadView.remember均走此路径；library整体变更让每个PostRow重新读取收藏/频道并重绘。FeedView.visibleTopics在每行background与onAppear闭包重新过滤整个列表，导致重复计算；网络刷新会动画所有行。普通ForumText也先创建AttributedString后测量。
- 新建纯测试RefreshPerformanceTests：正式FeedView + 列表隔离URLProtocol，240条缓存、20份大正文、8轮刷新/滚动及两次Tab往返，CADisplayLink记录帧间隔。before2.xcresult基线：P95 352.809ms、max392.969ms、33帧、4.713s。该指标是主线程回调间隔，不等于真实屏幕FPS。
- 已改：LibraryPersistence串行后台写入可重建缓存/阅读历史；显式草稿/收藏/导入仍同步保存，队列保证后写不被旧缓存覆盖；账号读回/删除前drain，后台flush。Workspace.favoriteIDs/boardNames/availableBoards/hiddenBoards/mutedTerms拆分观察，内容不变不通知。FeedPresentation每次body仅过滤/分组一次，分页ID预计算；网络数据更新无整表动画，显式置顶/新帖操作保留Token；移除ForEach重复id，PostRow值相等时跳过重建。
- MarkdownCache后台预解析正文及行内格式，使用成本上限；重复正则/NSDataDetector复用。CommunityParsing actor明确后台解析边界。ForumText普通文字直接Text(verbatim:)。
- 首轮after-first.xcresult：P95 71.819ms、max283.302ms、145帧；after-second2.xcresult P95 78.868ms、max272.632ms、143帧，新增存储/观察隔离/保位/Markdown专项通过；actor.xcresult P95 73.055ms、max272.931ms、142帧。最终普通文本快路径和应用后台flush未包含这些历史数字，后续需跑最终版本。
- Instruments Time Profiler对已启动模拟器一直卡在Waiting for device to boot，已终止，不能算采样成功。改用macOS sample采到7s的真实测试进程。复核线程归属后确认HTML解析在cooperative后台线程；主线程剩余热点主要为SwiftUI列表layout和文字测量，不能称HTML解析是本次已证实的主线程根因。
- 新增LibraryPerformanceRegressionTests五项验证后台线程写入、FIFO显式保存不被覆盖、草稿收藏保留/无关行不失效、账号立即切换隔离、失败报告、预热Markdown兼容。首次Equatable actor隔离编译错误已改nonisolated；早期测试夹具self捕获编译错误已修正，失败包保留。
- 此阶段开始Release性能构建（ENABLE_TESTABILITY=YES临时命令行）；首个Release未启testability导致测试模块无法导入，不改变正式工程设置。下一步收取Release实际数据、最终Debug同条件比较、模拟器全量和窄屏/iPad保位回归、静态分析及真机目标签名构建。没有连接真机，不得宣称真实设备流畅度验收成功。

### 13.1 · 继续定位刷新与切页
- feature/ios-port 原脏工作区保留。真机 devicectl 仍 unavailable。/tmp/anode-performance-20261212/release2 为优化中间态，Release 临时 ENABLE_TESTABILITY=YES，P95 68.83 ms，最长 164.32 ms。
- RenderingRefreshTests 加分轮长间隔记录、真实滚动容器断言和写入队列清空。recheck 的 Debug P95 91.14 ms，最长 296.57 ms。CommunityHome 保留位置探针，改为收到响应时读取顶部偏移；PostRow 复用元信息测量并延迟创建详情。layout 结果 54.88 / 162.75 ms。FeedStore 将时间戳、加载状态与内容变化分离，store 结果 42.68 / 177.28 ms。均单次模拟器回调间隔，长停顿仍集中在切回首页。
- 后续处理搜索返回、详情、头像和持续变化场景，再跑最终回归与多尺寸视觉验收。所有包与完整日志保留在同一临时目录。

### 13.2 · 列表逐行比较与页面返回
- 原分支，原有改动保留。SearchView 对同一次成功搜索保留分页，手动刷新失败保留旧数据；ForumContent 的成员解析移到 CommunityParsing。ThreadView、ThreadComponents 将每楼合为一个惰性子项，减少过滤与高度偏好更新；RemoteImage 复用静态头像和动画首帧；AnodeApp 补后台任务过期处理。
- review 9 单测与 1 条保位 UI 通过。修正高度回调两个并发警告。RenderingRefreshTests 新增持续变化、缓存失效、刷新不重绘和成员解析测试，测试头像也走隔离的 URLProtocol。changing 9 通过，稳定/变化 P95 49.95 / 55.41 ms。
- /tmp/anode-performance-20261212/final-host.sample.txt 的 ForEachChild 更新包含 Array<Topic> 全量相等比较。CommunityHome 缓存过滤结果并按行只捕获分页布尔值。对应 capture-host.sample.txt 主线程最重 Array.== 单栈由 114 降至 1 个采样点（各采样 4 秒，采样本身显著扰动运行）。独立 capture 10 通过，稳定/变化 P95 33.36 / 46.24 ms。下一步全量、签名构建、辅助字号与多设备回归。OfflineContentVisualTests 增加长作者、浏览和回复数场景。

### 13.3 · 详情保位与签名
- 同分支保留未提交状态。ThreadView 同页刷新取消隐式跳首楼，跨页与点选楼层继续定位；ThreadComponents 对无提及的普通回复跳过引用解析，ForumContent 预热剥离引用后的实际正文，RenderingRefreshTests 增加相应测试。
- 首轮全量运行在以上详情收尾前启动，Debug 稳定/变化回调 P95 为 30.73 / 39.35 ms。原 8pt 首页 UI 通过，真实公开首页 5 轮 XCUITest 滚动 signpost 时长平均 2.580 秒（非 FPS）。收尾后 device-final 真机目标临时签名构建成功，release-ready 测试构建成功。下一步核对分析、全量与最终代码的 Release、Debug、过期刷新及各尺寸结果。

### 13.4 · 缓存过期实测
- iPhone 17 Pro full.xcresult 170 通过 / 19 条件跳过 / 0 失败。收尾版 final-pro.xcresult 163 通过 / 6 条件跳过 / 0 失败（162 单元 + 1 UI）。启用真实 61 秒等待，保位 UI 用时 101.262 秒，详情前后 Y 均 206 pt，搜索标签返回、前后台恢复都符合 8 pt 限制，已检查截图显示 6 条新帖未推移阅读位置。
- analyze-final、device-final、release-ready 均零错误、零警告、零分析警告。Release 首跑 2 通过。已更新 FEATURE_PARITY、DESIGN_SYSTEM 和 TEST_REPORT。下一步完成 SE、iPad、Max 模拟器及两次 Release 复测并归档小图；仍无可用实机。

### 13.5 · 本轮交付状态（继续时优先看此处）

- feature/ios-port，保留已有脏工作区。没有提交、推送或执行真实社区写入。性能工作涉及 AnodeApp、Core/Workspace、Community/{CommunityHome,PostRow,SearchView,ThreadView,ThreadComponents,ForumContent,MarkdownViews,ForumSticker,Drafts}、Design/RemoteImage；测试为 RenderingRefreshTests、OfflineContentVisualTests。四份文档已同步，截图位于 screenshots/performance-2026-12-12。部分源码与文档在本轮前就未跟踪，不能仅凭 git diff 判断交付范围。
- Pro full 170/19/0，最终 Pro 163/6/0，SE 与 iPad 各 23/0/0，Max 22/0/0（通过/条件跳过/失败）。SE 和 iPad 详情返回坐标均无偏移，分别为 236.5 与 206 pt。iPad 在游客详情收到站点拒绝，验证了分栏、错误提示及返回保位。四尺寸 11 张缩略图已导出并检查代表图。
- /tmp/anode-performance-20261212 的 before2、capture、full、final-pro、release-final、release-repeat 保存原始性能证据，汇总见 TEST_REPORT.md。Debug 固定数据初始单次 P95 352.81 ms，三次优化后中位数 33.36 ms。最终 Release 三轮固定/变化场景 P95 中位数 33.35/40.13 ms，观察到的最长间隔 107.97 ms。主线程回调不等于屏幕帧率。早期基线与最终测试的头像隔离条件存在差异。
- 下一步只在 devicectl 显示真机可用后安装签名版本，复核已登录长帖、动态表情/头像、下拉刷新中快速滚动、切换 Tab、实际 120 Hz 的长帧与缓存过期保位；之前的等级限制和未读两次启动复核仍待设备恢复。保持禁止真实社区写入的边界。模拟器已恢复原先的 iPhone 17 Pro 启动状态。

## 14 · 全应用流畅度及稳定性复查

- feature/ios-port 原脏工作区继续，起点 33 个跟踪文件 +4689/-1034，另有既有未跟踪文件。实机 devicectl 显示 unavailable，恢复 iPhone 17 Pro 模拟器验证。新日志目录 /tmp/anode-stability-20261212。
- RemoteImage 外部图片由逐字节追加切为 URLSession 代理分块交付，校验响应和实际累计字节。每个 ImageLoader 同时处理至多四个不同资源，等待者独立取消，最后一人取消才停止请求，保留原重定向和凭据隔离。磁盘缓存按替换差量记账，首次和超限才扫描。比例写入不占用布局读取锁，避免固定头像与表情挤占布局数据。
- RenderingRefreshTests 新增 12 张各带 768 KiB 尾部数据的有效 PNG 传输基准、排队取消及内存释放、无长度超限与磁盘替换淘汰测试。初次基准因渲染器按设备倍率输出 6 px 而非 2 px 失败，固定比例后重新测量。burst-baseline 3 次中位数 226.91 ms，image-queue 3 次 139.42 ms（含模拟 30 ms 单次传输等待），三轮图片用例共 42 次通过、1 条件跳过、0 失败。测的是隔离传输，不代表外网或真机帧率。
- 继续检查编辑器保存、长正文、资料与消息重入和内存警告，再做最终功能与性能回归。

### 14.1 · 编辑器、长帖、消息和资料
- Workspace、ComposerView、Drafts 将自动保存与关闭时草稿落盘放入原串行队列，账号和保存版本保护，原子写成功再显示已保存。显式丢弃、发布后的清理、收藏和导入仍保留同步保存。AnodeApp、CommunityHome 收到内存警告回收可重建数据，保留当前频道和用户数据。
- ForumContent、MarkdownViews、ThreadView 优先准备前 5 楼和指定楼层，其余预热由视图任务托管并支持取消，图片顺序与解析树一同缓存。thread-before 与 thread-first 在 40 楼、400 段测试内容上各跑 3 次，从已取得测试数据到首批准备返回的中位耗时 64.95 → 14.93 ms，未测网络与绘制。thread-first 33 次用例通过，包含草稿写入和失败保护。
- InboxState、AccountServices、PublicProfile 将消息和资料解析与排序移到后台，缓存会话摘要，防止旧会话请求覆盖新数据，返回已加载的活动页不再自动从第一页重载。services 41 通过，含隔离读态与资料视觉。SearchView、CommunityHome 取消分页和切频道遗留请求，ForumImageView 允许重复网址单独翻页，ForumSticker 复用可用的内存图。后续验证快速切换、全量回归与 Release 压力。

### 14.2 · 快速切换与验收进展
- 首次 rapid 失败，独立 UIHostingController 没有应用场景的激活状态，频道请求数为 0。测试窗口显式注入前台状态后，快速中断再回频道、过期消息与已读摘要一致性、解析缓存清除和任务取消各跑三轮，rapid-active 共 9 次通过。未改生产场景判断。
- Debug 单测首轮 178 项中 172 通过、6 条件跳过，首页 61 秒缓存过期往返 UI 用时 99.388 秒通过。signed、analysis、release-build、additional-build 构建结果均 0 错误/警告/分析警告。补充 OfflineContentVisualTests 实际 40 楼滚动后清除图片与 Markdown 缓存的测试，待核对最终结果和缩略图。FEATURE_PARITY 与 DESIGN_SYSTEM 已更新。

### 14.3 · 全量与并发测试
- /tmp/anode-stability-20261212/full.xcresult 为 181 通过 / 19 条件跳过 / 0 失败，实际首页位置记录三次均为 199 pt。long 两轮原生 40 楼滚动、缓存清空与返回主帖均通过。Release 5 项各重启 3 轮通过，首页稳定/变化数据主线程回调间隔 P95 中位数为 33.14/42.01 ms，最大间隔 101.72 ms，未消除所有长间隔。
- compact、tablet、large 三组各 42 通过。人工检查发现 SE 辅助大字号下任务复选框左侧略被裁切，MarkdownViews 现优先分配符号实际宽度。final-signed、final-analysis 零错误零警告。TSan 独立构建覆盖图片、资料库、消息共 35 通过，未报告数据竞争；插桩构建有两条重复 rpath 链接警告和无 AppIntents 依赖的提取提示。下一步核对收尾 SE 截图与常规单元复测，保留所有未提交工作。

### 14.4 · 本次最终交接
- final-se 34 通过，SE 辅助大字号任务图标已复核无裁切。final-unit 最终 iPhone 17 Pro 常规单测 169 通过 / 10 条件跳过 / 0 失败。其余结果与限制见 14.3 和 TEST_REPORT.md。所有原图和完整日志保留在 /tmp/anode-stability-20261212，screenshots/stability-2026-12-12 归档 9 张小图。模拟器恢复启动 iPhone 17 Pro。
- 本轮生产源码共 15 个文件，涉及 AnodeApp、Core/Workspace、Design/RemoteImage 与 Community 下的 AccountServices、CommunityHome、ComposerView、Drafts、ForumContent、ForumImageView、ForumSticker、InboxState、MarkdownViews、PublicProfile、SearchView、ThreadView。测试为 InboxStateTests、OfflineContentVisualTests、RenderingRefreshTests，四份文档已同步。Git 整体差异包含以前工作和未跟踪文件，未重置、提交、推送或执行真实社区写入。
- 真机仍不可用。后续重点是真机高刷下切换标签时约 100 ms 长间隔的复核、长正文与密集动态图内存曲线、登录态滚动及未读跨启动验证。尚不能声称首页 P95 比上轮全面改善。模拟器已完成分尺寸与取消、状态隔离测试，无需重复移植。

## 15 · 2026-12-13 真机补验
- feature/ios-port，接手 Git 33 个已跟踪文件 +4860/-1047，另有前序未跟踪实现。保留原状态。/tmp/anode-device-20261213 存放本轮私有日志、安装前应用资料备份和结果包，勿将账号数据或真机私信截图纳入仓库。
- iPhone 17 Pro，iOS 27.3。Xcode 管理的描述文件没有 App Group，沿用上轮命令行 CODE_SIGN_ENTITLEMENTS=，未改项目签名。build-device 成功并覆盖安装、启动，unit 174 通过 / 5 条件跳过 / 0 失败，包含登录表情及公开资料。release-base 构建成功，base-perf 四项各三轮通过。live、retry-ui 在启用 XCTest 自动化时等待手机密码超时，未执行任何 UI 断言。下一步补外网、已读、等级、高刷及性能对照。

### 15.1 · 授权恢复、真实数据
- iOS 系统授权后 auth-retry 真机 XCUITest 21.437 秒通过，DeviceSearchUITests 在首屏锁定已有已读通知，再启动复核同一个服务端 ID，不修改读态。signed-flow 正在执行。ContentCompatibilityTests 增加实机只读测试，real-read 两个用例各独立重启两次通过，真实 Lv.2 明确拒绝，普通帖与三类消息读取通过。
- external 补测通过四项（真实报告 SVG/WebP、图库、七标签报告、登录 WebKit），GitHub 预览 privateAddress 失败，保留地址防护。Config/Anode-Info.plist 和 RenderingRefreshTests 增加原生刷新率采样选项。native-before 在固定组 CoreDevice 通信失效，native-retry 单独重启两轮成功。CommunityHome、Workspace、Shared/WidgetSnapshot 正在优化，继续核实保位及长帧。

### 15.2 · 真机 UI、性能与资源回归
- signed-flow 10/0/0（通过/跳过/失败），详情往返 Y=172.67 pt，61 秒过期及前后台往返满足 8 pt。系统拒绝三个服务链接的直接接管，不能算原生接管成功。touch 新包 2/0/0，覆盖下拉刷新快滑、搜索/消息往返、Lv.1 真实拒绝与回复禁用。未读变已读只使用隔离数据。
- CommunityHome 避免重复设置相同偏移，Workspace 与 Shared/WidgetSnapshot 跳过隔离目录和无共享资格的 Widget 刷新。保留原滚动分页布尔值，试验逐行回读未改善 P95，已撤回该试验。RemoteImage 复用头像失败退避并释放动画视图。LinkPreviewCard 改为限量分块读取，受限地址和断网分别提示，AnodeApp 收内存警告时一同释放预览缓存。
- latest-unit 181/1/0。首轮 GitHub 真实地址拒绝单列 external 失败。high、final60 各 4 项 × 3 轮成功，120 Hz 请求下固定/变化回调 P95 中位数 9.48/8.97 ms，仍有长间隔。Debug 同步解码测试出现优先级提示，测试改用与正式代码相同的后台优先级，追加长帖滚动内存采样。真机原图只存本地，仓库仅归档无私人内容的缩略图。待收 Release UI、后台解码复测和内存、签名分析结果并重新安装普通 Release。

### 15.3 · 2026-12-13 10:37 真机交付
- feature/ios-port，保留原有多轮改动。收尾时 35 个已跟踪文件有变化，Git 短状态共 75 行，含未跟踪文件。未提交、未推送、未执行真实社区写入。
- 本轮改动涉及 CommunityHome、Workspace、WidgetSnapshot、Anode-Info.plist、RemoteImage、LinkPreviewCard、AnodeApp 和 RenderingRefreshTests、ContentCompatibilityTests、LinkRoutingRegressionTests、OfflineContentVisualTests、DeviceSearchUITests。已更新四份 iOS 文档及 screenshots/device-2026-12-13 下的四张脱敏截图。
- Release UI 2 项通过，首页往返 Y=209 pt。stress 7 项各跑两次通过，长帖第 5 轮宿主占用 83.71 / 80.77 MiB。普通 Release 构建、静态分析、签名检查通过，已覆盖安装并启动，核实首页及账号选择、数量、草稿、收藏、屏蔽词、隐藏板块。真机日志和私有备份在 /tmp/anode-device-20261213，数据与限制见 TEST_REPORT.md 同日章节。
- 后续优先定位偶发超过 50 ms 的回调间隔，补齐 Instruments 帧数据。final-github 重试仍被 privateAddress 拒绝，需在可正常解析到公网地址的网络复测。另待匹配 App Group 签名验证小组件、有可接管链接的应用验证 Universal Links。真实未读改已读涉及写入，本轮仅验证已读重启及隔离状态转换。

### 15.4 · 2026-12-13 回帖中文输入修复
- 根因定位在编辑器的 SwiftUI 选区与焦点桥接，不在键盘类型或站点编码。iOS 18 分支的 `TextEditor(text:selection:)` 与程序化焦点、逐字状态刷新叠加时，输入法组合文本可能被外部状态覆盖。工程没有 `asciiCapable`、语言限制或禁用第三方键盘的配置。
- `ComposerView` 的正文改用原生 `UITextView`。输入法存在 `markedTextRange` 时不再回写绑定文本；外部替换仅在组合结束后执行。表情与 Markdown 工具继续插入当前选区，焦点请求改为单向版本号，避免焦点回调形成反复抢占。标题仍使用 SwiftUI TextField，私信仍使用原有 TextField。
- 新增 `MarkdownTextEditorTests` 覆盖拼音 marked text 不被旧绑定值覆盖；新增真机 UI 用例覆盖新帖子与真实回帖的中文、英文、Markdown 和 Emoji 混排，以及关闭后草稿恢复和放弃。未调用任何发帖、回复、点赞或其他社区写入接口。
- 修改文件为 `ios/Anode/Community/ComposerView.swift`、`ios/AnodeTests/MarkdownTests.swift` 和 `ios/AnodeUITests/DeviceSearchUITests.swift`，另更新文档并归档 `screenshots/device-2026-12-13/composer-chinese-input.jpg`。
- 真机全量单测 183 项、0 失败、12 项按需真实站点测试跳过。新帖中文草稿恢复用例、真实回帖中文草稿用例和既有发帖导航保持用例均通过。普通 Release 构建、签名验证和安装启动通过，覆盖安装前后账号、草稿、收藏、屏蔽词与隐藏板块一致。
- 待真机人工验收系统拼音候选词和第三方中文输入法。XCTest 自动化连接硬件键盘后软件键盘会隐藏，因此本轮用 UITextView `setMarkedText` 验证组合态，并在真机验证 Unicode 中文写入及持久化，不能替代对每一种第三方输入法的逐一验收。

## 16 · 2026-12-13 CI/CD 超时与 iPad 首页保位修复

- 失败基线为提交 `b8294ee` 的 GitHub Actions 运行 49079616937：Xcode 26.6 下两个任务的分析和构建均通过；单元测试均为 171 通过、12 跳过、0 失败；UI 测试 iPhone 7 通过，iPad 5 通过、1 失败，随后两个任务都因原 12 分钟合并测试步骤超时。iPhone 的超时不能解释为存在第 8 个 UI 断言失败，它是全量测试尚未跑完。
- 唯一执行到的 UI 断言失败是 `testHomeRetainsVisibleRowsAcrossDetailTabsAndForeground`。目标行原始 `minY` 为 260 pt，搜索 Tab 往返后与前后台恢复后均为 488 pt，偏移 228 pt，超过 8 pt 容差；详情返回阶段本身通过。该结果确认是 iPad 分栏与 Tab 布局下的阅读位置回归，不应通过放宽阈值处理。
- 首页保位控制器已从 `FeedView` 内部提升至 `AppTabs`，由应用 Tab 生命周期稳定持有，并通过 `CommunityHome` 传入窄屏和 `NavigationSplitView` 两条路径。账号 generation 变化时重置位置，避免跨账号恢复旧 offset。
- `FeedScrollPosition` 现在在首次 suspend 时读取滚动容器当前 offset，记录 `needsRestore`；滚动视图重新挂载后自动恢复。恢复会等待转场和最终布局，在 150 ms / 400 ms 两个后续时点再次校准，但用户重新拖动时不干预。`LinkedChannel` 和性能测试宿主也显式传入独立控制器。
- `.github/workflows/ios.yml` 已拆分 `AnodeTests` 与 `AnodeUITests`：单元测试上限 10 分钟，UI 测试上限 25 分钟，任务总上限 50 分钟；分别上传 `anode-<family>-unit-xcresult` 与 `anode-<family>-ui-xcresult`。全量测试目标没有缩减，条件跳过仍由各测试自身环境开关控制。
- 本机 Xcode 27.2 / iOS 26.2 完成双端验证：iPhone 17 Pro 与 iPad Air 11-inch (M3) 的单元测试均为 183 通过、12 跳过、0 失败；完整 UI 均为 26 项、8 通过、18 条件跳过、0 失败；iPad 保位专项 35.311 秒通过，iPhone 同项 37.383 秒通过；静态分析和 Debug 构建通过。
- 修复提交 `8c53f88` 的 GitHub Actions 运行 49084191233 已完成：拆分后的单元测试两端通过，完整 UI 不再超时，iPad 保位专项在托管 Xcode 26.6 / iOS 26.5 通过。整条流水线仍失败：iPhone 因真实公开 RSS 在 40 秒内未返回而无行，iPad 因提交搜索后键盘仍存在触发立即断言失败。
- 新增仅 Debug 可用的 `--ui-fixture-feed`：隔离 Workspace 注入 24 条固定帖子，首页夹具模式跳过自动网络重验证；首页保位和性能 UI 不再依赖真实 RSS。搜索提交后主动将 `@FocusState` 设为 false，测试改为等待键盘消失，而不是采样动画中的一帧。
- 新修复提交为 `76231ce`。本地双端两项定向 UI 通过（iPhone 56.121 秒、iPad 49.499 秒，均 0 失败），单元测试 183/12/0，静态分析和 Debug 构建通过。该提交需推送后重新执行托管矩阵；只有新运行两端完整 UI 与产物上传均成功，才能记为 CI 双端全绿。
- 后续若保位再次回归，继续读取 `home-detail-return-coordinates` 的 `before / firstReturn / settled`，不要放宽 8 pt 阈值。若坐标在 400 ms 后继续变化，再记录 `contentOffset` 与 `adjustedContentInset`，区分容器重建和 safe-area / 浮动 Tab 二次布局。
