# Android → iOS 功能对照（核心范围）

范围由 [范围决策](SCOPE_DECISION.md) 确定。Android 路径相对 `app/src/main/java/com/nodeseek/app/`。「已验证」指有自动化测试，真实站点和真实账号的验证状态见 [平台差异](IOS_LIMITATIONS.md)。

| 功能 | Android 对应 | iOS 状态 | 验证 |
| --- | --- | --- | --- |
| 手动登录与站点验证、多账号、退出（ui/components/WebViewSessionSheet、data/repository/MultiAccountManagerImpl） | WebKit 登录，Cookie 与 UA 存钥匙串，每账号独立会话与本地库 | 已实现 | 会话隔离、Cookie 作用域、账号清理有单元测试。托管 iOS 26.5 上登录页加载成功 |
| 首页、频道、排序、分页、RSS 游客回退（ui/explore、data/parser） | 同 | 已实现 | Android 提供的真实页面样本全部解析正确。游客 RSS 在模拟器中加载到真实帖子 |
| 搜索帖子与用户 | 同 | 已实现 | 样本解析 |
| 阅读帖子：楼层、分页、只看楼主、倒序、跳页、记住阅读位置（ui/topic） | 同 | 已实现 | 样本解析（含多页）。游客读正文需先登录 |
| Markdown：标题、表格、嵌套列表与任务列表、引用、围栏代码、图片、ANSI 代码块 | 同 | 已实现 | 单元测试与渲染快照 |
| 回复、发帖、编辑、草稿（多场景，键名同 Android） | 同 | 已实现 | 草稿逻辑有单元测试。真实站点写入未测 |
| 点赞、加鸡腿、反对、站点收藏、本地收藏与离线快照、阅读足迹 | 同 | 已实现 | 逻辑测试。真实站点未测 |
| 消息中心、私信、每日签到、用户主页与关注 | 同 | 已实现 | 真实账号未测 |
| 内容过滤（全局关键词） | 同 | 已实现 | 单元测试 |
| NodeImage 图片上传 | 同 | 已实现 | 真实服务未测 |
| 应用锁 | Face ID / 设备密码 | 已实现 | 真机未测 |
| 导入 Android 备份（v2 加密与明文 v1/v2） | data/backup | 已实现，仅转换收藏、草稿、过滤词 | 用 Android 自身加密类生成的向量验证互通 |

其余 Android 功能没有移植，原因与清单见 [范围决策](SCOPE_DECISION.md)。
