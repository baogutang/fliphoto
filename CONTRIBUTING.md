# Contributing to FliPhoto

Thanks for your interest in FliPhoto, a local-only photo album for Android and iOS/iPadOS. It is licensed under GPL-3.0; by contributing you agree that your contribution is released under the same license.

A short Chinese summary is at the bottom. / 文末有中文摘要。

## Ground rules

- **No network.** FliPhoto never goes online: no network permission, no analytics, no accounts. Changes that add network access will not be accepted.
- Keep changes focused. One pull request, one topic.
- New third-party fonts, sounds, models or dependencies must be listed with their license in `THIRD_PARTY.md`.

## Building

### Android

Requirements: JDK 17, Android SDK with compileSdk 35 (set `ANDROID_HOME`, or `sdk.dir` in `local.properties`).

```bash
./gradlew assembleDebug        # app/build/outputs/apk/debug/app-debug.apk
./gradlew testDebugUnitTest    # unit tests, if any
./gradlew lintDebug            # lint report in app/build/reports/
```

The Gradle wrapper (8.11.1) downloads Gradle for you. The app targets Android 11 (API 30) and newer.

### iOS / iPadOS

Requirements: macOS with Xcode 16 or newer (Swift 6, iOS 18 SDK).

```bash
# Pure-logic package tests (run natively on macOS)
cd ios/Packages/FliPhotoKit && swift test

# App build without code signing
xcodebuild build \
  -project ios/FliPhoto.xcodeproj \
  -scheme FliPhoto \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO
```

The iOS app is still under development and may not build at every commit.

## Branches

- `main` is the default branch and always holds the latest reviewed work.
- Create your branch from `main`, named `feat/<short-topic>` for features or `fix/<short-topic>` for bug fixes, and open a pull request back into `main`.
- Releases are cut from `main` by tagging; see `docs/RELEASING.md` (written in Chinese).

## Commit messages

- Write commit messages (title and body) **in English only**.
- Use a short imperative title, for example `Fix swipe-to-delete undo on the photo wheel`. Explain the why in the body when it is not obvious.
- **Do not add any AI or tool attribution**: no `Co-Authored-By:` trailers, no "Generated with ..." lines, no tool or model names.
- Pull request titles and descriptions follow the same rules.

## Pull requests

1. Make sure CI passes (Android build and unit tests; iOS package tests and build when `ios/` changes). Lint results are reported but do not block yet.
2. Fill in the pull request template: what changed, how you tested it, on which device and OS version.
3. For UI changes, attach a screenshot or a short screen recording (no private photos).

## Reporting bugs and security issues

- Bugs and ideas: open an issue using the templates.
- Security vulnerabilities: do not open a public issue; follow `SECURITY.md`.

---

## 中文摘要

- **构建**：Android 需要 JDK 17 和 Android SDK（compileSdk 35），运行 `./gradlew assembleDebug`；iOS 需要 Xcode 16 及以上，在 `ios/Packages/FliPhotoKit` 里运行 `swift test`，App 用 `xcodebuild build`（加 `CODE_SIGNING_ALLOWED=NO`）。iOS 部分仍在开发中，个别提交可能编不过。
- **不联网**：不加网络权限、统计或账号相关代码，这类改动不会被接受。
- **分支**：从 `main` 拉出 `feat/<主题>` 或 `fix/<主题>` 分支，开 PR 合回 `main`。
- **提交信息**：标题和正文只用英文；不要加任何 AI 或工具署名，不要加 `Co-Authored-By` 等 trailer。PR 标题和描述同样。
- **第三方资源**：新增字体、声音、模型或依赖，要把许可证写进 `THIRD_PARTY.md`。
- **漏洞**：请按 `SECURITY.md` 私下报告，不要公开提 issue。
