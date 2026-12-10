# 开发、编译与运行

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

## 可选本地 SSH 验收

`SSHIntegrationTests` 默认跳过。可启动绑定到 loopback 的 OpenSSH 测试服务，生成一次性测试密钥，通过测试进程的 `ANODE_TEST_SSH_USER`、`ANODE_TEST_SSH_KEY`、`ANODE_TEST_SSH_PORT`、`ANODE_TEST_SSH_DIRECTORY` 运行。测试目录必须可写。不要使用生产主机凭据。
