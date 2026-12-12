<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/AcadiaPlusDark.jpg">
    <img src="assets/AcadiaPlusLight.jpg" width="112" height="112" alt="ArcadiaPlus">
  </picture>
</p>

<h1 align="center">ArcadiaPlus</h1>
<p align="center">跨平台代理客户端 · Flutter 界面 · Rust 路由与转发</p>
<p align="center">
  <a href="README_EN.md">English</a> ·
  <a href="https://github.com/blueokanna/ArcadiaPlus/releases">下载</a> ·
  <a href="#windows-代理设置">Windows 代理设置</a> ·
  <a href="#性能实测">性能实测</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#开发">开发</a> ·
  <a href="#参与贡献">参与贡献</a>
</p>
<p align="center">
  <a href="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml"><img src="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

ArcadiaPlus 将订阅管理、出口选择、DNS 策略和连接诊断集成在同一客户端中。Flutter 界面采用 Material 3 Expressive，页面过渡与控件动效遵循系统的减少动画设置。Rust 内核 Corduit 负责匹配规则和转发连接，原生模块负责系统代理与 VPN 接入。

代理节点、订阅和服务器由使用方提供。客户端将 Clash 格式的配置转换为 Corduit 配置。协议、规则和策略组的兼容范围取决于内核版本，导入后应检查转换警告。

## Windows 代理设置

1. 进入「配置」，导入订阅或本地文件，选中需要启用的配置。尚未选择配置时，首页服务卡片可直接打开配置页。
2. 在首页选择路由模式。使用全局代理时，打开「代理 · GLOBAL」，核对当前成员。若该成员仍为策略组，继续核对其实际出口。
3. 点击首页启动按钮。服务启动后确认「系统代理」已开启。关闭自动接管时，可手动开启该开关，或在应用内显式指定本地代理地址与混合端口。
4. 建立新连接，在「连接」中核对目标和出口。切换模式不会迁移现有 TCP 连接。浏览器复用连接时，应先断开相应连接再进行验证。

| 模式 | 新连接的路由行为 | 核验位置 |
| --- | --- | --- |
| 规则 | 按配置顺序使用首条匹配规则指定的出口，`DIRECT` 表示直连 | 首页「规则诊断」中的命中次数与规则集状态 |
| 全局 | 使用 `GLOBAL` 当前选择的出口。选择 `DIRECT` 时直连，选择 `REJECT` 时拒绝连接 | 首页「代理 · GLOBAL」与连接详情 |
| 直连 | 通过本地网络直连目标 | 连接详情 |

**系统代理**仅影响遵循 Windows 代理设置的应用，旁路列表中的目标可能直接访问。ArcadiaPlus 先确认本地监听器可连接，再保存 WinINET 原配置。写入前若检测到其他客户端已更改代理，应用会取消接管。写入后会回读核对。停止服务、正常退出或异常退出后重新启动时，仅在当前设置仍由本客户端管理的情况下恢复原配置。

**TUN** 通过 Wintun 接入系统路由，需要管理员权限。路由模式与流量接入方式分别设置。仅切换到「全局」不会自动启用 TUN。UWP 回环豁免按包系列管理。开放局域网监听时，配置必须提供入站用户名与密码。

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

Fake-IP 使用 IPv4 地址池。启用 IPv6 后，可通过真实地址模式或 `fake-ip-filter` 查询真实 AAAA 记录。在 VPN 运行期间更改 DNS 模式或过滤列表后，需要重新连接以应用客户端 DNS 策略。保存或迁移 DNS 设置失败时，应用沿用已保存的加密策略。

