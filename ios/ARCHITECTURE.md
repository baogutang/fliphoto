# FliPhoto iOS / iPadOS 架构

这份文档定死 iOS 版的模块边界和接口。四个部件任务（转轮首页、翻书、照片转盘与详情、次级页面）在它的基础上并行开工，集成任务最后把它们接起来。

- 行为、手感、观感对齐 Android 4.0（`app/` 下的 Kotlin 工程，以及 `docs/tasks/REPORT-A..E.md` 里的接口和已知问题），交互遵循 iOS 习惯。
- 地基（FPCore、FPPhysics、FPStage、FPMedia、FPSensory）已经完成并有测试，部件不要改；确实需要改时写进报告，由总指挥决定。
- 四个部件 target 里现在放的是**最终公开签名加占位实现**，能编译，能从 App 里走通路由。部件任务替换实现，签名不改；要改签名先找总指挥，因为集成方和别的部件依赖它。

## 1. 目录

```
ios/
  ARCHITECTURE.md            本文件
  FliPhoto.xcodeproj         一个 App target「FliPhoto」，文件夹同步组（objectVersion 77），共享 scheme
  FliPhoto/                  App 壳：入口、AppModel、路由、调试路由；Info.plist（只放自定义键）、图标、字符串
  Packages/FliPhotoKit/      本地 Swift 包，产品 FliPhotoKit = 下面 9 个 target
    Sources/
      FPCore/        数据模型、书架、存储、启动参数、日历文字                    （地基）
      FPPhysics/     转轮/翻书几何、弹簧、甩动曲线，纯数学                       （地基）
      FPStage/       设计 token、字体、版式单位、方向、帧驱动、栅格化、背景、控件  （地基）
      FPMedia/       PhotoKit / 演示相册、缩略图、全图、待删队列、相似分组的模型无关部分（地基）
      FPSensory/     翻书音效引擎、触感                                          （地基）
      FPWheel/       部件 A：转轮引擎、首页、封面
      FPBook/        部件 B：翻书引擎、月历跨页
      FPPhotoWheel/  部件 C+D：照片转盘、照片详情、Vision 相似分组
      FPPages/       部件 E：封面选择、设置、时间轴、权限页、空状态
    Tests/           FPCoreTests FPPhysicsTests FPStageTests FPMediaTests FPSensoryTests FPWheelTests
  scripts/
    sim.sh           模拟器：构建、安装、带参数启动、截图、录屏、日志、swift test
    ipa.sh           出不签名的 IPA
```

协议：GPL-3.0（全工程）。没有第三方依赖，没有网络代码。清理记录保存在本机，无埋点或上报。

## 2. 模块依赖

```
                 ┌──────────── App（FliPhoto target）────────────┐
                 │ AppModel · RootView · DebugRouter · AppDelegate │
                 └──┬────────┬─────────┬──────────────┬───────────┘
                    │        │         │              │
                 FPWheel   FPBook   FPPhotoWheel    FPPages        ← 部件
                    ▲                  │   │           │
                    └──────────────────┘   │           │   （FPPhotoWheel、FPPages → FPWheel）
                    └──────────────────────┼───────────┘
                                           ▼
        ┌──────────────────────── 地基 ─────────────────────────┐
        │  FPStage ──► FPCore      FPMedia ──► FPCore            │
        │     └─────► FPPhysics    FPSensory（独立）              │
        └────────────────────────────────────────────────────────┘
```

规则：

1. 地基之间只有上图这几条边。FPCore、FPPhysics、FPSensory 不依赖我们自己的任何模块。
2. 部件只依赖地基，例外只有两条：FPPhotoWheel → FPWheel（转轮引擎），FPPages → FPWheel（封面绘制）。部件之间不互相 import 别的东西；FPBook、FPPhotoWheel、FPPages 谁也不 import。
3. 只有 FPMedia 可以 `import Photos / PhotosUI`；只有 FPSensory 碰 `AVAudioEngine` 和 `UIFeedbackGenerator`。别的模块要相册数据、要声音，一律走它们的接口。
4. 纯逻辑写成平台无关的代码，在 macOS 上用 `swift test` 测；UIKit 代码包在 `#if canImport(UIKit)` 里。部件也照此办理：几何、状态机、排版计算拆成纯函数，放进测试。
5. 文字一律走 String Catalog，新增页面和控件提供简体中文与英文：每个 target 有自己的 `Resources/Localizable.xcstrings`，代码里写 `Text("…", bundle: .module)`、`String(localized: "…", bundle: .module)`。键就是中文原文。调试界面可以用 `Text(verbatim:)`。
6. 部件只改自己 target 目录下的文件（含自己的字符串表）。App 壳和 Xcode 工程归集成任务。

## 3. 逐帧引擎规则

转轮、翻书、照片详情和对比的缩放与转场，这些每帧都在动的东西，全部用 UIKit + Core Animation 写成引擎视图；壳、路由、次级页面用 SwiftUI，通过 `UIViewRepresentable` 嵌入引擎。

1. **帧驱动**：`FPStage.DisplayLinkDriver`（CADisplayLink，80–120 Hz，preferred 120；Info.plist 已开 `CADisableMinimumFrameDurationOnPhone`）。回调返回 `false` 就停；静止时不能有 display link 在跑。用 `DisplayFrame.delta`（已经夹在 1/20 s 以内）推进时间。
2. **每帧只改变换**：每帧只设 `center / bounds / transform / opacity / zPosition`（或 layer 的 `position / transform`），而且包在 `CATransaction.begin(); setDisableActions(true) … commit()` 里。每帧不做：布局（不触发 `layoutSubviews` 链）、`draw(_:)`、图片解码、文字排版、写 SwiftUI 状态、分配对象。
3. **内容先栅格化**：会动的内容先画成 `CGImage` 放进 `layer.contents`：`StageRaster`（y 向下、点为单位、BGRA 预乘）、`StageText`（Core Text 画字）、`StageShadow.image`（缓存的模糊阴影图，代替实时 `shadowPath` 阴影）、`StageTexture.overlay`（纸纹、布纹）。栅格化放在后台线程（`Task.detached`），结果回主线程设 `contents`。需要整层缓存时可以开 `shouldRasterize`，视频层不开。
4. **运动模型**：跟手 1:1，松手按速度续上，可随时按住（`touchesBegan` 里立刻停在当前位置，不跳不弹），归位用弹簧。曲线用 FPPhysics：`SpringCurve`、`LandingCurve`（吸附式甩动）、`ChainedCurve`、`SpringValue`（可随时改目标）、`WheelPhysics.planFling`、`BookMotion`、`LeafFlight`、`LandingPress`。跟手的东西不用 `UIView.animate`；`UIView.animate` 只用于无关紧要的淡入淡出。
5. **手势**：UIKit 手势识别器。转轮只在竖直方向越过阈值后接管（`gestureRecognizerShouldBegin` 看速度方向），横向留给调用方。需要同时识别时由调用方设 `delegate`。
6. **状态流出**：逐帧的值只在 UIKit 里流动（delegate 回调、闭包）。`@Observable` 状态只在跨过整数时写（转轮的 `selectedBookID`、书的 `currentPage`），SwiftUI 不会因为转动而重算。
7. **触感和声音挂在事件上**（过一格、翻过一页、落页那一帧），不挂在帧上；`FPSensory` 里已经有节流和取样规则。
8. **方向**：iPhone 窗口锁竖屏，横着拿时每个引擎把内容各自转 90°（`StageOrientation.contentRotation`，用 `SpringValue(.rotation)` 做动画），手势轴不变；SwiftUI 页面用 `StageUpright` 整页转正。iPad 和展开的折叠屏跟随系统旋转，`stageOrientation` 恒为 `.portrait`，引擎只需要正确处理任意窗口尺寸（分屏、台前调度）。
9. **尺寸**：`StageLayout(size:safeArea:)`，`unit = min(宽, 高 / 1.75)`。Android 任务书里的「W」一律换成 `unit`；在所有 iPhone 竖屏上 `unit` 就是屏宽。宽窗口里舞台是一条 `unit` 宽、居中的竖条（`stageRect`）。三种尺寸档：`StageSizeClass.phone / medium / large`（按短边 600 / 900 点分）。
10. **性能目标**（对应 Android 的 Janky ≤ 5%、p95 ≤ 11 ms）：真机 120 Hz 下，Instruments「Animation Hitches」的 hitch time ratio 低于 5 ms/s，运动中没有超过两帧的卡顿；转动、翻页时 SwiftUI body 不重算（在 body 里计数打日志为证）。

