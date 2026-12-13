# Anode · iOS / iPadOS

[← 项目首页](../../README.md) · [全部文档](../README.md) · [构建与测试](BUILD.md)

使用 SwiftUI 重写的 NodeSeek 原生客户端，最低支持 iOS / iPadOS 17。当前聚焦社区阅读、搜索、账号与编辑器；Android 的主机工具和监控功能不属于当前移植范围。

**Swift 6 · SwiftUI · Observation · Swift Concurrency · SwiftSoup 2.14.8**

## 当前体验

| 路径 | 已有能力 |
| --- | --- |
| 浏览与搜索 | 首页 / 搜索 / 发帖 / 我的原生导航；首页顶部只显示分类，按新评论排序；分页、帖子与用户搜索；iPad 自适应导航 |
| 阅读 | 楼层、分页、只看楼主、倒序、跳页与阅读足迹；本地收藏与离线快照 |
| 内容渲染 | Markdown、嵌套列表、引用、表格、ANSI、NodeSeek tabs；图片加载与原生缩放 / 多图预览 |
| 编辑与交流 | 发帖 / 回复 / 编辑界面、自动保存草稿、消息、私信、签到、NodeImage 接口；真实写入待验收 |
| 账号与本地数据 | WebKit 手动登录、Keychain、多账号隔离、内容过滤、应用锁、部分 Android 备份导入与 iOS 加密导出 |
| 系统能力 | 浅色 / 深色、Dynamic Type、Reduce Motion；每日脉搏 Widget，真机 App Group 共享待验收 |

详细范围见 [范围决策](SCOPE_DECISION.md)，逐项状态见 [功能对照](FEATURE_PARITY.md)。

## 最近完成 · 2026-12-11

**首页与发帖入口**：移除首页顶部的 Anode 标题、排序菜单与发帖按钮，只保留分类条。底部“搜索”后新增“发帖”，打开原编辑器，关闭后保留原页面、分类与搜索词；游客进入登录页。“管理频道”移至“我的”，新帖提示位于列表右下方。

**图片与测评报告**：统一图片加载链路、内存 / 磁盘缓存、条件请求、取消与下采样。支持 JPEG、PNG、WebP、GIF 及受限 SVG；NQ / TQ 是报告来源，实际文件按格式解码。

**原生 tabs**：支持 `:::: tabs` / `::: tab-item`，涵盖紧凑、嵌套与异常围栏降级。辅助大字号使用纵向标签；相册遍历所有标签中的图片。真实七标签报告已在模拟器与真机本地草稿预览中切到“单线程测速”，打开 7 / 7 图片并返回。

**排版、刷新与动效**：320pt / 768pt 布局验证，代码和表格独立横向滚动；首页保留已有行、分页和阅读位置，60 秒缓存过期后后台重验证，10 秒内抑制重复尝试。局部动画统一节奏并响应 Reduce Motion。

<table>
  <tr>
    <td width="33%" align="center"><strong>分类与底部导航</strong></td>
    <td width="33%" align="center"><strong>NQ 报告预览</strong></td>
    <td width="33%" align="center"><strong>TQ 报告预览</strong></td>
  </tr>
  <tr>
    <td valign="top"><img src="screenshots/completion-2026-12-11/home-categories-navigation.jpg" width="100%" alt="首页顶部只显示分类，底部搜索后提供发帖入口" /></td>
    <td valign="top"><img src="screenshots/completion-2026-12-11/live-gallery-nq.jpg" width="100%" alt="真实 NQ SVG 报告图片预览" /></td>
    <td valign="top"><img src="screenshots/completion-2026-12-11/live-gallery-tq.jpg" width="100%" alt="真实 TQ SVG 报告图片预览" /></td>
  </tr>
</table>

