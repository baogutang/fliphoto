<p align="center">
  <img src="branding/icon/fliphoto-icon-512.png" alt="FliPhoto 图标" width="96">
</p>

<h1 align="center">FliPhoto</h1>

<p align="center">
  把相册变成一本本可以翻的年历书，顺手把照片清理干净。完全离线。
</p>

<p align="center">
  <a href="README.md">English</a> · 简体中文 · <a href="https://fliphoto.baogutang.top/">官网</a>
</p>

<p align="center">
  <a href="https://github.com/baogutang/fliphoto/releases"><img src="https://img.shields.io/github/v/release/baogutang/fliphoto" alt="GitHub Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/github/license/baogutang/fliphoto" alt="GPL-3.0 协议"></a>
  <a href="https://github.com/baogutang/fliphoto/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/baogutang/fliphoto/ci.yml?branch=main&label=CI" alt="CI 状态"></a>
  <a href="#下载与安装"><img src="https://img.shields.io/badge/Android-11%2B-34A853" alt="Android 11+"></a>
  <a href="#下载与安装"><img src="https://img.shields.io/badge/iOS-18%2B-111111" alt="iOS 18+"></a>
</p>

<p align="center">
  <img src="docs/media/hero.png" alt="FliPhoto 月历书与照片转盘总览" width="900">
</p>

大多数相册是一张望不到头的缩略图网格，平时只有在翻找某张截图时才会打开。FliPhoto 把每一年的照片装订成一本可以翻开的硬壳月历书：书架和书页铺在明亮柔和的纸面上，带着细微的纸纹与阻尼；点进某一天细看或整理时，画面沉入纯黑，让照片自己说话。没有账号、没有信息流，也不联网，只让你安静地翻看过去，顺手把冗余的照片收进回收站。

<table>
  <tr>
    <td align="center">
      <img src="docs/media/home.png" alt="首页年份书本转轮" width="200"><br>
      <sub>首页书轮</sub>
    </td>
    <td align="center">
      <img src="docs/media/book.png" alt="月历书跨页与每日照片" width="200"><br>
      <sub>月历书</sub>
    </td>
    <td align="center">
      <img src="docs/media/wheel.png" alt="纯黑照片转盘与右拖删除" width="200"><br>
      <sub>照片转盘</sub>
    </td>
    <td align="center">
      <img src="docs/media/cleanup.png" alt="相似照片、截图、大文件等清理分类" width="200"><br>
      <sub>清理分类</sub>
    </td>
  </tr>
</table>

<details>
  <summary>更多界面 — 照片详情、清理记录与时间轴</summary>
  <br>
  <table>
    <tr>
      <td align="center">
        <img src="docs/media/detail.png" alt="照片详情与拍摄参数" width="200"><br>
        <sub>照片详情</sub>
      </td>
      <td align="center">
        <img src="docs/media/stats.png" alt="按年份和月份排列的清理热力图" width="200"><br>
        <sub>清理记录</sub>
      </td>
      <td align="center">
        <img src="docs/media/timeline.png" alt="按月分组的快速滚动时间轴" width="200"><br>
        <sub>时间轴</sub>
      </td>
    </tr>
  </table>
</details>

## 从书架到照片

### 首页书轮

每一年的照片汇成一本硬壳书，排在可以甩动的转轮上，带着惯性、阻尼和过格落位。书架的第一本是「那年今日」，往后是各年份书、收藏，以及你自己建的主题书。每一本都可以换封面照片，在八种宝石色里挑选书脊颜色，封面覆有淡布纹。

### 月历书

点选一本书，它会从转轮飞到舞台中央，自动翻开到当月。翻页完全跟手：可以停在半空、反悔落回，也能在书页翻动途中按住接住，或者连续快甩几页；配着轻柔的翻页声与触感，随时可在设置里关闭。每天的格子里放着当天拍下的照片，打开自动播放，书页便会自己缓缓翻过一整年。

<p align="center">
  <img src="docs/media/flip.gif" alt="FliPhoto 真实纸张翻页动效" width="260">
</p>

### 从书到网格

点一下网格按钮，这个月的书就会炸开：每张照片从自己那天的格子里飞出来，落进按月排列的网格；点一下书本按钮，它们又飞回书里。网格可以双指缩放，在六档疏密之间切换，从一行一张的大图到一眼看完好几个月；iPad 也支持触控板捏合和 ⌘+ / ⌘−。

