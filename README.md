# FliPhoto

FliPhoto 是一个只在手机本地运行的 Android 相册。它把每一年的照片做成一本可以翻的月历书：首页用转轮挑书，书里一页一个月，点某一天就进入那天的照片转盘，在转盘里看照片、往右拖一张标记删除。

版本 0.9.0。官网：https://fliphoto.baogutang.top/

<!-- 截图：待补 -->

## 能做什么

- **首页书架**：每一年一本书，加上收藏和自建的书，排在一个可以甩动的转轮上。可以换封面照片和书脊颜色。
- **月历书**：真实翻页，一页一个月，每天的格子里是那天的照片。打开当年的书会自动翻到本月。
- **照片转盘**：一天、一个月或全部照片排成一圈，甩着看；往右拖一张标记删除，可以撤销；离开时统一交给系统确认，照片进系统回收站。
- **照片详情**：放大看图、播放视频。
- **时间轴**：按月列出全部照片。
- **清理**：首页和书里都能按范围（全部、某个月）进入转盘清理。转盘会标出几张相似的照片，并给其中最清楚的一张加星。
- **年历海报和视频**：把一本书做成海报或一段视频，存进相册。

## 隐私

- 应用**没有任何网络权限**（见 `app/src/main/AndroidManifest.xml`；连依赖库带进来的 `ACCESS_NETWORK_STATE` 也去掉了），不联网、不上传，没有账号、广告和统计。
- 相似照片在手机上直接比较（缩略图的明暗布局和颜色），不用模型。
- 只申请读取照片和视频的权限；Android 14 上只授权部分照片也可以用。
- 删除照片一定经过系统的确认框，照片进系统回收站，不会被直接抹掉。
- 应用自己存在手机上的只有：设置、封面选择和自建的书（SharedPreferences），相似照片的特征缓存（应用私有目录），导出视频时的临时文件。导出的海报、视频存在相册的 `Pictures/FliPhoto`、`Movies/FliPhoto` 里。

## 构建

需要：

- JDK 17 或更高
- Android SDK，compileSdk 35（用 `ANDROID_HOME` 环境变量，或在 `local.properties` 里写 `sdk.dir=...`）

```bash
./gradlew :app:assembleDebug
```

产物在 `app/build/outputs/apk/debug/app-debug.apk`。Gradle 由 Wrapper 自动下载（8.11.1），本机不需要另装。

发布包用 `./gradlew :app:assembleRelease`（APK）或 `:app:bundleRelease`（AAB）：R8 压缩混淆、去掉没用到的资源；工程里没有发布签名，产物是未签名的，需要自己配签名。`perf` 构建类型是同样的发布代码、用本机 debug 签名，可以直接装到手机上量性能（`./gradlew :app:assemblePerf`，或 `FP_VARIANT=perf scripts/dev/fp ...`）。

## 安装

手机打开 USB 调试或无线调试后：

```bash
adb install -r app/build/outputs/apk/debug/app-debug.apk
```

需要 Android 11（API 30）或更高版本。第一次打开时会请求读取照片和视频的权限。

## iOS / iPadOS

需要 iOS 或 iPadOS 18 及以上。用带有 iOS Simulator SDK 的 Xcode 构建模拟器版，无需签名。

```bash
xcodebuild -project ios/FliPhoto.xcodeproj -scheme FliPhoto -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

`ios/scripts/sim.sh run -demo 1` 会构建、安装并打开演示相册。可加 `-screen book -page 8 -orient left` 直接查看指定页。纯逻辑测试用 `ios/scripts/sim.sh test`。

装到 iPhone 或 iPad 时，在 Xcode 打开 `ios/FliPhoto.xcodeproj`，选自己的签名团队和设备，再运行 FliPhoto。也可以用 `ios/scripts/ipa.sh` 生成 `ios/build/FliPhoto-0.9.0-unsigned.ipa`，用自己的 Apple ID 重签后安装。

## 目录结构

```
app/src/main/java/app/fliphoto/
  app/          应用入口、路由和返回、三段转场（首页→书、月历→转盘、页面推入）
  home/         首页书架转轮
  wheel/        转轮引擎（首页和照片转盘共用）
  book/         月历书和翻页引擎
  cover/        合着的书：封面、书脊、阴影
  photowheel/   照片转盘、右拖删除
  detail/       照片详情、视频播放
  timeline/     时间轴
  picker/       封面和书脊颜色选择、选照片网格
  settings/     设置、新建书
  onboarding/   权限说明页
  studio/       年历海报和视频
  media/        相册读取、删除队列、相似照片索引
  data/         数据模型、设置存储、图片加载
  export/       视频编码、存入相册
  sensory/      翻页声音和触感
  stage/        视觉规范（颜色、字体、背景、纹理）
app/src/debug/java/app/fliphoto/lab/   调试用的单页入口（只在 debug 包里）
app/src/main/res/                      字体、声音、图标、纹理
branding/icon/                         图标原件（Android、iOS、macOS）
scripts/dev/                           开发脚本：构建和真机调试（fp）、音效生成
scripts/assets/                        素材生成脚本（背景音乐 make_bgm.py）
DESIGN.md                              设计规范
THIRD_PARTY.md                         第三方字体、声音和依赖的许可证，自有素材的来历
```

## 开发脚本

`scripts/dev/fp` 用来构建和在真机上跑调试会话，用法见 `scripts/dev/fp help`。它从环境变量读 `JAVA_HOME`、`ANDROID_HOME`、`GRADLE`（默认用工程里的 `./gradlew`），工程根目录按脚本所在位置推出。

## 许可证

FliPhoto 以 GNU General Public License v3.0（GPL-3.0）发布，全文见 [LICENSE](LICENSE)。

字体、音效、贴图和依赖库的来源与许可证见 [THIRD_PARTY.md](THIRD_PARTY.md)。