## 4. 地基接口摘要

详细说明看源码里的文档注释，这里只列入口。

### FPCore
- `Photo`（`id: String` = PhotoKit localIdentifier、`date`、`modified`、`pixelWidth/Height`（显示方向）、`kind`、`duration`、`isScreenshot`、`burstID`、`isFavorite`（系统收藏））、`withID`、`withFavorite`。
- `BookKind`、`BookSpineColor`（8 色，`rgb / deepRGB / label`）、`BookCoverConfig(spineColor, customPhotoID, customTitle)`、`CustomBookRecord`、`MonthSpread`（`photos(on:)`、`automaticCover(on:)`、`monthKey`）、`BookCollection`（`coverPhoto(_:)`、`coverTitle(_:)`、`pageThicknessScore`）。
- `BookShelf.build(photos:customBooks:now:calendar:)`：自定义书、那年今日、年份书（每本固定 12 个月）、收藏（系统收藏）、全部回忆。`BookID`。
- `AtelierStore`（`@MainActor @Observable`，JSON 持久化）：声音、触感、`iCloudOriginalsEnabled`（默认开）、`totalBytesCleaned`、`totalItemsCleaned`、`cleaningHistory` / `recordCleaned(_:byteSizes:countsBefore:calendar:)`、`coverConfig(for:indexHint:)` / `saveCoverConfig(_:for:)`、`dayCoverPhotoID` / `setDayCoverPhoto` / `clearDayCoverPhoto` / `dayCover(in:day:)`、自定义书增删。**没有收藏**（见 §9）。
- `CleaningMonth` 使用相册书的公历和设备时区。`CleaningMonthRecord` 保存累计项目数、已知字节数和原有项目数，提供 `baseline(remaining:)` / `heatLevel(remaining:)`。清理记录随 `AtelierDocument` v2 保存。v1 的累计字节数、已清理月份保留，缺失的张数和基数从新版首次确认删除开始累计。
- `LaunchOptions`：`-screen -demo -demo-count -repeat -orient -page -book -month -start`，别的键各部件自己读。
- `PhotoCalendar`、`CalendarText`（月名、星期、「8月22日」）、`StageFormat`（「8.22」、「08」、时长、字节数）。

### FPPhysics
- `WheelGeometry`（Android 默认值；`itemPose(_:unit:height:size:extraRotation:)`、`pitch(unit:)`、标签透明度/缩放）、`WheelItemBox`（`.closedBook` = 0.41 × 0.50）、`WheelItemPose`（`center / rotation / scale / size / transform / bounds`）。
- `WheelPhysics`（橡皮筋 0.35、`planFling`、`settle`）、`FlingDecay`（Android spline，点单位）。
- `BookGeometry`（中缝折角 13°、透视、`solveLeafAngle`、`restingSpreadBounds`、两头掀起）、`BookMotion` / `LeafFlight` / `LandingPress`（翻页时长、落页强度、压实）。
- `Motion` / `SpringParameters`（settle 320/0.86、rotation、press）、`SpringCurve`、`LandingCurve`、`ChainedCurve`、`SpringValue`。

### FPStage
- `StageColor`、`Stage`（`paper` / `night` 两种氛围；页面色、操作色、光斑色、`monthColor`、`spine` / `spineDeep`；`Stage.Motion`）、`EnvironmentValues.stageAtmosphere`。
- `StageType`（数字用 Playfair Display Black 可变字体，标题和正文用 PingFang SC；`numeral / title / body(size:)`、`ctFont`、`font`、`uiFont`、`.stageText(_:color:)`、`.stageScaledText`）。
- `StageLayout` / `StageLayoutReader` / `StageSizeClass` / `StageInsets`；`EnvironmentValues.stageLayout`。
- `StageOrientation`（`contentRotation`、迟滞判定）、`StageOrientationController`（策略、`supportedInterfaceOrientations`、`adopt(_ scene:)`、`start/stop`）、`.stageOrientation(_:)`、`StageUpright`。
- `DisplayLinkDriver`、`DisplayFrame`。
- `StageRaster`、`StageShadow`、`StageText`、`StageTexture`（`paper` / `cloth`、`.stageGrain`）。
- `StageBlob`（`.defaultBook`、`.homeWheel`、`homeWheelShift`）、`PaperBackdropView`（UIKit，`setShift` 每帧可调）、`PaperBackdrop`（SwiftUI）。
- `StageIconButton`、`StagePill`、`StagePressStyle`、`.stageChromeShadow`、`stageMinimumHitTarget = 48`。全 App 的边角控件只用这两种。

### FPMedia
- `MediaSource` 协议，三个实现：`PhotoKitSource`（系统相册）、`DemoSource`（演示相册，`-demo 1`）、`RepeatedSource`（`-repeat N`，删除和收藏只在内存里）。
- `MediaServices`（App 建一个交给各部件）：`source`、`library: MediaLibrary`、`thumbnails: ThumbnailLoader`、`fullImages: FullImageLoader`、`sizes: ByteSizeIndex`、`deleteQueue: DeleteQueue`、`deleter: DeleteCommitter`、`isDemo`；`MediaServices.make(options:store:)`。
- `MediaLibrary`（`@Observable`）：`items`（新→旧）、`access`、`isLoading`、`revision`、`reload()`、`removeLocally`、`setFavorite` / `toggleFavorite`（写系统收藏，先乐观更新，失败回滚）。系统相册的增量变化自动应用。
- `ThumbnailLoader`：`request(_:pixelSize:mode:deliver:) -> ThumbnailTicket`（缓存里有同档或更大档时同步交付）、`image(_:pixelSize:mode:) async`、`cached`、`prefetch` / `cancelPrefetch`、`evict`。**永不联网**。
- `FullImageLoader`：`screenImage(_:pixelSize:)`（永不联网）、`original(_:maxPixels:progress:)`（按设置开关决定是否从 iCloud 取原图，带进度，取消调用它的 Task 即可）。
- `ByteSizeIndex`（异步取文件大小并缓存，`resolveKnown(_:)` 限制并发，返回可取得的大小）、`DeleteQueue`（`pending`、`pendingIDs`、`pendingBytes`、`mark / unmark / undoLast / clear`、`settleConfirmed`）、`DeleteCommitter.commit(monthKey:) async throws -> DeleteResult?`（nil = 用户在系统确认框里取消）。
- `MediaSource.exportFile(for:allowNetwork:progress:completion:)` → `MediaShareFile`（分享用的临时文件，用完 `discard()`）；`details(for:) async -> PhotoDetails?`（拍摄参数，只读本地文件）。
- `CleanupCategory.matches(_:byteSize:isSimilar:)` 提供六种清理条件。长视频至少 60 秒，大文件至少 20,000,000 字节。清理相关界面的文件大小使用十进制单位。未知大小不计入大文件。PhotoKit 读取全部连拍成员并提供 `burstID`。重复相册继承原项目的标记、时长和大小。
- 相似分组的模型无关部分：`SimilarGroup`、`SimilarFeatures`、`SimilarFeatureExtracting`、`SimilarIndexing`、`SimilarClustering`（10 分钟窗口、贪心聚类、清晰度、亮度、余弦、量化）。`SimilarGroup.sharpnessByID` 保留各项的清晰度。`DemoSimilarIndex` 按演示连拍 ID 返回确定的分组。