<p align="center">
  <img src="docs/media/burst.gif" alt="FliPhoto 月历书炸开成照片网格再收回" width="300">
</p>

### 翻看与清理

**翻看。** 在书里点某一天，那天的照片会在纯黑的照片转盘里打开，只用来看：按拍摄日期排列，左右滑动不会标记任何照片；照片详情里只有收藏、分享和删除（一次一张，走系统自己的确认）。

**按月清理。** 从书页上的 **清理十一月**、年份书封面上的 **清理 2026 年**、自建书的 **清理《旅行》**，或者清理记录里的任意一个月进入，之后的一切都只针对这个月、这一年或这本书。

- **先按类别清。** 相似照片、截图、长视频（60 秒以上）、大文件（20 MB 以上）、连拍，各自显示数量和能腾出的空间。
- **相似照片和连拍按组处理。** 每组都有一张建议保留的照片（最清晰的、收藏过的或书的封面），可以一键选中所有建议，也可以并排或放大对比，点一下就能换成别的。
- **网格多选。** 点一下选中，长按查看，按住拖动连选一片（iPad 上也可以用触控板按住拖动）；一键选中本月截图，自动跳过收藏。
- **剩下的逐张翻看。** **逐张翻看本月** 会以清理模式打开转盘：向右拖是待删，向左拖是留着，可以按日期、大小或推荐顺序排列。每本书的每个月看到哪里都会记住，下次从第一张没看过的接着看。
- **确认之前什么都不删。** 选中的照片汇总到确认页，显示大概能腾出多少空间；点一下可以把某张拿出来，确认后整批移到“最近删除”。离开页面不会删除任何东西。
- **清理记录。** 用年份 × 月份热力图记录累计腾出的空间，点某个月就能接着清。

### 详情、时间轴、年度影集与桌面小组件

- **照片详情。** 双指缩放查看细节、直接播放视频，以及查看拍摄信息。
- **时间轴。** 全部照片按月排开，支持快速拖动定位。
- **年度影集（Android）。** 把一整年的月历书导出为视频或海报，直接存入系统相册（`Pictures/FliPhoto`、`Movies/FliPhoto`）。
- **桌面小组件。** Android 有四个：**照片月历**（4×2，可拉高）、**那年今日 · 大**（4×2）、**那年今日**（2×2）和**书架**（没有背景，书直接立在壁纸上）。iPhone、iPad 有对应的**月历翻页书**、**那年今日 · 相册书**、**那年今日**和**书架**（书架保留纸色背景，因为 iOS 不允许透明小组件）。
- **横屏自动转正。** 手机横拿时，书本与转盘都会自然转正。

## 隐私与删除安全

照片属于你自己，FliPhoto 不把它们带出这台设备，也不替你做不可逆的决定。

- **Android 零网络权限。** 安装包没有任何网络权限——既没有 `INTERNET`，也去掉了依赖库间接带入的 `ACCESS_NETWORK_STATE`（可在 [`app/src/main/AndroidManifest.xml`](app/src/main/AndroidManifest.xml) 查证）。
- **iOS / iPadOS 不写网络代码。** 缩略图与日常翻看全程离线；若相册开启了 iCloud，只有你在详情页双指放大时，系统才会按需拉取原图，且这项行为可以在设置里关闭。
- **没有打扰。** 没有账号、没有广告、没有统计上报、没有付费墙；相似照片识别完全在设备本地完成，也支持只授权部分照片（Android 14+ 部分照片访问与 iOS 受限相册）。
- **应用内没有永久删除。** 选中的照片在确认页确认之前都可以撤销，离开页面也不会删除任何东西；每一批确认时都会唤起系统自己的确认框，照片只会被移入系统回收站 / 「最近删除」，30 天内随时可以恢复。

如需私下报告安全漏洞，请参阅 [`SECURITY.md`](SECURITY.md)。

## 为 120 Hz 而写

纸张和转轮的质感，建立在稳定不掉帧的每一帧之上。FliPhoto 以单帧 8.3 ms 为预算打磨动效：

