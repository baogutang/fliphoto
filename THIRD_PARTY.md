# 第三方内容与许可证

FliPhoto 本身以 GPL-3.0 发布（见 `LICENSE`）。不是本项目自己写的代码、字体和声音都列在这里；本项目自己生成的素材也写明了是怎么生成的。

iOS / iPadOS 随包分发同一份 Playfair Display 字体（`PlayfairDisplay.ttf`）、上述 Kenney 翻书音效、项目合成的 `sfx_trash_whoosh.wav`，以及 `tex_paper.png` 和 `tex_cloth.png` 两张纹理。

## 和 GPL-3.0 的关系

- **Apache 2.0**（全部 Gradle 依赖、Gradle Wrapper）：可以并入 GPL-3.0 的作品（Apache 2.0 与 GPLv3 兼容，与 GPLv2 不兼容）。
- **CC0 1.0**（Kenney 音效）：放弃版权，没有限制。
- **SIL OFL 1.1**（四个字体）：字体以独立文件原样打包、不与程序代码合并，属于和 GPL 程序一起分发的聚合，这是常见做法。需要遵守的只有 OFL 本身：保留版权和许可声明，不单独出售字体，修改后的字体不能再叫保留的字体名。
- **本项目生成的素材**（`sfx_trash_whoosh.wav`、`bgm_atelier_warm.wav`、`tex_paper.png`、`tex_cloth.png`、小组件的月份插画、搁板纹理、示例照片和预览图、图标）：没有用到第三方素材，随本项目按 GPL-3.0 分发。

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
| `bgm_atelier_warm.wav` | 本项目用 `scripts/assets/make_bgm.py` 合成：12 秒无缝循环的暖色电钢琴（C 大调，80 BPM，Fmaj9–Em7–Dm9–Cmaj9），44.1 kHz 单声道 16 位。脚本只用 Python 标准库、没有随机数，每次生成的文件逐字节相同 | 本项目自有 |

Kenney 素材地址：https://kenney.nl/assets/rpg-audio

## 贴图（`app/src/main/res/drawable-nodpi/`）

| 文件 | 说明 |
|---|---|
| `tex_paper.png` `tex_cloth.png` | 512×512 灰度纸纹、书布纹（叠加混合用，平均 50% 灰）。2026-12-08 由本项目用 `scripts/dev/codex-art.sh` 交给 Codex 的内置出图工具生成：只给了文字要求（无参考图），出图后由 Codex 拉平光照、融合四边以便平铺，得到 1024×1024 的原图，再缩成 512×512。核对结果：仓库里的两个文件与出图工作目录里的 `tex_paper_final.png`、`tex_cloth_final.png` 逐字节相同；把 1024 原图缩到 512 后与成品逐像素比较，中心区域相关系数 0.99 以上（纸纹四边因融合处理略有不同）；两次出图的运行记录里都是内置出图工具生成的文件被复制成原图。出图要求和过程文件不在仓库里 |
| `widget_month_01.webp` … `widget_month_12.webp` | 照片月历小组件左下角的 12 张时令花草插画（一月松枝南天竹、二月梅、三月桃花、四月樱、五月铃兰芍药、六月绣球、七月荷、八月向日葵、九月葡萄、十月枫叶柿子、十一月银杏橡果、十二月山茶），透明底，448×448 有损 WebP（带透明通道）。2026-12-09 由本项目用 `scripts/dev/codex-art.sh` 交给 Codex 的内置出图工具生成：只给了文字要求（无参考图；水粉 / 水彩植物画风格，无文字、无边框、无签名），出图工具生成的文件被缩放、补透明边，得到 1024×1024 的透明 PNG 原图，再由本项目缩成 448×448 转 WebP。运行记录里每张原图都来自内置出图工具的 `generated_images` 目录。出图要求和过程文件不在仓库里 |
| `widget_plank_top.webp` `widget_plank_front.webp` | 书架小组件木搁板的顶面和前沿纹理，1024×96 WebP，左右可平铺。2026-12-09 由本项目用 `scripts/dev/codex-art.sh` 交给 Codex 的内置出图工具生成两张 1536×1024 的橡木纹原图（只给了文字要求，无参考图；运行记录里两张原图都是内置出图工具生成的文件被原样复制），再由本项目各截一条横带、首尾交叉淡化成可平铺的条，缩成 1024×96 转 WebP。出图要求和过程文件不在仓库里 |

