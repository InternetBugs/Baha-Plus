# 开发与构建

## 目录

```text
app/lib/core/         数据模型、官网 URL 与桥接校验、简繁搜索
app/lib/data/         状态、公开目录缓存、官方会话适配
app/lib/ui/           共用 Flutter 页面和 Liquid Glass 控件
app/assets/           双语、官网 DOM 适配器、简繁搜索词表
app/android/          Android 平台工程
app/ios/              iOS 平台工程
app/test/             Dart 核心与界面测试
tests/                官网 JavaScript 适配器离线测试
tools/android-local.ps1
tools/windows-debug.ps1
```

## 本地开发

要求 Flutter **3.47.9**、Java 21、Android SDK 和模拟器。玻璃组件锁定 **1.16.1**，要求 Flutter 3.41 以上。工具链、缓存、构建产物与账号会话不提交到仓库；Android SDK、模拟器与 AVD 只用本机全局安装，项目内不保存副本，也不创建 AVD。

全局模拟器与 AVD 由本机 Android SDK 管理，仓库内不创建：

```powershell
emulator -list-avds
emulator -avd <全局 AVD 名称>
adb devices
```

本地构建：

```powershell
$env:FLUTTER_ROOT = 'D:\BahaPlusTools\flutter'
.\tools\android-local.ps1 -Action Check
.\tools\android-local.ps1 -Action Build
.\tools\android-local.ps1 -Action Run -Device emulator-5554
```

本地脚本只读取全局 `FLUTTER_ROOT`、`ANDROID_HOME`（当前为 `D:\BahaPlusTools\flutter` 与 `D:\Android\Sdk`），不再使用项目内 SDK 副本。只有这台电脑的网络需要代理时，才传入 `-ProxyUrl http://127.0.0.1:7890`。该选项不修改系统代理。

默认构建用于当前 x86_64 模拟器的 debug APK，输出到 `artifacts/flutter-local/BahaPlus-debug.apk`。连接 Android 真机时可用：

```powershell
.\tools\android-local.ps1 -Action Build -TargetPlatform android-arm64
```

手机体验使用 release 模式；也可同时包含 ARM64 手机与 x86_64 模拟器架构：

```powershell
.\tools\android-local.ps1 -Action Build -Mode release -TargetPlatform 'android-arm64,android-x64'
```

输出为 `artifacts/flutter-local/BahaPlus-release.apk`，附带 SHA-256 构建记录。当前体验包使用开发签名。

也可以直接使用 Flutter：

```sh
cd app
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
flutter run -d emulator-5554
```

如果 Windows 上的 Android 模拟器在 Impeller OpenGLES 播放时退出，且模拟器支持 Vulkan，可在 `app` 目录用 PowerShell 临时切换后端：

```powershell
$env:BAHA_EMULATOR_VULKAN = 'true'
flutter run --debug -d emulator-5554
```

启动日志出现 `Using the Impeller rendering backend (Vulkan)` 即表示切换成功。同一终端构建的所有 Android debug 包（含集成测试）都会使用该设置，release 包不受影响。运行 `Remove-Item Env:BAHA_EMULATOR_VULKAN` 后重新构建并安装即可恢复 Flutter 默认选择。热重载无法更改已安装包的清单。

双语资源、官网适配器另外检查：

```sh
npm ci
npm run resources:check
npm test
npm run typecheck
```

Windows 桌面 Debug 的工具要求、构建入口及本机验证方法见 [Windows 调试说明](windows-debug.md)。

普通构建统一使用原生 HTTP 播放，不需要播放开关。旧 WebView 播放桥接已删除；
接入边界、既有验证记录和未覆盖范围见[原生 HTTP 播放](native-http-playback.md)。

连接 Android 模拟器后，可单独运行真实网络集成测试：

```sh
cd app
flutter test integration_test/catalog_smoke_test.dart -d emulator-5554 --no-uninstall
flutter test integration_test/native_metadata_smoke_test.dart -d emulator-5554 --no-uninstall
```

该测试使用真实搜索接口及公开番剧资料，并等待主视图与剧集缩略图实际解码，不会主动播放影片或修改追番。保留 `--no-uninstall`，避免 Flutter 测试工具默认卸载应用并清理设备数据；也可使用本地脚本的 `-Action Integration`。测试包使用测试入口，日常体验应重新构建并安装普通 `lib/main.dart` 入口的 APK。

