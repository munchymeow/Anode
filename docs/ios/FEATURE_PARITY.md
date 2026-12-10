# Android → iOS 功能对照

路径相对 `app/src/main/java/com/nodeseek/app/`。映射源来自导航、依赖注入、manifest、源码包及协议资料。分类中「移植算法」表示保留 Kotlin 行为和向量并以 Swift 重写。「系统替代」表示需按 Apple 生命周期或授权重新实现。状态随可运行、可验证的代码更新。

| Android 功能和源路径 | 分类与 iOS 接口 | 优先级 | 验收 | 当前 |
| --- | --- | --- | --- | --- |
| 应用壳、深链、双栏、主题与密度（navigation、ui/adaptive、ui/theme） | 系统替代，App、NavigationStack / NavigationSplitView、系统配色 | P0/P3 | iPhone/iPad 推入、返回和尺寸切换 | 待实现 |
| 手动登录、安全验证、账号安全、登出、切换（ui/components/WebViewSessionSheet、data/network、data/repository/MultiAccountManagerImpl） | WebKit、独立 URLSession、Keychain | P0 | A/B 无 Cookie 串槽，手工通过验证与登出 | 待实现 |
| 频道排序/显隐、置顶、热门/推荐、RSS、离开速览（ui/explore、data/parser、data/local、domain/digest） | 移植规则，Community/Feed、频道偏好 | P0 | HTML/RSS 与置顶去重、按账号持久化与重启恢复 | 待实现 |
| 阅读、倒序、只看楼主、楼层定位、签名/屏蔽（ui/topic、data/parser） | Community/Reader、分页与格式转换 | P0 | 多页、屏蔽、受限内容与续读样本 | 待实现 |
| Markdown/GFM/ANSI/tabs/贴纸、大图与长图二维码（ui/components、ui/share） | Swift 原生渲染、媒体组件、ImageRenderer、CoreImage 及系统分享 | P0/P3 | 代码、表格、图片与节点报告分享 | 待实现 |
| 全站帖子/用户搜索、目录、静态页（ui/boards、data/repository） | Community/Search，URL 参数编码与降级 | P0 | +/中文、分页、站外回退 | 待实现 |
| 用户主页、动态、关注、屏蔽、资料设置（ui/hub/UserProfileScreen、data/repository/UserRepositoryImpl） | Community/Profile 与 SocialRepository | P0 | 用户分页、写接口及非本人权限 | 待实现 |
| 回复、发帖/编辑、分级、草稿、评论置顶（ui/composer、ui/topic、data/local/DraftDao） | Community/Composer、账户草稿与 CSRF | P0 | 真账号发布、编辑、拒绝与重启恢复 | 待实现 |
| 图片上传、相册、删除及 EXIF/马赛克（NodeImageHostRepositoryImpl、domain/image、ui/composer） | PhotosUI、ImageIO、独立 NodeImage 客户端 | P0 | 元数据剥离、相册分页、重定向丢弃凭据 | 待实现 |
| 收藏、足迹、内容过滤（data/local、BookmarkAndHistoryRepositoryImpl、domain/filter） | Core/AccountStore、Community/Library，离线快照 | P0 | 独立账号历史、离线读取、过滤回归 | 待实现 |
| 回复/提及/系统消息、私信图片、弹窗（InboxRepositoryImpl、ui/hub、InAppMessagePopupOverlay） | Community/Inbox、通知事件去重及前台同步 | P0 | 已读/未读、私信回执、图片与弹出规则 | 待实现 |
| 签到/手气榜、鸡腿/星尘账簿、邀请码与小黑屋（CheckInRepositoryImpl、CommunityToolsRepositoryImpl、ui/hub） | 社区工具、账户级校验 | P0 | 签到状态、分项列表、分页和资产变动确认 | 待实现 |
| 投票、打赏、反应（PollAndStardustRepositoryImpl、ui/topic） | API 签名兼容与防重复提交 | P0 | 投票、收款卡、结算和回归 | 待实现 |
| VPS 双向估值、汇率、市场价格中位数与图卡（domain/valuation、data/valuation、ui/valuation） | 移植算法，Decimal、汇率与报告实现 | P1 | 15 币种、闰年、费用、溢价往返与 P25/P75 | 待实现 |
| 卖家信誉、官方平台、已出脱敏、拼车（domain/trust、data/trust、domain/trade、domain/carpool） | 移植规则，官方 API、资料缓存与私人标签 | P1 | 限速、权限、保密与分摊向量 | 待实现 |
| VPS 账本、续费、标签与转售（domain/fleet、data/fleet、ui/fleet） | Swift 持久化、通知与估值联动 | P1 | 多币种账本、按周期滚动、转售草稿 | 待实现 |
| RDAP/WHOIS、TLS 检查（DomainRdapClient、JvmTlsCertificateInspector） | IANA 引导、URLSession 与 Security | P1 | 注册商响应、过期/失效、重定向範围 | 待实现 |
| 哪吒 v0/v1、Komari RPC2、实时状态、流量预测与闲置（ProbePanelClient、FleetTrafficAndIdleAnalyzer） | URLSession + 前台刷新、Swift 规则 | P1 | 各协议真实面板、断线、流量边界 | 待实现 |
| ICMP Ping、TCPing 与物理网卡（data/netbench） | Network.framework 与系统 ICMP 能力，限制需实测 | P1 | 受控主机、超时、链路选择和取消 | 待实现 |
| iperf3 并发、预热与双向 traceroute（Iperf3ClientRunner、TracerouteRunner、ReverseTracerouteCodec） | Swift 套接字和用户授权远端诊断 | P1 | 吞吐和服务端对齐，路径退化说明 | 待实现 |
| IP 鉴定、脱敏报告、历史与购入基线（IpIntelligenceClient、domain/netbench、domain/baseline、ui/netbench） | API 兼容、ImageRenderer 和历史 | P1 | IP 隐私、Before/After 指标及发帖联动 | 待实现 |
| SSH 保险库、探针同步、跳板、PTY、自适应 ANSI、脚本与 NodeQuality 格式（data/ssh、domain/ssh、ui/ssh） | libssh2 或 SwiftNIO；Keychain 与 TOFU | P2 | 指纹变更拒绝、多跳、键盘/尺寸和隐私 | 待实现 |
| SFTP 上传下载和探针终端 WebSocket（JschSftpClient、ProbePanelTerminalClient） | 文件导入导出、URLSession.WebSocketTask | P2 | 权限/中断、大文件、安全的 WebSocket 鉴权链 | 待实现 |
| Seek 邮箱、API Key、标签、批量、隐私阅读与附件（data/mail、ui/mail） | 独立网络，HTML 消毒、本地标签与附件导出 | P2 | 无跨域 Cookie、禁脚本和跟踪资源、读写流 | 待实现 |
| OTP 与账单入库（domain/mail、notifications） | 移植提取，前台/远端选用，系统通知 action | P2 | 中英验证码、过期与去重，默认隐藏通知内容 | 待实现 |
| VPS 补货、本机及远端、探针部署、失联兜底（data/restock、ui/restock） | VPS 自托管 + BGTask，手动完成站点验证 | P2 | 安装/状态/卸载、路由安全、库存规则和重试 | 待实现 |
| Telegram 发现、14 类订阅、云端 12 类守护（ui/telegram、data/tgcloud） | HTTPS Bot API、自托管守护与有界兜底刷新 | P2 | 测试推送、订阅隔离、幂等部署与回退 | 待实现 |
| 脉搏雷达、关注更新、Bark/Webhook（data/radar、domain/radar、data/alerts） | Swift 匹配规则、去重、合法目标与通知转发 | P2 | 拼写/正则、重复告警、远端断线与隐私 | 待实现 |
| LowEndTalk、聚合/翻译、海外促销（data/overseas、ui/overseas） | 独立 API 会话，保留过滤/词典 | P2 | 服务响应、促销判定、翻译与失联降级 | 待实现 |
| 社区活动、抽奖与 drand 验奖（data/activity、domain/activity、ui/activity） | 移植抽样算法，校验链/轮次与公开输入 | P2 | 固定 drand 向量、候选过滤、结果复算 | 待实现 |
| 两类小组件、深链与快捷入口（widget、domain/widget、navigation） | WidgetKit、App Intents，脱敏 App Group 快照 | P3 | iPhone/iPad 刷新、多账号与隐私 | 待实现 |
| v1/v2 备份、自动恢复日志（data/backup、domain/backup） | CryptoKit + PBKDF2，文件导出、iCloud 受控同步 | P3 | Android 测试向量、错误口令、篡改、事务恢复 | 待实现 |
| 应用锁、系统分享和推送 | LocalAuthentication、ShareLink、UserNotifications/APNs | P3 | 权限/签名、拒绝时降级、锁屏隐私 | 待实现 |
| APK 更新（data/update、ui/update） | iOS 发行渠道更新及发布日志链接 | P3 | 版本判断、商店/TestFlight 链接及离线状态 | 待实现 |