### FPSensory
- `Sensory`（`sound: SoundEngine`、`haptics: HapticEngine`、`onEvent`、`live()`、`silent()`、`apply(soundEnabled:hapticsEnabled:)`）。
- `SoundEngine`：`playPageLift(flight:gain:)`、`playPageLand(strength:)`、`playBookOpen()`、`playBookClose()`（提前量 `SoundEngine.bookCloseLead` = 35 ms）、`playDelete()`。音频会话默认 `.ambient`（跟随静音键）。
- `HapticEngine`：`wheelDetent()`（节流 1/40 s）、`pageLand(strength:)`、`bookThud(heavy:)`、`tapClick()`、`prepare()`。

## 5. 跨部件约定

- **坐标**：回调里交出去的矩形和位姿（`WheelItemPose`、`CGRect`）一律是**窗口坐标**，转场由集成方在根上的覆盖层里做。
- **服务怎么传**：屏幕的参数显式传入（`store`、`media` 或其中的 `thumbnails`、`sensory`），不从 Environment 里取，方便 Lab 和测试替换。方向从 `@Environment(\.stageOrientation)` 读，版式从 `StageLayoutReader` 读。
- **缩略图**：一律按实际显示的像素请求（点 × `displayScale`），转轮、月历格子、网格只用缩略图；全尺寸只在详情里取。缩略图永不联网，iCloud 里的照片显示设备上留着的低清版。
- **iCloud 原图**：只有详情页放大时（缩放超过 1 倍）才调 `FullImageLoader.original`，带进度，离开或缩回时取消；设置里关掉「放大时下载 iCloud 原图」后，`original` 只给本地能拿到的最好版本。视频同理（`requestPlayerItem(allowNetwork: store.iCloudOriginalsEnabled)`）。应用自己不写任何网络代码。
- **收藏**：就是系统相册的收藏。读 `Photo.isFavorite`，写 `media.library.setFavorite / toggleFavorite`。
- **删除**：只走 `media.deleteQueue` → `media.deleter.commit` → `PHAssetChangeRequest.deleteAssets`，照片进系统「最近删除」，30 天内可恢复。没有永久删除的路径。界面统一说「移到最近删除」。
- **分享**：`media.source.exportFile(for:allowNetwork:...)` 拿到临时文件，交给 `UIActivityViewController`，结束后 `discard()`。
- **Lab**：每个部件提供 `public struct XxxLab: View`，初始化统一是 `(options: LaunchOptions, store: AtelierStore, media: MediaServices, sensory: Sensory)`（FPPages 多一个 `page:`），回调用 `Logger(subsystem: "app.fliphoto", category: "lab")` 打日志。App 的 `DebugRouter` 按 `-screen` 分发。
- **演示相册**：`-demo 1` 不碰 PhotoKit，生成 240 张（`-demo-count N`）带连拍、那年今日、视频、截屏、收藏的占位图；部件的验收截图都可以在演示相册上做。删除、收藏和清理记录只改内存。重复调试数据的清理记录也只保留在内存中。
- **调试日志**：`os.Logger(subsystem: "app.fliphoto", category: <部件>)`，`sim.sh log` 能捞到。帧耗时自查建议用 `os_signpost`，或在 Lab 里加 `-frames 1` 记录每帧间隔。

## 6. 部件

每个部件：现在 target 里的文件、要实现的公开签名（已经在代码里，必须保持）、对应的 Android 报告、验收要点。验收要点按 iOS 改写；没有 Android 那台测试机，手感和性能验收在 iPhone 真机或模拟器上做，截图和录屏用 `sim.sh shot / record`。

### 部件 A：转轮引擎、首页、封面（FPWheel）

对应 Android：`docs/tasks/A-wheel-home.md`、`REPORT-A.md`（`WheelState`、`OrbitalWheel`、`HomeWheelScreen`、`CoverFace`、`ClosedBook`）。

文件：

| 文件 | 内容 | 现状 |
|---|---|---|
| `WheelMotion.swift` | 转轮位置的纯值模型（跟手、甩动、按住、橡皮筋、列表编辑位移） | 可用，有测试 |
| `OrbitalWheelView.swift` | 转轮引擎（UIKit） | 最小可用版：几何、跟手、甩动、按住、点击、长按、过格、横屏转正、槽位复用。未在设备上跑过 |
| `Cover.swift` | `CoverContent`、`CoverRenderer`、`CoverFaceView`、`ClosedBookView` | 简版外观，可用 |
| `HomeWheel.swift` | `HomeWheelState`、`HomeWheelScreen`、内部 `HomeWheelView` | 可用的简版 |
| `HomeLab.swift` | `HomeWheelLab`（`-screen home`） | 可用 |

公开签名：

