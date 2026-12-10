# 发版与部署手册

本文说明怎么发布 FliPhoto 新版本，以及仓库所有者要手动做的一次性设置。自动化流程在 `.github/workflows/`：

| 工作流 | 触发 | 作用 |
| --- | --- | --- |
| `ci.yml` | PR、推送到 `main` | Android 构建、单元测试、lint；iOS 包测试和构建。只改 `site/`、文档时不跑重任务 |
| `release.yml` | 推送 `v*` tag | 校验版本、构建并（尽量）签名、生成 `SHA256SUMS.txt`、创建 GitHub Release |
| `pages.yml` | 推送到 `main` 且改了 `site/**`，或手动触发 | 把 `site/` 部署到 GitHub Pages |

## 一、一次性设置（仓库所有者）

### 1. 打开 GitHub Pages

1. 仓库 **Settings → Pages**。
2. **Build and deployment → Source** 选 **GitHub Actions**。
3. **Custom domain** 填 `fliphoto.baogutang.top` 并保存。`site/CNAME` 已经带着这个域名，部署时会一起发布。
4. 到域名服务商的 DNS 里加一条 CNAME 记录：`fliphoto` 指向 `baogutang.github.io`。
5. DNS 生效、GitHub 检查通过后，勾选 **Enforce HTTPS**。
6. 第一次部署：到 **Actions → Deploy site → Run workflow** 手动触发一次，之后改 `site/**` 会自动部署。

### 2. 生成发布用 keystore 并填入 secrets

不填 secrets 也能发版，但 Android 安装包会是未签名的（文件名带 `-unsigned`），不能直接安装。要发可安装的包，先在自己电脑上生成一个发布用 keystore（只做一次）：

```bash
keytool -genkeypair -v \
  -keystore fliphoto-release.keystore \
  -alias fliphoto \
  -keyalg RSA -keysize 4096 -validity 10000
```

按提示设置 keystore 密码、密钥密码和证书信息。注意：

- **妥善备份** keystore 和两个密码（放进密码管理器）。丢了就无法再发布能覆盖升级的新版本。
- **不要提交到仓库**。`.gitignore` 已忽略 `*.keystore` 和 `*.jks`，但还是请把文件放在仓库目录之外。

然后把 keystore 转成 base64，并写入仓库 secrets（**Settings → Secrets and variables → Actions → New repository secret**，或用 `gh secret set`）：

| Secret 名 | 内容 |
| --- | --- |
| `ANDROID_KEYSTORE_BASE64` | keystore 文件的 base64 文本 |
| `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
| `ANDROID_KEY_ALIAS` | 密钥别名，上面例子里是 `fliphoto` |
| `ANDROID_KEY_PASSWORD` | 密钥密码 |

```bash
# macOS：把 base64 复制到剪贴板，再粘贴进 ANDROID_KEYSTORE_BASE64
base64 -i fliphoto-release.keystore | pbcopy

