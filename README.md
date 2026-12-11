<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/AcadiaPlusDark.jpg">
    <img src="assets/AcadiaPlusLight.jpg" width="112" height="112" alt="ArcadiaPlus">
  </picture>
</p>

<h1 align="center">ArcadiaPlus</h1>
<p align="center">以 Flutter 构建界面，以 Rust 处理代理、分流与连接。</p>
<p align="center">
  <a href="README_EN.md">English</a> ·
  <a href="https://github.com/blueokanna/ArcadiaPlus/releases">下载</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#开发">开发</a> ·
  <a href="#参与贡献">参与贡献</a>
</p>
<p align="center">
  <a href="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml"><img src="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

ArcadiaPlus 是面向桌面与移动设备的代理客户端。Material 3 Expressive 界面提供订阅管理、节点选择、DNS 设置和连接诊断。Corduit 0.4.4 负责分流与转发，原生模块接入各平台的系统代理或 VPN。页面和控件动效遵循系统的减少动画设置。

项目提供客户端与源码，不提供代理节点、订阅或服务器。Clash 形态配置需要转换为当前引擎支持的语义，不能视为 Mihomo 的完整替代实现。

## 功能

| 模块 | 能力 |
| --- | --- |
| 配置管理 | 导入订阅与本地配置，更新配置，管理节点与策略组 |
| 策略路由 | 规则、全局与直连模式，支持域名、IP、端口、进程与逻辑规则。仅含节点的订阅可使用 Loyalsoldier 和 MetaCubeX 的默认分流数据 |
| DNS | Fake-IP 与真实地址模式、加密上游、域名策略，以及可选的 RecurseX 本地递归解析 |
| 连接诊断 | 连接详情、规则命中、DNS 活动、日志及直连／代理流量统计 |
| 界面 | 中英文、明暗主题、动态配色、自定义背景，以及手机、平板和桌面的响应式布局 |
| 系统集成 | Android VPN 与快捷设置磁贴、Windows 系统代理与 Wintun、Linux 与 macOS 系统代理 |

### 加密 DNS

订阅未配置 DNS，或启用「覆盖 DNS」并使用默认列表时，客户端使用阿里云公网 DNS 的 IPv4 DoH 和 IPv6 DoT。快捷添加提供阿里云 IPv4／IPv6 DoQ（UDP 853）、Quad9 恶意域名拦截、Control D Malware 和 AdGuard 标准版（同时拦截广告与跟踪）。这些预设均未启用成人内容分类过滤。需要恶意域名拦截时，主用和备用列表应选用同一过滤策略。

引导解析器支持带 IPv4 或 IPv6 地址的加密端点。DoT 和 DoQ 可用 `tls://[2400:3200::1]:853#dns.alidns.com` 和 `quic://[2400:3200::1]:853#dns.alidns.com` 这类写法，以 IP 建立连接、以域名校验证书。当前内核要求 DoH／DoH3 的证书与目标 IP 匹配。

Fake-IP 使用 IPv4 地址池。启用 IPv6 后，可通过真实地址模式或 `fake-ip-filter` 查询真实 AAAA 记录。在 VPN 运行期间更改 DNS 模式或过滤列表后，需要重新连接以应用客户端 DNS 策略。