```swift
// 引擎
public struct WheelMotion: Sendable {            // 纯模型，部件 A 可改内部
    public init(index: Int = 0, itemCount: Int)
    public var shown: Double { get }; public var nearestIndex: Int { get }; public var isMoving: Bool { get }
    public func displayIndex(_ index: Int) -> Double
    public mutating func catchNow(); drag(by:); release(velocity:pitch:); settle(); animate(to:); snap(to:)
    public mutating func setItemCount(_:keepIndex:); animateShift(from:initialShift:); step(_:) -> Bool
}

@MainActor public final class OrbitalWheelSlot {
    public let itemView: UIView; public let labelView: UIView
    public var content: AnyObject?
    public internal(set) var index: Int; isSelected: Bool; distance: Double   // distance 每帧更新
}
@MainActor public protocol OrbitalWheelDataSource: AnyObject {
    func numberOfItems(in wheel: OrbitalWheelView) -> Int
    func wheel(_ wheel: OrbitalWheelView, keyForItemAt index: Int) -> AnyHashable
    func wheel(_ wheel: OrbitalWheelView, configure slot: OrbitalWheelSlot)     // 拿到下标或选中变化时调，不逐帧
}
@MainActor public protocol OrbitalWheelDelegate: AnyObject {                    // 都有默认空实现
    func wheel(_ wheel: OrbitalWheelView, didReachDetent index: Int)
    func wheel(_ wheel: OrbitalWheelView, didTapSelected index: Int)
    func wheel(_ wheel: OrbitalWheelView, didLongPressSelected index: Int)
    func wheel(_ wheel: OrbitalWheelView, didUpdate position: Double)          // 每帧
    func wheel(_ wheel: OrbitalWheelView, didSettle index: Int)
}
@MainActor public final class OrbitalWheelView: UIView {
    public struct Configuration { geometry: WheelGeometry; itemBox: WheelItemBox; labelBox: WheelItemBox
                                  showsPointer: Bool; pointerColor: StageColor; rasterizesItems: Bool }
    public init(configuration: Configuration = Configuration())
    public weak var dataSource: (any OrbitalWheelDataSource)?
    public weak var delegate: (any OrbitalWheelDelegate)?
    public var configuration: Configuration
    public var orientation: StageOrientation          // 横屏时物件和标签各自转正（弹簧）
    public var hiddenIndex: Int?                      // 转场时隐藏一项
    public var unitOverride: CGFloat?
    public let panRecognizer, tapRecognizer, longPressRecognizer
    public var position: Double { get }               // 只在帧回调里读
    public var nearestIndex: Int { get }; isMoving: Bool { get }; itemCount: Int { get }
    public var unit: CGFloat { get }; pitch: CGFloat { get }
    public func slot(at index: Int) -> OrbitalWheelSlot?
    public func itemPose(at index: Int) -> WheelItemPose
    public func itemPose(at index: Int, in space: UICoordinateSpace) -> WheelItemPose
    public func reloadData(selecting key: AnyHashable? = nil)
    public func animate(toIndex index: Int) async
    public func snap(toIndex index: Int)
    public func animateShift(fromIndex: Int, initialShift: Double)   // REPORT-D 的列表编辑位移
}

// 封面（FPPages 和集成方也用）
public struct CoverContent: Hashable, Sendable {
    public var title: String; titleIsNumeral: Bool; spine: BookSpineColor; photo: Photo?; thickness: Double
    public init(title:titleIsNumeral:spine:photo:thickness:)
    public init(book: BookCollection, config: BookCoverConfig)
    public static func blank(year: Int) -> CoverContent
}
public enum CoverRenderer {
    public static let photoDecodePixels: CGFloat          // 640
    public static let closedBookCoverFraction: CGFloat    // 0.83
    public static let closedBookBox: WheelItemBox         // 0.41 × 0.50
    public static let faceAspect: CGFloat
    public static func face(_:photo:size:scale:) -> CGImage?
    public static func closedBook(_:photo:size:scale:) -> CGImage?
}
public struct CoverFaceView: View   { public init(_ content: CoverContent, thumbnails: ThumbnailLoader?) }
public struct ClosedBookView: View  { public init(_ content: CoverContent, thumbnails: ThumbnailLoader?) }

// 首页
@MainActor @Observable public final class HomeWheelState {
    public var selectedBookID: String?
    public init(selectedBookID: String? = nil)
    public func bookPose(bookID: String) -> WheelItemPose?      // 窗口坐标，转场用
    public func select(bookID: String) async
}
public struct HomeWheelScreen: View {
    public init(books: [BookCollection], store: AtelierStore, thumbnails: ThumbnailLoader, sensory: Sensory,
                state: HomeWheelState, hiddenBookID: String? = nil,
                onOpenBook: @escaping (BookCollection, WheelItemPose) -> Void,
                onPickCover: @escaping (BookCollection) -> Void,
                onOpenTimeline: @escaping () -> Void, onOpenSettings: @escaping () -> Void,
                onOpenCleanup: @escaping () -> Void)
}
public struct HomeWheelLab: View { public init(options:store:media:sensory:) }
```

验收要点：

1. 几何对照 Android（`f_54.5.jpg`）：选中书中心 x = stage 左缘 + 0.683u ± 0.02u；相邻书纵向间距 0.6u ± 0.02u；选中标签中心 x = 0.25u；相邻的书不重叠，选中项正立；▶ 指针在 (0.085u, 0.5H)。
2. 慢拖 0.597u 正好走一本；`-repeat 6` 下一次快甩至少转过 3 本，停下时正好吸附在一本上；甩动中按住立刻停在当场，松手吸附到最近一本；第一本上继续拖有阻尼，松手弹回。
3. 点相邻的书转过去；点选中的书 `onOpenBook`（位姿正确，Lab 里画框验证）；长按 `onPickCover`；每过一格 `wheelDetent` 一次。
4. 转动时 SwiftUI body 不重算；hitch 目标见 §3。
5. iPhone `-orient left`：书和标签各自转正，滚动方向不变。iPad 横竖屏、分屏、台前调度下布局合理（宽窗口怎么摆由 A 设计，写进报告）。
6. 一本书居中、拖动有阻尼；零本显示「相册里还没有照片」；界面只有三个控件。
7. 封面：照片铺满、顶部深色弧形色带、年份用 numeral 字体、书页厚度随照片数变、布纹纸纹、柔和投影；一眼认出是哪一年。
8. 给 D 和集成方的接口说明写进报告（尤其 `animateShift`、横向手势的让出方式、`itemPose(at:in:)`）。

### 部件 B：翻书引擎、月历跨页（FPBook）

对应 Android：`docs/tasks/B-book.md`、`REPORT-B.md`。

| 文件 | 内容 | 现状 |
|---|---|---|
| `BookState.swift` | `BookState`，内部 `BookEngine` 协议（引擎实现它） | 可用（无引擎时 `flipTo` 直接跳页） |
| `BookScreen.swift` | `BookScreen` | **占位**：一个色块跨页、简易日期格、横扫换页 |
| `BookLab.swift` | `BookLab`（`-screen book [-book id] [-page N]`） | 可用 |

公开签名：

```swift
@MainActor @Observable public final class BookState {
    public let bookID: String
    public internal(set) var currentPage: Int     // 0 封面跨页，1...N 月份；每次翻页只变一次
    public internal(set) var pageCount: Int
    public internal(set) var isFlipping: Bool
    public init(bookID: String, initialPage: Int = 0)
    public func flipTo(_ page: Int) async         // 跨多页时连续快翻；书停稳或手指接管后返回
    public func snapTo(_ page: Int)
}
public struct BookScreen: View {
    public init(book: BookCollection, bookIndexHint: Int, store: AtelierStore, thumbnails: ThumbnailLoader,
                sensory: Sensory, state: BookState,
                onBack: @escaping () -> Void,
                onOpenDay: @escaping (_ month: MonthSpread, _ day: Int, _ cellBounds: CGRect) -> Void,
                onOpenAllPhotos: @escaping () -> Void,
                onCleanMonth: @escaping (_ month: MonthSpread?) -> Void,
                onSpreadPlaced: @escaping (_ spreadBounds: CGRect) -> Void = { _ in })
}
public struct BookLab: View { public init(options:store:media:sensory:) }
```