`native_metadata_smoke_test.dart` 另行验证原生目录、搜索和有影片 ID 的详情读取，并断言这些页面没有挂载隐藏 WebView。失败处理、WebView 生命周期及本机内存采样方法见[原生目录与影片资料](native-metadata.md)。

## iOS 与发布

Android 日常开发、打包、模拟器验证均在本地完成。GitHub Actions 的 **Manual release** 只支持手动触发：推送代码、创建标签或 Release 均不会启动构建或发版。不要触发该工作流，直到维护者明确决定发布。

### 云端测试包

GitHub Actions 的 **Manual test build** 默认只构建 iOS 测试包并运行 iPhone 模拟器原生 XCTest；`platform` 可选择 `ios`、`android` 或 `both`。先在所选提交运行 JavaScript、Python 和 Flutter 回归及静态检查，再构建所选平台：Android 为正式 Android 密钥签名的 Release APK，iOS 为未签名 IPA。全部所选检查成功后，`BahaPlus-test-build-版本号` 附件提供对应安装包、SHA-256 校验文件和记录平台、源码提交及运行地址的 `build-info.json`，保留 14 天。未选的平台跳过，不会阻塞最终附件汇总。

测试版本复用现有版本选择规则，默认选择高于现有标签的下一个版本，也可手动指定更高版本。测试构建不创建版本标签或 GitHub Release，不修改 `pubspec.yaml`。Android 使用与正式包相同的签名便于覆盖安装；iOS IPA 仍须另行签名后安装。iOS 的 `ios_build_mode` 可选择 `release`（默认）、`profile` 或真正的 `debug`，文件名和 `build-info.json` 均记录模式；Android 保持 Release。Profile 适合签名后独立启动及真机性能测试；Debug 需要调试器启动和签名的 `get-task-allow` 权限。测试构建开启 `BAHA_DIAGNOSTICS`：允许检查 WebView，并每十秒输出不含媒体 URL 的播放健康信息，包括后端类型、缓冲范围、DOM／弹幕节点和画布像素数；正式发布默认关闭。云端编译和模拟器测试完成后，播放、系统控制中心及后台缓存仍需真机验收。

### 首次配置 Android 签名

正式 APK 使用专用签名密钥。安全保存 keystore 和密码；以后的版本必须使用相同密钥，用户才能直接更新已安装的正式版本。现有本地体验包使用开发签名，与正式签名不同，通常需要卸载后才能安装正式包，卸载可能清除本地应用数据。

1. 使用 Java 的 `keytool` 创建 Android 上传密钥（或使用已有的正式签名密钥），妥善备份 keystore。
2. 将 keystore 文件编码为单行 Base64。例如在 PowerShell 中运行：

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes('C:\安全位置\baha-plus-release.jks')) | Set-Clipboard
   ```

3. 在 GitHub 仓库的 **Settings → Secrets and variables → Actions** 中添加以下 repository secrets：

   | Secret | 内容 |
   | --- | --- |
   | `ANDROID_KEYSTORE_BASE64` | keystore 文件的 Base64 内容 |
   | `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
   | `ANDROID_KEY_ALIAS` | 签名密钥别名 |
   | `ANDROID_KEY_PASSWORD` | 签名密钥密码 |

不要把 keystore、密码或 Base64 内容提交到仓库。发布工作流缺少任何一项时会失败，不会退回使用开发签名。

### 手动发布