三张均来自本轮 iPhone 17 Pro / iOS 26.2 模拟器最终结果包并已人工检查：首页展示旧内容保位后的状态，后两张为真实 NQ/TQ SVG 只读解码后的相册。真实发布、回复和上传未执行；完整结果与真机历史见 [测试报告](TEST_REPORT.md)，渲染实现见 [专项审计](RENDERING_REFRESH_ANIMATION_AUDIT.md)。

## 验证状态

截至 2026-12-11，最近一轮应用代码验证记录如下：

| 检查 | 结果 |
| --- | --- |
| iPhone 17 Pro 模拟器 / iOS 26.2，全量 | **100 项：86 通过、14 条件跳过、0 失败** |
| iPad A16 模拟器 / iOS 26.2，全量 | **100 项：86 通过、14 条件跳过、0 失败** |
| iPhone 模拟器，深色 / 辅助大字号 / Reduce Motion | **2 通过、0 失败、0 跳过**；导航与阅读保位 |
| 首页滚动/减速性能探针 | **5 次采样**；平均 2.573 秒，RSD 0.305% |
| 模拟器真实报告源码的本地预览 UI | **1 通过**；切换标签、打开图片与返回 |
| iPhone 17 Pro 真机 / iOS 27.3，图片与布局组件 | **7 通过**；真实图片、缩放、Markdown 与 tabs 布局 |
| 同一真机，最新导航与只读 UI | **12 项：11 通过、1 条件跳过、0 失败**；发帖入口、搜索、置顶、首页保位与过期重验证 |
| 同一真机，临时草稿预览 | **1 通过、0 失败、0 跳过**；第七标签与 7 / 7 相册 |
| 静态分析 / 构建诊断 | 本轮分析通过；iPhone / iPad 模拟器及真机构建均为 0 错误、0 警告、0 分析警告 |

上述是真实工作区的分批结果，图片组件与临时草稿为此前专项，未合称全量真机回归。最新版本已安装到实机并正常启动；账号库已恢复，登录与设置保留。最新测试及条件跳过说明见 [导航验证](TEST_REPORT.md#2026-12-11-首页导航与发帖入口调整)，早先中断保留在 [真机补验](TEST_REPORT.md#2026-12-11-真机补验)。真实站点写入（发帖、回复、编辑、互动、签到、私信发送、上传）与 Widget App Group 共享仍待验收，详见 [平台限制](IOS_LIMITATIONS.md)。

## 开始开发

主工程是 [`ios/Anode.xcodeproj`](../../ios/Anode.xcodeproj/)，生成定义为 [`ios/project.yml`](../../ios/project.yml)。从仓库根目录运行：

```sh
open ios/Anode.xcodeproj
xcodebuild -project ios/Anode.xcodeproj -scheme Anode -showdestinations
```

选择已安装的 iPhone / iPad 模拟器即可编译、运行与测试。真机需要配置主 App 与 Widget 的签名和 App Group。完整命令、CI 和探针开关见 [构建指南](BUILD.md)。

## 开发导航

| 文档 | 说明 |
| --- | --- |
| [范围决策](SCOPE_DECISION.md) · [功能对照](FEATURE_PARITY.md) | 确定要继续维护的功能和现有覆盖 |
| [架构](ARCHITECTURE.md) · [协议映射](API_MAPPING.md) | 了解状态、会话、渲染与 API 入口 |
| [设计系统](DESIGN_SYSTEM.md) · [专项审计](RENDERING_REFRESH_ANIMATION_AUDIT.md) | 沿用组件规范和已确认的渲染 / 刷新行为 |
| [续开发记录](CONTINUATION_PLAN.md) · [测试记录](TEST_REPORT.md) | 查看交接状态、验证证据与下一步 |
| [平台限制](IOS_LIMITATIONS.md) | 真实写入、签名和格式支持的待验收项 |

[原始完整移植计划](PORTING_PLAN.md) 作为历史资料保留。`ios/Archived/` 不参与当前构建；后续范围以范围决策为准。
