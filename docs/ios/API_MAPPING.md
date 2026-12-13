# iOS 协议映射

[← iOS 概览](README.md) · [架构](ARCHITECTURE.md) · [功能对照](FEATURE_PARITY.md)

本文仅列当前构建中的服务。NodeSeek 契约参考 Android 的 [`NodeSeekApiClient.kt`](../../app/src/main/java/com/nodeseek/app/data/network/NodeSeekApiClient.kt)、解析器与 [Web / API 协议参考](../nodeseek-protocol.md)，实际请求以当前 Swift 实现为准。

## 社区与图床

| 服务 | 路由及格式 | iOS 入口 |
| --- | --- | --- |
| 手动登录 | `/signIn.html`，WebKit 完成验证；主页 `temp-script.user` 确认身份 | `LoginView`、`Workspace.accept` |
| 首页 / 频道 | `/`、`/page-N`、`/categories/{key}`；HTML + Base64 JSON。首页固定新评论顺序，游客读取 RSS；传输层保留其他排序参数与 `/award` 支持 | `Community.feed`、`ForumParser`、`FeedView` |
| 帖子搜索 | `/search?q=...&page=...`；查询中的 `+` 编码为 `%2B` | `SearchView`、`Community.search` |
| 用户搜索 | `/api/account/find/{keyword}`；关键词按路径段编码 | `SearchView`、`ForumTransport.findMembers` |
| 帖子阅读 | `/post-{id}-{page}` 中的 `postData` | `ThreadView`、`Community.thread`、`ForumParser` |
| 发帖 / 回复 / 编辑 | `/api/content/{new-discussion,new-comment,edit-discussion,edit-comment}` | `ComposerView`、`Drafts` |
| 用户与关注 | `/api/account/getInfo/{uid}`、`/api/fans/{add,del}` | `ProfileView` |
| 收藏与反应 | `/api/statistics/{collection,upvote,like,dislike}` | `ThreadView` |
| 签到 / 榜单 | `/api/attendance`、`/api/attendance/board` | `CheckInView` |
| 消息与私信 | `/api/notification/{reply-to-me,at-me,message}/list`、`markViewed`、`message/with/{uid}`、`message/send` | `InboxView`、`ConversationView` |
| 既有投票 | `/api/vote/info/{id}`、`/api/vote/voteforitem`、`/api/vote/lock/{id}` | `PollView` |
| NodeImage | `GET /api/v1/images` 校验密钥，`POST /api/upload` multipart `image` | `NodeImageClient`、编辑器图片上传入口 |

## 请求约束与验证状态

- `ForumTransport` 负责论坛同源、Cookie 路径、User-Agent、错误分类和取消。敏感请求拒绝自动重定向；公开图片由独立加载器处理。
- 构造层处理内容写入的 CSRF 与投票 / 星尘路径签名。具备通用协议能力不代表已有完整星尘界面，星尘转账不在当前范围。
- NodeImage 使用独立无论坛 Cookie 会话和按账号存储的密钥，上传图片先重新编码以去除原始元数据。
- 真实首页、搜索、正文与用户主页有只读验证记录；发布、编辑、互动、签到、私信发送、投票和上传等真实写入仍未验收。详见 [测试记录](TEST_REPORT.md)。

## 归档协议

Seek 邮箱、汇率、RDAP、哪吒 / Komari、补货、Telegram、drand、SSH / SFTP 对应代码位于 [`ios/Archived/`](../../ios/Archived/)，不属于当前接口清单。原始设计保留在 [历史移植计划](PORTING_PLAN.md)。