实现要点：引擎是一个 UIView（建议 `BookEngineView`，内部类型），每张跨页预先录成左右两半的 `CGImage`，翻动的那一张纸是两个 `CALayer`（正面 = 当前页右半，背面 = 下一页左半，`isDoubleSided = false`），绕中缝做 `CATransform3D` 旋转，透视 `m34` 由 `BookGeometry.cameraFactor` 定；压暗、下层投影、中缝高光都是独立图层改 opacity。几何和运动直接用 FPPhysics 的 `BookGeometry`、`BookMotion`、`LeafFlight`、`LandingPress`（Android 的常数已经移植并有测试）。声音和触感按 REPORT-B「声音和触感」一节由引擎自己发：起页 `playPageLift(flight:gain:)`、翻开封面 `playBookOpen()`、合书提前 `SoundEngine.bookCloseLead` 放 `playBookClose()`、落页 `playPageLand(strength:)` + `haptics.pageLand(strength:)`。`BookState.flipTo` 通过 `BookEngine` 协议转给引擎。

验收要点：

1. 静态（竖屏，对照 `f_68.3.jpg`）：跨页宽 0.84u ± 0.02u、高 0.63u ± 0.02u、居中；7 列横跨跨页（第 4 列压中缝）；折痕、两侧邻月页边、页眉四个元素（月名、年份、十二月索引、两位月序号）、周末红、有照片的格子铺满照片、今天的标记、书下投影。
2. 12 个月都在，空月份是空网格；封面跨页对照 `f_59.0.jpg`。
3. 翻页：跟手（页的自由边跟着手指）、能停在半空、中途反悔落回、越过一半或速度够就翻完；翻动中按住接住；连续快甩 5 次停在 5 页之后，至少 3 页同时在空中不卡；两头再往外翻最多掀起约 23° 并落回。
4. 点有照片的格子 `onOpenDay`，矩形是带透视的包围盒（Lab 里画框验证）；翻页中不响应点击；点露出的邻页翻过去；点页眉索引快翻到那个月；自动播放每 2.2 s 一页，碰一下就停。
5. 声音和触感节奏符合 REPORT-B（单页约 320 ms，多页每页约 260 ms，页间错开 ≤ 45 ms，落页压实 1°–1.5° 约 120 ms）。
6. iPhone 横屏：整本书转到对应方向并放大，翻页方向跟着书转，标题转正，四个按钮位置不变、图标各自转正。iPad：大窗口下跨页按 `unit` 放大，不糊（按屏幕像素重新录制跨页）。
7. 翻动中没有 hitch；内存（缓存的跨页图）写进报告。
8. 只有四个控件：返回、全部照片、播放、「清理八月」/「清理相册」。

### 部件 C+D：照片转盘、照片详情、相似分组（FPPhotoWheel）

对应 Android：`docs/tasks/C-data-detail.md`（详情部分）、`D-photo-wheel.md`、`REPORT-C.md`、`REPORT-D.md`。数据层（Android 任务 C 的上半）已经在 FPMedia 里完成。

| 文件 | 内容 | 现状 |
|---|---|---|
| `PhotoWheelRequest.swift` | `PhotoWheelRequest`、`PhotoWheelOrder` | 定稿 |
| `DetailLayout.swift` | `DetailLayout`（纯函数，转场终点和实际摆放一致） | 定稿 |
| `PhotoWheelScreen.swift` | `PhotoWheelScreen` | **占位**：竖向列表、长按删除、待删按钮 |
| `PhotoDetail.swift` | `ZoomableMediaView`、`DetailTopInfo`、`DetailActionBar`、`DetailInfoCard`、`PhotoDetailScreen` | **占位**：只显示屏幕尺寸的图，按钮可用 |
| `VisionSimilarIndex.swift` | `VisionSimilarIndex: SimilarIndexing` | 本地识别并缓存特征 |
| `PhotoCompareScreen.swift` | `PhotoCompareScreen` | 对比两张相似照片、同步查看和保留 |
| `PhotoWheelLab.swift` | `PhotoWheelLab`（`-screen wheel [-month N] [-start id]`）、`PhotoDetailLab`（`-screen detail [-video 1] [-id x]`） | 可用 |

公开签名：

```swift
public struct PhotoWheelRequest: Hashable, Sendable {
    public var items: [Photo]; startPhotoID: String?; scopeTitle: String
    public var monthKey: String?          // 记录当前路由的月份范围
    public init(items:startPhotoID:scopeTitle:monthKey: = nil)
}
public enum PhotoWheelOrder: String {
    case recommended, newestFirst, largestFirst, oldestFirst
    public static func recommendationScore(for photo: Photo, byteSize: Int64?, group: SimilarGroup?) -> Int
    public func sorted(_ items: [Photo], sizes: [String: Int64] = [:], groups: [String: SimilarGroup] = [:]) -> [Photo]
}

public struct PhotoWheelScreen: View {
    public init(request: PhotoWheelRequest, store: AtelierStore, media: MediaServices, sensory: Sensory,
                similar: any SimilarIndexing,
                onBack: @escaping () -> Void, onCommitDeletes: @escaping () -> Void)
}

public enum DetailLayout {
    public static let sideInset, topReserve, bottomReserve, cornerRadius, titleCenterY, actionBarCenterY: CGFloat
    public static func mediaFrame(in size: CGSize, aspectRatio: Double) -> CGRect          // 内容坐标
    public static func contentSize(window: CGSize, orientation: StageOrientation) -> CGSize
    public static func screenPose(of rect: CGRect, window: CGSize, orientation: StageOrientation) -> WheelItemPose
}

@MainActor public final class ZoomableMediaView: UIView {
    public init(photo: Photo, media: MediaServices)
    public let photo: Photo
    public var dismissEnabled: Bool; showsVideoControls: Bool
    public var onDismiss: ((CGRect) -> Void)?            // 松手判定关闭，交出媒体当前位置
    public var onSwipe: ((Bool) -> Void)?                // true = 上滑
    public var onDismissProgress: ((Double) -> Void)?
    public var onOriginalProgress: ((Double?) -> Void)?  // iCloud 原图下载进度
    public private(set) var zoomScale: CGFloat; public var isZoomed: Bool { get }
    public var mediaFrame: CGRect { get }
    public func reset(animated: Bool)
    public func flingOut(completion: @escaping () -> Void = {})
}
public struct DetailTopInfo: View {
    public init(photo: Photo, byteSize: Int64?, isCover: Bool, originalProgress: Double? = nil,
                onToggleCover: @escaping () -> Void, onInfo: @escaping () -> Void = {})
}
public struct DetailActionBar: View {
    public init(isFavorite: Bool, isMarkedForDelete: Bool, onFavorite: @escaping () -> Void,
                onShare: @escaping () -> Void, onKeep: @escaping () -> Void, onDelete: @escaping () -> Void)
}
public struct DetailInfoCard: View { public init(details: PhotoDetails?) }
public struct PhotoDetailScreen: View {
    public init(photo: Photo, store: AtelierStore, media: MediaServices, sensory: Sensory, isMarkedForDelete: Bool,
                onDismiss: @escaping () -> Void, onKeep: @escaping () -> Void, onDelete: @escaping () -> Void)
}

@MainActor public final class VisionSimilarIndex: SimilarIndexing {
    public init(thumbnails: ThumbnailLoader, cacheDirectory: URL? = nil)
    public func groups(for photos: [Photo], progress: @escaping @MainActor (Double) -> Void) async -> [SimilarGroup]
    public func group(of photoID: String) -> SimilarGroup?
    public func clearCache() async
    public private(set) var lastStats: Stats
}
public struct PhotoWheelLab: View  { public init(options:store:media:sensory:) }
public struct PhotoDetailLab: View { public init(options:store:media:sensory:) }
```

