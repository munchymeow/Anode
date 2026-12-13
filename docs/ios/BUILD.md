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

基础 UI 测试使用应用启动参数 `--isolated-ui-state`，同时隔离 Workspace 文件和 UserDefaults，避免覆盖正常使用的本地状态。首页保位与滚动性能测试还使用 Debug-only 的 `--ui-fixture-feed`：应用在隔离 Workspace 中注入 24 条固定帖子，并跳过首页自动网络重验证。这样测试仍覆盖列表布局、详情导航、Tab 切换、前后台恢复和滚动位置，但不再受公开 RSS 波动影响。真实站点探针仍通过 `ANODE_LIVE_PROBE=1` 单独启用。

夹具启动参数仅存在于 `#if DEBUG`。Release 构建不会读取或创建这些测试数据。没有 `--ui-fixture-feed` 的 Debug 启动仍按正常缓存与公开 RSS 流程工作。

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

[`iOS` workflow](../../.github/workflows/ios.yml) 在 iPhone / iPad 模拟器矩阵中执行静态分析、构建和 XCTest，并上传测试结果与 iPhone 模拟器 Debug ZIP。ZIP 只用于模拟器，不是真机安装包。

当前触发范围为 `main` / `feature/ios-port` 上的 `ios/**` 或 workflow 变更、相应 PR，以及手动 `workflow_dispatch`。只修改 README / `docs/` 不会自动触发此 workflow。CI 的某次成功不能代替当前工作区验证。

### 测试阶段与超时

矩阵中的 iPhone 与 iPad 任务使用相同阶段。两个任务互不取消，任一设备失败时另一设备仍会执行完毕。

| 阶段 | 测试范围 | 单步超时 | 产物 |
| --- | --- | ---: | --- |
| Analyze and build | `xcodebuild analyze build` | 受任务总超时约束 | 构建日志 |
| Run unit tests | 仅 `AnodeTests` | 10 分钟 | `anode-<family>-unit-xcresult` |
| Run UI tests | 仅 `AnodeUITests` | 25 分钟 | `anode-<family>-ui-xcresult` |
| Package iPhone simulator build | 仅 iPhone | — | `anode-ios-simulator-debug` |

`simulator` 任务总超时为 50 分钟。单元测试和 UI 测试必须分开执行，原因如下：

- 2026-12-13 的提交 `b8294ee` 曾把两套测试合并到一个 12 分钟步骤，iPhone 与 iPad 都在 UI 测试未完成时被外部终止。单元测试本身已通过，但任务仍因步骤超时失败。
- 拆分后，即使 UI 测试失败，也能保留已经完成的单元测试结果和对应 `.xcresult`。
- `-only-testing:AnodeTests` 与 `-only-testing:AnodeUITests` 仍执行 scheme 中的全部有效测试，不降低覆盖率；条件跳过项仍由测试内的环境开关控制。

本地复现可依次运行：

```sh
SIM_ID='<模拟器 UDID>'

xcodebuild -project ios/Anode.xcodeproj -scheme Anode \
  -destination "id=$SIM_ID" -derivedDataPath ios/DerivedData \
  -parallel-testing-enabled NO -only-testing:AnodeTests \
  -resultBundlePath /tmp/Anode-Unit.xcresult test

xcodebuild -project ios/Anode.xcodeproj -scheme Anode \
  -destination "id=$SIM_ID" -derivedDataPath ios/DerivedData \
  -parallel-testing-enabled NO -only-testing:AnodeUITests \
  -resultBundlePath /tmp/Anode-UI.xcresult test
```

可为任意测试命令增加 `-resultBundlePath <新的结果路径>.xcresult` 保存独立结果，再读取摘要：

```sh
xcrun xcresulttool get test-results summary --path '/path/to/Anode.xcresult'
```

需要查看失败用例、设备信息和附件时，可继续导出测试列表：

```sh
xcrun xcresulttool get test-results tests --path '/path/to/Anode.xcresult'
```

被超时强制终止或上传时尚未完成的 `.xcresult` 可能缺少根目录 `Info.plist`，此时 `xcresulttool` 无法打开结果包。该类结果只能用于保留日志和附件，不能作为成功或失败断言完成统计。

### 从命令行查看流水线

推送 `feature/ios-port` 后，可以查询该分支最近的运行：

```sh
gh run list --repo munchymeow/Anode --branch feature/ios-port --limit 5
```

等待指定运行完成，并让命令在失败时返回非零状态：

```sh
RUN_ID='<GitHub Actions run id>'
gh run watch "$RUN_ID" --repo munchymeow/Anode --exit-status
gh run view "$RUN_ID" --repo munchymeow/Anode --web
```

下载该次运行的测试产物：

```sh
mkdir -p /tmp/anode-ci-artifacts
gh run download "$RUN_ID" --repo munchymeow/Anode \
  --dir /tmp/anode-ci-artifacts
```

如果 GitHub 托管环境与本地 Xcode 的小版本不同，应同时记录两端版本。布局、转场和滚动容器的 UIKit 行为可能在 Xcode / iOS 小版本之间变化；本地通过只能证明当前本机环境，最终仍需以矩阵流水线为准。

历史批次、条件跳过项与截图见 [测试记录](TEST_REPORT.md)。Android 构建与回归命令见 [Android 开发说明](../android/README.md#本地构建与开发)。