端点资料见 [Encrypted DNS 目录](https://encrypteddns.pages.dev/)、[阿里云公网 DNS](https://www.alidns.com/)、[Quad9](https://quad9.net/service/service-addresses-and-features/)、[Control D](https://docs.controld.com/docs/free-dns) 和 [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/)。

## 界面预览

**2026-12-13** 在 Windows 上使用 Flutter 测试运行器渲染了 24 张首页预览，覆盖六种目标布局、中英文及明暗主题。图中服务已停止，无活动配置，流量为零。[完整图集与生成方法](docs/images/README.md)

### 桌面布局

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/windows-zh-dark.png">
  <img src="docs/images/windows-zh-light.png" width="100%" alt="Windows 首页的服务状态、路由模式与流量统计">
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
| Linux | GNOME `gsettings` 系统代理、IPv4 TUN | TUN 仅支持全局模式，需要相应权限。其他桌面环境可能需要手动配置系统代理 |
| macOS | `networksetup` 系统代理 | 尚无 Network Extension，不提供系统级全隧道 VPN |
| iOS | Flutter 应用界面 | 尚无 Packet Tunnel Extension，不作为可用 VPN 客户端发布承诺 |
| HarmonyOS NEXT | `VpnExtensionAbility` 与 Rust 数据面接入 | 使用专用工具链，仍需真机验证授权、隧道和分流 |

Android 用户可从快捷设置磁贴启停当前配置。VPN 通知折叠时显示实时上下行速率，展开后显示本次隧道的累计流量及底层网络的 IPv4、IPv6 地址。ColorOS 流体云的呈现取决于 ROM 与系统设置。

## 配置更新与出口诊断

启用自动更新的订阅在启动时检查，之后按各自的间隔更新。应用运行期间每 15 分钟检查到期规则，Android 另向系统登记每 24 小时一次的联网后台作业。规则内容变化后，运行中的服务热重载。离线启动、下载失败或服务器返回 `304` 时，应用会核对缓存文件的内容摘要。缺少有效的必需规则时显示错误。

首页出口地址来自通过本地 HTTP 代理发起的独立请求。服务断开或监听器不可用时暂停查询。规则模式下，不同目标可能使用不同出口，具体连接应以连接详情为准。[Android 设备验证脚本](scripts/verify_android_device.py)可通过系统 VPN 检查 DNS 解析，并将公网 IPv4 和 IPv6 与预期出口比较。

Android VPN 断开后，系统恢复正常路由。Corduit 0.4.5 在发往 HTTP 代理的 `CONNECT` 请求和 `Host` 请求头中为 IPv6 字面地址保留方括号。Windows 在清理 TUN 时保留用户选择的代理模式。

导入时，应用检查规则引用的出口和规则集是否已声明。更新订阅或手动保存配置时，应用会将变更后的配置及其规则集交给内核校验。校验或保存失败时保留原配置、流量信息和规则缓存。编辑期间若订阅内容发生变化，应用会阻止旧草稿覆盖新版。

当前桥接接口支持 Shadowsocks、VMess、VLESS、Trojan、Hysteria2、TUIC、WireGuard、HTTP（含 `tls: true` 的 HTTPS 代理）和 SOCKS5。节点列表与内核配置使用相同的筛选结果。SSR、Snell 和 Hysteria v1 节点会被排除。若规则明确指向已排除的节点、代理组失去全部成员或链式代理缺少任一环节，应用将拒绝更新。代理组暂不支持通过 `use` 动态引入代理提供者。

HLS 下载应分别检查播放列表与媒体分片域名。Fake-IP 有助于保留共享 CDN 地址背后的域名，但不能恢复应用自带 DoH 或缓存真实 IP 中隐藏的域名。相关边界与测试方法见[分流验证记录](docs/routing-and-android-validation.md)。

## 性能实测

2026 年 12 月 12 日至 13 日，使用 Windows 11 x64（10.0.26300）、Intel Core i7-11850H、Flutter 3.50.2 和 Rust 1.100.1 进行测试。ArcadiaPlus 1.1.2+3 Release 使用 crates.io 发行的 Corduit 0.4.5 和 NextJson 0.1.6。[本轮原始样本与构建校验值](docs/benchmarks/2026-12-12-corduit-0.4.5.json)和[此前的相邻源码测试](docs/benchmarks/2026-12-12.json)分别记录。

**Windows 路由与内存。** 两个独立进程分别写入和恢复全局模式、监听端口及 `GLOBAL` 成员。恢复后的首个 HTTP 请求经混合端口到达本地测试服务。另一次测试加载首页、GeoIP 数据库及 150,001 条域名记录，16 次并发 HTTP 请求全部命中指定规则集。进程峰值 RSS 为 **191.9 MiB**（201,199,616 字节），低于该测试的 384,000,000 字节预算。

**Windows 新连接耗时。** 对照内核为 Clash Verge 2.5.10 随附的 Mihomo v1.19.33，单独启动并使用临时配置。三方均配置 10,001 条 `IP-CIDR` 规则，命中后直连本机回显服务，未命中则拒绝。每次计时包括建立 TCP 连接、SOCKS5 协商和 256 字节回显。各内核轮换测试顺序，分别预热 20 次、采样 200 次。

| 命中位置 | Corduit 0.4.4 | Corduit 0.4.5 | Mihomo | 主机平均 CPU 占用 |
| --- | ---: | ---: | ---: | ---: |
| 第 1 条 | 76.73 / 78.60 | 15.08 / 16.59 | 15.79 / 16.89 | 42.0% |
| 第 10,001 条 | 76.47 / 78.22 | 14.37 / 16.66 | 2.18 / 17.20 | 31.5% |

表中耗时为中位数 / P95，单位为毫秒。旧版使用 Corduit 0.4.4 和 NextJson 0.1.5 的归档 DLL。三方同测时，新版在两种命中位置的中位数均低于旧版，末条命中时高于 Mihomo。随后仅运行两个当前内核，使用相同的规则和请求分别测量两轮。

| 运行条件 | 命中位置 | Corduit 0.4.5 | Mihomo | 主机平均 CPU 占用 |
| --- | --- | ---: | ---: | ---: |
| Android 构建期间 | 第 1 条 | 1.06 / 16.20 | 1.36 / 16.45 | 75.8% |
| Android 构建期间 | 第 10,001 条 | 1.17 / 16.94 | 9.48 / 48.86 | 96.6% |
| 构建完成并关闭模拟器后 | 第 1 条 | 1.07 / 15.72 | 1.91 / 17.46 | 66.5% |
| 构建完成并关闭模拟器后 | 第 10,001 条 | 1.28 / 15.93 | 7.95 / 16.97 | 60.4% |

两轮双内核测试中，Corduit 0.4.5 的中位数和 P95 均低于 Mihomo。三方与双内核测试的主机负载及轮换顺序不同，末条命中的中位数排名发生了变化。共记录 2,800 次计时连接，数据仅反映本机回环转发，无法据此推断公网节点延迟、加密隧道吞吐量或 Clash Verge 界面性能。

**Windows 内核工作集。** 使用相同的末条命中配置，分别运行承载桥接 DLL 的 Rust 进程与独立 Mihomo 进程，均不加载图形界面。每轮新建进程，各处理 220 次请求。三轮峰值工作集的中位数分别为 **17.9 MiB** 和 **34.1 MiB**，停止请求 5 秒后分别为 **15.6 MiB** 和 **34.1 MiB**。

**Windows 页面切换。** 在 60 Hz、1184 × 761 像素窗口中，每轮在首页与设置页之间切换 10 次。两轮各采集 360 帧，构建耗时 P95 分别为 2.61 和 2.00 毫秒，光栅化耗时 P95 分别为 2.81 和 2.78 毫秒。各帧的构建与光栅化耗时均未超过 16.67 毫秒。主机平均 CPU 占用分别为 58.3% 和 53.5%。

**Android 离线首页。** 在 Android 17 模拟器（API 37、x86_64、4 核、1080 × 2400、SwiftShader）上使用相同的两份 APK 进行两轮对照。每轮开始前清空两款应用的数据，关闭 VPN，授予相同的通知权限。每款应用预热一次，随后交替冷启动各五次。启动耗时取 `am start -W` 的 `TotalTime`，前台内存取启动 10 秒后应用各进程的 PSS 之和。

| 应用 | 主机平均 CPU 占用 | 冷启动中位数 | 前台 PSS 中位数 |
| --- | ---: | ---: | ---: |
| ArcadiaPlus 1.1.2 | 99.2% | 2,332 毫秒 | 88.8 MiB |
| MetaClash 2.11.37.Meta | 99.2% | 1,986 毫秒 | 70.4 MiB |
| ArcadiaPlus 1.1.2 | 57.5% | 1,186 毫秒 | 91.3 MiB |
| MetaClash 2.11.37.Meta | 57.5% | 797 毫秒 | 70.6 MiB |

首轮主机接近满载，因此重启模拟器后复测。两轮中，ArcadiaPlus 的冷启动中位数分别比 MetaClash 长 346 和 389 毫秒，前台 PSS 中位数分别高 18.5 和 20.7 MiB。差值按原始样本计算。启动时间仅反映模拟器中的 Activity 冷启动，不包含 VPN 建连时间。

**Android VPN 分流。** 独立应用通过系统 `VpnService` 完成 [6 轮共 18 项离线检查](docs/routing-and-android-validation.md)。16 次转发收到预期上游的回显，2 次拒绝均未向测试上游发出对应的 `CONNECT`。两次冷启动后分别恢复了全局模式和手动选择的组成员，三次断开后 `tun0` 均已释放。

**验证范围。** 双栈回环测试通过不同上游的响应核验规则模式、全局模式、TUN 清理和配置热重载后的出口。默认加密 DNS 解析和公网 DoH 测试通过，直连 `[2400:3200::1]:853` 的公网 IPv6 DoT 测试超时。WinINET 接管及恢复测试使用模拟系统通道。本次测试未创建 Wintun 网卡，未核验整机公网出口，也未在 Android 真机上测量。

<details>
<summary>复测步骤</summary>

使用默认发行依赖和 Python 3.11 或更高版本，在 PowerShell 中执行以下命令。基准程序使用独立的应用数据目录。写入与验证命令必须依次执行，且两次启动应具有不同的进程号。`$mihomo` 指向 Clash Verge 随附的 Mihomo 可执行文件，`$baseline` 指向使用 Corduit 0.4.4 的归档桥接库。缺少历史构建时可省略 `--baseline-dll $baseline`。

```powershell
python scripts/check_engine_dependencies.py
flutter build windows --release --target scripts/verify_memory_budget.dart
$dir = 'build/windows/x64/runner/Release'
& "$dir/arcadiaplus.exe" --write-global | Out-Host
& "$dir/arcadiaplus.exe" --verify-global | Out-Host
& "$dir/arcadiaplus.exe" | Out-Host
1..2 | ForEach-Object { & "$dir/arcadiaplus.exe" --frames | Out-Host }
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --baseline-dll $baseline --samples first.json
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --baseline-dll $baseline --match-last --samples last.json
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --samples pair-first.json
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --match-last --samples pair-last.json
python scripts/benchmark_windows_memory.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --samples working-set.json
flutter build windows --release
```

主机 CPU 占用按每条测试命令执行前后的 Windows `GetSystemTimes` 计数差计算，包含启动和清理时间。计算方式为 `100 × (1 − ΔIdle / (ΔKernel + ΔUser))`。

Android 对比使用独立模拟器，安装 `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64` 生成的 x86_64 包和 MetaClash 的 x86_64 发行包。本地 ArcadiaPlus 包使用 Android 调试证书签名。关闭网络，清空两款测试应用的数据并授予相同的通知权限后运行 `python scripts/benchmark_android_dashboard.py <设备序列号>`。脚本会交替启动并强制停止两款测试应用。

</details>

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

各平台构建前须在宿主系统安装 Flutter 所需的原生工具链。

| 目标 | 命令 |
| --- | --- |
| Android | `flutter build apk --release` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| Linux | `flutter build linux --release` |

Windows 构建需要 Visual Studio 的 C++ 桌面开发工具，以及创建 Flutter 插件符号链接的权限。CargoKit 在各构建模式中均使用 `--locked`。

### 引擎来源与本地联调

默认构建使用 `rust/Cargo.lock` 锁定的 crates.io 版本，包括 Corduit `0.4.5`、NextJson `0.1.6` 和 nextjson-derive `0.1.6`。同时开发三个仓库时，将 `ArcadiaPlus`、`Corduit` 和 `NextJson` 放在同一父目录，在 ArcadiaPlus 根目录执行以下 PowerShell 命令。首次解析会生成独立的 `.build/local-engines/Cargo.lock`。

```powershell
Set-Content .cargo/local-engines.toml 'include = ["sibling-engines.toml"]' -Encoding ascii
cargo +stable generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable test --manifest-path rust/Cargo.toml --all-features --locked
```

本地覆盖由 [Cargo 配置](.cargo/sibling-engines.toml)定义。发行构建前应移走 `.cargo/local-engines.toml`，并执行 `python scripts/check_engine_dependencies.py`。两个构建的版本号可能相同，实际来源以 Cargo 解析结果为准。

Android 发布前还应运行 `python scripts/check_android_page_sizes.py build/app/outputs/flutter-apk/app-release.apk`。依赖准备、签名和打包流程见[发行工作流](.github/workflows/release.yml)。公开分发前须核验签名。

推送版本标签和手动发布默认都跳过 macOS。如需发布 macOS 版，请在推送标签前，从默认分支手动运行 **Stable App Release** 并勾选 `build_macos`。该次发布会包含 DMG 和 ZIP，并将 DMG 写入应用更新清单。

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

欢迎提交可复现的问题、范围明确的修复、设备验证结果与文档改进。当前重点包括分流与 DNS 边界回归、HLS 与长连接验证、平台隧道集成、辅助功能与本地化。

界面改动应附更新后的预览。网络改动应说明命中规则、实际出口和验证环境。请勿在 Issue、日志或截图中提交订阅地址、密码、令牌与私有节点信息。

## 许可证与依赖

项目源码按 **PolyForm Perimeter License 1.0.1 及仓库附加条款**提供。授权范围、修改与分发条件以 [LICENSE](LICENSE) 为准。第三方字体、GeoIP 数据与 Wintun 等资源适用各自的许可。

核心依赖包括 Flutter、Rust、Flutter Rust Bridge、Corduit 与 RecurseX。具体版本与功能开关见 [pubspec.yaml](pubspec.yaml) 和 [rust/Cargo.toml](rust/Cargo.toml)。
