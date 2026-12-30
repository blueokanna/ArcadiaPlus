# ArcadiaPlus · HarmonyOS NEXT 构建与集成指南

> 当前代码已完成扩展进程内的 TUN、socket 保护、Rust 数据面、选择回读和生命周期桥接，并已通过真实 arm64 原生链接与未签名 HAP 构建。
> 本文档描述构建链路、进程架构与真机验证清单。HarmonyOS 真机授权、出口网络、系统回收和设备级性能仍需在目标设备上验证。

## 进程边界

```
┌─ UI 进程（Flutter）──────────────────────────────┐      ┌─ VpnExtension 进程（ArkTS + Rust 引擎）──────────┐
│ ArcadiaPlusPlugin (com.arcadiaplus/ohos_proxy)    │      │ ArcadiaPlusVpnAbility                             │
│  · startVpn / stopVpn / vpnSnapshot               │      │  · vpnConnection.create() → tun fd                │
│  · 订阅 com.arcadiaplus.VPN_STATUS                │      │  · protectProcessNet / protect(fd)                │
│  · 发布 com.arcadiaplus.VPN_COMMAND               │      │  · selector 读写与真实成员回读                    │
│  · 应用目录通道与 Dart 偏好文件                    │      │  · libarcadia_core.so（NAPI）→ Rust 引擎          │
└──────────────┬────────────────────────────────────┘      │      · corduit 引擎 + solidtcp 用户态协议栈        │
               │ Want（session / profileId / 路径 / 模式）  │      · 读写 tun fd，按规则分流                     │
               └─────────────────────────────────────────► └───────────────────────────────────────────────────┘
```

VPN 扩展持有 `VpnExtensionContext`，负责创建系统 TUN、保护出站 socket 并运行 Corduit。UI 进程通过限定应用包名的 CommonEvent 收发命令和状态。VPN 运行时，流量、代理组选择、首页测速、连接管理和规则命中数都来自扩展。查看规则无需在 UI 进程另建引擎。代理页的节点延迟探测和服务停止时的规则检查仍按需加载本地引擎。

`AppDirectories.ets` 通过 `path_provider` 通道返回应用级目录。Dart 的 `OhosPreferences` 实现 `SharedPreferencesStorePlatform`，使用 `StandardMessageCodec` 保存值类型，串行写入临时文件再原子替换。两个进程通过应用沙箱中的配置和数据库文件交换数据。

`ProfileDocuments.ets` 在 UI 进程注册 `com.arcadiaplus/profile_documents`。`pick` 读取最多 16 MiB 的配置，`pickModule` 读取最多 4 MiB 的本地脚本。Flutter 另将 `.js` 限制为 1 MiB，并在内置 QuickJS WASM 中运行。`pickRules` 读取最多 2 MiB 的规则或模块文件。系统文档选择器返回临时授权后，插件读取字节并关闭文件，只把文件名和字节传给 Flutter。`scanRules` 通过 Scan Kit 读取二维码原文，下载链接需用户确认。取消选择会保留原配置。

## 目录结构

```
ohos/
├── entry/
│   ├── build-profile.json5                             # externalNativeOptions → CMake 链接引擎静态库
│   ├── libs/arm64-v8a/                                 # Python 构建脚本放入的 UI 进程 .so（不提交）
│   └── src/main/
│       ├── ets/
│       │   ├── entryability/EntryAbility.ets           # FlutterAbility 子类：创建引擎并注册插件
│       │   ├── pages/Index.ets                         # FlutterPage 宿主页
│       │   ├── plugins/ArcadiaPlusPlugin.ets           # UI 进程：通道 + 状态镜像
│       │   └── vpnextension/ArcadiaPlusVpnAbility.ets  # 扩展进程：隧道 + 引擎宿主
│       ├── cpp/
│       │   ├── napi_init.cpp                           # Rust 入口的 NAPI 包装（含 protect 回调 TSFN）
│       │   ├── CMakeLists.txt
│       │   └── types/libarcadia_core/                  # ArkTS 侧类型声明
│       └── module.json5                                # extensionAbilities(type: vpn) + 权限
├── hvigor/hvigor-config.json5                          # hvigor 模型版本（5.1.0）
├── hvigorfile.ts                                       # flutter-hvigor-plugin：接管 Flutter 产物注入
├── scripts/build_rust_ohos.py                          # Rust 引擎交叉编译与产物落位
└── har/                                                # flutter build hap 产出的 HAR（不提交）
```

