# iOS 协议映射

> **范围已缩小。** iOS 版现在只保留社区阅读与账号核心，见 [范围决策](SCOPE_DECISION.md)。本文中涉及 SSH、探针、补货、邮箱、资产与测机工具、小组件服务器状态的内容属于已放弃的规划，对应源码在 `ios/Archived/`。

NodeSeek 原始契约以 Android `data/network/NodeSeekApiClient.kt`、`data/parser` 与 [NodeSeek Web & API Protocol Reference](../nodeseek-protocol.md) 为准。

| 服务 | 路由及格式 | iOS 入口 |
| --- | --- | --- |
| NodeSeek 登录 | `/signIn.html` WebKit 手动登录并检查主页 `temp-script.user` | `LoginView`、`Workspace.accept` |
| NodeSeek 首页/频道 | `/`、`/page-N`、`/categories/{key}`、`/award`、RSS。混合 HTML + Base64 JSON | `Community.feed`、`ForumParser` |
| 搜索 | `/search?q=...&page=...`、`/api/account/find/{keyword}`。+ 编码为 %2B | `FeedView`、`ForumTransport.findMembers` |
| 帖子 | `/post-{id}-{page}` 的 `postData`、`/api/content/new-discussion`、`new-comment`、`edit-discussion`、`edit-comment` | `ThreadView`、`ComposerView` |
| 社交与签到 | `/api/account/getInfo/{uid}`、`/api/fans/add`、`/api/fans/del`、`/api/statistics/collection`、`/api/attendance[/board]` | `ProfileView`、`ThreadView`、`CheckInView` |
| 通知与私信 | `/api/notification/{reply-to-me,at-me,message}/list`、`markViewed`、`message/with/{uid}`、`message/send` | `InboxView`、`ConversationView` |
| NodeImage | `GET /api/v1/images` 校验密钥，`POST /api/upload` multipart `image` | `NodeImageClient` |
| Seek 邮箱 | `GET /openapi/v1/mailboxes`、`/mails`、`/mails/{id}`，独立 Bearer Token | `SeekMailClient` |
| 汇率 | Frankfurter `/v1/latest?base=CNY`，取 CNY 交叉汇率倒数 | `ValuationView` |
| RDAP | IANA `/rdap/dns.json` 及注册局 `/domain/{domain}` | `RDAPClient` |
| 探针 | 哪吒 v0 `/api/v1/server/details`，v1 `/api/v1/server`，Komari `/api/nodes` 与 `/api/rpc2` | `ProbeClient` |
| 补货与 Telegram | 商家 HTTPS 商品页前台检查。Telegram Bot API `getMe`、`getUpdates`、`sendMessage` | `RestockClient`、`TelegramClient` |
| 抽奖 | NodeSeek `/api/content/floor-data` 与 drand 主网指定轮次信标，Swift 确定性复算 | `DrawSpec`、`DrandDraw` |
| 投票与反应 | `/api/vote/info/{id}`、`voteforitem`、`lock/{id}`。`/api/statistics/{upvote,like,dislike}` | `PollView`、`ThreadView` |
| SSH/SFTP | SSH 密钥交换、用户认证与 PTY / SFTP 子系统 | `SSHConnections`、`SSHTerminal`、`SFTPBrowser` |

请求头与同源约束由各服务客户端负责。构造层支持原协议的编辑 CSRF 和投票/星尘签名。星尘界面仍待迁移。未接入的接口与模式见 [功能矩阵](FEATURE_PARITY.md)。
