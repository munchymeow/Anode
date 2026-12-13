# Anode iOS 设计系统

Anode 的界面遵循 Community First、Content First、Native iOS First。设计系统服务于高密度论坛阅读和技术工具场景，保持 Discourse 式讨论结构与 Reddit 式信息流效率，同时使用 SwiftUI 和系统控件完成原生交互。

代码入口：

- 基础 Token：`ios/Anode/Design/Tokens.swift`
- 主题与触感：`ios/Anode/Design/Appearance.swift`
- 通用组件：`ios/Anode/Design/Components.swift`
- 头像与图片：`ios/Anode/Design/RemoteImage.swift`
- 日期与计数：`ios/Anode/Design/ForumDate.swift`
- 颜色资源：`ios/Anode/Brand.xcassets/`

## 1. 布局与密度

首页使用 `List(.plain)` 作为连续信息流，论坛内容不放进逐行卡片。帖子之间使用系统细分割线，标题和辅助信息保持左对齐。正文页面使用页面级 16 pt 左右边距，并以留白、字号和分割线建立层级。

| Token | 值 | 用途 |
| --- | ---: | --- |
| `Space.xxs` | 4 pt | 徽章内部、紧密文字行 |
| `Space.xs` | 8 pt | 图标与文字、短间隔 |
| `Space.s` | 12 pt | 组件内部、行间 |
| `Space.m` / `Space.page` | 16 pt | 页面左右边距、标准分组间距 |
| `Space.l` | 20 pt | 宽松内容区 |
| `Space.xl` | 24 pt | 空状态、主要分组 |
| `Space.xxl` | 32 pt | 显著分区 |

规则：

- 标题是帖子行最突出的内容，通常最多 3 行。
- 摘要最多 2 行，只在接口真实提供摘要时显示。
- 作者、时间和分类属于次级信息，不抢占标题的排版优先级。
- 窄屏或大字号下，元数据从单行自动回退为两行，不压缩成无意义的省略号。
- 页面底部为 Tab Bar、Safe Area 和固定操作栏保留空间。

## 2. 字体

所有字体基于 SF Pro 的系统文字样式，支持 Dynamic Type。代码使用系统等宽字体。

| 语义 | SwiftUI 样式 | 用途 |
| --- | --- | --- |
| Large Title | `.largeTitle.bold()` | 独立的大页面标题 |
| Page Title | `.title2.semibold()` | 页面级标题 |
| Post Title | `.title3.semibold()` | 帖子详情主标题 |
| Row Title | `.callout.semibold()` | 信息流中的帖子标题 |
| Body | `.body` | 主帖和普通正文 |
| Comment | `.callout` | 楼层与评论 |
| Secondary | `.subheadline` | 摘要、主要辅助文字 |
| Footnote | `.footnote` | 次级说明 |
| Metadata | `.caption` | 作者、时间、计数 |
| Code | `.footnote.monospaced()` | 代码块 |

正文行距使用 `Leading.reading = 5 pt`，评论为 4 pt，帖子标题为 2 pt。字号不再在具体页面里临时指定。

## 3. 颜色

应用默认跟随系统，也允许用户强制浅色或深色。普通背景、文字和分割线使用 UIKit 语义颜色，品牌色和状态色由 Asset Catalog 提供 Light/Dark 变体，避免 Swift 动态颜色闭包带来的线程隔离问题。