## 构建步骤

### 0. 前置

- DevEco Studio 5.0.5+（或与 CI 相同的 command-line-tools），HarmonyOS SDK API 18+；
- 可构建 HAP 的 Flutter 只有 CPF-Flutter 维护的 `flutter_flutter` 分支
  （上游 Flutter 没有 ohos 工具链）：`flutter build hap` 必须由该 SDK 执行，
  版本见 `.github/actions/checkout-flutter-ohos/action.yml` 的 `version` 默认值；
- Rust 1.97（rustup，仓库 `rust-toolchain.toml` 已固定）：
  `rustup target add aarch64-unknown-linux-ohos`（脚本也会自行确保）；
- 设置 `OHOS_NDK` 指向 SDK 的 `native` 目录（如 `…/sdk/default/openharmony/native`），
  或让脚本自行探测常见安装路径。

### 1. 选择鸿蒙依赖并构建 Rust 引擎

请在独立构建副本中执行下列命令，`flutter` 必须指向固定的
`3.41.10-ohos-1.0.0` 工具链。先配置 `DEVECO_SDK_HOME` 为 DevEco 的 `sdk`
目录，再选择鸿蒙依赖；CI 和 release 使用同一脚本。

```bash
python scripts/prepare_ohos_pubspec.py --dart-version 3.11.5 --flutter-version 3.41.10-ohos-1.0.0
flutter pub get
flutter analyze --no-pub lib test ohos/compat/arcadia_expressive/lib
flutter test --no-pub
```

脚本在构建副本中选择 SDK 范围、`arcadia_expressive` 路径，以及兼容该 SDK 的
`cupertino_icons`、`dynamic_color`、`go_router`、`path_provider` 和 `ffigen` 版本。
鸿蒙的 `ohos/compat/arcadia_expressive` 使用 SDK 自带的 Material 3，支持按钮
选择状态、按压形状过渡、键盘焦点、无障碍语义和减少动画。上游 Flutter 构建使用
`packages/arcadia_expressive` 和 `material_ui 1.13.0`。两套构建共用状态图形与应用动画。

在仓库根目录构建引擎。Windows、Linux 和 macOS 共用这条命令。

```text
python ohos/scripts/build_rust_ohos.py
```

可通过 `--ndk` 或 `OHOS_NDK` 指定 DevEco Studio 的 `openharmony/native` 目录。脚本支持含空格的路径，并在打包前校验目标架构和 VPN 扩展所需的 Rust 符号。

- `ohos/entry/src/main/cpp/thirdparty/arm64-v8a/librust_lib_arcadiaplus.a`
  —— 静态链接进 `libarcadia_core.so`（扩展进程的引擎）。
- `ohos/entry/libs/arm64-v8a/librust_lib_arcadiaplus.so`
  —— UI 进程的 Flutter 插件库（FRB）。`entry/libs` 是模块的本地库目录，
  hvigor 会把其中的所有 `.so` 与 `libapp.so` 一起打进 HAP；
  flutter_rust_bridge 在 `Platform.operatingSystem == 'ohos'` 时按
  `lib$stem.so` 裸名加载，不需要额外配置路径。