- **实测表现（1440×3168 @ 120 Hz，Android）：** 甩动转轮、翻页与页面转场各段掉帧 **≤ 5%**，**p95 帧时间 ≤ 11 ms**。
- **轻量体积：** Android 正式发布包约 **17 MB**。
- **iOS / iPadOS 原生逐帧引擎：** 转轮、翻页与缩放转场由独立的 UIKit / Core Animation 引擎通过 `CADisplayLink`（最高 120 Hz）驱动，外层以 SwiftUI 做页面壳与路由，运动过程中不触发多余的视图重算。

## 下载与安装

所有发布版本均在打 tag 后由 GitHub Actions 自动构建，产物与校验文件 `SHA256SUMS.txt` 一并发布在 [GitHub Releases](https://github.com/baogutang/fliphoto/releases)（当前版本：`0.9.2`）。

- **Android（11 / API 30 及以上，现已可用）**  
  下载 `FliPhoto-<版本>-android.apk` 安装（同页也提供 `.aab`）。可用以下命令校验文件完整性：
  ```bash
  shasum -a 256 -c SHA256SUMS.txt   # macOS
  sha256sum -c SHA256SUMS.txt       # Linux
  ```
- **iOS / iPadOS（18 及以上，支持 iPhone 与 iPad Pro，开发中）**  
  项目目前没有 Apple 开发者账号，发布页提供的是**未签名 IPA**（`FliPhoto-<版本>-ios-unsigned.ipa`），无法直接安装。如需在真机体验，请用自己的 Apple ID 通过 Xcode 编译运行或重签安装，详细步骤见 [`docs/RELEASING.md`](docs/RELEASING.md)。

## 从源码构建

### Android

需要 **JDK 17+** 与 **Android SDK**（`compileSdk 35`，通过 `ANDROID_HOME` 环境变量或在 `local.properties` 中配置 `sdk.dir`）。工程自带 Gradle Wrapper（`8.11.1`）。

```bash
./gradlew assembleDebug
```

构建产物位于 `app/build/outputs/apk/debug/app-debug.apk`。连接设备后可直接安装：

```bash
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

### iOS / iPadOS

需要 **macOS** 与 **Xcode 16+**（Swift 6、iOS 18 SDK）。

```bash
# 构建 iOS 模拟器版本（无需签名）
xcodebuild -project ios/FliPhoto.xcodeproj -scheme FliPhoto -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build

# 在 macOS 上运行纯逻辑 Swift Package 测试
cd ios/Packages/FliPhotoKit && swift test
```

使用内置演示相册在模拟器中快速预览可运行 `ios/scripts/sim.sh run -demo 1`；打包未签名真机 IPA 可运行 `ios/scripts/ipa.sh`。

## 项目结构

```text
fliphoto/
├── app/        Android 应用（Kotlin + Jetpack Compose）
├── ios/        iOS 与 iPadOS 应用（Swift 6 + SwiftUI 外壳 + UIKit / Core Animation 引擎）
├── site/       项目官网（fliphoto.baogutang.top）
├── branding/   应用图标源文件
├── docs/       项目文档与媒体素材
└── .github/    CI 与自动发版工作流
```

## 路线图

- **1.0.0** — 打磨 Android 核心体验，迈向首个正式稳定版（当前为 `0.9.2`）。
- **iOS / iPadOS 正式可用** — 完成 iPhone 与 iPad Pro 原生版的日常可用状态。
- **macOS** — 计划中。

## 参与贡献

欢迎提交问题反馈、想法和 Pull Request。有一条底线始终不变：**FliPhoto 保持离线**，任何新增网络权限、统计上报或账号系统的改动都不会被接受。

提交前请先阅读 [`CONTRIBUTING.md`](CONTRIBUTING.md)。

## 致谢与第三方

FliPhoto 随包使用了开放许可字体（**Playfair Display**、**Instrument Serif**、**JetBrains Mono**，SIL OFL 1.1）、改编自 **Kenney「RPG Audio」** 的翻书音效（CC0 1.0）以及多项 Apache 2.0 开源依赖，并附带项目自有合成的音效与纸纹、书布纹贴图。

完整的来源与许可证清单见 [`THIRD_PARTY.md`](THIRD_PARTY.md)。

## 开源协议

FliPhoto 以 **GNU General Public License v3.0（GPL-3.0）** 发布，协议全文见 [`LICENSE`](LICENSE)。