1. 确认计划发布的代码已经合并到 `main`。
2. 在 GitHub **Actions → Manual release → Run workflow** 选择 `main`。可在 **版本号** 中填写 `0.5.0` 或 `v0.5.0`；留空则自动选择版本。`release_notes` 可填写整理好的中文更新内容，支持 Markdown；委托 Codex 发版时，由 Codex 根据实际改动整理中文说明并填写。点击运行，操作者需有运行工作流和发布 Release 的仓库权限。
3. 指定版本必须是数字形式的 `主版本.次版本.修订号`，且大于所有已有的同格式版本标签；次版本和修订号须小于 1000，生成的 Android 构建号也须在允许范围内。留空时，工作流以 `app/pubspec.yaml` 的版本作为起点，并根据已有的版本标签自动选择下一个版本（例如从 `v0.3.0` 到 `v0.3.1`）。它在构建前为所选提交创建标签，以避免构建期间工作流变更导致 GitHub 拒绝创建标签。APK 和 IPA 使用相同版本，Android 构建号随版本递增；不会修改仓库文件。
4. 工作流分别在 Linux 和 macOS 构建 Android APK 与 iOS IPA；两端都成功后，核对标签是否仍指向所构建的提交，再创建 Release 草稿并上传附件，完成后发布。Android 使用 `--split-per-abi` 分别生成 `BahaPlus-Android-arm64-v8a.apk`、`BahaPlus-Android-armeabi-v7a.apk` 和 `BahaPlus-Android-x86_64.apk` 三个签名包；Release 同时包含**未签名**的 iOS IPA，SHA-256 校验文件覆盖四个安装包。Release 还包含由 `tools/altsource.py` 依据同一次构建的 IPA 生成的 `AltSource.json`，即 AltStore／SideStore／Feather 应用源；README 中的按钮指向 `releases/latest/download/AltSource.json`，因此每次发版后自动指向新版本，无需修改仓库文件。`Manual test build` 也按相同架构拆分 Android 测试包，文件名为 `BahaPlus-Android-test-<ABI>.apk`，并在 `build-info.json` 中记录架构列表。

发布说明固定包含下载说明，并优先使用 `release_notes` 中整理好的更新内容。留空时，自动列出自上一个正式 Release 以来的非合并提交，保留原始标题；首次发布会列出截至该版本的全部非合并提交。工作流不再调用外部翻译服务。中文翻译与内容整理在发版前由 Codex 完成，依据实际改动描述，区分已实现内容与仍需真机验证的结果。

iOS IPA 需要使用合适的 Apple 证书和描述文件另行签名后才能安装；它不是可直接安装的已签名包，也不代表已完成 iPhone 真机验收。工作流不会上传 App Store 或 TestFlight。

如果构建或发布失败，可能留下已创建的标签或 Release 草稿；下次手动运行会选择下一个未占用版本。请先在 GitHub 检查并处理这些残留，再决定如何重试。构建本身和最终发布都只发生在手动运行工作流后。如果主分支恰好在创建标签前发生变化，该次运行会停止，应从当前 `main` 手动启动一次新运行。

iOS 共用同一 Flutter 前端和玻璃组件。构建 iOS 仍需 macOS、Xcode 和签名环境；Windows 可以维护工程和运行 Dart 测试，不能在本机生成可安装的 iPhone 包。在 Mac 上：

```sh
cd app
flutter pub get
flutter build ios --no-codesign
```

页面与控件一致性由共用 Dart 实现保证，系统键盘、WebView、媒体解码和系统权限界面仍需在目标设备上验收。

已完成的本地检查及待验收项见 [本地验收记录](verification.md)。已在安卓模拟器验证真实正片、主要播放操作与账号资料读取；账号云端写回及 iOS 设备的完整验收尚未完成。片库默认先展示首页目录，并支持在「全部」分组底部按页加载官方完整片库。

## 社区功能验证

留言板读取使用动画疯官方每集留言接口，保留建议排序、时间排序、分页、折叠留言、回复和推嘘操作。通知中心读取官方账号顶栏中的通知与订阅更新，只把已验证的动画剧集链接投影到 Flutter；账号切换会清除上一账号的通知和已读状态。每次冷启动进入主界面时，在账号资料确认后自动刷新一次通知，使未读角标无需打开通知中心即可显示；后台或未登录启动不发起该请求。

账号资料、收藏、观看记录、留言／回复、推嘘与通知统一由 Dart 的 `NativeAccountApi`
和 `OfficialHttpClient` 处理。账号 Cookie 经平台原生 CookieManager 读取，仅保留在
当前请求的内存中；无需先挂载隐藏 WebView。官方部分响应仍为 HTML，使用 Dart 解析，
不会执行页面脚本。登录继续使用官方页面，登录桥接只报告身份；登出由原生 HTTP
读取官方确认令牌后 POST 提交，同时清理本机账号缓存与 Cookie。收藏请求不会
替换详情路由、滚动位置或播放票据，登录失效后可在原详情上方完成登录并继续目标操作。

