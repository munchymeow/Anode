# iOS 移植验证记录

环境为 Xcode 27.2（27B52）、Swift 6.4.2、iOS 26.2 Simulator。基线为上游 `fbb329c`。当前为增量移植，功能级发布状态见 [功能矩阵](FEATURE_PARITY.md)。

| 检查 | 结果 |
| --- | --- |
| Android 原项目 Debug 编译与回归套件 | `assembleDebug` 与 `testDebugUnitTest` 均成功，最后一次强制重跑（`--rerun --no-build-cache`，4 分 47 秒）为 1662 个测试，2 个跳过，0 个失败。与基线 `fbb329c` 对比，Android 源码、Gradle 脚本无差异。 |
| iOS Debug 与 Widget 扩展 | Xcode 构建和 XCTest 构建通过，可安装到 Simulator。 |
| iPhone 17 Pro 本地运行 | 最新本地 Debug 运行了 58 个测试，0 个失败，0 个跳过。含 1 项访客导航 UI 测试，以及 2 项受控 OpenSSH 集成测试（SFTP 与 PTY 终端渲染）。 |
| iPad（A16）本地运行 | 在新建的 iPad QA 设备完成运行与原生标签导航测试。58 项中 56 个通过，2 个本机 SSH 专用测试按配置跳过，0 个失败。 |
| GitHub 托管模拟器（iPhone 与 iPad Air M4） | 最新提交 `9ae7ff9` 的 CI 两个任务均成功。托管环境没有 OpenSSH 夹具，2 项 SSH 测试按配置跳过。 |
| OpenSSH 受控集成 | 实际连接 loopback OpenSSH。验证第一次拒绝未知公钥、匹配指纹后认证成功、远端命令、SFTP 写读和拒绝变更指纹。 |
| 网络与持久化 | HTML Base64、RSS、分页、403 验证页处理、查询编码、Cookie 作用域、账户隔离、Keychain、DiskStore。 |
| 加密备份 | AES-256-GCM 往返、不同盐/随机数、错误口令及篡改拒绝。真实 iCloud Drive 手工往返待验收。 |
| Android 备份互通 | 向量由 Android 工程内的 `BackupCryptoV2` 与 `NodePulseFullBackupBundle` 序列化器生成（临时测试，已移除，Android 源码无改动），口令含中文。iOS 解密结果与明文逐字节一致，错误口令被拒绝。导入覆盖收藏、过滤词、资产、补货、探针，重复导入保持幂等，已有记录优先。明文 v1 备份、草稿按账号过滤也有测试。草稿键迁移、清空与覆盖逻辑有单元测试，编辑器界面的恢复行为尚无自动化 UI 测试。 |
| 终端模拟器 | 17 项单元测试覆盖 CRLF、回车覆盖、退格擦除、16/256/真彩 SGR、擦除、光标定位、自动换行、回滚、滚动区、备用屏幕、UTF-8 跨块与宽字符、组合字符、DSR/DA 回复、应用光标键、括号粘贴、标题、插入删除、缩放、按键编码和 Ctrl 映射。另有对本机 OpenSSH 的 PTY 集成测试，真实 shell 输出经模拟器后断言行文本与红色样式。渲染测试把颜色、粗体、反显、下划线、真彩背景、中文、制表符线条和光标渲染为图片并作为测试附件保存，人工查看确认。 |
| Markdown 渲染 | 11 项测试覆盖标题、围栏代码（含嵌套围栏与未闭合）、引用、嵌套/任务/有序列表、表格对齐与转义竖线、列数不符的伪表格、分隔线、图片、制表符缩进、CRLF、5000 层嵌套引用与 50 万字符输入。快照测试把含表格、列表、引用和 ANSI 代码块的帖子渲染为图片附件并人工查看。 |
| 网络安全审计 | 并发 24 个请求各自轮换 Cookie，最终内存与钥匙串都保留全部 Cookie（actor 内读改写，审计未发现竞态，仅补回归测试）。地址分类表覆盖 IPv4 保留段、IPv6、映射、NAT64、6to4。`localhost` 被拒绝。账号删除后凭据、探针令牌、库文件均清除，单项失败不会中断其余清理。 |
| 资产与高级服务 | 估值闰年/分角舍入、探针三种协议样本、SSH 跳板路径与环检测、邮件纯文本与验证码、补货关键词与验证页检测、drand 的 JavaScript 参考向量。 |

CI 对 iPhone 与 iPad 各自执行构建和测试。既有 iPad 设备启动曾触发 CoreSimulator launchd 超时，随后新建 iPad（A16）模拟器完成验证。首轮全局编译旗标与 SwiftSoup 旗标冲突，已修复。后续 iPad 的系统浮动标签栏在 XCTest 中暴露为不同元素类型，新版将应用路由与标签选中状态独立保存，测试使用可见标签的中心坐标并确认进入目标页。添加 iPad 四方向配置后重新构建、打包并通过 iPad 界面回归。最新导航修改也在本机 iPhone 和 iPad 复验。

NodeSeek 主站及 RSS 从本机直接访问返回 HTTP 403。GitHub iPad runner 的界面录制显示公开 RSS 已加载。本地协议测试不替代真实账号验收。测试过程使用一次性本机 SSH 密钥，未提交到仓库。实际探针、Seek 邮箱、Telegram Bot、NodeImage 及 Apple 真机签名仍需各服务测试环境。

本机 `xcodebuild analyze` 通过。模拟器 Debug ZIP 经过 ZIP 完整性校验，App 经过包含 Widget 的递归签名验证。[原生导航修复的 CI](https://github.com/munchymeow/Anode/actions/runs/48468468211) 与本地测试分别记录。交付 ZIP 使用独立 Debug 构建，Widget 已嵌入，XCTest 宿主插件未进入安装包。
