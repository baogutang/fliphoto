# Security Policy / 安全政策

## Design / 设计

FliPhoto is a local-only app. It declares **no network permission** (see `app/src/main/AndroidManifest.xml`), makes no network connections, and has no accounts, ads or analytics. Photos are read from the device's own library and never leave it. The models used for cut-outs and similar-photo detection are bundled with the app and run on the device.

FliPhoto 是纯本地应用，**没有网络权限**（见 `app/src/main/AndroidManifest.xml`），不联网，没有账号、广告和统计。照片只在本机读取，不会离开手机。抠图和相似照片识别用的模型随应用打包，在本机运行。

## Supported versions / 支持的版本

Security fixes go into the latest release only. / 安全修复只会进入最新的发布版本。

## Reporting a vulnerability / 报告漏洞

Please report vulnerabilities **privately** through GitHub Security Advisories:

1. Open the repository's **Security** tab.
2. Choose **Report a vulnerability**.
3. Describe the problem, the affected version and platform, and how to reproduce it.

Please do not open a public issue or pull request for a vulnerability before it is fixed.

请通过 GitHub Security Advisories **私下**报告：打开仓库的 **Security** 标签页，选择 **Report a vulnerability**，写明问题、受影响的版本和平台，以及复现方法。修复发布之前，请不要用公开的 issue 或 PR 讨论漏洞。

## What to expect / 处理流程

This is a volunteer-run open-source project. We will acknowledge a report as soon as we can, work on a fix, and credit you in the release notes if you wish. / 这是志愿维护的开源项目：我们会尽快确认报告并着手修复，如果你愿意，会在发布说明里致谢。

## Scope / 范围

In scope: the Android and iOS/iPadOS apps in this repository, and the project website under `site/`. Out of scope: vulnerabilities in third-party dependencies that have no effect on FliPhoto (report those upstream), and issues that require a rooted or jailbroken device or physical access to an unlocked phone.

范围内：本仓库里的 Android、iOS/iPadOS 应用和 `site/` 下的官网。范围外：不影响 FliPhoto 的第三方依赖漏洞（请向上游报告），以及需要 root/越狱设备或已解锁手机的物理访问才能利用的问题。
