# iOS 移植验证记录

[← iOS 概览](README.md) · [构建与复现](BUILD.md) · [平台限制](IOS_LIMITATIONS.md)

## 当前验证摘要 · 2026-12-13

| 最近批次 | 结果 |
| --- | --- |
| CI 修复后本地 iPhone / iPad 单元测试 | 两端均为 **183 通过、12 条件跳过、0 失败** |
| CI 修复后本地 iPhone / iPad UI 测试 | 两端均为 **26 项：8 通过、18 条件跳过、0 失败** |
| iPad 首页详情 / Tab / 前后台保位 | **通过**；修复前实测位移 228 pt，修复后满足 8 pt 容差 |
| GitHub Actions 保位修复 `8c53f88` | [运行 49084191233](https://github.com/munchymeow/Anode/actions/runs/49084191233)：两端单元测试及完整 UI 均执行完毕，iPad 保位通过；另有两项测试环境失败 |
| CI 测试稳定性修复 `76231ce` | 双端定向 UI、单元测试、静态分析和构建通过；待推送后重新执行托管矩阵 |
| GitHub Actions 失败基线 `b8294ee` | [运行 49079616937](https://github.com/munchymeow/Anode/actions/runs/49079616937)：构建通过，合并测试步骤 12 分钟超时；iPad 保位断言失败 |
| 历史 iPhone 17 Pro 模拟器 / iOS 26.2 全量 | **100 项：86 通过、14 条件跳过、0 失败** |
| 历史 iPad A16 模拟器 / iOS 26.2 全量 | **100 项：86 通过、14 条件跳过、0 失败** |
| iPhone 模拟器，深色 / 辅助大字号 / Reduce Motion | **2 通过、0 失败、0 跳过** |
| 模拟器真实报告源码的本地草稿预览 UI | **1 通过、0 失败**；标签切换、7 / 7 图片预览与返回 |
| iPhone 17 Pro 真机 / iOS 27.3 图片与布局组件 | **7 通过**；该批 UI 中断另记于文末 |
| 同一真机，最新导航与只读 UI | **12 项：11 通过、1 条件跳过、0 失败** |
| 同一真机，临时草稿 tabs UI 最终复跑 | **1 通过、0 失败、0 跳过** |
| 静态分析 / 构建诊断 | 本轮分析通过；iPhone / iPad 模拟器及真机构建均为 0 错误、0 警告、0 分析警告 |

这是本地工作区的分批验证，图片组件与临时草稿为此前专项，未执行全量真机回归。最新应用已安装到实机并正常启动；真实发布、回复、编辑、互动、签到、私信发送与上传仍未验收。详见 [首页导航调整](#2026-12-11-首页导航与发帖入口调整)、[tabs 追加修复](#2026-12-11-追加修复tabs--tab-item-测评标签) 与 [真机补验](#2026-12-11-真机补验)。

复现全量测试时应保留模拟器的本地签名。曾以 `CODE_SIGNING_ALLOWED=NO` 运行，Keychain 返回 `-34018` 并使 3 项账号测试假失败；同一三项在正常 `Sign to Run Locally` 下全部通过，不计为产品回归。

以下按阶段保留历史结果，早期数量与环境不代表最近批次；文中的 `/tmp/` 为本机临时证据路径，仓库截图位于 `screenshots/`。

## 初始移植验证（历史基线）

环境为 Xcode 27.2、Swift 6.4.2、iOS 26.2 模拟器（本机）与 iOS 26.5 模拟器（GitHub 托管）。基线为上游 `fbb329c`。

| 检查 | 结果 |
| --- | --- |
| Android 原项目 | `assembleDebug` 与 `testDebugUnitTest` 成功。强制重跑为 1662 个测试，2 跳过，0 失败。与基线对比，Android 源码和 Gradle 脚本没有差异 |
| iOS 构建 | Debug 构建与静态分析通过，没有警告。依赖仅 SwiftSoup |
| iOS 本地测试（iPhone 17 Pro 与 iPad A16，iOS 26.2） | 各 55 项，52 通过，0 失败，3 跳过。跳过的是需要设置 `ANODE_LIVE_PROBE=1` 才运行的真实站点探针 |
| GitHub Actions（iPhone 与 iPad Air，iOS 26.5） | 提交 `fef46db` 的 [运行 48492430274](https://github.com/munchymeow/Anode/actions/runs/48492430274) 两个任务均成功 |
| 真实页面样本 | 使用 Android 工程里捕获的 NodeSeek 页面，覆盖首页（含登录态）、频道列表、搜索、帖子第 1 页与第 2 页、Cloudflare 验证页。所有页面解析正确 |
| Cloudflare 验证页识别 | 这些样本暴露了一个缺陷：验证页被当作「无法识别的内容」，用户看不到去登录窗口验证的提示。已修复并有测试 |
| 登录页 | 托管 iOS 26.5 上页面加载成功。本机 iOS 26.2 模拟器上网页进程崩溃，是系统 JavaScriptCore 缺陷，见平台差异 |
| 游客读帖 | 在真实站点上游客请求帖子页返回 403，应用显示登录提示。登录后的阅读只用样本验证 |
| Markdown | 解析器单元测试与渲染快照，含表格、嵌套列表、引用、围栏代码、ANSI |
| 备份互通 | 向量由 Android 工程内的 `BackupCryptoV2` 生成，iOS 解密结果逐字节一致，错误口令与篡改被拒绝 |
| 会话与持久化 | Cookie 作用域、账号隔离、并发 Cookie 轮换、钥匙串、账号清理 |

没有用真实账号对真实站点测试过任何写入功能（回帖、发帖、签到、私信、上传）。

## 2026-12-11 接管与 UI 回归

Xcode 27.2，最终应用代码的回归结果如下。当前改动尚未提交，统计仅对应本地工作区，不代表新的 CI 结果。

| 检查 | 最终结果 |
| --- | --- |
| iPhone 17 Pro / iOS 26.2 全量测试 | **69 项：61 通过、8 跳过、0 失败**。单元测试 57 通过、1 跳过；UI 测试 4 通过、7 跳过。8 项均为需显式启用的真实服务/WebKit 探针 |
| iPad A16 / iOS 26.2 基础 UI 回归 | **4 通过、0 跳过、0 失败**。覆盖搜索 Tab 往返、键盘收起后 Tab 可达、提交保留关键词、清空与范围切换、访客收藏和登录窗口 |
| Xcode 静态分析 | **ANALYZE SUCCEEDED**，日志无 warning/error 诊断；iPhone 全量测试的 build-results 为 0 错误、0 警告 |
| iPhone 17 Pro / iOS 27.3 真实只读路径 | 帖子搜索到详情、置顶切换及重启持久化通过；用户搜索保留关键词并进入匹配主页的定向复跑通过 |

辅助大字号与深色模式下也运行了完整模拟器回归。基础 UI 测试使用隔离状态；真机只读路径使用设备已有登录会话。

iPhone 17 Pro 真机 / iOS 27.3 的只读验收分别通过：置顶展开/隐藏及应用重启持久化、真实 `dmit` 帖子搜索、结果进入帖子详情、真实 `ataraxia` 用户搜索，以及浅色/深色页面巡检（首页滚动、帖子/楼层、回复与发帖编辑器、消息、签到、个人主页、外观、过滤及草稿）。没有向真实服务提交写入。

当前迭代新增验证：搜索解析器保留搜索接口原始排序，并只按当前页判断是否存在后续结果；真实项目回归覆盖搜索分页。首页/搜索列表为悬浮 Tab 栏保留滚动空间；帖子头部统计窄屏换行；受锁帖子不能触发回复操作。

本轮修复的可复现问题包括搜索键盘遮挡 Tab、搜索提交后清空查询并让结果消失、置顶按钮中间空白区域不可点击、重复加载指示器，以及分页错误重试从第一页开始。最后一轮移除了输入自动清空监听及提交时主动取消焦点，模拟器提交/清空测试与真机用户搜索均通过。

补强用户搜索验收时，主页导航断言曾因 SwiftUI 将编号显示为 `35,756` 而非 `35756` 失败；无障碍树确认当时已打开正确主页。测试改为核对编号数字，随后定向复跑通过，未为此改动业务源码。

截图保存在 `screenshots/continuation-2026-12-11/`，最长边不超过 1024px，JPEG 质量 65；`light-search-member-final.jpg` 来自最后一次成功的真机用户搜索回归。完整日志和结果保留在 `/tmp/anode-continuation-*`，属于临时产物。

- iPhone 全量：`/tmp/anode-continuation-handoff-final.xcresult`。
- iPad 基础 UI：`/tmp/anode-continuation-handoff-ipad.xcresult`。
- 静态分析：`/tmp/anode-continuation-handoff-analyze.log`。
- 真机帖子搜索与置顶：`/tmp/anode-continuation-handoff-device.xcresult`；此批次还包含上述编号断言失败。
- 真机用户搜索及主页修正后复跑：`/tmp/anode-continuation-handoff-member-profile.xcresult`，1 通过、0 失败。
- 浅深色巡检沿用本轮早先结果，深色为 `/tmp/anode-continuation-dark-tour-final.xcresult`。

`--isolated-ui-state` 同时隔离 Workspace 文件和 AppStorage/UserDefaults，避免基础 UI 测试修改真实搜索历史、置顶偏好、主题和应用锁设置；普通启动继续使用既有标准设置与本地数据。


## 2026-12-11 图片、文本、SWR 与动画专项

本轮基于既有未提交状态实施，未执行 reset/clean/commit。图片来源审计与真实 HTTP 样本见 RENDERING_REFRESH_ANIMATION_AUDIT.md。

| 检查 | 结果与证据 |
| --- | --- |
| iPhone 17 Pro / iOS 26.2 全量回归 | 最终 100 项：**86 通过、14 条件跳过、0 失败**；结果包无 runtime warning，build-results 为 0 error / 0 warning |
| 真实 NQ / TQ / WebP 图片 | NQ Check.Place SVG、TQ tcpquality.org SVG、ibsgss.uk 302→PNG 均由应用 ImageLoader 真实只读解码并做比例断言；WebP 使用稳定公开 550×368 样本回归。旧 111666 链接已漂移为查看器页面，不再作为报告内容断言 |
| 图片缓存/取消 | 内存复用、并发合并、跨加载器磁盘缓存、单消费者取消、最后消费者取消/重试、no-store、no-cache/ETag/304、错误防抖/手动重试通过 |
| 比例与 MIME 兼容 | 解码宽高比经 512 项上限缓存跨加载器持久化，正文再次出现可按已知比例预占；`application/octet-stream` / 缺失 MIME 必须通过实际图片解码 |
| 常见格式 | JPEG/PNG 下采样与比例；小 GIF 多帧动画、时间；无效数据拒绝；SVG 尺寸、实体拒绝与实际像素渲染通过 |
| 真实多图预览 | NQ/TQ 两个选择页均等待实际 ImageZoomSurface 出现后截图；原生双击缩放、回到 1 倍、拖动开关与居中断言通过 |
| 文本自适应 | 320pt 默认/辅助大字号、768pt 辅助字号，长标题、中英混排、连续英文、长 URL、嵌套引用、代码与表格。父容器拟合宽度断言与截图；URL 字符/链接目标不改写 |
| 首页 SWR 模型 | 不清空旧行、原位内容更新、新帖暂存、分页/更多标记保持、分页去重、60 秒过期与 10 秒尝试防抖通过 |
| 首页 UI | 真实公开 RSS 信息流滚动后进入详情返回、搜索 Tab 返回、前后台返回，同一行纵坐标容差 8pt 通过。过期探针在搜索等待 61 秒，返回再等 5 秒，坐标仍保持，整项 95.4 秒 |
| 深色/大字号/Reduce Motion | 开启模拟器 ReduceMotionEnabled=1、深色、accessibility-large 后首页同一往返测试通过；截图人工核对。随后恢复原先 light / large / ReduceMotionEnabled=0 |
| iPad A16 / iOS 26.2 | 最终全量 **100 项：86 通过、14 条件跳过、0 失败**，并定向复核 768pt 大字号长文本与比例缓存 |
| 动画性能 | 可选探针在真实首页执行 5 次快速上/下滚动与减速：均值 2.573 秒、RSD 0.305%。Animation Hitches Instrument 在当前 Simulator 平台返回 unsupported，未用于声称 hitch/帧率通过 |
| 静态分析 | 最终源码 ANALYZE SUCCEEDED，编译诊断没有 Swift warning/error。较早定向结果 build-results 为 0 error / 0 warning；某些增量日志有系统 AppIntents metadata skipped 提示 |

真实公开图片与预览探针通过 ANODE_LIVE_PROBE=1 显式启用；全量中的跳过包括需要真实会话/站点探针。全量 UI 使用隔离本地状态，RSS 为真实服务器结果。没有向真实服务发帖、回复、点赞、签到、发送私信或上传。

截图位于 screenshots/rendering-2026-12-11：live-gallery-0/1.jpg 为真实 NQ/TQ 预览，home-retained-scroll.jpg 为浅色首页往返，home-dark-large-reduce-motion.jpg 为深色辅助字号 Reduce Motion；adaptive-320-default/large.jpg 与 adaptive-768-large.jpg 为排版测试。所有导出图片最长边不超过 1024、JPEG 质量 65，单张小于 700 KiB。动画截图仅记录终态，没有以静态图声称帧率性能已量化。

本轮最终结果包重新导出的浅色首页、搜索、真实 NQ/TQ 相册与 320/768pt 大字号截图位于 `screenshots/completion-2026-12-11/`，均已人工检查；Reduce Motion 证据继续使用 `screenshots/rendering-2026-12-11/home-dark-large-reduce-motion.jpg`。

该阶段边界：当前以模拟器结果为准；设备离线，未追加真机回归。Animation Hitches Instrument 明确返回当前 Simulator 平台不支持，因此只记录 XCTest 滚动/减速持续时间，不声称已量化 frame rate、hitch count 或真实设备表现。未测所有图床和真实断网。SVG 禁用外部字体可能有字体差异；大 GIF 使用首帧；完全没有比例缓存的首次长图仍会从受约束的默认占位调整一次，后续访问使用持久比例；SWR 不主动删掉当前未出现在最新第一页的旧行，以保持分页阅读连续。

临时证据：

- 本轮最终 iPhone 全量 `/tmp/anode-followup-final-20261211-202300.xcresult`：100 项，86 通过、14 跳过、0 失败。
- 本轮最终 iPad A16 全量 `/tmp/anode-followup-ipad-full-20261211-202759.xcresult`：100 项，86 通过、14 跳过、0 失败。
- 本轮比例缓存/MIME 与 320/768pt 排版定向 `/tmp/anode-followup-ipad-20261211-202631.xcresult`：2 通过、0 失败。
- 本轮真实图片与相册 `/tmp/anode-followup-live-20261211-202557.xcresult`：2 通过、0 失败。
- 本轮深色 / accessibility-large / ReduceMotionEnabled=1 `/tmp/anode-special-motion-20261211-201243.xcresult`：1 通过、0 失败；设置已恢复 light / large / 0。
- 本轮动画性能 `/tmp/anode-followup-performance-20261211-202035.xcresult`：5 次滚动/减速平均 2.573 秒、RSD 0.305%。
- 本轮静态分析 `/tmp/anode-followup-analyze.log`：`ANALYZE SUCCEEDED`，无 warning/error 诊断。
- 历史全量 /tmp/anode-rendering-delivery.xcresult。
- 真实报告 /tmp/anode-rendering-gallery1.xcresult，预览 /tmp/anode-rendering-gallery2.xcresult。
- 过期首页与条件缓存 /tmp/anode-rendering-stale.xcresult。
- 深色与 Reduce Motion /tmp/anode-rendering-dark-motion.xcresult。
- iPad /tmp/anode-rendering-ipad1.xcresult。
- 静态分析 /tmp/anode-rendering-analyze-final.log。

## 2026-12-11 追加修复：tabs / tab-item 测评标签

根因及实现见 RENDERING_REFRESH_ANIMATION_AUDIT.md 的追加修复节。新增 9 项测试，并扩展原有嵌套图片相册测试；保留先前所有图片、首页 SWR、搜索及动画改动。

### 编译与完整回归

iPhone 17 Pro / iOS 26.2：**95 项，84 通过、11 条件跳过、0 失败**。本批次提供真实公开帖子捕获的源码，实际测速图片下载、解码与 SwiftUI 渲染探针通过；其余跳过项要求真实会话、额外探针开关或预置临时草稿。build-results 为 **0 error / 0 warning / 0 analyzer warning**。结果 `/tmp/anode-tabs-final.xcresult`；摘要 `/tmp/anode-tabs-final-summary.json`；构建结果 `/tmp/anode-tabs-final-build.json`。

### 原生标签切换与图片预览

单独启用 ANODE_MARKDOWN_DRAFT_PROBE=1 的本地预览 UI 测试：**1 通过、0 失败**。真实帖子 post-1097777-1 的七标签 TQ 报告作为临时本地草稿，验证默认选择第一项、横向滚动至第七项“单线程测速”、按钮 selected trait、报告图显示、点击进入 **7 / 7** 相册、关闭后切回第一项。使用原编辑器和渲染链路，未提交帖子或向站点写入；原访客 library 已逐字节恢复并确认测试草稿不残留。结果 `/tmp/anode-tabs-ui1.xcresult`。

### 解析、图片提取与自适应布局

覆盖标准/紧凑语法、较长冒号围栏、嵌套标签、列表/引用内标签、代码中伪标签、缺少结束围栏、空标题及空内容、无标签容器降级、游离正文保留和深度上限。图片提取覆盖未选中标签及其嵌套内容。真实完整源码解析为 4 / 7 两组，其“单线程测速”图片经 ImageLoader 实际下载解码；原生内容截图验证通过。

320pt 默认、320pt 深色 accessibility2、768pt 深色 accessibility2 均通过父容器拟合宽度断言和人工截图检查。辅助字号使用纵向标签，完整显示中英长标题。对应定向结果 `/tmp/anode-tabs-layout5.xcresult`，3 项通过。

### iPad 定向复核

Anode iPad QA / iOS 26.2：Markdown、DesignSystem 与布局快照 **25 项，24 通过、1 跳过、0 失败**。跳过项为未提供捕获源码的额外探针。结果 `/tmp/anode-tabs-ipad.xcresult`。

### 静态分析与改动范围

最终源码 `ANALYZE SUCCEEDED`，日志无 warning/error 诊断；`git diff --check` 通过。日志 `/tmp/anode-tabs-analyze.log`。

追加修复涉及 MarkdownParser / MarkdownViews / ThreadView、MarkdownTests / AnodeUITests，以及已有未跟踪的 DesignSystemTests 图片递归测试；更新审计、功能对照和本报告，新增 6 张截图。相对上一轮完成状态，5 个已跟踪源码/测试文件为 **461 行新增、4 行删除**（从临时索引比较，不触碰真实索引）；差异保存在 `/tmp/anode-tabs-followup-tracked.diff`。此统计不包含原有未跟踪文件及文档/图片。未执行 reset、clean 或 commit。

截图位于 screenshots/rendering-2026-12-11，文件名 tabs-live-single-thread.jpg、tabs-live-gallery.jpg、tabs-captured-single-thread.jpg、tabs-320-default.jpg、tabs-320-large-dark.jpg、tabs-768-large-dark.jpg；质量 65 JPEG、最长边 ≤1024、单张 <700 KiB，均已视觉检查。

## 2026-12-11 真机补验

环境为已配对的 **iPhone 17 Pro / iOS 27.3**，用户手动完成登录后沿用现有会话。构建使用主工程 `ios/Anode.xcodeproj`、`Anode` scheme 和独立 DerivedData；签名沿用命令行临时覆盖，不修改项目配置。本节按实际批次记录，不能合并称为全量真机回归。

### 图片与布局组件

`RenderingImageTests` 1 项、`AdaptiveReadingTests` 3 项、`MarkdownSnapshotTests` 3 项，共 **7 通过、0 失败、0 跳过**：

- 真实 NQ SVG、TQ SVG、重定向 PNG 与 WebP 下载解码；浅色 / 深色报告预览。
- 320pt / 768pt 宽度、辅助大字号、长 URL、表格与代码布局；原生缩放居中与无动画复位。768pt 为真机上的组件拟合宽度，并非 iPad 真机验收。
- 真实捕获源码的 4 / 7 两组标签、“单线程测速”图片、完整 Markdown，以及窄屏 / 深色辅助字号 tabs 布局。

结果 `/tmp/anode-device-rendering-20261211.xcresult`。该批还运行 4 项 UI，搜索 / 置顶 3 项通过，首页 UI 被 SpringBoard 系统弹窗打断；整批为 **11 项：10 通过、1 失败**，没有将整批标为成功。随后首页单独尝试 `/tmp/anode-device-home-stale-20261211.xcresult` 因系统拒绝 UI 测试授权中断；最终复跑如下。

### 登录后的只读 UI 最终复跑

结果 `/tmp/anode-device-read-final-20261211.xcresult`：**4 通过、0 失败、0 跳过**。

- 真实帖子搜索并进入详情、真实用户搜索并进入主页。
- 首页置顶展开 / 隐藏及重启持久化。
- 首页使用隔离本地状态和真实公开 RSS，检查详情返回、搜索 Tab 往返、后台 / 前台恢复后同一行的 Y 坐标，容差 8pt。启用 `ANODE_STALE_PROBE=1`，在搜索 Tab 等待 61 秒，返回并等待 5 秒重验证；原行位置保持，新帖先暂存。整项 **96.636 秒**通过，截图可见“3 条新帖子 · 点击查看”。

### 七标签本地草稿 UI

结果 `/tmp/anode-device-tabs-ui2-20261211.xcresult`：**1 通过、0 失败、0 跳过**，用时 **31.536 秒**。临时草稿使用真实公开报告源码，经正式编辑器预览链路检查默认第一项、滚动切到第七项“单线程测速”、选中状态、报告图显示、打开 **7 / 7** 相册、关闭并切回第一项。

首次 `/tmp/anode-device-tabs-ui-20261211.xcresult` 暴露登录后账号列表较长、草稿入口在屏外的测试脚本假设。仅调整 `ios/AnodeUITests/AnodeUITests.swift`，进入草稿前最多上滑 5 次并确认按钮可点；未改业务源码。修正后上述复跑通过。

### 数据保全、截图与剩余边界

临时草稿插入前备份当前已登录账号的 library，测试后恢复并逐字节比对一致；保留本次登录会话与原设置。未提交草稿，未执行真实发帖、回复、互动、签到、私信发送或上传。最终已恢复正常启动。此前未登录快照没有用于覆盖新登录状态。

真机构建诊断为 **0 错误、0 警告、0 分析警告**；沿用前一轮业务源码的静态分析证据，本次未新增静态分析。现有描述文件缺少 App Group 能力，Widget 共享数据仍待匹配签名后验收；应用锁、系统 Reduce Motion 开关下完整交互、全部图床、真实断网与 Instruments 性能基准仍未验收。

新截图位于 `screenshots/device-2026-12-11/`，均为 JPEG 质量 65、最长边 ≤1024、单张 <700 KiB：

| 证据 | 截图 |
| --- | --- |
| 真机编辑器第七标签 | [单线程测速](screenshots/device-2026-12-11/tabs-live-single-thread.jpg) |
| 真机编辑器全标签相册 | [7 / 7 预览](screenshots/device-2026-12-11/tabs-live-gallery.jpg) |
| 真机首页保位与暂存新帖 | [过期重验证后](screenshots/device-2026-12-11/home-retained-scroll.jpg) |
| 真机真实报告组件 | [浅色](screenshots/device-2026-12-11/live-gallery-light.jpg) · [深色](screenshots/device-2026-12-11/live-gallery-dark.jpg) |
| 真机捕获源码与辅助字号组件 | [测速图片](screenshots/device-2026-12-11/tabs-captured-single-thread.jpg) · [320pt 深色大字号](screenshots/device-2026-12-11/tabs-320-large-dark.jpg) |
| 真机搜索 | [帖子](screenshots/device-2026-12-11/search-post.jpg) · [用户](screenshots/device-2026-12-11/search-member.jpg) |

## 2026-12-11 首页导航与发帖入口调整

### 页面与状态

首页移除 Anode 标题、排序菜单和顶部发帖按钮，顶部只保留分类条；列表固定新评论顺序。底部顺序为「首页 / 搜索 / 发帖 / 我的」，发帖复用原编辑器 Sheet，沿用当前首页分类；关闭后保留先前页面、分类与搜索词，游客打开登录页。频道管理移到「我的 → 管理频道」，隐藏当前分类时回到“全部”。新帖提示覆盖在列表右下方，避免挤占分类或推移旧行。

手机详情显式恢复导航栏；首页列表控制 UIKit inset，避免返回时改变保留的滚动位置。iPad 详情保留浮动 Tab，双栏测试以分类条是否可点判断是否需要返回。提交成功后的回首页与重验证路径保留实现，本轮没有向真实服务提交内容。

### 完整回归

| 检查 | 最终结果 | 临时证据 |
| --- | --- | --- |
| iPhone 17 Pro / iOS 26.2 模拟器，全量 | **98 项：85 通过、13 条件跳过、0 失败** | `/tmp/anode-navigation-iphone-final-20261211.xcresult` |
| iPad A16 / iOS 26.2 模拟器，全量 | **98 项：85 通过、13 条件跳过、0 失败** | `/tmp/anode-navigation-ipad-final-20261211.xcresult` |
| iPhone 深色 + accessibility-large + ReduceMotionEnabled=1 | **2 通过、0 失败、0 跳过** | `/tmp/anode-navigation-dark-large-motion-20261211.xcresult` |
| iPhone 17 Pro / iOS 27.3 真机，定向 UI | **12 项：11 通过、1 条件跳过、0 失败** | `/tmp/anode-navigation-device-final-20261211.xcresult` |
| 最终源码静态分析 | **ANALYZE SUCCEEDED**；日志无 warning/error 诊断 | `/tmp/anode-navigation-analyze-20261211.log` |

iPhone / iPad 模拟器及真机的最终 `build-results` 均为 **0 error / 0 warning / 0 analyzer warning**，测试摘要均无 runtime warning。深色补测结束后恢复模拟器原先的 light / large / ReduceMotionEnabled=0。

默认全量的 13 项条件跳过为：4 项需要真实图片 / 相册、捕获报告源码或 WebKit 开关的组件探针，以及 9 项需要真实会话、额外开关或临时草稿的 UI 探针。它们没有计为通过。真机显式启用 `ANODE_LIVE_PROBE=1`，仅选择基础导航与 DeviceSearchUITests，唯一跳过为没有预置七标签草稿的本地预览 UI；此前草稿专项证据保留在上一节。

### 导航、发帖入口与阅读保位

新增默认 UI 验证首页没有 Anode 导航标题、排序按钮和旧顶部发帖按钮，四个导航项按顺序显示；游客重复点击发帖、取消登录后仍回到原页面，搜索词不丢失。频道测试覆盖隐藏当前分类后回到“全部”。两套模拟器的默认 UI 与真机均通过。

新增登录态 UI 从“日常”分类打开底部发帖入口，进入正式编辑器；截图确认编辑器分类为“日常”。关闭后仍选中该分类。从搜索页再次打开并关闭编辑器，查询词仍保留。没有输入或提交帖子内容。真实帖子 / 用户搜索及进入详情 / 主页、置顶开关与重启持久化也全部通过。

首页保位测试检查详情返回、搜索往返、后台 / 前台恢复后同一行的 Y 坐标，容差 8pt。真机启用 `ANODE_STALE_PROBE=1`，在搜索等待 61 秒，返回再等 5 秒，整项 **95.321 秒**通过；截图可见右下方“6 条新帖子 · 点击查看”，旧行没有被新帖推移。深色、辅助大字号与 Reduce Motion 下相同往返及游客发帖入口的两项定向补测通过。

### 发现的问题与最终修正

- 最初频道测试点击整行 Toggle 时命中了文字区域，开关值没有变化；改为点击右侧开关并断言值，修正后通过。
- 隐藏首页导航栏后，详情返回曾导致同一行下移约 43–49pt。仅将分类条移出 safeAreaInset 没有解决；首页局部控制滚动 inset 后，手机 / iPad / 真机坐标回归均通过。
- iPad 详情隐藏 Tab 导致无法打开搜索；常规宽度保留系统 Tab，并修正测试对双栏返回方式的假设。
- 首次全量沿用 `CODE_SIGNING_ALLOWED=NO`，钥匙串出现 `-34018`，连带持久化 / Cookie 测试失败。保留业务逻辑，使用正常模拟器签名重跑后两套全量均通过。失败证据保留在 `/tmp/anode-navigation-iphone-full-20261211.xcresult`、`/tmp/anode-navigation-ipad-full-20261211.xcresult`，未将其标成成功。

### 数据、安装与截图

用户解锁后，在打开真实账号编辑器前备份当时的 accounts、当前账号 library 和偏好；测试后 accounts 逐字节一致、偏好键值一致，当前账号 library 已恢复并重新读回，确认 **27,579 字节逐字节一致**。没有用此前未登录的快照覆盖当前会话。最终 App 已重新安装到连接的 iPhone 并通过 devicectl 正常启动。启动后的额外文件读取遇到 CoreDevice 4016；此时测试、恢复校验、安装与启动均已成功。

全程没有执行真实发帖、回复、点赞、签到、私信发送或上传。签名继续使用命令行临时覆盖，未更改工程；Widget App Group 共享仍待匹配描述文件。全量 Git 差异包含之前多轮工作，本轮保留开始时的全部 934 个文件，未执行 reset / clean / commit。

截图位于 `screenshots/navigation-2026-12-11/`，JPEG 质量 65、最长边 ≤1024、单张 <700 KiB，均已视觉检查：

| 证据 | 截图 |
| --- | --- |
| 真机首页分类与四导航入口 | [首页](screenshots/navigation-2026-12-11/device-home-categories-navigation.jpg) |
| 真机过期重验证保位与右下方新帖提示 | [阅读保位](screenshots/navigation-2026-12-11/device-home-retained-scroll.jpg) |
| 真机从“日常”打开正式编辑器 | [发帖入口](screenshots/navigation-2026-12-11/device-compose.jpg) |
| iPhone 模拟器首页与返回 | [首页](screenshots/navigation-2026-12-11/iphone-home-categories-navigation.jpg) · [返回](screenshots/navigation-2026-12-11/iphone-home-retained-scroll.jpg) |
| iPad 双栏与保留的浮动 Tab | [首页](screenshots/navigation-2026-12-11/ipad-home-categories-navigation.jpg) · [详情](screenshots/navigation-2026-12-11/ipad-home-retained-scroll.jpg) |
| 深色 / 辅助大字号 / Reduce Motion | [首页](screenshots/navigation-2026-12-11/dark-large-motion-home-categories-navigation.jpg) · [返回](screenshots/navigation-2026-12-11/dark-large-motion-home-retained-scroll.jpg) |

iPad 详情截图为真实游客请求返回站点拒绝时的登录 / 重试界面，仅作为双栏导航证据；不代表已登录正文加载。动态截图记录的是终态，没有据此声称已量化帧率或性能。

交付检查：本轮增量涉及 7 个源码 / UI 测试文件、9 份文档与 9 张新截图；开始时 934 个文件没有缺失，范围外文件哈希未变。`git diff --check` 通过；19 份 Markdown 的 205 处本地链接、图片与锚点检查通过。校验摘要保存在 `/tmp/anode-navigation-final-check.json`。没有提交 Git。


## 2026-12-12 内容兼容性续跑与消息主 Tab

本节与前面的历史证据分开记录。保留所有未提交改动，未提交或推送。

内容阶段 /tmp/anode-continuation-20261212/：iPhone 17 Pro 全量 **129 通过 / 16 条件跳过 / 0 失败**；iPad A16 **128 / 16 / 0**，另有资料视觉 **2 / 0 / 0**；SE 与 Pro Max 各 **4 / 0 / 0**。静态分析成功。覆盖真实四组资源、Markdown 保护/降级、楼层路由、缓存/取消、公开资料分页。截图在 screenshots/continuation-2026-12-12/，最长边 <=1024，每张 <700KB。

消息阶段 /tmp/anode-message-device-20261212/：五 Tab 首轮 **12/12** 定向测试通过；iPhone 17 Pro / iOS 27.3 单元与内容 **133 通过 / 5 条件跳过 / 0 失败**，构建 0 error / warning / analyzer warning。随后全量暴露详情返回约 49pt 偏移，中间修正失败包均保留；最终将滚动探针放到 List 实际行内，避免同查询重新出现清除位置。

真机消息三分类加载、分类保留、搜索保留、发帖返回已运行。最初通知跳转用例误断言目标楼层标题可见，已改为验证原生帖子操作栏。UI Runner 多次因系统签名/信任状态启动失败，重新安装并独立启动后恢复；失败不计通过。

Universal Links：devicectl 确认安装 GitHub / YouTube / Discord；对三个公开页面调用 Universal Links Only 均 declined，**未验证安装 App 接管成功**。系统成功/网页降级分支有注入测试，不能据此声称实机接管成功。X / Telegram 等未测安装态。

### 未读修复与已完成回归

回复/提及缺少 markViewed，私信写入后未同步共享列表与角标。现由 InboxState.markRead 统一，服务端确认后更新；失败保留未读并提示重试，按类别/ID 去重，旧列表/总数响应不能覆盖已确认的已读。系统通知同样同步。通知初始楼层决定实际页码。

/tmp/anode-unread-20261212/unit.xcresult：**16 通过 / 0 跳过 / 0 失败**。覆盖服务端成功前不变已读、成功后列表/角标同步、失败重试、重复/并发打开、账号旧响应、迟到列表/总数与私信/系统消息。请求均为测试注入。

同目录 max-full.xcresult：**146 通过 / 19 条件跳过 / 0 失败**（该批在最后的楼层/别名调整前构建），包含 8pt 首页保位、五 Tab、内容及资料回归；build-results 0 error / warning / analyzer warning。device-ui.xcresult：**2 通过 / 1 条件跳过 / 0 失败**，实机首页详情/Tab/前后台保位及消息三分类/搜索/发帖返回通过。单条未读专项因账号已无未读回复跳过，不算通过。

用户报告未读问题后首次实机 UI 浏览中，diagnostics 记录 2026-12-12 17:41:02（上海）reply-to-me/markViewed HTTP 200、success=true；随后消息根页没有未读回复。接着以该现有通知补测从服务端重新加载及两次启动后的已读状态，结果待下方补充。只改变通知已读标记；未发送/发布内容、回复、点赞、签到、关注或上传。备份在 device-before，不能用旧匿名数据覆盖当前登录。

补充 native InboxView 离线视觉测试时，首次测试夹具未注入测试凭据，正式传输正确拒绝写请求，因此 final-targeted.xcresult 该视觉用例失败；已仅修正测试传输为隔离测试凭据，未放宽正式权限校验。同包首页保位连续两次通过。最终全量、实机持久化及多尺寸结果待追加。


### 未读阶段最终矩阵（已收取）

/tmp/anode-unread-20261212/final-iphone.xcresult 与 final-ipad.xcresult 均 **149通过 / 20条件跳过 / 0失败**，final-compact.xcresult **25通过 / 0跳过 / 0失败**，final-analyze 成功。覆盖最后的快速返回独立已读任务和通知楼层/别名。设备离线，实机两次重启已读专项仍未完成，不计通过。

## 2026-12-12 帖子阅读等级遗漏修复

调查依据为当前 Android 的站点HTML/配置解析与 NodeSeekHtmlAndRssParserTest 结构：列表标题锁标记外层span中的等级、轮播rank、详情rank及明确的等级/私有/注册用户提示。iOS遗漏列表字段，且传输层先抛HTTP404导致权限页文案未被解析。现补齐数据到共享原生标记，并对站内帖子GET的403/404作受限分类。

首轮 /tmp/anode-rank-20261212/targeted.xcresult **8通过 / 0跳过 / 0失败**。覆盖首页/搜索锁标记与误判防护、轮播去重补值、详情/活动等级传递、六类明确权限提示、正文引用/脚本不误判、普通404后备、旧缓存与刷新保位、传输层200/403/404/500及Cloudflare/API边界。随后增加原生页面视觉测试与端到端Community覆盖，最终结果待下方追加。

当前重新查询实机仍 unavailable，未在真机安装本次修复。正式业务没有测试夹具，也没有向站点写入。


### 本次修复最终验收

| 目标 | 结果 | 证据 |
| --- | --- | --- |
| iPhone 17 Pro 全量 | 158通过 / 20条件跳过 / 0失败 | /tmp/anode-rank-20261212/iphone-full.xcresult |
| iPhone SE 窄屏 | 10通过 / 0跳过 / 0失败 | compact.xcresult，权限8项、原生视觉、原8pt保位UI |
| iPad A16 | 10通过 / 0跳过 / 0失败 | ipad.xcresult，同上 |
| iPhone 17 Pro Max | 9通过 / 0跳过 / 0失败 | max.xcresult，权限8项及原生视觉 |
| 静态分析 | 成功 | analyze.xcresult / analyze.log |
| 真机目标签名构建 | BUILD SUCCEEDED | device-build.log；设备离线，尚未安装 |

所有证据位于 /tmp/anode-rank-20261212；iPhone build-results.json 0 error / warning / analyzer warning。四尺寸各4张，覆盖浅色列表/受限详情与深色辅助字号列表/详情，共16张；最长边<=1024，最大75,766字节。已人工查看四尺寸代表图，等级标记、私有标记、权限错误、登录重试、禁用回复均无裁切。列表Lv3→详情站点明确Lv4用于验证权限数据更新，不是硬编码正式数据。

代表图：[列表](screenshots/rank-2026-12-12/iphone-rank-feed-light.jpg)、[深色大字权限说明](screenshots/rank-2026-12-12/iphone-rank-denied-dark-large.jpg)、[SE大字列表](screenshots/rank-2026-12-12/compact-rank-feed-dark-large.jpg)、[iPad](screenshots/rank-2026-12-12/ipad-rank-denied-dark-large.jpg)、[大屏](screenshots/rank-2026-12-12/max-rank-denied-light.jpg)。

局限：本次等级修复没有在真实账号/真实受限帖子上重验，因为实机重新查询仍unavailable；外网网页读取未取得可用内容，当前选择器与权限语义依据仓库内Android解析及站点结构测试，保留无字段/未知404降级。RSS本身不提供等级时不补造。模拟器成功不等于真机权限验收成功。无站点写入，未提交/推送，git diff --check通过。

## 刷新与切页滚动 · 2026-12-12

### 复测方式

在 iOS 26.2 的 iPhone 17 Pro 模拟器上串行运行，保留默认模拟器签名。仓库根目录可执行以下命令，替换目标模拟器 ID。Release 版测试临时添加 `-configuration Release ENABLE_TESTABILITY=YES`，项目正式设置不变。

```sh
TEST_RUNNER_ANODE_PERFORMANCE_PROBE=1 xcodebuild -project ios/Anode.xcodeproj \
  -scheme Anode -destination "id=$SIMULATOR_ID" -parallel-testing-enabled NO \
  -only-testing:AnodeTests/RefreshPerformanceTests \
  -only-testing:AnodeUITests/AnodeUITests/testHomeScrollingAnimationPerformance test
```

- 离线测试把真实 SwiftUI FeedView 放在 TabView 和 NavigationStack 中。初始 240 条缓存、20 份大正文，使用测试专用 URLProtocol 返回 80 行 HTML。8 次刷新与动画滚动，期间 2 次切到其他页再返回。最终版另有每次修改 80 行回复数的压力场景。检查可滚动视图和真实结果写入，变化场景要求至少观察到第六次请求的计数。最终测试还隔离头像请求并让其走失败占位。早期基线只替换了列表传输，不能视为完全相同的网络条件。
- CADisplayLink 请求 60 Hz，统计连续主线程回调的墙钟间隔。P95 和最大间隔单位均为毫秒。模拟器负载会影响结果，不能将倒数当作屏幕 FPS，也不能用单次观测承诺真机流畅度。初始 Debug 基线没有对应的 Release 基线。单独采样的进程有明显扰动，不纳入性能数值对比。
- XCUITest 真实公开首页另用 XCTOSSignpostMetric.scrollingAndDecelerationMetric，连续 5 轮上下快滑的拖动及减速时长均值 2.580 秒，标准差比例 0.259%。该指标仅描述手势持续时间。首页保位仍按 8 pt 阈值检查，额外设置 TEST_RUNNER_ANODE_STALE_PROBE=1 会在搜索页等待真实 60 秒缓存过期。
- 本地完整日志、原图、结果包和 macOS sample 调用栈位于 `/tmp/anode-performance-20261212/`。Time Profiler 未能与模拟器建立采集会话，未使用该 trace 作证据。两个 4 秒采样文件 final-host.sample.txt、capture-host.sample.txt 分别对应缩小行闭包捕获范围前后。第一份在主线程 ForEachChild 下出现整组 Topic 的相等比较，第二份该路径退出热点。HTML 解析位于后台线程。

### 回归执行顺序

- `full.xcresult` 打开性能探针，iPhone 17 Pro 全量 **170 通过、19 条件跳过、0 失败**，构建零错误、零警告。包含既有消息读态、阅读等级、草稿与收藏、图片、Markdown、搜索、导航及真实公开首页快滑。详情返回前后 Y 均为 244.33 pt。跳过项包括需账号或真机、可选外网探针、指定内容样本和截图巡检，未统计为通过。
- 上述全量启动后，在详情中补充同页刷新保位和引用剥离后的预热，并增加对应断言。最终 `final-pro` 的 168 项单元测试中 **162 通过、6 条件跳过、0 失败**，含前述新增用例。回归轮次存在重复覆盖，分轮列出。
- `device-final.xcresult` 为通用 iOS 目标临时签名构建，`analyze-final.xcresult` 为模拟器静态分析，`release-ready.xcresult` 为 Release 测试构建。三份 build-results 的错误、警告、分析警告均为 0。真机在 devicectl 中仍为 unavailable，未安装本轮版本。
- 最终 iPhone 17 Pro 加上缓存自然过期的保位 UI 为 **163 通过 / 6 跳过 / 0 失败**。UI 用时 101.262 秒，详情返回前、刚返回、过渡完成后同一行均为 206 pt。搜索标签等待 61 秒后回首页，再等待 5 秒，截图出现 6 条暂存新帖。标签往返与前后台恢复均通过 8 pt 阈值。
- iPhone SE 与 iPad A16 各 **23 通过 / 0 跳过 / 0 失败**。详情返回前后三次坐标分别保持 236.5 pt 和 206 pt。iPad 游客请求被站点拒绝，截图实际覆盖分栏保位和拒绝后的登录、重试入口，未验证登录后长帖。iPhone 17 Pro Max 为 **22 通过 / 0 跳过 / 0 失败**，覆盖相同的单元和布局测试，未跑保位 UI。
- 最终 Release 通过 release-final 与 release-repeat 两份结果包复测两种负载，各三轮均通过。重复包按两个测试标识记数，原始日志保留两次重新启动的各轮指标。

### 主线程回调间隔

| 版本及负载 | 各轮 P95（ms） | P95 中位数（ms） | 各轮最差间隔的最大值（ms） | 回调间隔样本数中位数 |
| --- | --- | ---: | ---: | ---: |
| 初始 Debug 固定数据 | 352.81 | 352.81 | 392.97 | 33 |
| 优化后 Debug 固定数据 | 33.36 / 30.73 / 40.59 | 33.36 | 103.95 | 220 |
| 优化后 Debug 变更计数 | 46.24 / 39.35 / 44.19 | 44.19 | 121.46 | 205 |
| 最终 Release 固定数据 | 34.48 / 33.35 / 33.04 | 33.35 | 107.97 | 227 |
| 最终 Release 变更计数 | 42.24 / 40.03 / 40.13 | 40.13 | 83.39 | 211 |

初始取 before2 单轮；优化后 Debug 为 capture、full、final-pro 三次同一首页工作负载，期间收尾了搜索、后台过期处理与详情逻辑。Release 采用最终源码。各轮分布保存在临时目录的 results-performance.json。结果支持刷新与切页阻塞明显减少，仍能测到长间隔，尤其是标签切换。没有用改变动画速度、降低刷新率或放宽 8 pt 标准来换取通过。真机待验证高刷新率、登录后头像与动态内容密集列表、大正文重复打开和滚动时的网络刷新。

### 代表截图

[过期刷新后 6 条新帖](screenshots/performance-2026-12-12/final-pro-home-retained-scroll.jpg) · [常规字号](screenshots/performance-2026-12-12/final-pro-rank-feed-light.jpg) · [SE 深色大字](screenshots/performance-2026-12-12/se-final-rank-feed-dark-large.jpg) · [iPad 大字](screenshots/performance-2026-12-12/pad-final-rank-feed-dark-large.jpg) · [iPad 访客分栏](screenshots/performance-2026-12-12/pad-final-home-retained-scroll.jpg) · [大屏 iPhone](screenshots/performance-2026-12-12/max-final-rank-feed-light.jpg)

四种尺寸共 11 张 JPEG，最长边 1024 px，最大 128689 字节。已检查代表图的等级标记、长作者名、浏览及回复数换行、分栏与新帖按钮。

## 全应用流畅度与稳定性复查 · 2026-12-12

### 测量与解释

本节只比较在本次复查中用同一测试夹具获得的数据。Xcode 27.2，iOS 26.2 iPhone 17 Pro 模拟器，串行测试。完整日志、结果包、原图和分轮统计在 `/tmp/anode-stability-20261212/`。测试样本和 URLProtocol 仅编译进测试目标。正式项目未添加依赖或更改签名、测试开关。

| Debug 专项 | 改动前 3 次（ms） | 改动后 3 次（ms） | 中位数变化 |
| --- | --- | --- | --- |
| 12 张图片并发请求 | 260.82 / 212.41 / 226.91 | 148.91 / 139.42 / 131.16 | 226.91 → 139.42，约减少 39% |
| 40 楼 400 段富文本首批准备 | 116.51 / 64.95 / 60.59 | 41.53 / 14.93 / 13.98 | 64.95 → 14.93，约减少 77% |

- 图片为合法小 PNG 附 768 KiB 尾部数据，每请求模拟等待 30 ms，no-store，测试经过真实图片加载器和解码器。初版夹具按设备像素倍率输出，修成固定 2 px 后才收取对照数据。burst-baseline 与 image-queue 测量批量交付，不能据此判断真实 CDN 用时或大型照片解码速度。
- thread-before 和 thread-first 测量从收到 HTML 到 CommunityParsing 返回完整楼层及首批预热结果。正文首 5 楼和明确指定的目标楼层优先，剩余预热可取消，400 段内容没有省略。数值不含网络、后续预热、屏幕排版和绘制。
- full 中 Debug 首页固定/变化数据主线程回调间隔 P95 为 32.54 / 39.99 ms，最长间隔 65.93 / 69.46 ms。公开首页 5 次上下快滑的滚动 signpost 平均时长 2.583 秒，保位 UI 含真实过期等待，用时 99.388 秒。回调间隔和手势持续时间都不能直接换算为屏幕 FPS。
- image-queue 反复测试取消、重试、超限、响应复用与淘汰，42 次通过、1 次条件跳过。thread-first 包含草稿落盘失败、顺序与账号保护，共 33 次通过。services 的 41 项消息、资料及视觉测试通过。首次 rapid 因 UIKit 独立测试窗口的场景未激活而无频道请求。给该测试窗口注入前台状态，rapid-active 对快速切换、已读摘要、预热取消各运行 3 次，9 次均通过。

### 复现方式

```sh
TEST_RUNNER_ANODE_PERFORMANCE_PROBE=1 xcodebuild -project ios/Anode.xcodeproj \
  -scheme Anode -destination "id=$SIMULATOR_ID" -parallel-testing-enabled NO \
  -only-testing:AnodeTests/RefreshPerformanceTests \
  -only-testing:AnodeTests/RenderingImageTests/testImageBurstPerformance \
  -test-iterations 3 test
```

启动完整 UI 回归时可同时设置 TEST_RUNNER_ANODE_STALE_PROBE=1。长帖实际滚动与缓存恢复由 OfflineContentVisualTests/testLongThreadScrollAfterCacheRelease 单独覆盖。该用例主动清空解析和图片内存缓存，不能代表系统内存耗尽时的完整生命周期。

### 最终构建与测试

- 首轮全量 full.xcresult 为 **181 通过 / 19 条件跳过 / 0 失败**。当前生产代码均包含在此轮。跳过项包括已登录账号、已安装第三方应用、指定在线样本和单独启用的实机流程。没有通过实际写操作验证发帖、私信或通知标记。
- 后补的测试仅改测试目标。long.xcresult 将含真实表情资源的合成 40 楼帖子放入原生 ThreadView，向下移动 8 次、清除内存图及解析缓存、返回首楼，两次执行均通过，保位判定阈值 8 pt，历史记录只有一条。
- signed.xcresult、analysis.xcresult、release-build.xcresult、additional-build.xcresult 均零编译错误、零警告、零分析警告。真机为通用目标临时签名构建，未实际安装。

| Release 重启后重复三轮 | 各轮结果（ms） | 中位数（ms） |
| --- | --- | ---: |
| 固定数据刷新及切页回调 P95 | 33.14 / 32.40 / 33.56 | 33.14 |
| 持续变化刷新及切页回调 P95 | 39.17 / 42.01 / 42.26 | 42.01 |
| 40 楼首批准备 | 29.04 / 28.17 / 28.24 | 28.24 |
| 12 张图片批量交付 | 137.30 / 149.70 / 131.04 | 137.30 |

release.xcresult 中 5 个测试每个重复 3 次，均通过。首页固定与变化场景的最长回调间隔分别为 66.49 / 101.72 ms。与此前的 33.35 / 40.13 ms 两组 P95 中位数相比，首页整体接近，持续变化这一组略高，无证据表明首页的长帧已全面消除。本轮有明确对照收益的是图片传输与首批内容准备。

### 并发与多尺寸

- tsan.xcresult 在 iPhone 17 Pro 模拟器上对本地资料库、草稿、消息请求、图片缓存和取消执行 **35 项通过、0 跳过、0 失败**，Thread Sanitizer 未报告数据竞争。仅代表这组实际运行路径。tsan-ready 插桩构建的结果包记录两条重复 @executable_path 链接搜索路径警告，日志另有未链接 AppIntents.framework 而略过元数据提取的提示。
- iPhone SE、iPad A16、iPhone 17 Pro Max 分别执行 42 项专项回归，均为 42 通过、0 跳过、0 失败。覆盖长帖缓存恢复、快速切频道、已读确认、账号隔离、定向图片取消以及原生视觉样本。真实公开首页过期恢复的坐标记录为 199 / 199 / 199 pt。
- SE 辅助大字号图中复选框左侧被裁切。该问题由人工检查发现，已在 MarkdownViews 中保留任务符号的内在宽度。排版收尾后的 final-signed 与 final-analysis 均为零错误、零警告及零分析警告。全量、Release 和插桩测试包在这一排版收尾前启动，结果分轮列出。
- 排版修正后 final-se **34 通过 / 0 跳过 / 0 失败**。已对照 SE 辅助大字号图，复选框左边缘与间距恢复。final-unit 为最终 iPhone 17 Pro 常规测试目标 **169 通过 / 10 条件跳过 / 0 失败**，包括后补的长帖滚动。此轮未开四项性能探针，它们在前述分轮中已执行。各轮覆盖重叠，不能相加为总通过数。
- 设备仍为 unavailable。实际 120 Hz 显示、登录后长列表、系统低内存终止与恢复、真实站点未读跨启动状态仍需真机验证。TSan 和缓存释放测试均不能代替真机内存或流畅度验收。

### 截图证据

[SE 任务图标修正前](screenshots/stability-2026-12-12/before-marker.jpg) · [SE 修正后](screenshots/stability-2026-12-12/final-se-offline-stickers-dark-large.jpg) · [SE 长帖](screenshots/stability-2026-12-12/final-se-offline-thread-after-scroll.jpg) · [常规尺寸长帖](screenshots/stability-2026-12-12/final-unit-offline-thread-after-scroll.jpg) · [iPad](screenshots/stability-2026-12-12/tablet-offline-thread-after-scroll.jpg) · [大屏 iPhone](screenshots/stability-2026-12-12/large-offline-thread-after-scroll.jpg) · [已读通知](screenshots/stability-2026-12-12/full-offline-inbox-read-dark-large.jpg) · [公开资料](screenshots/stability-2026-12-12/full-offline-profile-full.jpg) · [真实公开首页](screenshots/stability-2026-12-12/full-home-retained-scroll.jpg)

## 2026-12-13 · iPhone 17 Pro / iOS 27.3 有线验收

复用 Xcode 对应工程的本机团队，临时传入空 CODE_SIGN_ENTITLEMENTS，未改正式签名文件。主应用身份与原安装一致，事前备份应用支持目录。描述文件未授权 App Group，本次无法证明小组件共享容器读写。delivery-analyze、delivery-build 为普通 Release，结果均为 0 错误、0 警告、0 分析警告。测试用 Release 只在命令行开启 ENABLE_TESTABILITY。结果目录为本机私有的 /tmp/anode-device-20261213。

| 包 | 结果 | 核实内容 |
| --- | --- | --- |
| unit | 174 通过、5 条件跳过 | 修改前的真机 Debug，含登录后的真实表情、资料与回复记录 |
| external | 4 通过、1 失败 | NQ/TQ/WebP、图库、真实七标签报告、登录页 WebKit 存活通过。GitHub 公开预览触发 privateAddress，未取消地址保护 |
| real-read | 2 项各独立重启 2 轮通过 | 每轮两个新建消息状态分别请求三类列表，检查已读 ID，普通帖可读和 Lv.2 明确拒绝 |
| auth-retry、signed-flow | 1 项和 10 项通过 | 用户在手机上确认自动化权限后执行。已读通知相同 ID 跨两次启动未回退。另含真实搜索、用户资料及活动、发帖入口退出、消息切换、置顶偏好还原、首页详情、滚动及后台。详情行 Y 为 172.67 → 172.67 pt，等待 61 秒刷新后仍在 8 pt 容差内 |
| touch | 2 通过 | 下拉与快滑、搜索和消息切回、点击真实受限帖，已目检 Lv.1+、权限说明及禁用回复 |
| latest-unit | 181 通过、1 跳过、0 失败 | 终版业务代码，唯一跳过为 external 单列的 GitHub 探针。预览分块超限、拒绝重定向、无凭据、失败重试、清缓存及图片回退测试通过。同步 ImageIO 测试报告优先级倒置提示，后续改为复用正式加载器的后台优先级 |
| live、retry-ui、live2 | 自动化授权超时 | 发生于点按前，不计为通过。native-before 因 CoreDevice 连接失效中断，固定组 native-retry 独立重跑两轮通过 |

真实跳转测试对 GitHub 仓库、YouTube 频道、Discord 首页的 Universal Links 调用均被系统拒绝。测试断言应用可回前台，未观察到第三方接管。系统拒绝后的浏览器路径由隔离测试验证。消息未执行真实标记、发帖、互动或签到，未读变已读仍由隔离测试覆盖。

### 同设备 Release 对照

在正式 FeedView 中使用隔离请求。每个场景 8 轮刷新和滚动，含两次标签切换，240 条初始缓存与 20 条大正文。每组重复 3 次。单位为毫秒，P95 取三轮中位数，最后一列为三轮最长间隔。记录主线程 CADisplayLink 的实际回调时间，不能据此宣称整屏持续 120 FPS。

| 结果包 | 请求刷新率 | 固定数据 P95 | 回复数变化 P95 | 最长间隔 |
| --- | --- | --- | --- | --- |
| base-perf | 60 Hz | 25.09 | 28.87 | 76.99 |
| final60 | 60 Hz | 25.17 | 25.32 | 74.74 |
| high | 120 Hz | 9.48 | 8.97 | 69.22 |

相同请求频率下，固定数据基本持平，计数变化 P95 下降约 12%。请求 120 Hz 时仍有超过 50 ms 的个别间隔。不同频率的 P95 不作提速比例比较。复测设置 TEST_RUNNER_ANODE_PERFORMANCE_PROBE=1，仅 high 另加 TEST_RUNNER_ANODE_NATIVE_REFRESH=1，选择 AnodeTests/RefreshPerformanceTests。首轮 Debug 附加 Instruments 的 scroll.trace 中 hitches 表为空，但帧寿命仅 10 条，XCUITest 5 轮的 3 条帧率为零，不能据此判断无卡顿。

### Release 登录回归与稳定性收尾

- release-ui 单独运行，2 项通过。首页进入详情前、首次返回和布局稳定后同一行的 Y 坐标均为 209 pt。等待 61 秒过期后切回、前后台往返均满足 8 pt 容差，该用例耗时 103.994 秒。
- 5 轮 XCTOSSignpostMetric 滚动与减速时长均值 2.485 秒。帧率字段范围 83.80 至 86.11 FPS，均值 85.217。Hitch 和 Frame Count 字段都为零，数据不完整，不能据此确认实际帧率或排除卡顿。
- stress 共 7 项，独立重启两轮，14 次执行全部通过。解码测试改在后台运行，复测未再观察到优先级提示。启用 TEST_RUNNER_ANODE_LONG_SCROLL_PROBE=1，在 40 楼隔离长帖中每条回复放置三枚动态洋葱头，16 步到底、16 步返回算一轮。下表为整个 Debug 测试宿主的 TASK_VM_INFO phys_footprint 采样，单位 MiB。

| 重启 | 初始 | 第 1 轮 | 第 2 轮 | 第 3 轮 | 第 4 轮 | 第 5 轮 | 清缓存返回 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 60.06 | 99.10 | 83.33 | 83.41 | 82.38 | 83.71 | 82.96 |
| 2 | 61.36 | 97.42 | 83.22 | 81.99 | 81.75 | 80.77 | 80.77 |

两次首轮之后均未见持续增长，末次仍高于初始值。离散采样不能排除泄漏。

- final-github 独立重试 1 项失败，仍为 privateAddress。当前网络下 GitHub 元数据成功路径未验收，保留原链接及安全降级。
- 签名检查通过，普通 Release 包内未发现 xctest 或 ContentAssets。直接覆装并启动，实机截图确认真实首页加载、置顶折叠、消息位于发帖和我的之间。对比覆装前后备份，当前账号选择和账号数量一致，游客和会员的草稿、收藏、屏蔽词和隐藏板块字段均一致。
- 脱敏实机截图包括[等级列表](screenshots/device-2026-12-13/rank-feed-light.jpg)、[权限提示](screenshots/device-2026-12-13/rank-denied-dark-large.jpg)、[四组表情](screenshots/device-2026-12-13/device-stickers-light.jpg)和[长帖](screenshots/device-2026-12-13/offline-thread-after-scroll.jpg)。等级与长帖使用隔离夹具，真实账号原图和备份仅存本地。

### 2026-12-13 · 回帖中文输入专项

- 审计没有发现键盘类型或语言白名单限制。异常路径集中在正文编辑器的 SwiftUI 选区、程序化焦点和输入法组合文本并存。正文已替换为原生 UITextView，组合期间不覆盖 marked text，插入表情和工具栏格式化仍使用当前选区。
- iPhone 17 Pro 全量单元测试 183 项，0 失败，12 项需要 `ANODE_LIVE_PROBE=1` 的真实站点测试跳过。新增 IME 测试使用 `UITextView.setMarkedText("zhong")` 建立真实组合范围，确认旧绑定值无法覆盖组合内容，再提交“中”字符。
- 真机 UI 新帖用例输入“中文回复，Markdown **测试** 🙂”，等待 700 ms 自动保存后关闭并重开，草稿内容一致。真实帖子回帖用例输入“回复测试：中文 mixed 🙂”，同样恢复后点击“放弃”，未提交帖子。既有发帖导航、频道与搜索状态保持用例同时通过。
- 两项专项 UI 分别通过：新帖与草稿恢复 0/1 失败，真实回帖与清理 0/1 失败；独立组合运行 2/2 通过，包含既有发帖导航用例。普通 Release 构建 0 错误、签名验证通过，已覆盖安装并启动。
- 覆盖安装前保存的私有应用数据与安装后核对：账号选择和账号数量一致，游客及会员的 drafts、draft、favorites、mutedTerms、hiddenBoards 均一致。脱敏输入截图见[中文 Markdown 与 Emoji](screenshots/device-2026-12-13/composer-chinese-input.jpg)。
- 限制：XCTest 连续硬件键盘输入时软件键盘不可见，无法点击系统拼音候选栏。marked text 生命周期已通过 UIKit 单元测试，真机 Unicode 中文写入和草稿持久化已通过，系统拼音候选及第三方输入法仍需人工逐项验收。

## 2026-12-13 · CI 超时与 iPad 首页保位回归

### 失败基线

提交 `b8294ee` 的 [GitHub Actions 运行 49079616937](https://github.com/munchymeow/Anode/actions/runs/49079616937) 使用 Xcode 26.6，iPhone 与 iPad 的静态分析和构建均通过，但最终流水线失败。

| 检查 | iPhone | iPad |
| --- | ---: | ---: |
| 单元测试通过 | 171 | 171 |
| 单元测试跳过 | 12 | 12 |
| 单元测试失败 | 0 | 0 |
| UI 测试通过 | 7 | 5 |
| UI 测试失败 | 0 | 1 |
| UI 测试是否跑完 | 否，步骤超时 | 否，步骤超时 |

失败由两个独立问题组成：

1. 单元测试与 UI 测试原为同一个步骤，共用 12 分钟上限。两套 UI 测试都未在全量结束前完成，仅统计到已先执行的用例。
2. iPad 的 `testHomeRetainsVisibleRowsAcrossDetailTabsAndForeground` 出现断言失败。

### iPad 保位测量

失败用例先滚动真实公开首页，记录目标行位置，再依次经过详情返回、搜索 Tab 往返和前后台往返。目标行 `minY` 的测量结果如下：

| 阶段 | 目标行 `minY` | 相对原始位置 |
| --- | ---: | ---: |
| 原始位置 | 260 pt | 0 pt |
| Tab 切回首页 | 488 pt | +228 pt |
| 后台恢复 | 488 pt | +228 pt |
| 允许误差 | — | 8 pt |

详情返回阶段通过，偏移只出现在 Tab 切换之后。该现象并非 8 pt 容差过严；228 pt 的位移足以让用户回到明显不同的阅读位置。

定位到三个相互叠加的风险点：

- `FeedScrollPosition` 原由 `FeedView` 自身持有。iPad 使用 `NavigationSplitView`，外层又使用 `TabView`；分栏和浮动 Tab 布局变化时，阅读位置恢复不能依赖该子视图实例始终不重建。
- 暂停时只有 `offset == nil` 才重新读取当前 `UIScrollView.contentOffset`。若已记录过拖动偏移，但布局在暂停前又发生过变化，恢复值可能不是用户离开页面前的最终位置。
- 恢复逻辑只在 `active == false` 时执行一次主队列恢复。iOS 26.6 的 Tab / Split View 转场可能在第一次恢复之后再次调整 offset，此时没有二次校准。

### 修复方式

- 将 `FeedScrollPosition` 提升到 `AppTabs`，以应用级 Tab 生命周期持有，并通过 `CommunityHome` 传给普通首页、窄屏导航和 iPad 分栏侧栏。账号 generation 变化时显式 `reset()`，避免跨账号恢复旧位置。
- 首次 `suspend()` 时以滚动容器当前 offset 覆盖保存值；保存后使用 `needsRestore` 标记待恢复状态。滚动视图重新挂载时，如果仍有待恢复位置，会自动再次执行恢复。
- `resume()` 不再因为 `active` 已为真就直接返回。只要存在保存位置，就会在转场完成、第一批主队列布局、150 ms 后和 400 ms 后依次检查并重新设置偏移。用户已经重新拖动时不会继续干预。
- `LinkedChannel` 与性能测试宿主也显式持有独立的 `FeedScrollPosition`，保证所有 `FeedView` 调用点语义一致。
- CI workflow 将测试拆为两个步骤：单元测试 10 分钟、UI 测试 25 分钟，任务总上限增至 50 分钟，并分别上传 unit / UI 的 `.xcresult`。

### 本地完整回归

本地环境为 Xcode 27.2、iOS 26.2 模拟器，设备为 iPhone 17 Pro 与 iPad Air 11-inch (M3)。静态分析和 Debug 构建使用 iPad Air destination 执行，随后两端完整测试均重新完成 XCTest 编译。该环境不是 GitHub 的 Xcode 26.6，最终仍以托管矩阵结果为准。

| 检查 | iPhone 17 Pro | iPad Air 11-inch |
| --- | ---: | ---: |
| Debug 构建 / XCTest 编译 | 通过 | 通过 |
| 单元测试 | 183 通过、12 跳过、0 失败 | 183 通过、12 跳过、0 失败 |
| iPad 保位专项 | 37.383 秒通过 | 35.311 秒通过 |
| 完整 UI 测试 | 26 项：8 通过、18 条件跳过、0 失败 | 26 项：8 通过、18 条件跳过、0 失败 |
| 完整 UI 耗时 | 191.880 秒 | 241.649 秒 |

18 项 UI 跳过均来自需要真实登录、真机、真实服务、性能开关或截图环境的条件测试，不是新增失败或静默关闭。可执行的导航、搜索、登录窗口、消息、首页保位与频道管理用例全部通过。

### 托管验收与测试稳定性修复

修复提交 `8c53f88` 对应的 [GitHub Actions 运行 49084191233](https://github.com/munchymeow/Anode/actions/runs/49084191233) 已完成。拆分后的单元测试步骤在两端均通过，UI 测试也首次完整跑完，不再发生 12 分钟超时；iPad 首页保位专项在 Xcode 26.6 / iOS 26.5 托管环境中通过。总结果为失败，原因是另外两项与保位逻辑无关的 UI 测试：

| 设备 | UI 结果 | 失败用例 | 原因 |
| --- | --- | --- | --- |
| iPhone 17 Pro | 7 通过、18 跳过、1 失败 | `testHomeRetainsVisibleRowsAcrossDetailTabsAndForeground` | 40 秒内未取得真实公开 RSS 行，夹具常量未失败，后续断言因无行返回 |
| iPad Air 13-inch (M4) | 7 通过、18 跳过、1 失败 | `testSearchSubmissionCanBeClearedWithoutStaleResults` | 提交搜索后 iPad 软件键盘仍存在，立即执行的 `XCTAssertFalse` 失败 |

两项暴露出测试对运行环境而非产品结果的依赖：

- 首页保位用例此前同时要求真实公开 RSS 成功，导致网络波动会阻断导航与 offset 验证。现在新增仅 Debug 可用的 `--ui-fixture-feed`，在隔离 Workspace 中注入 24 条固定帖子；`FeedView` 在夹具模式下跳过自动网络重验证。用例仍验证详情、Tab、前后台和 8 pt 保位，不再依赖外网。
- 搜索提交原先没有主动结束 `@FocusState`，iPad 会保留键盘。`submitSearch()` 现在在有效提交后设置 `searching = false`；UI 测试从立即断言改为 5 秒内等待键盘消失，既保留行为要求，也容忍系统动画延迟。
- 新增修复提交 `76231ce`。本地 iPhone 17 Pro 与 iPad Air 11-inch (M3) 的这两项 UI 定向测试均通过：iPhone 两项合计 56.121 秒，iPad 合计 49.499 秒；单元测试仍为 183 通过、12 跳过、0 失败，静态分析和 Debug 构建通过。
- 该提交仍需推送并重新运行托管矩阵。只有新的 GitHub Actions 两端单元、完整 UI 和产物上传全部成功，才能记录为 CI 双端全绿；本轮不能把“保位专项已通过”扩大解释为整条流水线成功。
