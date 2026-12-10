# 开发、编译与运行

> **范围已缩小。** iOS 版现在只保留社区阅读与账号核心，见 [范围决策](SCOPE_DECISION.md)。本文中涉及 SSH、探针、补货、邮箱、资产与测机工具、小组件服务器状态的内容属于已放弃的规划，对应源码在 `ios/Archived/`。

## Xcode

最低部署目标 iOS/iPadOS 17。工程使用 Swift 6、Swift Package Manager，Xcode 自行解析依赖。仓库包含 XcodeGen 源定义及生成后的项目。修改目标或文件列表后，可用 XcodeGen 2.49.0 运行 `xcodegen --spec ios/project.yml`。

打开 `ios/Anode.xcodeproj`，选择 `Anode` scheme 和任一已安装的 iPhone 或 iPad 模拟器，运行或执行测试。首次解析依赖需要可访问 GitHub。

```sh
xcodebuild -project ios/Anode.xcodeproj -scheme Anode -showdestinations
xcodebuild -project ios/Anode.xcodeproj -scheme Anode \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -derivedDataPath ios/DerivedData -parallel-testing-enabled NO test
```

Debug app 位于 `ios/DerivedData/Build/Products/Debug-iphonesimulator/Anode.app`。可用 `xcrun simctl install booted <Anode.app>` 安装，bundle ID 为 `org.munchymeow.anode.ios`。构建脚本不要求私有 Token。用户可在已登录状态下配置所需服务。真机需为主 App 与 Widget 选择 Apple Developer Team，并配置 `group.org.munchymeow.anode.ios`。

## CI 与 Android 回归

GitHub Actions `iOS` workflow 对 iPhone 与 iPad 模拟器执行静态分析、构建和 XCTest，上传结果文件与模拟器 Debug ZIP。调试时可用 `xcrun xcresulttool get test-results summary --path <path>` 查看。
Android 原工程通过 `ANDROID_HOME="$HOME/Library/Android/sdk" ./gradlew :app:assembleDebug :app:testDebugUnitTest` 编译和测试，需要 Android SDK Platform 37.1。

## 可选的真实站点探针

`LiveProbeUITests` 和 `WebKitProbeTests` 会访问真实的 NodeSeek 站点，默认跳过。设置 `ANODE_LIVE_PROBE=1`（传给测试进程时用 `TEST_RUNNER_ANODE_LIVE_PROBE=1`）后运行，用来查看登录页是否加载、游客打开帖子的表现，并在测试结果里保存截图。

