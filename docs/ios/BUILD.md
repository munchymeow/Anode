# iOS 开发、构建与测试

[← iOS 概览](README.md) · [测试记录](TEST_REPORT.md) · [平台限制](IOS_LIMITATIONS.md)

以下命令从仓库根目录执行。主工程为 **`ios/Anode.xcodeproj`**，scheme 为 **`Anode`**。

## 环境与工程

| 项目 | 配置 |
| --- | --- |
| 最低部署目标 | iOS / iPadOS 17 |
| 语言 | Swift 6 |
| 依赖 | Swift Package Manager；SwiftSoup **2.14.8** |
| 配置源 | [`ios/project.yml`](../../ios/project.yml)，仓库同时包含生成后的 Xcode 工程 |
| 最近记录的本机验证环境 | Xcode 27.2，iOS 26.2 模拟器；具体批次见测试记录 |
| App / Widget | `org.munchymeow.anode.ios` / `org.munchymeow.anode.ios.widgets` |
| App Group | `group.org.munchymeow.anode.ios` |

首次解析 Swift Package 需要可访问 GitHub。打开工程后选择 `Anode` scheme 和已安装的 iPhone / iPad 模拟器：

```sh
open ios/Anode.xcodeproj
xcodebuild -project ios/Anode.xcodeproj -scheme Anode -showdestinations
```

若需要调整 target 或源文件配置，可用 XcodeGen 2.49.0 从定义重新生成：

```sh
xcodegen --spec ios/project.yml
```

`ios/Archived/` 不在当前 target 的 sources 中。工作区中的 `Anode 2.xcodeproj`、`Anode 3.xcodeproj` 不作为构建入口。

## 模拟器构建与测试

不指定具体设备的 Debug 构建：

```sh
xcodebuild -project ios/Anode.xcodeproj -scheme Anode \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath ios/DerivedData CODE_SIGNING_ALLOWED=NO build
```

在已安装的模拟器上运行完整测试。下例使用 iPhone 17 Pro，可替换设备名，或将 destination 改为 `id=<模拟器 UDID>`：

```sh
xcodebuild -project ios/Anode.xcodeproj -scheme Anode \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath ios/DerivedData -parallel-testing-enabled NO test
```

完整测试保留默认模拟器签名；不要沿用上面仅用于构建的 `CODE_SIGNING_ALLOWED=NO`，否则钥匙串隔离与 Cookie 持久化测试可能出现 `-34018`。本轮导航回归已在正常签名下通过。

同一命令可将 `test` 换成 `analyze` 运行静态分析。Debug App 位于 `ios/DerivedData/Build/Products/Debug-iphonesimulator/Anode.app`，可安装到当前已启动的模拟器：

```sh
xcrun simctl install booted ios/DerivedData/Build/Products/Debug-iphonesimulator/Anode.app
xcrun simctl launch booted org.munchymeow.anode.ios
```

## 测试隔离与可选探针

基础 UI 测试使用应用启动参数 `--isolated-ui-state`，同时隔离 Workspace 文件和 UserDefaults，避免覆盖正常使用的本地状态。部分首页 UI 测试默认会读取真实公开 RSS，完整测试并非完全离线。

需要显式输入或环境的测试按条件跳过。传给测试进程时，`xcodebuild` 使用 `TEST_RUNNER_` 前缀：

| 测试进程变量 | 命令行变量 | 用途与前提 |
| --- | --- | --- |
| `ANODE_LIVE_PROBE=1` | `TEST_RUNNER_ANODE_LIVE_PROBE=1` | 启用真实站点 / WebKit / 公开图片探针，需要网络 |
| `ANODE_TABS_SOURCE` | `TEST_RUNNER_ANODE_TABS_SOURCE` | Base64 编码的已捕获真实报告源码；对应测试校验 4 + 7 标签结构并下载图片 |
| `ANODE_MARKDOWN_DRAFT_PROBE=1` | `TEST_RUNNER_ANODE_MARKDOWN_DRAFT_PROBE=1` | 预先准备可丢弃的七标签本地草稿，验证切到“单线程测速”与相册 7 / 7；沿用该模拟器已有本地状态 |
| `ANODE_STALE_PROBE=1` | `TEST_RUNNER_ANODE_STALE_PROBE=1` | 首页往返 UI 中等待超过 60 秒，检查过期重验证与阅读位置 |
| `ANODE_PERFORMANCE_PROBE=1` | `TEST_RUNNER_ANODE_PERFORMANCE_PROBE=1` | 使用 `XCTOSSignpostMetric.scrollingAndDecelerationMetric` 对真实首页滚动与减速执行 5 次性能采样 |

真实站点探针示例：

```sh
TEST_RUNNER_ANODE_LIVE_PROBE=1 xcodebuild \
  -project ios/Anode.xcodeproj -scheme Anode \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath ios/DerivedData -parallel-testing-enabled NO \
  -only-testing:AnodeUITests/LiveProbeUITests test
```

真实账号只读测试还需要已登录会话和对应测试前提，以测试中的跳过条件为准。以上探针不负责发布帖子或验收其他真实写入；写入功能的状态见 [待验收项](IOS_LIMITATIONS.md)。

## 真机签名

为主 App 与 Widget 选择 Apple Developer Team，并使两个 bundle ID、描述文件与 `group.org.munchymeow.anode.ios` 一致。如使用自己的 bundle ID，应同步修改工程、entitlements 与 `Shared/WidgetSnapshot.swift` 中的 App Group。

此前真机只读验收沿用临时命令行签名覆盖，不代表 Widget 共享能力已通过；发布与 Widget 验收需要匹配 App Group 的描述文件。

## CI 与结果

[`iOS` workflow](../../.github/workflows/ios.yml) 在 iPhone / iPad 模拟器矩阵中执行分析、构建和 XCTest，上传 `.xcresult` 与 iPhone 模拟器 Debug ZIP。ZIP 用于模拟器，不是真机安装包。

当前触发范围为 `main` / `feature/ios-port` 上的 `ios/**` 或 workflow 变更、相应 PR，以及手动 `workflow_dispatch`。只修改 README / `docs/` 不会自动触发此 workflow。CI 的某次成功不能代替当前工作区验证。

可为测试命令增加 `-resultBundlePath <新的结果路径>.xcresult` 保存独立结果，再读取摘要：

```sh
xcrun xcresulttool get test-results summary --path '/path/to/Anode.xcresult'
```

历史批次、条件跳过项与截图见 [测试记录](TEST_REPORT.md)。Android 构建与回归命令见 [Android 开发说明](../android/README.md#本地构建与开发)。
