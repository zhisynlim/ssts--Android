# 随心听书 · SuixinTingshu（iOS）

> Fork 自 [whykang/ssts--Android](https://github.com/whykang/ssts--Android)（随身听书），用苹果原生语言 **SwiftUI** 从零重写的 iOS 听书客户端，界面采用 **液态玻璃（Liquid Glass）** 风格，设计语言参考 [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)。

应用本身只是一个**播放器**，不内置任何有声内容：书籍与音频全部来自你自行安装的**听书源插件**。插件协议与上游 ssts（Android）保持一致（JavaScript 插件：`registerSource` + `host` 同步 API + DOM 选择器），因此可以直接复用上游的插件包。

![App Icon](ios/FreeListening/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png)

## ✨ 特性

- **原生 SwiftUI，零第三方依赖**：单 app target，最低 iOS 16；iOS 26+ 自动使用系统 `glassEffect` / `GlassEffectContainer`，低版本回退到 `.ultraThinMaterial` + 高光描边的仿液态玻璃效果，并尊重「减弱透明度」辅助功能。
- **液态玻璃界面**：悬浮玻璃胶囊底部标签栏（书架 / 发现 / 搜索 / 插件 / 我的）、浮在底栏之上的玻璃迷你播放条、毛玻璃卡片、玻璃圆形按钮；播放页以封面取色作模糊渐变背景。
- **书架**：继续收听横向卡片（带进度条与收听时间）、书架网格、长按移出书架；每本书独立的断点续播、倍速、音量、播放模式、跳过片头片尾设置。
- **发现**：按听书源 → 分类菜单 → 分类 Tab 浏览书单，三列封面网格，滚动到底自动加载下一页。
- **搜索**：一次并发搜索全部已启用且支持搜索的听书源，按源分组展示结果、可筛选单源并翻页，一键加书架。
- **插件管理**：一键安装内置示例（ShunSources，38 个听书源）、从网址安装 ZIP 插件包、从「文件」App 选择 ZIP 安装、插件与单源开关、运行日志。
- **播放器**：AVPlayer 流式播放；后台播放（`UIBackgroundModes: audio`）与锁屏 / 控制中心（MPNowPlayingInfoCenter + MPRemoteCommandCenter）；自定义拖拽进度条；倍速 0.5x–3.0x；定时关闭（15/30/45/60/90 分钟、播完本集、再播 N 集，到点前 3 秒渐弱音量）；书签（带位置跳转）；跳过片头片尾；顺序 / 列表循环 / 单曲循环 / 随机播放；播完自动续播下一集。
- **插件兼容层**：内置 `bridge.js`（HTML 解析 / 选择器 / 正则 / JSON 工具 / 资源解析）、`JSContext` 注入全部 `__n*` 原生钩子（同步网络请求、GBK 解码、AES-ECB、MD5/SHA256、Cookie、User-Agent、缓存、偏好存储），以及隐藏 `WKWebView` 实现的 `host.render` / `host.sniff` 网页渲染与媒体嗅探。

## 📥 下载未签名 IPA

每次推送到 `main` 都会由 GitHub Actions（`macos-26` + Xcode 26 + XcodeGen）自动编译并发布：

- 滚动预发布：[`ipa-latest`](../../releases/tag/ipa-latest) —— 始终是最新一次构建的 `SuixinTingshu-unsigned.ipa` 与 `ipa.sha256`。
- 打 `v*` 标签（如 `v1.0.0`）会创建对应的正式 Release 并附上同一份 IPA。
- 也可以在 Actions 页面的 **Build Unsigned IPA** 工作流运行记录里下载 artifact `SuixinTingshu-unsigned-ipa`。

> **未签名说明**：该 IPA 没有经过任何 Apple 证书签名，无法直接安装。请使用自己的证书 / Apple ID 重签后再安装，例如 [Sideloadly](https://sideloadly.io)、AltStore、TrollStore（视系统版本）、爱思助手等。App 已申请后台音频权限，Bundle ID 为 `com.freelist.tingshu`，显示名称为「随心听书」。

## 🧩 听书源插件

应用首次启动时没有任何听书源，请到「插件」页：

1. 点 **安装内置示例**：一键装入仓库自带的 `ShunSources`（38 个示例源，来源 `plugins/ShunSources`）。
2. 或点 **从网址安装**：粘贴插件 ZIP 直链（推荐直链已内置在插件页与导入弹窗中）。
3. 或点 **从文件安装**：从「文件」App 选择 ZIP 插件包。
4. 安装后可按插件 / 按单个源开关；遇到问题可在 **运行日志** 里查看 JS 日志与错误。

插件包的目录结构为一个 ZIP，内含 `manifest.json`（`name` / `version` / `author` / `description` / `scripts`）与一个或多个 JS 脚本，脚本里通过 `registerSource({...})` 注册书源，方法里可调用 `this.host.*`（`http`、`render`、`sniff`、`prefs`、`cache`、`crypto`、`utils` 等，详见上游插件文档 `docs/`）。

## 🛠 从源码构建

环境要求：macOS + Xcode 26（iOS 26 SDK，用于 `glassEffect` 分支；更低版本 Xcode 可使用 `#if compiler(>=6.2)` 回退分支）+ [XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```bash
brew install xcodegen
cd ios
xcodegen generate
open SuixinTingshu.xcodeproj   # 在 Xcode 里选自己的 Team 运行到真机
```

命令行编译未签名版本（与 CI 一致）：

```bash
cd ios
xcodegen generate
xcodebuild -project SuixinTingshu.xcodeproj -scheme SuixinTingshu \
  -configuration Release -sdk iphoneos -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" build
```

CI 工作流见 [`.github/workflows/ios-unsigned-ipa.yml`](.github/workflows/ios-unsigned-ipa.yml)：自动生成工程 → 编译 → 打包 `Payload/*.app` 为 `out/SuixinTingshu-unsigned.ipa` → 上传 artifact → 发布到 Release。

### 目录结构

```
ios/
├── project.yml                     # XcodeGen 工程描述
└── FreeListening/
    ├── FreeListeningApp.swift      # @main 入口 + RootView + 底部玻璃标签栏 + 迷你播放条
    ├── Info.plist
    ├── Models/Models.swift         # Book / Episode / 进度 / 书签 / 播放设置 / 分类与详情
    ├── Store/LibraryStore.swift    # 书架、进度、书签、单书设置、章节缓存（library.json）
    ├── Store/SettingsStore.swift   # 外观、强调色、UA、默认倍速、快进快退等
    ├── Player/PlayerController.swift # AVPlayer 播放核心、队列、定时关闭、锁屏控制
    ├── Plugin/
    │   ├── PluginManager.swift     # 插件安装 / 启停 / 运行时管理与调用
    │   ├── JSBridge.swift          # JSContext + 全部 __n* 原生钩子
    │   ├── WebRenderer.swift       # 隐藏 WKWebView：render / sniff / webViewUA
    │   ├── ZipReader.swift         # 轻量 ZIP 读取（store / deflate）
    │   └── PluginModels.swift
    ├── Views/
    │   ├── Theme.swift             # 背景、液态玻璃组件、FlowLayout、时间格式
    │   ├── Components.swift        # 封面、进度条、章节行、Toast 等
    │   ├── ShelfView.swift         # 书架 / 继续收听
    │   ├── DiscoverView.swift      # 发现（分类浏览）
    │   ├── SearchView.swift        # 聚合搜索
    │   ├── BookDetailView.swift    # 书籍详情 + 章节列表
    │   ├── PlayerView.swift        # 播放页 + 章节 / 定时 / 片头尾 / 书签弹窗
    │   ├── PluginsView.swift       # 插件与听书源管理、导入弹窗、日志
    │   └── SettingsView.swift      # 我的（外观 / 播放 / 网络 UA / 数据 / 关于）
    └── Resources/
        ├── bridge.js               # 插件运行桥（DOM 引擎 + host + JSON 工具）
        └── BuiltinPlugins/ShunSources/  # 内置示例插件（以文件夹引用打进 bundle）
```

## ⚠️ 已知限制

- IPA 未签名，必须自签；没有申请任何苹果开发者能力（如 iCloud、推送）。
- 插件页的「安装内置示例」直接读取 bundle 内的原始 JS 文件，不经过 ZIP；从网址 / 文件导入的 ZIP 包中的 deflate 条目依赖系统的 Compression 框架解码，个别压缩工具打出的包如遇解析失败，请用系统访达或 `zip -r` 重新打包。
- 插件为第三方站点解析脚本，站点改版、需要登录或版权限制都可能导致某个源失效，请在插件页单独关闭它。
- 仅支持 iPhone 竖屏为主；iPad 可运行但布局未专门适配。

## 🙏 致谢

- [whykang/ssts--Android](https://github.com/whykang/ssts--Android)：上游「随身听书」，提供了插件协议、插件示例与全部设计理念。
- [Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)：液态玻璃 UI 与 iOS 工程配置（XcodeGen + macOS 26 runner）的主要参考。

## 📄 版权与免责声明

本项目仅供学习与交流。应用不提供任何有声内容，所有书籍、音频与解析规则均来自用户自行安装的第三方插件；请支持正版、尊重版权，因使用第三方插件产生的一切后果由使用者自行承担。