# 或者用 gh（会从文件读取，不会出现在终端历史里）
base64 -i fliphoto-release.keystore | gh secret set ANDROID_KEYSTORE_BASE64
gh secret set ANDROID_KEYSTORE_PASSWORD
gh secret set ANDROID_KEY_ALIAS
gh secret set ANDROID_KEY_PASSWORD
```

四个 secrets 必须**全部**存在才会签名；缺任何一个，工作流会把产物标成 `-unsigned`，并在发布说明最前面写上醒目的警告。

### 3. 其他建议

- **Settings → Actions → General → Workflow permissions** 保持 "Read repository contents"。各工作流自己声明了所需的最小权限。
- 给 `main` 开分支保护，把 `CI` 里的 Android 任务设为必须通过（lint 目前是 `continue-on-error`，不会挡合并）。
- **Security** 里打开 **Private vulnerability reporting**，`SECURITY.md` 和 issue 模板指向的就是它。

## 二、发版步骤

1. 从 `main` 拉出分支（比如 `fix/bump-1.0.0`），修改 `app/build.gradle.kts`：
   - `versionName`：例如 `"1.0.0"`。预发布用 `"1.0.0-rc.1"`、`"1.0.0-beta.1"`。
   - `versionCode`：必须比上一版大（当前 0.9.2 对应 902，建议按 主×10000+次×100+修订 递增，1.0.0 即 10000）。
2. iOS 的版本也一起改（`ios/FliPhoto.xcodeproj` 里的 `MARKETING_VERSION` 和 `CURRENT_PROJECT_VERSION`）。发版校验只对 Android 的 `versionName` 严格检查，iOS 不一致只会给出警告。
3. 提交、开 PR、等 CI 通过后合入 `main`。
4. 在 `main` 的最新提交上打 tag 并推送，tag 必须是 `v` 加上 `versionName`：

   ```bash
   git switch main && git pull
   git tag v1.0.0
   git push origin v1.0.0
   ```

5. 到 **Actions → Release** 看进度，完成后在 **Releases** 页面检查：
   - 产物是否齐全：`FliPhoto-1.0.0-android.apk`、`.aab`、`FliPhoto-1.0.0-ios-unsigned.ipa`、`SHA256SUMS.txt`。
   - 发布说明里有没有"未签名"警告（说明 secrets 没配全）。
   - tag 含 `-rc`、`-beta`、`-alpha` 时，Release 会自动标成预发布。

校验规则与失败处理：

- tag 去掉 `v` 之后必须等于 `versionName`，否则 **Verify tag** 任务失败，不会构建。修好版本后删掉旧 tag（`git push origin :refs/tags/v1.0.0`，本地 `git tag -d v1.0.0`）再重新打。
- iOS 任务失败**不会**阻止 Android 产物发布，发布说明里会写明没有 IPA。Android 任务失败则不发布。
- 同一个 tag 重跑工作流时，如果 Release 已经存在，只会覆盖上传产物，不会改动发布说明。
- 官网的版本号、下载链接在 `site/`，改完合入 `main` 即会自动部署。

## 三、未签名 IPA 怎么自行安装

Release 里的 `FliPhoto-<版本>-ios-unsigned.ipa` 没有任何签名（项目没有 Apple 开发者账号），iPhone 不能直接装。想自己用，需要用**自己的 Apple ID** 重新签名，常见做法：

- **用 Xcode 自己编译**：克隆仓库，打开 `ios/FliPhoto.xcodeproj`，在 Signing & Capabilities 里选自己的 Team，把 Bundle Identifier 改成自己独有的，连上设备运行。这是最稳妥的办法。
- **用侧载工具重新签名安装**：用支持导入 IPA 的侧载工具（用免费 Apple ID 即可），选这个 IPA 安装。免费账号签出来的应用 7 天后会过期，需要重新签名；付费开发者账号是 1 年。
- 设备需要 iOS / iPadOS 18 及以上，并在"设置 → 隐私与安全性"里打开"开发者模式"，首次运行前还要在"VPN 与设备管理"里信任自己的开发者证书。

校验下载的文件：把文件和 `SHA256SUMS.txt` 放在同一目录，运行 `shasum -a 256 -c SHA256SUMS.txt`（Linux 用 `sha256sum -c`）。

## 四、常见问题

- **Release 任务报找不到 build-tools / zipalign**：GitHub 托管的 Ubuntu runner 自带 Android SDK；如果以后换成自托管 runner，需要自己装好 SDK 并设置 `ANDROID_HOME`。
- **iOS 任务提示 Xcode 版本过低**：工程需要 Xcode 16 及以上。把 `runs-on` 改成带有更新 Xcode 的 macOS 镜像，或在任务里用 `xcode-select` 指向已安装的新版本。
- **想撤回一个发布**：先在 Releases 里删除（或改成草稿），再按上面的办法删掉 tag。不要复用已经公开过的版本号发不同的包，递增 `versionCode` 和 `versionName` 重新发布。