端点资料见 [Encrypted DNS 目录](https://encrypteddns.pages.dev/)、[阿里云公网 DNS](https://www.alidns.com/)、[Quad9](https://quad9.net/service/service-addresses-and-features/)、[Control D](https://docs.controld.com/docs/free-dns) 和 [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/)。

## 界面预览

**2026-12-11**，Windows 上的 Flutter 测试运行器从实际首页渲染了 24 张预览，覆盖六种目标布局、中英文及明暗主题。图中服务处于停止状态，无活动配置，流量为零。[完整图集与生成方法](docs/images/README.md)

### 桌面布局

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/windows-zh-dark.png">
  <img src="docs/images/windows-zh-light.png" width="100%" alt="Windows 目标布局：服务状态、路由模式与流量统计">
</picture>

<details>
<summary>macOS 与 Linux 目标布局</summary>

| macOS | Linux |
| --- | --- |
| ![macOS 暗色界面预览](docs/images/macos-zh-dark.png) | ![Linux 亮色界面预览](docs/images/linux-zh-light.png) |

图片按各桌面平台的 Flutter 布局设置渲染。

</details>

### 手机与平板布局

| Android · 亮色 | iOS · 暗色 |
| --- | --- |
| <img src="docs/images/android-zh-light.png" width="300" alt="Android 手机亮色布局"> | <img src="docs/images/ios-zh-dark.png" width="300" alt="iOS 手机暗色布局，仅展示应用界面"> |

<details>
<summary>平板布局与 HarmonyOS NEXT 说明</summary>

<img src="docs/images/tablet-zh-light.png" width="640" alt="1024 × 1366 平板响应式布局预览">

平板图采用 Android 目标布局。HarmonyOS NEXT 使用专用 Flutter SDK 与原生扩展。[HarmonyOS NEXT 构建与验证](ohos/README.md)

</details>

## 平台支持

各平台提供的安装包见对应版本的 [Releases](https://github.com/blueokanna/ArcadiaPlus/releases)。

| 平台 | 当前实现 | 使用边界 |
| --- | --- | --- |
| Android | 双栈 `VpnService`、快捷设置磁贴、实时流量通知、后台规则更新 | 首次启用需要 VPN 授权。公网 IPv6 连通性取决于底层网络、节点和目标服务 |
| Windows | 系统代理、Wintun | TUN 需要管理员权限，需在目标 Windows 环境验证 |
| Linux | GNOME `gsettings` 系统代理、IPv4 TUN | TUN 当前仅接受全局模式，需要相应权限；其他桌面环境不保证自动配置 |
| macOS | `networksetup` 系统代理 | 尚无 Network Extension，不提供系统级全隧道 VPN |
| iOS | Flutter 应用界面 | 尚无 Packet Tunnel Extension，不作为可用 VPN 客户端发布承诺 |
| HarmonyOS NEXT | `VpnExtensionAbility` 与 Rust 数据面接入 | 使用专用工具链，仍需真机验证授权、隧道和分流 |

Android 用户可从快捷设置磁贴启停当前配置。VPN 通知折叠时显示实时上下行速率，展开后显示本次隧道的累计流量及底层网络的 IPv4、IPv6 地址。ColorOS 流体云的呈现取决于 ROM 与系统设置。

## 开始使用

1. 在 [Releases](https://github.com/blueokanna/ArcadiaPlus/releases) 选择适合系统与架构的发行包。
2. 导入已有订阅或本地配置，检查节点与策略组成员。
3. 选择路由模式，并按平台启用系统代理或 VPN/TUN。
4. 在连接详情中确认实际路由；需要诊断时保留脱敏日志与复现步骤。

Windows 在本地 HTTP 监听可连接后才写入系统代理，并读回 Windows 设置确认。停止服务或正常退出会恢复接管前的设置。异常退出后，下次启动会恢复仍由 ArcadiaPlus 接管的设置。UWP 回环工具显示 Windows 提供的应用名称，并按包系列管理豁免。允许局域网访问代理时，配置需要提供入站用户名和密码。

启用自动更新的订阅在启动时检查，之后按各自的间隔更新。应用运行期间每 15 分钟检查到期规则，Android 另向系统登记每 24 小时一次的联网后台作业。规则内容变化后，运行中的服务热重载。下载失败时沿用最近通过校验的缓存，缺少必需规则时显示错误。

系统代理影响遵循桌面代理设置的应用。规则模式中的 `DIRECT` 规则和选中 `DIRECT` 的代理组会直连。全局模式的出口由 `GLOBAL` 组当前选择决定。仪表盘通过活动的本地 HTTP 代理检查出口，服务断开或监听器不可用时暂停查询。独立探针可通过系统 VPN 检查 DNS 解析，并将公网 IPv4 和 IPv6 与预期出口比较。[Android 设备验证脚本](scripts/verify_android_device.py)

Android VPN 断开后，系统恢复正常路由。Corduit 0.4.4 将 HTTP 入站的 IPv6 字面地址转发给 HTTP 或 HTTPS 节点时，可能因 `CONNECT` 地址缺少方括号而被节点拒绝。

HLS 下载应分别检查播放列表与媒体分片域名。Fake-IP 有助于保留共享 CDN 地址背后的域名，但不能恢复应用自带 DoH 或缓存真实 IP 中隐藏的域名。相关边界与测试方法见[分流验证记录](docs/routing-and-android-validation.md)。

## 开发

主线使用 Flutter **3.50.2** 和 Dart **3.14.2**。Rust CI 固定 **1.97.0**，Android CI 使用 JDK **17** 与 NDK **28.2.13676358**。两端依赖版本记录在锁文件中。

```sh
git clone https://github.com/blueokanna/ArcadiaPlus.git
cd ArcadiaPlus
flutter pub get --enforce-lockfile
flutter analyze
flutter test
cargo test --manifest-path rust/Cargo.toml --locked
```

在对应宿主系统安装 Flutter 所需的原生工具链后构建：

| 目标 | 命令 |
| --- | --- |
| Android | `flutter build apk --release` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| Linux | `flutter build linux --release` |

Windows 构建需要 Visual Studio 的 C++ 桌面开发工具，以及创建 Flutter 插件符号链接的权限。CargoKit 在各构建模式中都使用 `--locked`，Rust 依赖升级时需一并提交锁文件。

Android 发布前还应运行 `python scripts/check_android_page_sizes.py build/app/outputs/flutter-apk/app-release.apk`。签名、打包与依赖准备以[发行工作流](.github/workflows/release.yml)为准；本地构建成功不等于生成了可公开分发的签名产物。

### 代码导航

```text
lib/src/                     Flutter 页面、状态、配置转换与平台服务
packages/arcadia_expressive/  共享交互与动效组件
rust/src/                    引擎桥接、诊断与平台入口
rust/tests/                  Rust 集成测试
android/ · windows/ · linux/ · macos/ · ios/  原生宿主
ohos/                        HarmonyOS NEXT 宿主与 VPN 扩展
test/                        Dart 测试与文档图片渲染
scripts/                     构建检查、图标生成与设备验证
```

## 参与贡献

欢迎提交可复现的问题、范围明确的修复、设备验证结果与文档改进。当前值得推进的工作包括：分流与 DNS 边界回归、HLS/长连接验证、平台隧道集成、辅助功能与本地化。

涉及界面的改动应附更新后的预览；涉及网络的改动应说明命中规则、实际出口和验证环境。请勿在 Issue、日志或截图中提交订阅地址、密码、令牌与私有节点信息。

## 许可证与依赖

项目源码按 **PolyForm Perimeter License 1.0.1 及仓库附加条款**提供。授权范围、修改与分发条件以 [LICENSE](LICENSE) 为准；第三方字体、GeoIP 数据与 Wintun 等资源保留各自的许可。

核心依赖包括 Flutter、Rust、Flutter Rust Bridge、Corduit 与 RecurseX。具体版本与功能开关见 [pubspec.yaml](pubspec.yaml) 和 [rust/Cargo.toml](rust/Cargo.toml)。