播放菜单在留言板上方显示官网平均分、评分人数和五档星级分布；选集详情不加载留言板，评分卡位于作品资料之后的页面最底部。评分统计由原生 HTTP 匿名读取官方接口。内嵌留言区保留官方建议顺序，最多显示前十条；下方的液态玻璃“查看完整留言板”按钮打开二级页面，后续分页在二级页面加载。每集使用独立的官方留言板 ID，切集时分别保留本机草稿与回复对象。

故事简介预览最多显示 200 个字符（按完整 Unicode 字符计数），超过后通过“查看完整简介”打开可滚动的二级页面。弹幕入口位于视频画面内，竖屏和全屏保持相同的操作语义。

播放期间，完整简介、留言板及留言附图使用 `SecondaryPageRoute`：页面仍绘制自己的不透明背景，但路由不剔除下面的播放页，并关闭路由快照。只设置 `maintainState` 会保留 Dart 对象，却仍允许路由把平台视频视图隐藏；原生视频纹理在二级页面下方继续保留。

2026-11-14 起，默认播放通过原生 HTTP 完成官方授权、广告和进度回报，使用 ExoPlayer／
AVPlayer 解码、Flutter 绘制弹幕；播放与留言页不挂载隐藏 WebView。设备登录 Cookie
由原生接口导入独立内存会话，切换账号会使旧会话停止。常规运行无需传入开关，
详细协议、验证与限制见[原生 HTTP 播放](native-http-playback.md)。

旧 WebView 播放、原生接管、JavaScript 时钟同步及 iOS 回环 HLS 缓存已删除。
Android／iOS 统一使用 ExoPlayer／AVPlayer；旧播放开关不再提供回退路径。
`OfficialBrowser` 只处理登录、手动官网浏览及没有影片 ID 的详情。
历史迁移与设备验收记录保留在 [Android 迁移记录](android-native-player.md)和
[iOS 迁移记录](ios-native-player.md)，其中的旧构建命令不再适用。

画质偏好由原生 HTTP 播放会话选择官方清单中实际存在的档位，控制命令直接交给原生播放器。
弹幕由 HTTP 读取并通过 Flutter 绘制，设置直接更新画布；弹幕与留言发送均使用独立的
原生账号请求。正片可在 iOS 和 Android 上手动进入系统画中画，沿用当前解码器和观看进度。
普通后台及锁屏由原生会话暂停，返回前台保持暂停，用户主动操作后继续。

`PlaybackEnvironment` 在前台实际播放时请求屏幕常亮，暂停、后台或退出时释放。
iOS Now Playing 使用原生媒体时钟，系统控制转交当前原生会话；退出时先释放解码器，
再清理系统媒体会话。旧版本遗留的后台缓存下载仅取消，不重新启动缓存网关。

发送功能的测试全部使用离线 transport mock：覆盖正确参数、CSRF、服务器拒绝、重复提交、账号切换、切集、广告和过期文档。测试不会向动画疯实际发布弹幕或留言。只读联机检查使用 GET 验证了真实留言与弹幕返回格式。

### DLNA 电视投屏

正片开始后，在播放页顶部点电视图标。手机和电视需在同一局域网，电视需支持 DLNA
MediaRenderer 和 HLS 播放。自动搜索使用 SSDP，手动输入电视的局域网 IPv4 地址时，
电视需要支持单播 M-SEARCH。Android 当前目标 SDK 36 使用已有的网络权限。

手机会为选中的电视转发本集视频，请保持应用在前台。锁屏或切到后台会暂停播放，
切换剧集或离开播放页会结束投屏。再次点击电视图标并选择停止投屏，手机会回到
电视上次报告的进度。跳转进度需要电视支持 HLS 定位。

iOS 需要允许本地网络访问。自动搜索还需要 Apple 批准的 Multicast Networking 权限。
签名描述文件包含该权限时，将 Runner 的 `CODE_SIGN_ENTITLEMENTS` 设为
`Runner/Dlna.entitlements`。默认保留普通签名兼容性，可使用手动 IP 搜索。

## 设计与字体

玻璃用于导航与操作层，内容卡片保留清晰、不透明的图像和文字。设计依据见 [设计说明](liquid-glass.md)。

应用直接复用 iOS 与 Android 系统原生中文字体，并按简繁语言动态排列回退顺序，避免在安装包中内嵌大体积字体文件。第三方客户端与巴哈姆特官方没有从属关系。