实现要点：

- 转盘用部件 A 的 `OrbitalWheelView`，`Stage.night`，几何用默认值，`itemBox` 按照片比例（竖图约 0.30u × 0.535u，横图宽不超过 0.48u），视频项 `rasterizesItems = false`。标签始终保留日期和文件大小。相似组内有可对比的另一张时，增加「对比 N 张相似照片」，点当前项的标签进入对比。角标：封面黄胶囊、星标（收藏或组内最清晰）、视频时长。
- 右拖删除：在选中卡片上加自己的 `UIPanGestureRecognizer`（只在横向越过阈值时开始），和 `wheel.panRecognizer` 互斥。红光、垃圾桶、染红、过阈值（约 0.22u）一次触感；松手飞出后 `deleteQueue.mark`、`sensory.sound.playDelete()`、`haptics.bookThud(heavy: true)`，然后 `wheel.reloadData(selecting:)` + `wheel.animateShift(fromIndex: i, initialShift: 1)`（REPORT-D 的位移规则）。REPORT-D 已知问题第一条（删除那一帧重画槽位）在 iOS 上要避免：槽位内容随下标整体挪位，不重新栅格化。
- 详情转场在转盘内部做：卡片从 `wheel.itemPose(at:in:)` 飞到 `DetailLayout.screenPose(of: mediaFrame, ...)`，其余卡片和标签淡出（可加模糊，只在转场期间），到位后换成 `ZoomableMediaView`，顶部信息和操作栏淡入；关闭时从 `onDismiss` 交出的位置飞回卡片。转场可打断。
- 详情：从 1 倍起就能双指捏合；1–5 倍；双击 1 ↔ 2.5 倍；放大后才取原图（`FullImageLoader.original`，iCloud 进度显示在 `DetailTopInfo`）；视频用 `AVPlayerLayer`，播放器提前建或复用（REPORT-D 已知问题第二条）；分享走 `exportFile`；拍摄参数走 `details(for:)`。
- 相似分组：`VisionSimilarIndex` 用 Vision 的 feature print（iOS 18 的 `GenerateImageFeaturePrintRequest`）在 256 px 本地缩略图上算向量，`SimilarClustering.cluster` 只比较 10 分钟内的照片，清晰度用 `SimilarClustering.sharpness(luma:)` 选 `bestID`；向量按「id + 修改时间」缓存到 Application Support（量化成 Int8）。相似阈值用演示相册的连拍和真实连拍调，写进报告。
- 右上排序按钮锚定三项浮层。默认推荐，依次按相似组非最佳项（8）、截图（4）、长视频（2）、大文件（1）累加本地分数，同分按日期降序。大小排序将未知项置于末尾。切换时按 ID 保留当前项，用 `OrbitalWheelView.reloadData(selecting:animatingReorder:)` 和现有补位弹簧移动、插入和移出槽位，减弱动态效果时直接换序。
- 对比从当前项和组内另一张开始，优先选当前项之外的最佳项。iPhone 直握上下排，横握和 iPad 全屏左右排。两张图只取本机可用版本，共享缩放和平移，手势与帧更新留在 UIKit 图层。标出更清晰和文件更大的一张。点「留这张」将另一张加入 `DeleteQueue`，回到转盘后可撤销。
- 待删胶囊：「待删 3 项 · 将腾出 12 MB」。已知量来自 `deleteQueue.pendingBytes`，部分大小未知时显示已知下限。展开为「撤销上一项」和红色「移到最近删除」。
- 离开时队列不空：先 `onCommitDeletes()`，紧接着 `onBack()`；系统确认框由集成方在根上处理（见 §7）。

验收要点：

1. 静态对照 `f_76.5.jpg`：纯黑、卡片和标签各在弧上、选中项正立、▶ 指针、日期和大小标签、角标位置、卡片不重叠。
2. 手感同部件 A（快甩转过多张并吸附、按住即停、慢拖跟手）。
3. 右拖删除对照 `sheet_05.jpg` 76–83 秒：红光、垃圾桶、染红；过阈值飞出、后面补位有动画；没过阈值弹回；拖过去再拖回来不删；删除那一帧不掉帧。
4. 待删胶囊计数和跳动；撤销把照片放回原位并选中；「移到最近删除」触发 `onCommitDeletes`。
5. 详情转场：卡片连续放大归正到 `DetailLayout` 的位置，其余淡出；关闭原路返回；中途能反向。
6. 详情操作：删除、留着、收藏（系统相册里同步变化）、设封面、分享；视频进入即播、循环、进度条、暂停；捏合、双击、放大后拖动有边界；iCloud 原图有进度、关掉设置开关后不下载。
7. 排序浮层三项勾选、换序进出场、当前项保持居中。相似组标签可进入对比，按设备姿态排布，捏合和平移同步，「留这张」和撤销可往返验证。
8. iPhone 横屏对照 `f_107.5.jpg`、`f_110.5.jpg`；`-repeat` 到 1000 张以上连续快甩无 hitch。

### 部件 E：封面选择、设置、时间轴、权限页、空状态（FPPages）

对应 Android：`docs/tasks/E-picker-settings-timeline.md`、`REPORT-E.md`（贴纸工坊、年度影集不移植，见 §10）。

| 文件 | 内容 | 现状 |
|---|---|---|
| `CoverPickerScreen.swift` | `CoverPickerScreen` | **占位**：一张封面 + 书脊色 + 确认 |
| `SettingsScreen.swift` | `SettingsScreen` | **占位**：系统 List，开关可用 |
| `TimelineScreen.swift` | `TimelineScreen` | **占位**：LazyVGrid |
| `PermissionScreen.swift` | `PermissionScreen`、`EmptyLibraryScreen` | 简版可用 |
| `CleanupScreens.swift` | `CleanupCategoryScreen`、`CleanupStatsScreen`、`RecentlyDeletedScreen` | 清理分类、记录热力图、系统回收说明 |
| `PagesLab.swift` | `PagesLab`（`-screen picker / settings / timeline / permission [-denied 1] / empty [-limited 1]`） | 可用 |

公开签名：

```swift
public struct CoverPickerScreen: View {
    public init(book: BookCollection, bookIndexHint: Int, store: AtelierStore, thumbnails: ThumbnailLoader,
                sensory: Sensory, onDone: @escaping () -> Void)
}
public struct SettingsScreen: View {
    public init(store: AtelierStore, library: MediaLibrary, thumbnails: ThumbnailLoader, appVersion: String,
                onBack: @escaping () -> Void, onManageLimitedAccess: (() -> Void)? = nil,
                onOpenCleanupStats: (() -> Void)? = nil, onOpenRecentlyDeleted: (() -> Void)? = nil)
}
public struct TimelineScreen: View {
    public init(photos: [Photo], thumbnails: ThumbnailLoader, onBack: @escaping () -> Void,
                onOpenPhoto: @escaping (_ photo: Photo, _ cellFrame: CGRect) -> Void)
}
public struct PermissionScreen: View {
    public init(access: LibraryAccess, onRequest: @escaping () -> Void, onOpenSettings: @escaping () -> Void)
}
public struct EmptyLibraryScreen: View {
    public init(access: LibraryAccess, onChooseMore: (() -> Void)? = nil)
}
public struct PagesLab: View { public init(page: String, options:store:media:sensory:) }
```

