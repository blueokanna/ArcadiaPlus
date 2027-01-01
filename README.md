# ArcadiaPro

[English](README_EN.md) · [构建](#构建) · [验证](#验证)

ArcadiaPro 是基于 Corduit 和 RecurseX 的代理客户端。应用通过系统文件选择器导入 Corduit、Mihomo 或 sing-box 可移植配置，提供本地 HTTP、SOCKS5 和混合监听，并集中展示策略组、连接、规则命中和日志。

原生前端位于 `native/`，直接链接 ArcadiaPlus 内核 `lib-arcadiaplus`。[原版 ArcadiaPlus](https://github.com/blueokanna/ArcadiaPlus/tree/dev)

配置页支持文件、剪贴板文字和 HTTP(S) 订阅。可打开 PNG 或 JPEG 二维码，也可在 Android、iOS 和 HarmonyOS 用相机扫描。确认后才下载订阅或保存配置。新订阅默认每两小时刷新一次，可在配置页关闭。应用进程运行期间才会自动刷新，失败后 15 分钟重试。转发中的订阅更新在下次启动代理时生效。下载和校验的上限为 16 MiB，更新失败时保留最近一次有效版本。ArcadiaPro 可读取旧版单配置文件，将监听绑定到回环地址，并注册内置 GeoIP 数据库。

首页在宽屏排列两列卡片，手机竖屏使用底部导航。布局面板可调整卡片显隐和间距，并提供保存、取消和重置。流量图显示 Corduit 的实时速率、累计流量及直连和代理计数。服务检测、IPv4/IPv6 出口查询和 Cloudflare 测速按需运行。IP.SB 查询失败或缺少坐标时，同一检测路径可通过 ident.me 补查。出口地址可复制，地名和 Natural Earth 地球标记取自同一条定位记录。

请求页可切换活动连接和 DNS 查询历史，规则诊断和日志有独立页面。**设置 → 配置**可设置 IPv6、日志级别、TCP 并发、本地 DNS、Fake-IP 和嗅探。覆盖项在下次启动代理时生效，默认使用配置文件设置。

桌面快捷操作通过 Corduit 控制 TUN。Windows、GNOME 和 macOS 可将运行中的 HTTP 或混合监听设为系统代理。停止代理或正常退出时，ArcadiaPro 恢复仍由本次会话持有的设置。macOS 写入系统设置使用系统授权。Android 获得 VPN 授权后可通过运行中的 SOCKS5 或混合监听转发流量。

## 架构

| 平台 | 界面宿主 | 图形后端 |
| --- | --- | --- |
| Windows | winit | Win32 Vulkan、WGL OpenGL |
| Linux | winit | Wayland 或 X11 Vulkan、EGL 或 GLX OpenGL |
| macOS | winit | MoltenVK 与 `CAMetalLayer`、CGL OpenGL |
| Android 7.0 及以上 | 原生 `Activity` 和 `SurfaceView` | `VK_KHR_android_surface` |
| iOS 15 及以上 | 同一 Rust 组件树，SwiftUI 宿主 | MoltenVK 与 `CAMetalLayer`、`VK_EXT_metal_surface` |
| HarmonyOS NEXT | 同一 Rust 组件树，ArkUI 宿主 | `XComponent` 纹理与 `VK_OHOS_surface` |

桌面和移动端共享 Rust 页面模型、布局、绘制和无障碍语义。Material 3 Expressive 底栏和侧栏的指示器跟随拖动，松手后切页。各主页面记住离开时已呈现的滚动位置。在**设置 → 关于 → 图形**查看当前 API 和设备，也可选择下次启动使用的后端。`ARCADIA_RENDERER=auto|vulkan|opengl` 可覆盖单次启动的偏好。[Material 图标授权](native/src/screen/paint/material-icons.LICENSE)

Vulkan 将可见图元直接写入映射缓冲区，重绘交换链图像的变化区域，再提交完整缓冲。惯性滚动停止后补画完整一帧。在途帧共用字形图集，文字布局缓存设有容量上限，缺少字形时才加载系统字体。Android 根据 `SurfaceView` 的尺寸创建交换链缓冲，并复用已呈现帧的无障碍节点数据。绘制、触摸命中和无障碍共用呈现时的几何坐标。

配置索引、布局与代理偏好、系统代理恢复记录、界面动作和无障碍桥接使用 NextJson。Linux AT-SPI 的 D-Bus 依赖链仍引入 Serde。

## 构建

仓库固定 Rust `1.97.0`。以下命令从仓库根目录执行。

### Windows、macOS、Linux

Windows 使用 MSVC C++ 工具、Windows SDK 和 NVIDIA、AMD 或 Intel 图形驱动。Linux 使用 Mesa 或厂商驱动，并安装 Vulkan loader 及 Wayland、X11、xkbcommon、EGL 和 GL 开发库。macOS 安装 Xcode 后运行 `bash native/ios/fetch-moltenvk.sh`，安装通过 Metal 呈现的 MoltenVK。

```sh
cargo build --manifest-path native/desktop/Cargo.toml --release --locked
```

可执行文件位于 `native/desktop/target/release/arcadiapro`。Windows 文件名为 `arcadiapro.exe`。桌面构建包含硬件 OpenGL 回退后端。仅构建 Vulkan 时加上 `--no-default-features`。

### Android

使用 JDK 21、Android SDK 36、NDK `28.2.13676358` 和 `cargo-ndk` `4.1.2`。

```sh
cargo install cargo-ndk --version 4.1.2 --locked
bash native/android/gradlew -p native/android :app:assembleDebug
```

Windows 使用 `native\android\gradlew.bat -p native\android :app:assembleDebug`。默认构建 ARM64、ARMv7 和 x86-64。加入 `-ParcadiaAbis=arm64-v8a` 可仅构建 ARM64，`-ParcadiaRustProfile=release` 可在调试签名包中使用优化后的 Rust 库。APK 位于 `native/android/app/build/outputs/apk/debug/`。

### iOS

在 macOS 安装 Xcode 和 XcodeGen。MoltenVK 的下载脚本验证归档 SHA-256，Xcode 按目标 SDK 选择相应的静态库。

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
bash native/ios/fetch-moltenvk.sh
cd native/ios
xcodegen generate
xcodebuild -project ArcadiaPro.xcodeproj -scheme ArcadiaPro \
  -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

真机安装使用 Xcode 的开发签名设置。

### HarmonyOS NEXT

安装带原生 SDK 的 DevEco Studio，将 `node`、`ohpm` 和 `hvigorw` 加入 `PATH`，设置 `DEVECO_SDK_HOME`。Windows 验证构建使用 DevEco Studio 自带的 Node.js。

```sh
rustup target add aarch64-unknown-linux-ohos
python native/harmony/build-rust.py
cd native/harmony
ohpm install --all
hvigorw assembleHap -p product=default -p module=entry@default -p buildMode=release
```

Rust 构建脚本接受 `--ndk` 指定 SDK。构建调试包时，为脚本传入 `--debug`，并将 Hvigor 的 `buildMode` 设为 `debug`。HAP 位于 `native/harmony/entry/build/default/outputs/default/`。设备安装使用 DevEco 签名配置。

## 验证

```sh
cargo test --manifest-path rust/Cargo.toml --locked --no-default-features --features native --tests
cargo test --manifest-path native/Cargo.toml --features desktop,experimental-opengl --locked --lib
```

80 项内核测试和 12 项原生前端测试通过，另有 5 项内核测试标记为忽略。前端测试覆盖自适应布局、字形复用、拖动导航、诊断页返回、出口位置选择、旧版配置读取和订阅回滚。

Windows x64 在 RTX A4000 Laptop GPU 上验证了 Vulkan 和 OpenGL 的导航、宽窄布局、首页编辑和渲染后端偏好恢复。屏蔽 Vulkan 驱动后，自动模式使用硬件 OpenGL。两个后端都通过了实网定位、地球标记绘制、IPv4 剪贴板及四个配置子页的往返检查。单次滚轮输入呈现了 10 个滚动位置。

Windows x64 纯 Vulkan 发行包通过 UI Automation 验证了五个主页面、首页布局、导航外观、网络设置、规则诊断、日志和关于页。鼠标拖动宽屏侧栏与窄屏底栏均在松手后切页，滚动停稳与空闲截图逐像素一致。首页预热后每秒采样一次，共 8 次，工作集中位数为 119.41 MiB，私有字节中位数为 141.79 MiB。采样期间进程 CPU 时间增加 31.25 ms。

同一 Windows 主机上，早期 Vulkan 调试包与当前调试包各采集 8 个首页空闲样本。工作集中位数为 127.12 → 127.11 MiB，私有字节中位数为 141.96 → 143.37 MiB。两次采样的进程 CPU 时间增量均为 62.5 ms。

标准 APK 在独立 API 35 x86-64 模拟器上验证了亮色和深色各 8 次返回首页，共用同一 `SurfaceView`，并恢复各主题的流量卡片位置。1,216 帧录屏中有 964 帧同时显示两个面板，未检测到黑帧。该包还通过了上下行各 1,320,000 字节的转发、首页布局保存、取消、重置、规则与日志导航和订阅回滚检查。此前的 PLK110 真机和独立模拟器回归分别采样 1,589 帧和 1,335 帧，均未检测到黑帧。

标准 Android 调试 APK 的包名为 `com.blueokanna.arcadiaplus.future.debug`。APK 通过 V2 签名与 16 KiB ZIP 对齐检查，ARM64、ARMv7 和 x86-64 原生库通过 16 KiB ELF 段对齐检查。SHA-256 为 `A475DBDF2E75BEB03A1AB347D667691111BF0D733BAA31D0E0CD513792B7E7DC`。

API 35 模拟器验证了 Android VPN 授权、HTTP 隧道转发、断开后移除接口、重连和停止。二维码通过了 PNG 图片和合成相机帧的确认导入检查。定时订阅在旧监听继续服务时保存新版本，并在重启代理后启用新监听。标准 APK 保存了 DNS 覆盖项，并在重启代理后用配置文件的 hosts 记录应答。

Linux x86-64 双后端已交叉编译并链接为 ELF64 可执行文件。Apple Silicon macOS 双后端通过交叉编译检查，Windows 上的 Zig 链接器在 `-exported_symbols_list` 处报错。GNOME 系统代理在模拟 GSettings 下通过启用、恢复、写入失败回滚和外部修改检查。iOS Swift 源码和 C 桥接头通过语法检查，完整构建需要 Xcode 的 iOS SDK。

HarmonyOS 未签名发行 HAP 包含 ARM64 原生宿主，包名为 `com.blueokanna.arcadiaplus.future`。SHA-256 为 `819A504988B3262A0F405D302ECE7217817ED44DD247A56309B85E9CE0EB27F1`。

| PLK110 ARM64 调试包，实际 90 Hz | 首页 PSS，5 次采样中位数 | 滚动缓冲间隔 P95 | Vulkan 绘制回调 P95 |
| --- | ---: | ---: | ---: |
| 基线 | 154,493 KiB | 11.46 ms | 2.09 ms |
| 更新渲染器和 Android 宿主后 | 135,747 KiB | 11.57 ms | 5.11 ms |

两次采样使用同一台设备、应用包名和滚动手势。SurfaceFlinger 分别记录到 463 和 452 个缓冲间隔，两版中位数均为 11.07 ms。首页 PSS 下降 12.1%。这次渲染对照早于 Android VPN 与二维码图片导入改动。

| 历史测量环境 | 首页内存中位数 | 空闲采样 |
| --- | --- | --- |
| Windows x64 Vulkan 验证包，RTX A4000 Laptop GPU | 工作集约 119.78 MiB，私有字节 142.32 MiB | 每秒采样一次，共 8 次，进程 CPU 时间增加 46.88 ms |
| PLK110 ARM64 调试包 | RSS 283.11 MiB，PSS 136.69 MiB | 5 个内存样本，9 秒 Perfetto 记录中 Vulkan 绘制回调为 0 |
| PLK110 ARM64 优化验证包 | RSS 235.50 MiB，PSS 92.14 MiB | 5 个内存样本，9 秒 Perfetto 记录中 Vulkan 绘制回调为 0 |
| Android API 35 x86-64 模拟器调试包 | RSS 174.12 MiB，PSS 81.75 MiB | 5 个内存样本，9 秒 Perfetto 记录中 Vulkan 绘制回调为 0 |

Windows 验证包和 Android ARM64 优化包使用发行优化参数。为降低 Windows 主机的链接内存占用，本地构建向最终 Rust 编译单元传入了 `-C lto=off`。Android 使用与 Rust LLVM 版本匹配的 LLD，链接时还传入了 `--thinlto-jobs=1` 和 `--lto-O0`。

| PLK110 调试包，实际 90 Hz | 有效缓冲间隔 | 中位数 | P95 |
| --- | ---: | ---: | ---: |
| 连续滚动首页 | 599 | 11.07 ms | 11.32 ms |
| 流量图可见，HTTP 回环转发 | 265 | 11.07 ms | 11.43 ms |

表中间隔取自 SurfaceFlinger 的 `SurfaceView` 新缓冲事件。滚动期间，显示帧时间线记录了 599 个实际呈现间隔，中位数 11.07 ms，P95 11.07 ms，其中 20 个超过 16.67 ms。流量图测试的 Vulkan 绘制回调耗时 P95 为 2.10 ms。另一次 8 秒空闲记录中，绘制回调数和进程 CPU 计数增量均为 0。请求 120 Hz 时，应用窗口实测仍为 90 Hz。[验证说明](docs/routing-and-android-validation.md)

本轮 ARM64 优化验证包在 PLK110 实际 90 Hz 模式下记录了 455 个滚动缓冲间隔，中位数 11.07 ms，P95 为 11.29 ms。显示帧时间线中的 457 个呈现间隔中位数和 P95 均为 11.07 ms。Vulkan 回调耗时 P95 为 1.15 ms。将刷新率上下限设为 120 Hz，或通过 `cmd display` 临时请求 120 Hz 后，ArcadiaPro 窗口的显示模式仍为 90 Hz。测试结束时已恢复设备的旋转和刷新率设置。

RustSec 审计阻止已知漏洞、不健全依赖和撤回版本。原生锁文件中 `ttf-parser`、`zbus_names`、`zvariant` 和 `zvariant_derive` 的停止维护公告仍会显示。[审计工作流](.github/workflows/security.yml)

iOS 与 HarmonyOS VPN、DNS 上游编辑、自定义测速、壁纸和逐页视觉一致性仍待完成。实机覆盖还包括最新 PLK110 包、iOS 与签名后的 HarmonyOS、Linux Mesa、macOS Metal、Windows AMD 与 Intel、桌面代理与 TUN，以及 IPv6 出口复制。移动端沿用原生分支的安装标识，应用名称与桌面二进制使用 ArcadiaPro。[旧版界面参考](docs/images/README.md)

[许可证](LICENSE)
