# 官网待补的真实截图

官网里有 5 个手机框，现在放的是用 HTML/CSS 画的界面示意（里面的照片是 Unsplash 图库照片，见 `THIRD_PARTY.md`），可以直接上线。
拿到真机截图后，按下面的表补进来即可。

## 统一要求

- 尺寸：竖屏 **1080 × 2400 px**（20:9），手机框按这个比例做的；别的 20:9 尺寸也行，会等比缩放。
- 格式：WebP（质量 85 左右）或 PNG，单张最好控制在 250 KB 以内。
- 照片内容：**不能出现真实用户的照片**，包括你自己的家人朋友。用一套专门的演示相册：风景、食物、物件、宠物背影这类，没有人脸、车牌、门牌、聊天记录、可辨认的住址。导出前去掉 EXIF。
- 状态栏：用系统演示模式（时间固定、满电、无通知图标），例如：
  `adb shell settings put global sysui_demo_allowed 1`，再用 `adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 1008` 等命令固定时间、电量和信号。
- 语言：App 目前只有中文界面，所以截图只给中文页用；英文页继续用已经翻译好的示意图，等 App 有英文界面后再补 `-en` 版本。

## 清单

| 文件名 | 画面 | 方向 | 尺寸 | 主题 | 替换哪个框 |
| --- | --- | --- | --- | --- | --- |
| `book-portrait-zh.webp` | 打开一本书，停在八月的月历跨页（左页月份大字和月份索引，右页日期格里有照片、张数角标），底部有「清理八月」 | 竖屏 | 1080 × 2400 | 浅色（纸面背景） | `data-shot="book-portrait"` |
| `photo-detail-zh.webp` | 照片转盘里点开一张后的详情页：顶部日期和「封面」按钮，中间是照片，底部收藏、分享、留着、删除 | 竖屏 | 1080 × 2400 | 深色（纯黑） | `data-shot="photo-detail"` |
| `cover-picker-zh.webp` | 长按书本后的「选择封面」：2 × 2 候选封面（其中一张打勾），底部 8 个书脊色 | 竖屏 | 1080 × 2400 | 浅色 | `data-shot="cover-picker"` |
| `timeline-zh.webp` | 时间轴：按月份分组的照片网格，至少露出一个月份标题和几个视频时长角标 | 竖屏 | 1080 × 2400 | 浅色 | `data-shot="timeline"` |
| `settings-zh.webp` | 设置页：「手感」里的声音和触感开关、「已腾出的空间」、相册统计、关于 | 竖屏 | 1080 × 2400 | 浅色 | `data-shot="settings"` |

翻页演示和照片转盘演示是能玩的交互，不用截图替换。

## 怎么换

截图放进本目录（`site/assets/shots/`），然后在 `site/index.html` 里找到对应的 `<figure class="shot" data-shot="…">`，
把里面整个 `<div class="screen" …>…</div>` 换成一张图，`figcaption` 保留：

```html
<figure class="shot" data-shot="settings">
  <div class="phone">
    <img src="assets/shots/settings-zh.webp" width="1080" height="2400" loading="lazy" decoding="async"
         alt="设置页：声音和触感开关，已腾出 1.2 GB 空间">
  </div>
  <figcaption>…保留原文…</figcaption>
</figure>
```

- `alt` 写画面里实际有什么，可以直接沿用原来 `.screen` 上的 `aria-label`，去掉「界面示意：」几个字。
- 样式已经写好（`.phone > img`），圆角和裁切会自动对上，不需要改 CSS。
- 英文页 `site/en/index.html` 的路径前面要加 `../`，有英文截图时再换。
