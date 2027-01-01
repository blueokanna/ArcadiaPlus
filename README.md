# ArcadiaPro

[English](README_EN.md) · [构建](#构建) · [验证](#验证)

ArcadiaPro 是基于 Corduit 和 RecurseX 的代理客户端。应用通过系统文件选择器导入 Corduit、Mihomo 或 sing-box 可移植配置，提供本地 HTTP、SOCKS5 和混合监听，并集中展示策略组、连接、规则命中和日志。

ArcadiaPro 的原生前端位于 `native/`，直接链接 ArcadiaPlus 内核 `lib-arcadiaplus`。原生依赖图不含 Flutter、Dart、Calivene、egui、wgpu 或 GPUI。旧版应用见 [ArcadiaPlus](https://github.com/blueokanna/ArcadiaPlus/tree/dev)。

配置由后台工作线程校验，最大 16 MiB。导入成功后以原子替换方式写入应用私有目录。启动代理时，应用将监听绑定到回环地址，并在构建路由表前注册内置 GeoIP 数据库。首页展示上传和下载速率、累计流量、直连与代理流量以及历史曲线。运行期间支持规则、全局和直连切换、选择组成员、探测延迟和关闭连接。

请求页可切换活动连接和 DNS 查询历史。规则诊断和日志有独立页面。Windows 设置页可将运行中的 HTTP 或混合监听设为当前用户的系统代理。停止代理或正常退出时，Corduit 恢复仍由本次会话持有的系统设置。

## 架构

| 平台 | 界面 | Vulkan 呈现 |
| --- | --- | --- |
| Windows、Linux | Rust 保留式组件树，winit 窗口，Taffy 布局 | Win32、Wayland 或 X11 Vulkan Surface |
| macOS | 同一桌面组件树 | MoltenVK 与 `CAMetalLayer` |
| Android 7.0 及以上 | Jetpack Compose | `SurfaceView` 提供 `ANativeWindow`，通过 `VK_KHR_android_surface` 呈现 |
| iOS 15 及以上 | SwiftUI | MoltenVK 与 `VK_EXT_metal_surface` |
| HarmonyOS NEXT | ArkUI | `XComponent` 纹理与 `VK_OHOS_surface` |

渲染器通过 ash 管理 Vulkan 设备、交换链和帧同步。实例化 SDF 图元绘制圆角、渐层、线段和柔化背景。cosmic-text 负责文字塑形，Swash 生成灰度与彩色字形。界面使用 Material 3 Expressive 的色彩、形状和弹簧动效。三个移动宿主共享导航语义、页面数据和主题色，列表、按钮与文档授权由平台框架处理，流量画布由同一 Rust 渲染器绘制。

动画按单调时间推进，选中状态和流量曲线可以在运动中重新设定目标。渲染器记录每张交换链图像的待更新区域，并在驱动支持时提交增量呈现范围。移动端离开首页时暂停流量画布的帧调度并保留已绘制的画面。静态界面等待交互、模型更新或绘制期限。网络诊断按需采样，配置解析、监听启动和延迟探测由独立工作线程处理。

## 构建

仓库固定 Rust `1.97.0`。以下命令从仓库根目录执行。

### Windows、macOS、Linux

Windows 使用 MSVC C++ 工具、Windows SDK 和 Vulkan 驱动。Linux 使用 Vulkan loader、Vulkan 驱动以及 Wayland、X11 和 xkbcommon 开发库。macOS 在 Xcode 工具链就绪后，执行 `bash native/ios/fetch-moltenvk.sh` 安装固定版本的 MoltenVK。

```sh
cargo build --manifest-path native/desktop/Cargo.toml --release --locked
```

可执行文件位于 `native/desktop/target/release/arcadiapro`。Windows 文件名为 `arcadiapro.exe`。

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

安装带原生 SDK 的 DevEco Studio，将 `node`、`ohpm` 和 `hvigorw` 加入 `PATH`，设置 `DEVECO_SDK_HOME`。

```sh
rustup target add aarch64-unknown-linux-ohos
python native/harmony/build-rust.py
cd native/harmony
ohpm install --all
hvigorw assembleHap -p product=default -p module=entry@default -p buildMode=release
```

Rust 构建脚本也接受 `--ndk` 指定 SDK。HAP 位于 `native/harmony/entry/build/default/outputs/default/`。设备安装使用 DevEco 签名配置。

## 验证

```sh
cargo test --manifest-path rust/Cargo.toml --locked --no-default-features --features native --tests
cargo test --manifest-path native/Cargo.toml --features desktop --locked --lib
```

内核测试通过 78 项，另有 5 项标记为忽略。原生前端测试覆盖弹簧时序、无效配置回退、流量卡片布局和诊断页返回。Windows x64 已验证直绘窗口、五个导航入口和首页宽窄布局，系统代理切换仍需实测。Android 调试 APK 支持 ARM64、ARMv7 和 x86-64。在 PLK110 上，通过系统文件选择器导入配置、启动监听、完成回环转发、核对流量计数，并在停止后确认端口关闭。浅色和深色主题各往返首页八次，录屏未检测到流量图表黑帧。

HarmonyOS 已构建 ARM64 未签名 HAP，仍需真机运行验证。iOS 的 Swift 源码通过语法检查，Xcode 构建、签名和设备运行待验证。Linux 和 macOS 桌面仍需运行验证。

在 PLK110 上，代理停止且停留在首页时，8 秒 Perfetto 记录中 Vulkan 绘制回调数为 0。调试包转发回环流量时，SurfaceFlinger 获取新画布缓冲区的中位间隔为 16.6 ms，P95 为 16.9 ms。120 Hz 的参考周期为 8.33 ms，持续 120 Hz 呈现仍需实测。[验证说明](docs/routing-and-android-validation.md)

RustSec 审计阻止已知漏洞、不健全依赖和撤回版本。原生锁文件中 `ttf-parser`、`zbus_names`、`zvariant` 和 `zvariant_derive` 的停止维护公告仍会显示。[审计工作流](.github/workflows/security.yml)

当前版本提供本地监听。全设备 VPN/TUN、Linux 和 macOS 系统代理、多配置管理、订阅更新、二维码、高级设置和逐页视觉一致性仍在迁移。移动端沿用原生分支的安装标识，应用名称与桌面二进制使用 ArcadiaPro。[旧版界面参考](docs/images/README.md)

[许可证](LICENSE)
