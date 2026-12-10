# iOS 移植验证记录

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
