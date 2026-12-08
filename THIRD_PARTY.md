# 第三方内容与许可证

FliPhoto 本身以 GPL-3.0 发布（见 `LICENSE`）。不是本项目自己写的代码、字体、声音和模型都列在这里。标「待确认」的条目，来历或许可证还没有查实，公开发布前需要补齐。

iOS / iPadOS 随包分发同一份 Playfair Display 字体（`PlayfairDisplay.ttf`）、上述 Kenney 翻书音效、项目合成的 `sfx_trash_whoosh.wav`，以及 `tex_paper.png` 和 `tex_cloth.png` 两张纹理。

## 和 GPL-3.0 的关系

- **Apache 2.0**（全部 Gradle 依赖、Gradle Wrapper、`mobilenet_v3_embedder.tflite`）：可以并入 GPL-3.0 的作品（Apache 2.0 与 GPLv3 兼容，与 GPLv2 不兼容）。
- **CC0 1.0**（Kenney 音效）：放弃版权，没有限制。
- **SIL OFL 1.1**（四个字体）：字体以独立文件原样打包、不与程序代码合并，属于和 GPL 程序一起分发的聚合，这是常见做法。需要遵守的只有 OFL 本身：保留版权和许可声明，不单独出售字体，修改后的字体不能再叫保留的字体名。
- **待确认的条目**（`bgm_atelier_warm.wav`、`deeplab_v3.tflite`、`selfie_segmenter.tflite`、`tex_paper.png`、`tex_cloth.png`）：许可证没查实之前，无法判断是否和 GPL-3.0 兼容。

## 字体（`app/src/main/res/font/`）

| 文件 | 字体 | 作者 | 许可证 |
|---|---|---|---|
| `playfair_display.ttf` | Playfair Display（可变字重 400–900） | Claus Eggers Sørensen，© 2017 The Playfair Display Project Authors | SIL Open Font License 1.1，保留字体名 “Playfair Display” |
| `instrument_serif_regular.ttf` | Instrument Serif Regular | Rodrigo Fuenzalida（fragTYPE），© 2022 The Instrument Serif Project Authors | SIL Open Font License 1.1 |
| `instrument_serif_italic.ttf` | Instrument Serif Italic | 同上 | SIL Open Font License 1.1 |
| `jetbrains_mono.ttf` | JetBrains Mono Regular 2.211 | Philipp Nurullin、Konstantin Bulenkov，© 2020 The JetBrains Mono Project Authors | SIL Open Font License 1.1（“JetBrains Mono” 是 JetBrains s.r.o. 的商标） |

以上信息取自各字体文件自带的 name 表。字体原样打包，没有修改。

APK 里另有一个 `res/font/roboto_medium_numbers.ttf`，来自 `androidx.media3:media3-ui` 依赖，不在本仓库里，许可证随该依赖（Apache 2.0）。

## 声音（`app/src/main/res/raw/`）

| 文件 | 来源 | 许可证 |
|---|---|---|
| `sfx_page_lift_1.wav` `sfx_page_lift_2.wav` `sfx_page_lift_3.wav` | Kenney「RPG Audio」里的 bookFlip1–3，用 `scripts/dev/make_real_sfx.py` 剪切处理 | CC0 1.0 |
| `sfx_page_land_1.wav` `sfx_page_land_2.wav` `sfx_page_land_3.wav` | 同上 | CC0 1.0 |
| `sfx_book_open.wav` `sfx_book_close.wav` | Kenney「RPG Audio」里的 bookOpen、bookClose，同一脚本处理 | CC0 1.0 |
| `sfx_trash_whoosh.wav` | 本项目用 `scripts/dev/synth_sfx.py` 合成（只用 numpy，可重新生成） | 本项目自有 |
| `bgm_atelier_warm.wav` | **待确认**。代码注释（`export/BookVideoExporter.kt`）说它是「内置的合成电钢琴循环」，但仓库里没有生成它的脚本，来历无法从工程里查实 | 待确认 |

Kenney 素材地址：https://kenney.nl/assets/rpg-audio

## 机器学习模型（`app/src/main/assets/models/`）

三个模型都在手机本地运行，文件里都带有 MediaPipe 的元数据。

| 文件 | 内容 | 许可证 |
|---|---|---|
| `mobilenet_v3_embedder.tflite` | MediaPipe 发布的 MobileNetV3 图像特征模型（相似照片） | Apache 2.0（模型元数据里写明） |
| `deeplab_v3.tflite` | MediaPipe 发布的 DeepLab v3 图像分割模型（贴纸抠图） | **待确认**：文件里没有写许可证；MediaPipe 模型页标注为 Apache 2.0，发布前请对照模型卡核实 |
| `selfie_segmenter.tflite` | MediaPipe 人像分割模型 selfiesegmentation 256×256（贴纸抠图） | **待确认**：文件里没有写许可证；MediaPipe 模型页标注为 Apache 2.0，发布前请对照模型卡核实 |

## 贴图（`app/src/main/res/drawable-nodpi/`）

| 文件 | 说明 |
|---|---|
| `tex_paper.png` `tex_cloth.png` | 512×512 灰度纸纹、书布纹，代码注释说明是占位图，正式美术会用同名文件替换。仓库里没有生成脚本，**来历待确认** |

## 图标

`branding/icon/` 和 `app/src/main/res/mipmap-*` 里的启动图标是本项目的图标素材（暖金色一套）。自适应图标的前景、背景、单色层由母版图导出，单色层 `res/drawable/ic_launcher_monochrome.xml` 是手画的矢量。

## Gradle 依赖（`app/build.gradle.kts`）

| 依赖 | 版本 | 许可证 |
|---|---|---|
| `androidx.compose:compose-bom`（ui、ui-graphics、foundation、material3、material-icons-extended） | 2025.02.00 | Apache 2.0 |
| `androidx.core:core-ktx` | 1.15.0 | Apache 2.0 |
| `androidx.activity:activity-compose` | 1.10.0 | Apache 2.0 |
| `androidx.lifecycle:lifecycle-runtime-compose` | 2.8.7 | Apache 2.0 |
| `androidx.graphics:graphics-path` | 1.0.1 | Apache 2.0 |
| `androidx.palette:palette-ktx` | 1.0.0 | Apache 2.0 |
| `androidx.exifinterface:exifinterface` | 1.3.7 | Apache 2.0 |
| `androidx.media3:media3-exoplayer`、`media3-ui` | 1.5.1 | Apache 2.0 |
| `com.google.ai.edge.litert:litert`（LiteRT，原 TensorFlow Lite） | 1.2.0 | Apache 2.0 |
| `io.coil-kt:coil-compose`、`coil-video` | 2.7.0 | Apache 2.0（间接带入 OkHttp、Okio，均为 Apache 2.0；应用没有网络权限，用不上网络） |
| `org.jetbrains.kotlinx:kotlinx-coroutines-android` | 1.9.0 | Apache 2.0 |
| Kotlin 标准库 | 2.0.21 | Apache 2.0 |

构建用到的插件和工具：Android Gradle Plugin 8.7.3、Kotlin Gradle Plugin 2.0.21（含 Compose 编译器插件）、Gradle Wrapper 8.11.1（`gradlew`、`gradle/wrapper/`），都是 Apache 2.0。