## 小组件预览图与示例照片

| 文件 | 说明 |
|---|---|
| `app/src/debug/assets/widget_samples/photo_01.jpg` … `photo_14.jpg` | 14 张示例照片（海边金毛犬、咖啡馆的猫、雪山湖与樱花、海边白房子、运河夜景、草莓蛋糕、雪山木屋、红叶石径、城市夜景摩天轮、海浪沙滩、笑着抱狗的年轻女子、拉面、油菜花田与小火车、雪地哈士奇），横图 1536×1024、竖图 1024×1536 的 JPEG，**只在 debug 包里**，供小组件实验页和导出预览图用，不进正式包。2026-12-09 由本项目用 `scripts/dev/codex-art.sh` 交给 Codex 的内置出图工具生成：只给了文字要求（无参考图；要求原创、写实、无文字、无商标和品牌、无著名地标、无可辨认的真人，人物只能是虚构的普通人且最多两张），出图工具生成的文件被复制成原图，再由本项目重新压缩成 JPEG。运行记录里每张原图都来自内置出图工具的 `generated_images` 目录。出图要求和过程文件不在仓库里 |
| `ios/FliPhotoWidget/Art/widget_sample_01.jpg` … `widget_sample_14.jpg` | iOS 小组件的示例照片（小组件库预览、还没有快照时的占位），就是上一行的 14 张示例照片换了编号（逐张比对缩略图，相关系数 1.0），其中 4 张保持 1536×1024，其余缩到长边 760 后重新压缩成 JPEG，随 iOS 小组件扩展打包。来源同上：2026-12-09 由本项目用 `scripts/dev/codex-art.sh` 交给 Codex 的内置出图工具生成，没有用到第三方图片 |
| `app/src/main/res/drawable-nodpi/widget_preview_*.webp`（以及 `drawable-night-nodpi`、`drawable-zh-nodpi`、`drawable-zh-night-nodpi` 下的同名文件） | 小组件选择器里的预览图（宽的 1020×510，方的 510×510）。由小组件自己的绘制代码画出（debug 包实验页 `-e screen widgets -e export 1` 导出），照片部分只用上面的示例照片，插画和纹理是上表的贴图，书名、日期等文字来自本项目的字符串和 Playfair Display 字体；月历有英文 / 简体 × 浅色 / 深色四张，两个“那年今日”有英文 / 简体两张（照片铺满，深浅色相同），书架一张（只有年份），转成 WebP |

以上素材没有用到第三方图片，随本项目按 GPL-3.0 分发。

## 图像嵌入模型（`app/src/main/assets/models/`）

| 文件 | 来源 | 许可证 |
|---|---|---|
| `mobilenet_v3_embedder.tflite` | MediaPipe 发布的 MobileNetV3 图像特征模型（相似照片） | Apache-2.0（见模型元数据） |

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
| `androidx.exifinterface:exifinterface` | 1.3.7 | Apache 2.0 |
| `androidx.media3:media3-exoplayer`、`media3-ui` | 1.5.1 | Apache 2.0 |
| `io.coil-kt:coil-compose`、`coil-video` | 2.7.0 | Apache 2.0（间接带入 OkHttp、Okio，均为 Apache 2.0；应用没有网络权限，用不上网络） |
| `org.jetbrains.kotlinx:kotlinx-coroutines-android` | 1.9.0 | Apache 2.0 |
| Kotlin 标准库 | 2.0.21 | Apache 2.0 |

构建用到的插件和工具：Android Gradle Plugin 8.7.3、Kotlin Gradle Plugin 2.0.21（含 Compose 编译器插件）、Gradle Wrapper 8.11.1（`gradlew`、`gradle/wrapper/`），都是 Apache 2.0。