| Token | Light | Dark | 用途 |
| --- | --- | --- | --- |
| `Palette.accent` | `#2E6379` | `#8FC4E8` | 操作、选择、链接重点 |
| `Palette.onAccent` | `#FFFFFF` | `#0A1F2B` | Accent 背景上的文字 |
| `Palette.background` | System Background | System Background | 页面背景 |
| `Palette.secondaryBackground` | Secondary System Background | Secondary System Background | 输入框、轻量按钮底 |
| `Palette.groupedBackground` | System Grouped Background | System Grouped Background | 设置类分组 |
| `Palette.surface` | `#FFFFFF` | `#1C1C1E` | 需要表面层的组件 |
| `Palette.codeSurface` | `#F2F4F6` | `#1B1D21` | 代码块 |
| `Palette.quoteRule` | `#C4CCD2` | `#4A5057` | 引用左侧细线 |
| `Palette.text` | System Label | System Label | 主文字 |
| `Palette.secondaryText` | Secondary Label | Secondary Label | 辅助文字 |
| `Palette.tertiaryText` | Tertiary Label | Tertiary Label | 最低层级信息 |
| `Palette.separator` | System Separator | System Separator | 分割线、描边 |
| `Palette.success` | `#1E7B45` | `#5CCB8B` | 成功状态 |
| `Palette.warning` | `#9A6700` | `#F0B64A` | 锁定、警告、热度 |
| `Palette.pin` | `#B5651D` | `#E8A55D` | 置顶状态 |
| `Palette.owner` | `#8A3FFC` | `#C2A3FF` | 楼主标识 |
| `Palette.destructive` | System Red | System Red | 删除、退出、错误 |

Accent 只用于选择、链接和操作反馈。大面积背景、标题和普通图标不使用 Accent。

## 4. 形状

| Token | 半径 | 用途 |
| --- | ---: | --- |
| `Radius.badge` | 4 pt | 分类、角色、小标签 |
| `Radius.block` | 8 pt | 代码块、表格 |
| `Radius.input` | 10 pt | 输入区域 |

头像使用圆形，筛选项使用 Capsule。普通信息流行、帖子和评论不使用浮层卡片。阴影不属于默认视觉语言。

## 5. 图标与状态

- 只使用 SF Symbols，保持系统线宽和 Dynamic Type。
- 计数与含义同时出现时，图标保持小尺寸并跟随 `AnodeFont.metadata`。
- 置顶、锁定、楼主、热门等状态用图标或短徽章表达，不重复占据一整行。
- 加载、空、错误状态分别由 `LoadingState`、`EmptyState`、`ErrorState` 提供。
- 点赞、收藏、复制、提交等动作使用系统触感反馈，并尊重系统触感设置。

## 6. 组件

| 组件 | 职责 |
| --- | --- |
| `PostRow` | 首页、收藏、足迹共用的紧凑帖子行 |
| `PostMetadata` | 作者、分类、时间、浏览量、回复数，自适应单行或两行 |
| `TopicTag` | 板块标签 |
| `UserAvatar` | 会话鉴权图片、缓存、首字回退 |
| `UserBadge` | 楼主、角色等短状态 |
| `CountLabel` | 浏览、回复、收藏、点赞等统一计数 |
| `BoardStrip` | 首页横向频道筛选 |
| `ThreadHeader` | 帖子标题、板块和统计 |
| `FloorRow` | 主帖或楼层、身份、回复目标、操作 |
| `MarkdownBody` | 缓存解析后的正文与图集入口 |
| `CodeBlock` | 语言、横向滚动、复制、ANSI |
| `QuoteBlock` | 细竖线引用，不使用嵌套卡片 |
| `CommentRow`/`FloorRow` | 线性楼层讨论 |
| `ThreadActionBar` | 回复、页码、收藏和分享 |
| `ChoiceChip` | 原生按钮式筛选 |

组件只承担展示和局部交互。网络请求、收藏持久化、分页和账号状态仍由页面与 `Workspace` 管理。

## 7. 交互规范

- 页面导航使用 `NavigationStack`，宽屏使用 `NavigationSplitView`，系统返回手势保留。
- 首页使用下拉刷新、滚动分页、长按上下文菜单和尾部滑动收藏。
- 帖子页底部操作区使用 `safeAreaInset`，不覆盖正文。
- 键盘通过系统安全区和 `.scrollDismissesKeyboard(.interactively)` 处理。
- 图片点击进入 `fullScreenCover` 图集，可缩放和分享。
- 主要写入操作保留服务端校验，失败时在页面内显示错误。
- 动画使用系统短动画或 `.snappy`，用于展开、选择、滚动定位和状态反馈。
- 系统开启 Reduce Motion 时避免依赖持续运动传达状态。

