# Android → iOS 功能对照

路径相对 `app/src/main/java/com/nodeseek/app/`。映射源来自导航、依赖注入、manifest、源码包及协议资料。分类中「移植算法」表示保留 Kotlin 行为和向量并以 Swift 重写。「系统替代」表示需按 Apple 生命周期或授权重新实现。状态随可运行、可验证的代码更新。

| Android 功能和源路径 | 分类与 iOS 接口 | 优先级 | 验收 | 当前 |
| --- | --- | --- | --- | --- |
| 应用壳、深链、双栏、主题与密度（navigation、ui/adaptive、ui/theme） | 系统替代，App、NavigationStack / NavigationSplitView、系统配色 | P0/P3 | iPhone/iPad 推入、返回和尺寸切换 | 已实现原生标签、系统配色与平板双栏。Widget 自有 URL，NodeSeek Universal Links 待实现 |
| 手动登录、安全验证、账号安全、登出、切换（ui/components/WebViewSessionSheet、data/network、data/repository/MultiAccountManagerImpl） | WebKit、独立 URLSession、Keychain | P0 | A/B 无 Cookie 串槽，手工通过验证与登出 | 已实现 WebKit 手动登录、会话隔离、切换及本机退出。真实账号、站点验证与安全设置待验收 |
| 频道排序/显隐、置顶、热门/推荐、RSS、离开速览（ui/explore、data/parser、data/local、domain/digest） | 移植规则，Community/Feed、频道偏好 | P0 | HTML/RSS 与置顶去重、按账号持久化与重启恢复 | 已实现频道、排序、置顶、RSS 及首页缓存。离开速览待实现 |
| 阅读、倒序、只看楼主、楼层定位、签名/屏蔽（ui/topic、data/parser） | Community/Reader、分页与格式转换 | P0 | 多页、屏蔽、受限内容与续读样本 | 已实现帖子、楼层、分页、作者过滤、倒序和手动标记足迹。富签名、HTML 降级、离线全文快照待实现 |
| Markdown/GFM/ANSI/tabs/贴纸、大图与长图二维码（ui/components、ui/share） | Swift 原生渲染、媒体组件、ImageRenderer、CoreImage 及系统分享 | P0/P3 | 代码、表格、图片与节点报告分享 | 已实现块级 Markdown 解析（标题、段落、围栏代码、嵌套引用、嵌套有序/无序/任务列表、对齐表格含转义竖线、分隔线、图片）、行内格式与裸链接、含 ANSI 转义的代码块上色、HTTPS 图片缩放和链接分享。脚注、HTML 片段、删除线之外的扩展语法、tabs 组件、动画贴纸与长图/二维码分享待实现 |
| 全站帖子/用户搜索、目录、静态页（ui/boards、data/repository） | Community/Search，URL 参数编码与降级 | P0 | +/中文、分页、站外回退 | 已实现帖子与用户搜索。分类过滤、目录、静态页与搜索回退待实现 |
| 用户主页、动态、关注、屏蔽、资料设置（ui/hub/UserProfileScreen、data/repository/UserRepositoryImpl） | Community/Profile 与 SocialRepository | P0 | 用户分页、写接口及非本人权限 | 已实现资料页、关注与私信入口。用户动态、屏蔽和编辑资料待实现 |
| 回复、发帖/编辑、分级、草稿、评论置顶（ui/composer、ui/topic、data/local/DraftDao） | Community/Composer、账户草稿与 CSRF | P0 | 真账号发布、编辑、拒绝与重启恢复 | 已实现发布、编辑、分级，以及按场景保存的草稿（新帖、每个帖子的回复、帖子编辑、回复编辑，键名与 Android 一致，标题、正文、频道均保存，停止输入 0.7 秒后写入，关闭时落盘，提交成功后清除）。「我的 → 草稿」可查看和删除。真实账号待验收。评论置顶待实现 |
| 图片上传、相册、删除及 EXIF/马赛克（NodeImageHostRepositoryImpl、domain/image、ui/composer） | PhotosUI、ImageIO、独立 NodeImage 客户端 | P0 | 元数据剥离、相册分页、重定向丢弃凭据 | 已实现独立 API Key、选图、清 EXIF 与上传。相册、删除与编辑打码待实现 |
| 收藏、足迹、内容过滤（data/local、BookmarkAndHistoryRepositoryImpl、domain/filter） | Core/AccountStore、Community/Library，离线快照 | P0 | 独立账号历史、离线读取、过滤回归 | 已实现本地收藏、远端帖子收藏操作和续读。已加入有限离线快照和关键词过滤。远端收藏列表与正则规则待实现 |
| 回复/提及/系统消息、私信图片、弹窗（InboxRepositoryImpl、ui/hub、InAppMessagePopupOverlay） | Community/Inbox、通知事件去重及前台同步 | P0 | 已读/未读、私信回执、图片与弹出规则 | 已实现消息列表、私信收发与已读操作。图片私信、未读同步弹窗待实现 |
| 签到/手气榜、鸡腿/星尘账簿、邀请码与小黑屋（CheckInRepositoryImpl、CommunityToolsRepositoryImpl、ui/hub） | 社区工具、账户级校验 | P0 | 签到状态、分项列表、分页和资产变动确认 | 已实现签到与签到榜。星尘/鸡腿明细、邀请码、小黑屋待实现 |
| 投票、打赏、反应（PollAndStardustRepositoryImpl、ui/topic） | API 签名兼容与防重复提交 | P0 | 投票、收款卡、结算和回归 | 已实现楼层点赞、加鸡腿、反对与帖子中的投票查看/提交/结束。创建投票和星尘打赏待实现 |
| VPS 双向估值、汇率、市场价格中位数与图卡（domain/valuation、data/valuation、ui/valuation） | 移植算法，Decimal、汇率与报告实现 | P1 | 15 币种、闰年、费用、溢价往返与 P25/P75 | 已实现 Decimal 双向估值、15 币种参考值、在线汇率、费率分担和文本分享。市场统计与图卡待实现 |
| 卖家信誉、官方平台、已出脱敏、拼车（domain/trust、data/trust、domain/trade、domain/carpool） | 移植规则，官方 API、资料缓存与私人标签 | P1 | 限速、权限、保密与分摊向量 | 已实现拼车分摊及退款计算。卖家信誉、结帖及帖子联动待实现 |
| VPS 账本、续费、标签与转售（domain/fleet、data/fleet、ui/fleet） | Swift 持久化、通知与估值联动 | P1 | 多币种账本、按周期滚动、转售草稿 | 已实现账本、手动续费顺延、标签、分享及本地提醒。自动滚动、转售联动待实现 |
| RDAP/WHOIS、TLS 检查（DomainRdapClient、JvmTlsCertificateInspector） | IANA 引导、URLSession 与 Security | P1 | 注册商响应、过期/失效、重定向範围 | 已实现 IANA RDAP 查询、TLS 叶证书有效期和系统信任检查。WHOIS 回退和持续巡检待实现 |
| 哪吒 v0/v1、Komari RPC2、实时状态、流量预测与闲置（ProbePanelClient、FleetTrafficAndIdleAnalyzer） | URLSession + 前台刷新、Swift 规则 | P1 | 各协议真实面板、断线、流量边界 | 已实现三种面板前台轮询及部分状态字段，协议样本通过。实际面板、兼容分支与预测待实现或验收 |
| ICMP Ping、TCPing 与物理网卡（data/netbench） | Network.framework 与系统 ICMP 能力，限制需实测 | P1 | 受控主机、超时、链路选择和取消 | 已实现 TCP 建连时延、取消、成功率。ICMP 与物理网卡选择待实现 |
| iperf3 并发、预热与双向 traceroute（Iperf3ClientRunner、TracerouteRunner、ReverseTracerouteCodec） | Swift 套接字和用户授权远端诊断 | P1 | 吞吐和服务端对齐，路径退化说明 | 待实现 |
| IP 鉴定、脱敏报告、历史与购入基线（IpIntelligenceClient、domain/netbench、domain/baseline、ui/netbench） | API 兼容、ImageRenderer 和历史 | P1 | IP 隐私、Before/After 指标及发帖联动 | 待实现 |
| SSH 保险库、探针同步、跳板、PTY、自适应 ANSI、脚本与 NodeQuality 格式（data/ssh、domain/ssh、ui/ssh） | libssh2 或 SwiftNIO。Keychain 与 TOFU | P2 | 指纹变更拒绝、多跳、键盘/尺寸和隐私 | 已实现 Keychain、OpenSSH Ed25519/RSA、多跳路径、指纹确认。终端使用 xterm-256color 的 PTY，内置 VT 模拟器（SGR 16/256/真彩、光标定位、擦除、滚动区、备用屏幕、宽字符、DSR 回复、应用光标键、括号粘贴），按视图大小同步 PTY 尺寸，支持软硬键盘、Ctrl 粘滞、方向键、功能键、粘贴与文本复制。本机 OpenSSH 的 PTY 输出已通过模拟器验证。鼠标上报、选区拖选、字体设置、会话恢复、同步与脚本报告待实现 |
| SFTP 上传下载和探针终端 WebSocket（JschSftpClient、ProbePanelTerminalClient） | 文件导入导出、URLSession.WebSocketTask | P2 | 权限/中断、大文件、安全的 WebSocket 鉴权链 | 已实现列表、新建目录及有限大小上传下载，本机 OpenSSH 测试通过。探针 WebSocket 终端待实现 |
| Seek 邮箱、API Key、标签、批量、隐私阅读与附件（data/mail、ui/mail） | 独立网络，HTML 消毒、本地标签与附件导出 | P2 | 无跨域 Cookie、禁脚本和跟踪资源、读写流 | 已实现独立 API Key、邮箱筛选、搜索分页与纯文本隐私阅读。附件、标签及批量操作待实现 |
| OTP 与账单入库（domain/mail、notifications） | 移植提取，前台/远端选用，系统通知 action | P2 | 中英验证码、过期与去重，默认隐藏通知内容 | 已实现中英文 OTP 提取与限时复制。守望与邮件账单识别入库待实现 |
| VPS 补货、本机及远端、探针部署、失联兜底（data/restock、ui/restock） | VPS 自托管 + BGTask，手动完成站点验证 | P2 | 安装/状态/卸载、路由安全、库存规则和重试 | 已实现前台 HTTPS 关键词检查及缺货转有货本地通知。请求前解析域名并拒绝本机与内网地址，连接完成后再核对实际远端地址。面板规则、后台与云托管待实现 |
| Telegram 发现、14 类订阅、云端 12 类守护（ui/telegram、data/tgcloud） | HTTPS Bot API、自托管守护与有界兜底刷新 | P2 | 测试推送、订阅隔离、幂等部署与回退 | 已实现机器人验证、会话/话题发现和手动测试推送。分类订阅、反代与云托管待实现 |
| 脉搏雷达、关注更新、Bark/Webhook（data/radar、domain/radar、data/alerts） | Swift 匹配规则、去重、合法目标与通知转发 | P2 | 拼写/正则、重复告警、远端断线与隐私 | 待实现 |
| LowEndTalk、聚合/翻译、海外促销（data/overseas、ui/overseas） | 独立 API 会话，保留过滤/词典 | P2 | 服务响应、促销判定、翻译与失联降级 | 待实现 |
| 社区活动、抽奖与 drand 验奖（data/activity、domain/activity、ui/activity） | 移植抽样算法，校验链/轮次与公开输入 | P2 | 固定 drand 向量、候选过滤、结果复算 | 已实现抽奖链接解析、drand 信标与确定性复算。活动聚合、发起抽奖与本地 BLS 验签待实现 |
| 两类小组件、深链与快捷入口（widget、domain/widget、navigation） | WidgetKit、App Intents，脱敏 App Group 快照 | P3 | iPhone/iPad 刷新、多账号与隐私 | 已实现 Widget 快照与 App Intents。长时更新与真机签名待验收 |
| v1/v2 备份、自动恢复日志（data/backup、domain/backup） | CryptoKit + PBKDF2，文件导出、iCloud 受控同步 | P3 | Android 测试向量、错误口令、篡改、事务恢复 | 已实现 iOS 资料加密文件、账号约束、预览与事务写入。可解密 Android v2 加密文件（以 Android 自身加密类生成的向量验证），也可读取 Android 明文 v1/v2 备份，并把收藏、属于当前账号的草稿、资产、补货监控、探针面板（令牌进入钥匙串）和全局关键词过滤合并导入。屏蔽用户、雷达规则、SSH 主机与密钥、SeekMail 本地数据、告警转发、设置等不导入，界面逐项列出。Android 完整备份导出、事务恢复日志与 iCloud 自动同步待实现 |
| 应用锁、系统分享和推送 | LocalAuthentication、ShareLink、UserNotifications/APNs | P3 | 权限/签名、拒绝时降级、锁屏隐私 | 已实现 LocalAuthentication 门禁、文本分享和本地到期提醒。真机生物识别与 APNs 待验收/实现 |
| APK 更新（data/update、ui/update） | iOS 发行渠道更新及发布日志链接 | P3 | 版本判断、商店/TestFlight 链接及离线状态 | 待实现 |