脚本使用 `--locked`，默认从 crates.io 加载 Corduit 0.5.2。仅在指定 `--sibling-corduit` 时使用相邻仓库。VPN 扩展和 Flutter 分别使用同次构建生成的静态库与动态库。[本地内核联调说明](../README.md#引擎来源与本地联调)

VPN 运行期间，首页直连与代理测速都在持有 TUN 描述符和套接字保护回调的扩展进程执行。界面通过当前会话的 `speed-tags` 分页读取出站，用 `speed-prepare` 取得有效期 10 秒的任务票据，再由 `speed-run` 调度 NAPI 工作线程。`speed-cancel` 只取消匹配的任务。断开 VPN 时清理任务和出站快照。未连接扩展时使用本进程的 Flutter Rust Bridge。设备验收应包含 VPN 授权、网络切换、任务取消和重新连接后的两条路径。

### 2. 构建 HAP

Flutter OHOS 构建时会重写 `app.json5`。通过 `--build-number` 传入完整版本码，确保补丁版本升级后即使构建序号从 1 重新开始，版本码也会递增。例如 `1.1.5+2` 对应 `101050002`。校验脚本会读取成品 `module.json`，核对应用标识、版本名和版本码。

```bash
code="$(python3 scripts/mobile_version.py)"
flutter build hap --release --build-number="$code" --no-codesign   # 未签名，CI 默认
flutter build hap --release --build-number="$code"                 # 已配置 signingConfigs 时签名
```

在仓库根目录设置 `OHOS_NDK` 后执行 `python scripts/verify_ohos_hap.py build/ohos/hap/entry-default-unsigned.hap`。检查项包括压缩包校验和、VPN 扩展声明、文档通道标记、Flutter 资源、ARM64 库和动态导出。脚本用同一 SDK 的 `llvm-objcopy --strip-all` 分别处理包内桥接库与待打包 `.so` 的副本，再比对完整 ELF 的 SHA-256，覆盖代码、常量和重定位数据。VPN 扩展另行核对链接时记录的静态库 SHA-256。可用 `--staged` 和 `--static` 指定同一构建的 `.so` 和 `.a`。检查已签名包时传入对应文件名，签名验证仍使用 `hap-sign-tool`。

工程采用 **flutter-hvigor-plugin 模式**：根 `hvigorfile.ts` 注册
`flutterHvigorPlugin`，由它在 hvigor 构建阶段注入 `flutter.har`、`libapp.so`、
`flutter_assets` 与模块依赖，不再需要手工 `flutter build har` 或维护
`overrides`/`flutter_module` 模块。调试与真机安装依旧可以用 DevEco Studio 打开
`ohos/` 目录完成。

#### Corduit 0.5.2 联调记录

2026-12-30 在独立副本中用 Flutter `3.41.10-ohos-1.0.0`（`244a0e8a`）和 Dart 3.11.5 离线解析鸿蒙配置。Rust 1.97.0 通过本地路径构建 Corduit 0.5.2，使用 Courierust 1.1.4、`opt-level=1` 和 16 个代码生成单元，关闭 LTO。修正 AArch64 的 AES 和 NEON 编译条件后，Rust 发布构建无警告，静态分析和 151 项定向测试通过。此次 ARM64 未签名 HAP 的版本为 `1.1.5+1`，大小为 159,751,241 字节，SHA-256 为 `8a1fd5c3c33985efcc9c8b44a8340f4d6fd4fcee4906e45c73493790a52c5cd7`。

[HAP 校验](../scripts/verify_ohos_hap.py)核对了 339 项 Flutter 资源、私有 VPN 扩展声明、Dart 和 ArkTS 两端的四条测速命令、异步 NAPI 入口、FRB 的 `SpeedProbe` 与出站列表符号、静态库摘要及动态库代码段。`check_profile_assets.py` 核对了 QuickJS Wasm 和许可。两个包内原生库均含系统 CA 目录 `/etc/security/certificates`。构建机 `hdc list targets` 返回空列表，仍需在真机上签名安装、授予 VPN 权限，并分别确认两个进程可以读取系统证书、验证 HTTPS 站点及在网络切换后继续测速。

### 3. 签名与安装

在 `ohos/build-profile.json5` 配置签名材料后，通过 DevEco 或 `hdc install` 安装到
HarmonyOS NEXT 真机。

## 运行流程

1. Dart 在应用沙箱的 `engine` 目录分别原子替换 `config.json` 和 `config.json.selections`。插件通过 Want 传递会话 UUID、配置标识、模式、配置路径、GeoIP 路径和日志路径。启动预算为 60 秒，包含系统授权。扩展按开机单调时间核对截止时间，在授权、保护、TUN 创建或原生启动耗时过长时中止并释放已取得的资源。
2. 扩展校验沙箱路径，订阅控制命令并创建 VPN 连接对象。优先尝试 `protectProcessNet()`（API 22+）。系统不支持或调用失败时注册逐 socket 保护回调，然后调用 `create()` 取得 TUN 描述符。
3. Rust 安装 TUN 描述符，加载配置并恢复仍然有效的代理组成员，设置并回读模式，启动 Corduit 和数据包处理器。扩展确认两者运行后发送 `started`。正常停止时先等待原生数据面退出，注销保护回调并调用 `destroy()`。UI 收到本次会话的停止回执后才按名称请求系统结束扩展。

### 切网与扩展替换

VPN 扩展在自己的进程内观察物理网络。网络事件按固定 250 ms 窗口合并，注册和链路读取分别限时 1 秒。无法确认当前链路时撤销原物理 DNS，读取成功后再发布新地址。Corduit 0.5.2 会取消旧网络上的待处理操作、清除 DNS 缓存并保留有效 Fake-IP 租约。

扩展替换时先等待上一实例停止数据面、清除保护回调并销毁隧道。失败的步骤会保留到下次启动时重试，清理成功前不会建立新隧道。可在仓库根目录使用 Node.js 24 或更新版本运行 `node --test scripts/tests/ohos_physical_network.test.mjs scripts/tests/ohos_vpn_lifecycle.test.mjs`。18 项测试在模拟的系统接口上执行 ArkTS 代码，覆盖测速取消与会话隔离、连续切网、迟到结果、扩展替换和清理失败。系统授权和运营商网络行为仍需真机验证。

### Socket 保护

逐 socket 保护最多允许 64 个在途请求。原生线程在连接前等待系统 `protect(fd)` 的实际结果，最长 3 秒。超时、队列已满或保护失败都会拒绝本次连接。交给系统的描述符是副本，超时后仍由对应的异步回调负责关闭，避免迟到回调操作复用后的描述符。系统调用一直不返回时，该槽会持续占用。

### 跨进程状态和诊断

- `vpnSnapshot` 返回运行配置的 SHA-256、会话、模式、直连和代理流量、速度及连接计数。计数以十进制字符串传递，保留完整 `u64` 精度。流量来自 Corduit 连接统计，网卡链路层开销不在统计范围内。UI 重建后先校验配置指纹，文件与扩展不一致时禁用该文件的回滚用途。
- 状态请求等待 1500 ms。已确认的会话超时后，只有此前观察到扩展 PID 且本次进程列表能看到 UI、看不到该 PID，才据此确认进程退出。无法核实时保留会话和停止操作，清空实时速度和连接列表。首次发现超时表示尚未发现活动会话。
- `set-mode`、`selector`、规则查询和连接操作均绑定会话及请求 ID，单次命令等待 5 秒。扩展回读实际模式和成员。连接 ID 带会话前缀，上一会话的详情页无法关闭新会话中同名的连接。
- 规则窗口、搜索及连接列表按每条 JSON 回复最多 24 KiB 分页。规则查询在 NAPI 工作线程读取转发引擎的规则和命中数。连接游标只能消费一次。最后一次请求结束 5 秒后清理残留快照。单行编码已超过页面容量时，查询报告失败，避免截断规则或返回虚假的空列表。

## 已完成的本机验证

- 仓库与 CI 固定 Rust 1.97.0。本机使用 Rust 1.100.1 stable 运行主机测试，使用 `nightly-2026-11-08` 和 `-Z build-std=std,panic_abort` 交叉编译 `aarch64-unknown-linux-ohos`。已用 DevEco NDK 严格链接 NAPI 共享库并核对七个 `arcadia_ohos_*` 导出入口。
- C++ socket 保护桥接在主机上覆盖未注册拒绝、过期 ticket、重复完成、延迟回调、取消唤醒、64 槽饱和和迟到回调，连续 10 轮通过。
- 固定 Flutter-OHOS `3.41.10-ohos-1.0.0` 通过静态分析和 139 项主机定向测试。`flutter build hap --release --no-codesign` 生成 94,023,602 字节的未签名 HAP，SHA-256 为 `FBA47153AF44C275A3F5DB56BF3ED3E212C89484B780C039768FFAD1CF9C9060`。该校验值仅对应这次构建。
- 已核对包内 `libflutter.so`、`libapp.so`、`libarcadia_core.so`、`librust_lib_arcadiaplus.so` 和 `libc++_shared.so` 的 AArch64 架构，以及 ArkTS 命令绑定、配置为非公开的 VPN 扩展、`Country.mmdb` 校验值和 `liquid_lens.frag` 资源。
- 当前没有连接 HarmonyOS 真机，因此授权弹窗、真实移动网络、IPv6 出口、系统回收、socket 豁免和设备 GPU 性能仍未完成设备级验证。
- 这条数据路径使用系统 VPN TUN、用户态 Corduit/solidtcp 和 socket 保护。仓库没有证据证明专有网卡卸载、内核级转发或跨设备零拷贝，文档和发布说明不会把这些能力写成已支持。

## 权限说明

| 权限 | 说明 |
|------|------|
| `ohos.permission.INTERNET` | 网络访问（已声明） |
| `ohos.permission.GET_NETWORK_INFO` / `SET_NETWORK_INFO` | 网络状态（已声明） |
| VPN 授权 | 系统对话框授予，随应用卸载重置；无需在 module.json5 声明 |

## 真机验证清单（发布前逐项执行）

1. 在已签名的真机包上分别测试同意、拒绝、授权超过 60 秒和超时后再次启动。核对会话 ID 和系统 VPN 状态，确认旧请求不能中断新隧道。
2. 检查 `HarmonyOS packet path started on fd` 日志。分别验证进程级保护与逐 socket 保护，确认代理出站不会回流到 TUN，保护被拒绝的连接不能继续拨号。
3. 从未显式配置 HTTP 代理的应用发起 IPv4、IPv6、DNS、TCP 和 UDP 请求。核对服务端观察到的出口、规则命中和连接记录。显式访问混合端口只验证监听与代理链路。
4. 在 Wi-Fi、蜂窝网络和断网恢复之间切换。切换模式、选择节点、分页搜索规则和关闭连接后，对照实际流量及转发结果。
5. 分别重建 UI、回收扩展、撤销系统授权和主动停止。核对会话恢复、状态未知提示、旧连接操作拒绝及路由清理。系统销毁回调返回后能否完成异步清理需要单独记录。
6. 记录设备型号、引擎后端、帧时间及两个进程的内存，滚动背景并拖动导航，检查可用时的折射和不支持着色器时的回退。
7. 从文档选择器分别取消、导入 UTF-8 配置、选择超限文件。重启应用后检查本地副本。再用返回 403、429、无效 UTF-8 和错误规则的订阅刷新，核对提示、原配置、流量统计和离线规则，确认诊断中没有订阅地址或节点凭据。

## 已知边界（有意为之，不做静默降级）

- **双栈配置**。`VpnConfig` 声明 `198.18.0.1/16` 与 `fd7a:115c:a1e0:1::1/64`、两条默认路由 `0.0.0.0/0` 和 `::/0`，以及两种地址族的 DNS。配置声明无法证明系统实际安装了所有路由。IPv6 字面量、缓存的 AAAA 记录、IPv6-only 网络、扩展头、分片和 ICMPv6 都需要真机逐项验证。
- **分应用代理未暴露**：`trustedApplications / blockedApplications` 能力系统侧具备，
  但尚未在 UI 上提供入口，配置序列不做无据声明。
- **插件注册**：`ArcadiaPlusPlugin` 采用标准 `FlutterPlugin` 生命周期实现，
  由 `EntryAbility.configureFlutterEngine` 在引擎创建后注册
  （`flutterEngine.getPlugins()?.add(...)`）。UI 进程侧不存在需要手工接线的
  对接点；若后续引入带 ohos 平台的 pub 插件，生成器会走常规
  GeneratedPluginRegistrant 路径。
- CI 的 OHOS 工具链基于 Flutter 3.41.10，使用 Dart
  3.11.5。准备脚本检查工具链版本并选择鸿蒙 SDK 范围、兼容依赖和组件适配包。不支持的
  SDK 线直接报错。修改只存在于构建工作区并打印 `git diff`。上游
  `pubspec.lock` 不作为鸿蒙的强制锁文件，pub 按声明的约束重新解析，随后
  使用鸿蒙工具链分析和测试代码。

## CI（GitHub Actions）

`.github/workflows/ci.yml` 的 `ohos` 作业与 `release.yml` 的 `ohos` 作业共用三个
复合 action：

| action | 职责 |
|--------|------|
| `.github/actions/setup-ohos` | 下载/校验 command-line-tools（SHA-256；内含完整且自洽的 HarmonyOS 5.1.0 SDK：`openharmony` + `hms`），按原样解包并断言 SDK 两半齐备，导出 `DEVECO_SDK_HOME` / `OHOS_NDK` |
| `.github/actions/checkout-flutter-ohos` | 检出固定 tag 的 `flutter_flutter`（唯一能执行 `flutter build hap` 的 SDK） |
| `.github/actions/prepare-ohos-build` | 校验 `compatibleSdkVersion` 为 `5.1.0(18)` 且不设 `targetSdkVersion`；选择鸿蒙依赖、解析、分析和测试；预热并修补 embedding HAR |

随后依次运行 `python ohos/scripts/build_rust_ohos.py` 和 `flutter build hap --release [--no-codesign]`，
收尾用 `unzip -l` 断言 HAP 内确实含有
`libs/arm64-v8a/{libapp.so,librust_lib_arcadiaplus.so,libarcadia_core.so}`，
避免出现「构建绿但包是空壳」；再用 SDK 的 `hap-sign-tool.jar verify-app` 把产物的真实签名
状态查出来、与文件名对照。**结果只记录与告警，从不拦截发布**：本仓库不要求配置任何
secrets，预期的发布产物就是 `-unsigned.hap`；名字与实情不一致会在 Actions 里留下
一条 warning 注解，供需要时定位。发布作业在配置了 `ARCADIAPLUS_OHOS_*` secrets 时
输出**签名** HAP（`app.p12` / `app.cer` / `app.p7b` + 口令），未配置时输出
`-unsigned.hap`：未签名 HAP 装不进真机，需要装机时按本文档在本地签一次即可
（调试 Profile 仍是设备白名单，装机范围有限——这是一条可选路径，不影响发布）。

两个作业都把两个下载缓存到 `$RUNNER_TEMP/ohos-downloads`；缓存键包含版本与 SDK
校验和，命中即免下载（命中后仍会再次校验 SHA-256）。

### 签名材料（`ARCADIAPLUS_OHOS_*` secrets，可选）

不配置任何 secrets 也能正常发版（产物就是 `-unsigned.hap`）。想让发布直接带**已签名**
HAP 时，再准备以下三件套与三枚凭据，全部来自 DevEco 的签名配置，以 base64 形式存进仓库 Secrets：

| Secret | 内容 |
|--------|------|
| `ARCADIAPLUS_OHOS_KEYSTORE_BASE64` | `.p12` 密钥库 |
| `ARCADIAPLUS_OHOS_KEYSTORE_PASSWORD` / `ARCADIAPLUS_OHOS_KEY_ALIAS` / `ARCADIAPLUS_OHOS_KEY_PASSWORD` | 密钥库口令 / 别名 / 密钥口令 |
| `ARCADIAPLUS_OHOS_CERT_BASE64` / `ARCADIAPLUS_OHOS_PROFILE_BASE64` | `.cer` 证书 / `.p7b` Profile |
| `ARCADIAPLUS_OHOS_SIGN_ALG`（可选） | 仅手动创建的 RSA 密钥需要，填 `SHA256withRSA`；缺省按 `SHA256withECDSA` 处理 |

生成一次即可（自动签名链；不需要本地能构建 HAP）：

1. DevEco Studio（与本仓库 CI 同代，5.1.x）登录**已实名认证**的华为开发者账号，打开本仓库的 `ohos/` 目录；
2. `File → Project Structure → Signing Configs` 勾选自动生成签名并等待完成——它会在 AGC 侧为
   `com.blueokanna.arcadiaplus` 登记调试证书与 Profile，并把 `material` 写进工程的
   `build-profile.json5`：`storeFile`/`certpath`/`profile` 三个路径与
   `storePassword`/`keyAlias`/`keyPassword` 三个凭据（材料文件位于 `%USERPROFILE%\.ohos\config\`）；
3. 一键导出——脚本读取 `build-profile.json5` 中 DevEco 写入的三个路径与三枚凭据，把
   `.p12`/`.cer`/`.p7b` 转成 `%TEMP%\ohos-signing-secrets\<Secret 名>.txt`
   （ASCII、无 BOM、无换行），并用 DevEco 自带 keytool 验证密钥库可打开、配置的别名
   存在，同时给出 `signAlg`（即 `ARCADIAPLUS_OHOS_SIGN_ALG` 应填的值）：

   ```powershell
   powershell -ExecutionPolicy Bypass -File ohos/scripts/export-signing-secrets.ps1
   ```

4. 打开 GitHub 仓库 → **Settings → Secrets and variables → Actions → New repository
   secret**，逐个新增：三个 `.txt` 的全文（文件名去掉 `.txt` 即 Secret 名，见上表）、
   脚本打印的三枚明文凭据、以及按需的 `SIGN_ALG`（缺省 `SHA256withECDSA`，只有
   手动创建的 RSA 密钥才需要填）；
5. `git restore ohos/build-profile.json5` **还原**该文件——它此刻含明文口令与本机绝对路径，
   绝不能提交；CI 也依赖其中 `"signingConfigs": []` 作为注入占位。

自动签名产出的是**调试**证书与 Profile：可侧载装机，不能上架 AppGallery。上架需要在 AGC
申请发布证书与发布 Profile（同一 bundle name），用 DevEco「生成密钥与 CSR」换取 `.cer`
并下载配对的 `.p7b`，然后换成发布三件套与口令即可——工作流只负责把材料注入签名配置，
不区分签名类型；密钥算法不是 ECDSA 时用 `ARCADIAPLUS_OHOS_SIGN_ALG` 声明。

调试 Profile 是一份**设备白名单**：清单内的设备都能安装（设备可以多选，上限以「设备管理」
页面显示的额度为准），清单外的装不了。要把 CI 产物装到更多设备：把设备 UDID 注册进
「设备管理」→ 编辑该 Profile 勾上新设备 → 重新下载 `.p7b` → 更新 GitHub 的
`ARCADIAPLUS_OHOS_PROFILE_BASE64`（代码与工作流不用动）。要让**不限设备的任何人**安装，
唯一官方途径是**应用市场分发**——HarmonyOS 从系统层面关闭了任意侧载（设备只信任华为
签发、经市场或白名单授权的安装；把 HAP 文件直接发给别人会被系统拦截），这不是本工程的
构建或签名方式能改变的；调试白名单是唯一"侧载"形态，但只覆盖登记过的设备。上架流程：
在 AGC 用同一 bundle name 创建应用，申请**发布证书 + 发布 Profile**
（发布 Profile 没有设备列表），把三个 `*_BASE64` secrets 换成发布三件套（工作流不用改，
它只负责注入材料、不区分证书类型），上架物料是 App Pack（DevEco `Build → Build App(s)`
产出），通过审核后用户即可在应用市场安装；还没有准备好公开上架时，可以先走 AGC 内测/
邀请测试渠道（测试用户同样经应用市场安装）。网络代理类应用的上架审核通常更严格，能否
过审以华为审核结果为准。

未签名 HAP 有两个现成来源（不必在本地准备 Flutter-OHOS 工具链）：**CI**——每次 push 后，
Actions 的 `ohos` 作业会把 `ArcadiaPlus-ci-ohos-arm64-unsigned.hap` 作为产物上传；
**Release**——未配置 `ARCADIAPLUS_OHOS_*` secrets 时，发布会直接附带
`ArcadiaPlus-<tag>-ohos-arm64-unsigned.hap`。未签名的 HAP 任何设备都装不了，用
`sign-hap.ps1` 在本地签一次即可——它会自己找到 `hap-sign-tool.jar` 与 DevEco 的 JBR，
读取 `build-profile.json5` 里 DevEco 写下的材料，签名后立刻用 `verify-app` 验证成品：

```powershell
powershell -ExecutionPolicy Bypass -File ohos/scripts/sign-hap.ps1 `
  -Hap ArcadiaPlus-v1.0.5-ohos-arm64-unsigned.hap
```

材料不在 `build-profile.json5` 里（或文件被还原成空 `signingConfigs`）时，显式传
`-Keystore/-Cert/-Profile/-KeystorePassword/-KeyAlias/-KeyPassword` 六个参数，内容见
上一节表格。验证通过说明材料与口令自洽，随后 `hdc install <…-signed.hap>` 即可装机
（调试 Profile 只接受其登记过的设备——DevEco 自动签名时连接设备即自动登记）。

## 常见问题

**Q：安装 HAP 提示「解析安装包出现问题」？**
A：系统对"签名不可用"的包统一只回这一句，按顺序排查（`hdc install <hap>` 给出的错误码
比点按安装具体，优先用它）：

1. **文件名是 `-unsigned.hap`**：未签名的包任何设备都装不了，先用上文
   `sign-hap.ps1` 签一次；脚本与 CI 的 `verify-app` 都能在装机前证明签名真的在包里，
   不必靠设备报错猜。
2. **签过名但设备不在白名单**：调试 Profile 是设备清单，未登记的整机拒装。
   在 AGC「设备管理」添加该设备 UDID、重新下载 `.p7b`，再替换
   `ARCADIAPLUS_OHOS_PROFILE_BASE64`（或本地用新 `.p7b` 重签一次）——
   换了 Profile 必须重签，旧包不会因为换了 secrets 就生效。
3. **材料与包不匹配**：密钥/证书/Profile 必须都来自 bundle name
   `com.blueokanna.arcadiaplus` 这一个应用；拿错别的应用的三件套、或手改过
   `app.json5` 的 bundleName，都会被拒。
4. **设备系统版本过低**：`compatibleSdkVersion` 是 `5.1.0(18)`，低于 API 18 的设备
   装不上（通常报兼容性错误，一并核对）。
5. **下载损坏**：用 Release 页 `SHA256SUMS` 核对
   （`certutil -hashfile <file> SHA256`）。

**Q：DevEco 提示不识别 `"type": "vpn"`？**
A：旧版工具链需在 SDK 的 `toolchains/modulecheck/module.json` 中为 extensionAbilities
添加 `vpn` 枚举，清缓存并重启 DevEco（官方已知问题）。

**Q：TUN 开启后应用自身断网？**
A：引擎出站 socket 未获豁免。检查日志中是否出现 `protectProcessNet applied`
或 `setProtectCallback` 相关行；两者都缺失时 `start_ohos_vpn` 会拒绝启动（拒绝优于自环）。

**Q：想看扩展进程的引擎日志？**
A：`<沙箱>/engine/engine.log`（应用的 `files` 目录下，`hdc file recv` 可取）。

**Q：DevEco 打开工程报 `Cannot find module 'flutter-hvigor-plugin'`？**
A：该 npm 包由 Flutter-OHOS 工具链准备（`flutter build hap` 会先写
`ohos/package.json` 再 `npm install`，把 fork SDK 里的
`packages/flutter_tools/hvigor` 装进 `node_modules/`）。没跑过工具链的检出里
没有它，`hvigorfile.ts` 因此改成「插件在则加载、不在则跳过」：CI 构建时插件必然
就位，本机 DevEco 不开工具链也能正常 sync（做签名配置、浏览代码）。若要在本机
跑完整 HAP 构建，先按「构建步骤」备好 fork SDK 并执行一次 `flutter build hap`，
插件才会就位。

**Q：DevEco 报 `The Rust engine for arm64-v8a has not been built`？**
A：先运行 `python ohos/scripts/build_rust_ohos.py` 生成两份 Rust 库，再回到 DevEco 构建。Rust 链接器和 DevEco 的 CMake 都使用 HarmonyOS SDK 自带的 Clang。