实现要点：

- 全部 `Stage.paper`，只用 `StageIconButton` / `StagePill` 做边角控件，大字小标题，不用卡片套卡片。iPhone 横屏整页 `StageUpright` 转正（时间轴和设置可以不转，写进报告）；iPad 上内容区限宽居中。
- 封面选择：两列候选（`CoverFaceView`，当前封面 + 5 张 + 「自定义」），选中的右下角绿色对勾；8 个书脊色圆点；「换一批」；自定义从这本书全部照片的 4 列网格里选。确认写 `store.saveCoverConfig`，选中默认封面时 `customPhotoID = nil`。首页那本书立刻更新（首页读同一个 store）。
- 设置：手感（声音、触感）、原图（放大时下载 iCloud 原图，默认开）、清理记录和最近删除说明、相册数量（「1,234 张照片 · 56 个视频」，仅部分访问时加「选择可访问的照片」）、我的翻页书（新建：起名、书脊色、多选照片；删除要 4 秒内点两次）、关于（版本号、开源协议 GPL-3.0、「所有处理都在这台设备上完成。FliPhoto 自己不联网。」——打开 iCloud 原图开关时，下载由系统照片服务完成，文案要写准确）。
- 清理分类显示全部、相似照片、截图、长视频、大文件、连拍。直接可知的数量先显示，文件大小异步统计。依赖大小或相似结果的数量显示统计状态，空分类置灰并说明。有部分大小不可用时显示已知下限。
- 清理记录顶部显示累计字节数和已清理项目数。热力图每年一行、每月一列，未清理为浅灰，已清理按原有项目比例分四档。基数在成功提交前采集，保留已记录基数并纳入后来新增的项目。无项目且无记录的月份留空，点有数据的格子打开该月转盘。设置另提供最近删除与 30 天恢复说明。
- 时间轴：**已定**用 `UICollectionView` + compositional layout（4 列正方形、2 pt 间距、月份标题 pinned boundary supplementary 吸顶），`UIViewRepresentable` 包起来；cell 只放一个缩略图 layer，复用时取消请求；视频格右下角时长；右侧可拖的快速滚动手柄带年月气泡（建议按月份累计高度定位，避开 REPORT-E 里「按项数算导致不匀速」的问题）。
- 权限页：`ClosedBookView(.blank(year:))` 当主视觉；未询问时「把相册变成一本本能翻的书」/「照片只在这台设备上处理，不会上传。」/「允许访问相册」；拒绝后说明换成去系统设置打开，按钮「去设置」；受限（家长控制）时不显示按钮。
- 空状态：「相册里还没有照片。」；仅部分访问时加「选择更多照片」。

验收要点：

1. 封面选择对照 `f_130.5.jpg`：整页、两列、候选带年份、选中打勾、末尾自定义、下面书脊色；确认后重进保持；换一批出不同候选。
2. 设置各项齐全，开关生效并持久化（`store` 的 JSON），自定义书新建和删除可用，iCloud 开关影响详情（和 C+D 联调）。
3. 时间轴按月分组、吸顶、视频时长；`-repeat 20` 两千张以上快速滚动无 hitch；不做线性查找。
4. 权限页三种状态、空状态两种状态的截图。
5. 文字全中文，只用共享控件。

## 7. 集成任务（App 壳，F）

对应 Android：`docs/tasks/F-integration.md`、`REPORT-F.md`（转场的分段时长和性能表），以及 `G-perf-cleanup.md` 里和平台无关的部分（开源前清理）。

现在的 App 壳是**骨架**：`AppModel` 建好全部服务，`RootView` 按权限显示权限页 / 空状态 / 首页，路由是一个 `[Route]` 栈，换屏没有转场。集成任务在此基础上做：

1. **路由**：首页 → 书 → 照片转盘（→ 转盘内的详情）；首页 → 时间轴 → 详情；首页「清理」→ 清理分类 → 对应转盘；书「清理八月」→ 直接打开当月转盘；设置 → 清理记录 → 从热力图打开对应转盘；设置 → 最近删除说明；相册清空后首页仍可打开设置；书「全部照片」→ 这本书的转盘；首页长按 → 封面选择；首页 → 设置。返回：每层有返回按钮，另加 iOS 的左缘右滑返回（在根上的覆盖层里做，书和转盘这两层要能和转场共用同一套动画，可中途反向）。
2. **状态保留**：`HomeWheelState` 和每本书的 `BookState`（`AppModel.bookState(for:)`）放在 `AppModel` 里，回来时停在原来那本书、原来那个月；`BookScreen` 的 `bookIndexHint` 传这本书在书架里的真实下标（封面颜色和首页一致）。
3. **三段转场**（全部可打断，转场中不响应点击，两屏同时存在时不要都在做逐帧工作）：
   - 首页 → 书：从 `HomeWheelState.bookPose(bookID:)` 起飞，用 `CoverRenderer.closedBook` 画的图飞到 `onSpreadPlaced` 报的矩形，转正、放大，和封面跨页交叉淡化；其余书和标签向左滑出淡出；书页面控件淡入；约 450 ms 弹簧收尾。停一拍（约 200 ms）后 `state.flipTo(目标月)`（今年翻到本月，往年翻到一月），用户触摸就交出控制。声音由书引擎自己发，不要重复调用；飞到中央落定那一下可以加一次 `haptics.bookThud()`。返回：书合上（`flipTo(0)`），飞回转轮原位（`hiddenBookID` 在飞行期间隐藏转轮上那本）。
   - 月历 → 照片转盘：黑幕从底部升起（约 260 ms），中央是年份（numeral，白色）和「8月22日」（那个月的主题色）；停约 400 ms，两行字上移淡出，转盘淡入；返回时转盘淡出、黑幕落下。这段时间预取转盘的缩略图（`thumbnails.prefetch`）。
   - 转盘 → 详情：部件 C+D 在转盘内部完成，集成方只确认。
   - 时间轴、设置、封面选择：从右侧推入（约 300 ms），返回推出。不用整屏淡入淡出。