## 8. 可访问性

- 主要文字全部使用 Dynamic Type 文字样式。
- 头像属于装饰元素；作者名仍以文本提供。
- 图标按钮提供明确的 accessibility label。
- 计数、标题、作者等组合信息提供可朗读的合并标签。
- 代码、正文和帖子标题支持文本选择。
- 对比度在 Light/Dark 下分别检查，不使用纯装饰色表达业务状态。

## 9. 不在设计范围内

上一轮产品裁剪已将 SSH、SFTP、资产管理和服务器监控移出主工程。它们没有参与本次界面改造，也不能被写进新的业务模型。评论 API 没有树形层级，因此评论界面只展示真实楼层和正文中的回复引用，不构造虚假嵌套。

## 社区富文本 · 2026-12-12

- 使用 ForumText 渲染文字与表情。普通段落沿用 SwiftUI Text，表情与相邻文字共用基线和换行。已知代码加载中用小图标保位，失败恢复代码。动态帧仅用于可见内容，Reduce Motion 使用静态帧。行内代码与链接目标不替换。
- 编辑器工具栏的笑脸打开系统半屏面板。横向分类包含最近使用和四组目录，网格按钮保留表情代码的辅助功能标签。插入内容始终是站点原文。
- 网页卡片使用二级背景、8pt 圆角、无阴影。域名和原始 URL 始终可见，段落中的链接保留作者文本。正文封面最大 66pt，紧凑回复为 44pt。外链预览需用户点按，失败保留原地址与重试入口。
- 用户公开主页依次呈现头像和身份、可用统计、互动操作、资料 / 帖子 / 回复。常规六项统计三列，辅助字号两列。UID 不使用数字分组，注册日期按中文显示。账号切换、设置及隐私操作只在个人中心出现。

### 2026-12-12 续跑修正

- 代码跨度按完整反引号 run 配对，跨行及缩进代码保持原文；HTML code 也走相同保护。实体只解码一次，拒绝的标签显示为可读文字，其内部 URL、提及与表情不再产生交互。
- HTML video 若指向目录中的 Fluent 资源，转换为同一行内表情；普通公开视频显示「视频」链接，不内嵌执行，非法地址显示明确后备文本。
- 头像加载失败使用同尺寸 UserAvatar，不在头像按钮里嵌套图片重试按钮。公开活动标题负责进入原帖子，正文摘要独立使用 MarkdownBody，使正文链接有自己的点击区域。
- 资料分页保留已有行，重试原失败页；下拉刷新仅在成功后替换原活动。未知关注关系明确显示为未知，防止错误显示可取消的关注状态。

### 消息主导航与已读反馈 · 2026-12-12

- 主导航顺序：首页、搜索、发帖、消息、我的。发帖为 Sheet 操作，关闭后仍在之前的 Tab。消息根页保留底栏，二级帖子/会话沿用原生返回。
- 回复 / 提及 / 私信各自保存内存数据，60 秒内返回不重建列表。切换账号清空消息与角标，不共用账号私有内容。
- 红点与角标只表达真实未读。用户打开通知或显式标记后，服务端接受才移除标记并刷新总数；失败保留未读并在消息列表提示。旧请求不可恢复已确认的已读红点。


### 帖子阅读等级 · 2026-12-12

- 使用同一 TopicAccessBadge：锁图标、现有 warning 语义色、metadata 字体，位于标题后。普通主题不保留空白标记。私有帖显示「仅作者可见」，普通等级显示「Lv.N+」，VoiceOver朗读完整阅读要求。
- 标记随 Dynamic Type 自然换行，避免把等级放进已拥挤的作者/统计行。详情标题下延续同一标记；阅读等级与「已锁定」回复状态分别表达。
- 明确站点权限提示优先于通用HTTP错误；保留登录、重试和网站入口。加载失败时回复按钮禁用。禁止根据未知账号等级在客户端拦截访问。

