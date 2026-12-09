# 官网真实截图清单

官网里有 5 个手机框（对应 `data-shot="book-portrait"`、`photo-detail`、`cover-picker`、`timeline`、`settings`）。

目前 **5 张简体中文真实截图已全部就位**（保留 `1080 × 2400` PNG 原图，页面实际引用 `648 × 1440` WebP）。
英文页（`site/en/index.html`）现在暂用这 5 张中文截图，并在图注里注明应用内可切换英文界面；**目前还缺 5 张英文界面截图**（App 现已支持英文与简体中文）。

翻页演示和照片转盘演示是交互组件，不需要截图替换。

## 统一要求

- 原图尺寸：竖屏 **1080 × 2400 px**（20:9），手机框按此比例设计；其他 20:9 尺寸也可等比缩放。
- 网页用图：转成 `648 × 1440`（或合适宽度）的 WebP，单张控制在 250 KB 以内，同时在本目录保留 PNG 原图。
- 照片内容：**不能出现真实用户的照片**，包括家人朋友。使用专门的演示相册（风景、食物、物件、宠物等），不含人脸、车牌、门牌、聊天记录或可辨认住址；导出前去掉 EXIF。
- 状态栏：使用系统演示模式（时间固定、满电、无通知图标），例如：
  `adb shell settings put global sysui_demo_allowed 1`，再用 `adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 0941` 等命令固定时间、电量和信号。
- 语言：补齐英文截图时将系统或应用界面切换到英文。

## 待补清单（英文界面截图）

| 目标文件名（WebP） | 画面 | 方向 | 网页尺寸（原图） | 主题 | 替换 `site/en/index.html` 中的框 |
| --- | --- | --- | --- | --- | --- |
| `book-portrait-en.webp` | 打开一本书停在当月的月历跨页（月份大字、月份索引、日期格照片与张数角标），底部清理按钮 | 竖屏 | 648 × 1440（1080 × 2400） | 浅色（纸面背景） | `data-shot="book-portrait"` |
| `photo-detail-en.webp` | 照片详情页：顶部日期、文件大小与「Cover」按钮，中间照片，底部收藏、分享、Keep、Delete | 竖屏 | 648 × 1440（1080 × 2400） | 深色（纯黑） | `data-shot="photo-detail"` |
| `cover-picker-en.webp` | 长按书本后的选择封面页：候选封面网格（其一打勾）与底部 8 个书脊色 | 竖屏 | 648 × 1440（1080 × 2400） | 浅色 | `data-shot="cover-picker"` |
| `timeline-en.webp` | 时间轴：按月份分组的照片网格，至少露出月份标题和视频时长角标 | 竖屏 | 648 × 1440（1080 × 2400） | 浅色 | `data-shot="timeline"` |
| `settings-en.webp` | 设置页：声音与触感开关、已腾出空间、相册统计与清理记录入口 | 竖屏 | 648 × 1440（1080 × 2400） | 浅色 | `data-shot="settings"` |

## 已完成（简体中文界面截图）

| WebP（页面引用） | PNG 原图（保留） | 尺寸 | 对应框 |
| --- | --- | --- | --- |
| `book-portrait-zh.webp` | `book-portrait-zh.png` | 648 × 1440（原图 1080 × 2400） | `data-shot="book-portrait"` |
| `photo-detail-zh.webp` | `photo-detail-zh.png` | 648 × 1440（原图 1080 × 2400） | `data-shot="photo-detail"` |
| `cover-picker-zh.webp` | `cover-picker-zh.png` | 648 × 1440（原图 1080 × 2400） | `data-shot="cover-picker"` |
| `timeline-zh.webp` | `timeline-zh.png` | 648 × 1440（原图 1080 × 2400） | `data-shot="timeline"` |
| `settings-zh.webp` | `settings-zh.png` | 648 × 1440（原图 1080 × 2400） | `data-shot="settings"` |

## 补齐英文截图后怎么换

1. 把 `*-en.png` 原图和转换后的 `*-en.webp` 放入本目录（`site/assets/shots/`）。
2. 在 `site/en/index.html` 里找到 5 个 `<figure class="shot" data-shot="…">`，把 `src` 从 `../assets/shots/<name>-zh.webp` 改为 `../assets/shots/<name>-en.webp`，确认 `width` / `height` 与图片实际尺寸一致，并按实际画面核对 `alt`。
3. 删除每个英文 `figcaption` 里临时说明用的 `<span class="shot-language">Simplified Chinese shown. Switch to English in the app.</span>`（5 处全换完后可顺手检查 `site.css` 里 `.shot-language` 是否还需保留）。
4. 样式（`.phone > img`）已就位，圆角与裁切会自动贴合，不需要改 CSS。