4. **权限流程**：首次启动显示 `PermissionScreen`；点「允许访问相册」→ `media.library.requestAccess()`（系统弹框，读写权限）；`.full` / `.limited` 进首页（`reload()`）；`.denied` → 「去设置」打开本应用的系统设置页；从设置回来时 `refreshAccess()`（监听 `scenePhase` 变成 active）；`.limited` 在设置和空状态里给「选择可访问的照片」（`PhotoKitSource.presentLimitedLibraryPicker`，Info.plist 已关掉系统自动弹的提示）。
5. **删除提交**：`PhotoWheelScreen.onCommitDeletes` → `AppModel.commitDeletes(limitingTo:)`（已写好：`media.deleter.commit`，系统确认框出现在当前窗口上；确认后按项目拍摄月份更新清理记录，书架同步更新；取消时队列保留）。转盘的 `onBack` 紧跟着来，所以确认框不能挂在转盘上。测试时不要在系统确认框里点「删除」（只用演示相册或专门的测试照片验证确认后的路径，`DeleteQueue.settleConfirmed` 已有单元测试）。
6. **设置的副作用**：声音、触感开关已经在 `RootView` 里同步到 `Sensory.apply`；iCloud 开关由 `FullImageLoader` 每次请求时读取，不需要额外接线。
7. **方向和窗口**：`AppDelegate` 返回 `orientation.supportedInterfaceOrientations`，`SceneAdopter` 在首次出现和窗口尺寸变化时调 `orientation.adopt(scene)`（折叠屏展开时策略切换）。状态栏：纸面页深色图标，夜色页浅色图标（按当前顶层页面的氛围设 `preferredColorScheme` 或 `UIViewController` 的 `preferredStatusBarStyle`）。
8. **iPad**：所有页面在 split view 的窄窗口（约 320 点宽）到 12.9 寸全屏都可用；`StageSizeClass.medium / large` 下转轮、书、转盘的摆法由各部件给出，集成方统一检查。只有一个窗口（Info.plist 关了多场景），台前调度可以缩放。
9. **收尾**：删掉各 target 里不再用的占位代码；`README`（iOS 段落：怎么构建、怎么装、不签名 IPA 怎么自己签）；`THIRD_PARTY.md` 里补一句 iOS 也打包了哪些文件。iOS 用的和 Android 是同一批文件：`PlayfairDisplay.ttf`（SIL OFL 1.1），翻书音效（Kenney「RPG Audio」，CC0），`sfx_trash_whoosh.wav`（本项目合成），`tex_paper.png` / `tex_cloth.png`。最后这两张纹理在 `THIRD_PARTY.md` 里标着「来历待确认」，开源前要和 Android 一起解决。协议由仓库根目录的 `LICENSE`（GPL-3.0）覆盖，`ios/` 不另放。

## 8. 构建、调试、验证

```bash
# 必须通过的构建（模拟器、不签名）
xcodebuild -project ios/FliPhoto.xcodeproj -scheme FliPhoto -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build

# 地基和纯逻辑的单元测试（macOS）
cd ios/Packages/FliPhotoKit && swift test

# 包单独为 iOS 模拟器编译（部件开发时最快的类型检查）
cd ios/Packages/FliPhotoKit && xcodebuild -scheme FliPhotoKit -destination 'generic/platform=iOS Simulator' build CODE_SIGNING_ALLOWED=NO

# 模拟器：构建、安装、带参数启动并截图（需要已装的 iOS 模拟器运行时）
ios/scripts/sim.sh run -demo 1 -screen home
ios/scripts/sim.sh run -demo 1 -screen book -page 8 -orient left
ios/scripts/sim.sh launch -demo 1 -repeat 6 -screen home
ios/scripts/sim.sh launch -demo 1 -screen cleanup
ios/scripts/sim.sh launch -demo 1 -screen stats             # 加 -empty 1 验证无清理记录
ios/scripts/sim.sh launch -demo 1 -screen compare -orient left
ios/scripts/sim.sh launch -demo 1 -screen trash
ios/scripts/sim.sh shot home_idle
ios/scripts/sim.sh record fling 5
ios/scripts/sim.sh log

# 不签名的 IPA（Release，真机架构）
ios/scripts/ipa.sh            # → ios/build/FliPhoto-0.9.2-unsigned.ipa
```

签名：工程里没有开发团队（`DEVELOPMENT_TEAM` 为空），模拟器构建不需要签名；真机构建传 `CODE_SIGNING_ALLOWED=NO` 得到不签名的 `.app`，`ipa.sh` 打成 IPA。要装到自己的手机上，用自己的 Apple ID 在 Xcode 里选团队，或者用侧载工具重签。bundle id 固定 `app.fliphoto`。

版本：`MARKETING_VERSION = 0.9.2`，`CURRENT_PROJECT_VERSION = 902`，和 Android 一致。

## 9. 用户已拍板的决定（在代码里的位置）

1. **iCloud 原图**：缩略图、转轮、书页一律 `isNetworkAccessAllowed = false`（`PhotoKitSource.thumbnailOptions`，`MediaImageRequest.Quality.thumbnail`）；只有详情放大时按需取原图，带进度、可取消（`FullImageLoader.original`，`MediaImageRequest.Quality.full(allowNetwork:)`）；设置开关 `AtelierStore.iCloudOriginalsEnabled`（默认开），`MediaServices` 把它接进 `FullImageLoader`。应用自己没有任何网络代码。
2. **收藏**：和系统相册双向同步，读 `PHAsset.isFavorite`（`Photo.isFavorite`），写 `PHAssetChangeRequest.isFavorite`（`MediaLibrary.setFavorite`）；`AtelierStore` 不存收藏；「收藏」这本书由 `BookShelf` 按 `isFavorite` 生成。
3. **删除**：只有 `PHAssetChangeRequest.deleteAssets`（`PhotoKitSource.delete`），进系统「最近删除」，用户在系统确认框里取消时返回 false、队列保留。没有永久删除路径。
4. **协议和签名**：GPL-3.0；工程支持 `CODE_SIGNING_ALLOWED=NO` 构建，`scripts/ipa.sh` 出不签名 IPA；bundle id `app.fliphoto`。
5. **时间轴**用 `UICollectionView`（compositional layout），**相似照片**用 Vision feature print：分别在部件 E 和部件 C+D 里实现，接口见 §6。

## 10. 和 Android 的有意差异

| 项 | Android | iOS | 原因 |
|---|---|---|---|
| 照片 id | MediaStore `Long` | PhotoKit `localIdentifier`（`String`） | 平台的唯一键；所有接口里的 id 都是 `String` |
| 文件大小 | 读库时一起拿到 | `ByteSizeIndex` 异步取并缓存 | PhotoKit 没有便宜的大小字段 |
| 收藏 | 应用自己存 | 系统相册收藏 | 用户决定（§9） |
| 删除确认 | `createTrashRequest` 系统框 | `deleteAssets` 系统框，进「最近删除」 | 平台对应物 |
| 音频会话 | 媒体音量 | `.ambient`：跟随静音键、和别的音乐混音 | iOS 习惯：静音键打开时翻书不该出声；`SoundEngine.SessionPolicy.playbackMixing` 可切回「静音键下也响」 |
| 触感 | 振动波形 | `UIFeedbackGenerator`（selection / impact 各强度） | 平台对应物；映射表在 `HapticPlan` |
| 方向锁 | 无视系统方向锁 | 尊重方向锁（锁定时不转内容） | iOS 习惯；`UIDevice` 在方向锁打开时不报横屏 |
| iPad / 折叠屏 | 只有手机 | iPad 跟随系统旋转、支持分屏和台前调度 | 新平台 |
| 图标 | Material 图标 | SF Symbols | 平台习惯 |
| 相似向量 | MobileNetV3 | Vision feature print | 用户决定，系统自带，无模型文件 |
| 中文字体粗细 | 粗体中文字体 | PingFang SC 最粗只有 Semibold | 系统字体所限，不打包中文字体 |
| 封面 `layout` 字段 | 有 | 去掉 | 4.0 只有一种封面设计 |
| 月份便签、贴纸工坊、年度影集（视频导出） | 有 | 不移植 | 不在这次四个部件的范围里，以后单独立项 |
| 返回 | 系统返回键 | 返回按钮 + 左缘右滑 | 平台习惯 |
| 仅部分访问 | Android 14 部分照片 | `.limited` + 应用内「选择可访问的照片」 | 平台对应物，关掉了系统自动弹的提示 |