### 刷新与滚动 · 2026-12-12

- 用户主动展开置顶或查看新帖时继续使用 Motion.list 并尊重「减少动态效果」。网络回包合并不执行整表动画。正在阅读时新帖保留在提示按钮中，点击后定位到过滤后的第一行。
- 首页保留稳定的 Topic.id 和首行位置探针。是否靠近顶部只在响应合并时检查，避免随滚动逐帧传递坐标。切回首页、从详情返回和前台恢复都沿用原有的过渡完成后保位机制。
- 帖子元信息用原生 Layout 测量身份与统计两组内容。宽度足够时计数靠尾部，窄屏或大字号下计数换到第二行。保留原字体、语义色、等级标记、上下文菜单和 VoiceOver 朗读。作者名过长时中间省略。
- 普通文本直接交给 Text。带自定义表情或链接的内容保留原富文本路径。缓存命中的静态头像直接显示，动态图继续遵循减少动态效果设置。
- 详情同页刷新不触发跳楼动画，指定楼层和跨页仍按目标定位。搜索完成后从资料页或其他标签返回，继续显示原有结果；下拉可显式更新。搜索关键词、范围或重新提交改变时才重置旧列表。

### 长帖阅读、编辑和图片复用 · 2026-12-12

- 详情先准备最前面的 5 个楼层及用户指定的楼层，保留完整帖子和楼层索引。剩余预热随页面进入和离开启动或取消。跨页、显式指定楼层和同页刷新继续使用各自原有定位规则。
- 页面重新出现时，表情优先使用可用内存图。减少动态效果时仅选静态预览。图集每一页按位置标识，相同 URL 多次出现仍能逐页查看，分享指向当前页。
- 消息列表显示按最近消息时间排列的会话摘要。自己发出的消息不增加未读，系统通知单独聚合。列表返回、切换与重试都应沿用已确认的已读状态。
- 自动保存保持 700 ms 防抖。编辑器仅在对应版本写盘成功时显示“草稿已保存”，旧版本回调不能把后续输入标为已保存。磁盘失败时保留内存中的内容并报告失败。
- 收到内存警告时可释放内存图、正文解析结果与非当前频道快照。当前阅读位置、主频道持久缓存、账号与草稿不随警告清空。
- 任务列表与无序列表先分配标记的固有宽度，再让正文换行。辅助大字号下复选图标左侧与正文边距对齐，避免被嵌套段落挤出屏幕。

### 2026-12-13 · 真机滚动及图片反馈

- 系统决定实际刷新率。正式应用不常驻高频定时器，测试包单独设置 CADisplayLink 的采样范围。恢复列表时跳过相同偏移，保留 Reduce Motion 的交互约定。
- 头像加载失败后的 20 秒内，相同 URL 和像素规格直接显示原有首字占位。动态图视图释放时停止动画，不重复设置同一图片。内存警告清理可重建的网页预览数据。
- 预览按钮由用户触发。受限地址显示「地址检查未通过，已停止预览」，普通失败显示「无法加载网页预览」，原链接和重试仍可用。未开放重定向或共享账号凭据。

### 中文输入与编辑焦点 · 2026-12-13

- Markdown 正文使用原生 UITextView，并保持系统动态字体、拼写和自动更正设置。输入法的 marked text 拥有组合期间的所有权，SwiftUI 绑定、自动保存和工具栏选区插入不得覆盖该范围。
- 程序化聚焦使用单向焦点版本，编辑器不向同一个 SwiftUI FocusState 双向回写。标题继续使用 TextField，键盘收起按钮通过 UIKit 结束任何当前 first responder。
