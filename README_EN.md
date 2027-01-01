# ArcadiaPro

[中文](README.md) · [Build](#build) · [Validation](#validation)

ArcadiaPro is a proxy client built on Corduit and RecurseX. It imports portable Corduit, Mihomo, and sing-box profiles through the system document picker, serves local HTTP, SOCKS5, and mixed listeners, and exposes policy groups, connections, rule hits, and logs.

The native frontend under `native/` links the ArcadiaPlus core, `lib-arcadiaplus`. [Original ArcadiaPlus client](https://github.com/blueokanna/ArcadiaPlus/tree/dev)

Profiles accepts files, clipboard text, and HTTP(S) subscriptions. Open a PNG or JPEG QR image or scan it with the Android, iOS, or HarmonyOS camera. Confirm the result before the app fetches a subscription or saves a profile. New subscriptions refresh every two hours while the app runs, with a 15-minute retry after failure and a per-profile switch. An update saved during forwarding takes effect on the next proxy start. Downloads and validation use a 16 MiB limit, and a failed update preserves the last usable revision. ArcadiaPro reads legacy single-profile data, binds listeners to loopback, and registers the bundled GeoIP database.

Home pairs dashboard cards on wide displays and keeps bottom navigation on phones in portrait. The layout panel lets you adjust visibility and spacing, then save, cancel, or reset the changes. The traffic chart shows Corduit's live rates, cumulative totals, and direct and proxy counters. Service checks, IPv4 and IPv6 exit lookups, and Cloudflare speed tests run on request. Exit lookups can fall back from IP.SB to ident.me on the same network path. The displayed place and globe marker use the same location record, and the addresses can be copied.

Requests shows active connections and DNS query history. Rule diagnostics and logs open on dedicated pages. **Settings → Configuration** offers IPv6, log level, concurrent TCP, local DNS, Fake-IP, and sniffing overrides. Each option follows the profile by default. Overrides take effect on the next proxy start.

Desktop Quick Actions exposes Corduit's TUN control. Windows, GNOME, and macOS can use a running HTTP or mixed listener as the system proxy. ArcadiaPro restores settings still owned by the session when the proxy stops or the app closes normally. macOS writes use system authorization. Android can route traffic through a running SOCKS5 or mixed listener after VPN consent.

## Architecture

| Platform | Window host | Graphics backend |
| --- | --- | --- |
| Windows | winit | Win32 Vulkan, WGL OpenGL |
| Linux | winit | Wayland or X11 Vulkan, EGL or GLX OpenGL |
| macOS | winit | MoltenVK and `CAMetalLayer`, CGL OpenGL |
| Android 7.0 or later | Native `Activity` and `SurfaceView` | `VK_KHR_android_surface` |
| iOS 15 or later | Shared Rust component tree, SwiftUI host | MoltenVK with `CAMetalLayer` and `VK_EXT_metal_surface` |
| HarmonyOS NEXT | Shared Rust component tree, ArkUI host | `XComponent` texture and `VK_OHOS_surface` |

Desktop and mobile share Rust page models, layout, painting, and accessibility semantics. The Material 3 Expressive navigation indicator follows the pointer along the floating bar or rail and commits on release. Each destination retains its presented scroll position. **Settings → About → Graphics** shows the active API and GPU and lets you select a renderer for the next launch. Set `ARCADIA_RENDERER` to `auto`, `vulkan`, or `opengl` for a single launch. [Material icon license](native/src/screen/paint/material-icons.LICENSE)

Vulkan writes visible primitives directly to mapped storage, repaints the changed area of each acquired swapchain image, and presents the complete buffer. A stopped fling requests a final complete redraw. In-flight frames share the current glyph atlas. A bounded cache retains text layouts and loads system fonts for fallback glyphs. Android sizes swapchain buffers to the `SurfaceView` and reuses accessibility data for the current frame. Painting, hit testing, and accessibility share the layout used for presentation.

NextJson handles profile indexes, layout and proxy preferences, system proxy recovery journals, UI actions, and accessibility transport. The Linux AT-SPI D-Bus dependency chain still pulls in Serde.

## Build

The repository pins Rust `1.97.0`. Run these commands from the repository root.

### Windows, macOS, and Linux

Windows requires the MSVC C++ tools, Windows SDK, and NVIDIA, AMD, or Intel graphics drivers. Linux uses Mesa or a vendor driver, the Vulkan loader, and development libraries for Wayland, X11, xkbcommon, EGL, and GL. On macOS, install Xcode and run `bash native/ios/fetch-moltenvk.sh` to install MoltenVK for Metal-backed presentation.

```sh
cargo build --manifest-path native/desktop/Cargo.toml --release --locked
```

The executable is `native/desktop/target/release/arcadiapro`, or `arcadiapro.exe` on Windows. The desktop build includes the hardware OpenGL fallback. Add `--no-default-features` for a Vulkan-only build.

### Android

Use JDK 21, Android SDK 36, NDK `28.2.13676358`, and `cargo-ndk` `4.1.2`.

```sh
cargo install cargo-ndk --version 4.1.2 --locked
bash native/android/gradlew -p native/android :app:assembleDebug
```

On Windows, run `native\android\gradlew.bat -p native\android :app:assembleDebug`. The default build includes ARM64, ARMv7, and x86-64. Pass `-ParcadiaAbis=arm64-v8a` for an ARM64-only APK or `-ParcadiaRustProfile=release` for optimized Rust code in a debug-signed package. The APK is under `native/android/app/build/outputs/apk/debug/`.

### iOS

Install Xcode and XcodeGen on macOS. The MoltenVK download script verifies the archive SHA-256. Xcode selects the static library for the device or simulator SDK.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
bash native/ios/fetch-moltenvk.sh
cd native/ios
xcodegen generate
xcodebuild -project ArcadiaPro.xcodeproj -scheme ArcadiaPro \
  -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build
```

Use Xcode development signing for device installation.

### HarmonyOS NEXT

Install DevEco Studio with the native SDK. Set `DEVECO_SDK_HOME` and add `node`, `ohpm`, and `hvigorw` to `PATH`. The Windows validation build used DevEco Studio's bundled Node.js.

```sh
rustup target add aarch64-unknown-linux-ohos
python native/harmony/build-rust.py
cd native/harmony
ohpm install --all
hvigorw assembleHap -p product=default -p module=entry@default -p buildMode=release
```

The Rust build script accepts `--ndk` to select the SDK. For a debug package, pass `--debug` to the script and set Hvigor `buildMode=debug`. The HAP is under `native/harmony/entry/build/default/outputs/default/`. Device installation uses a DevEco signing configuration.

## Validation

```sh
cargo test --manifest-path rust/Cargo.toml --locked --no-default-features --features native --tests
cargo test --manifest-path native/Cargo.toml --features desktop,experimental-opengl --locked --lib
```

The core suite passed 80 tests, with five marked ignored. Twelve native frontend tests cover adaptive layout, glyph reuse, drag navigation, diagnostic return, exit location selection, existing profiles, and subscription rollback.

On Windows x64 with an RTX A4000 Laptop GPU, Vulkan and OpenGL passed navigation, adaptive layout, dashboard editing, and renderer restart checks. Automatic mode selected hardware OpenGL when Vulkan drivers were disabled. Both backends passed live geolocation, globe marker rendering, IPv4 clipboard, and round trips through the four Configuration subpages. One wheel event presented ten successive scroll positions.

The Windows x64 Vulkan-only release build passed UI Automation across all five destinations, the dashboard layout editor, navigation appearance, network settings, rule diagnostics, logs, and About. Mouse drags committed on release on the wide rail and narrow bottom bar. The settled and idle scroll screenshots matched pixel for pixel. Eight one-second Home idle samples after warmup had a median working set of 119.41 MiB and private bytes of 141.79 MiB. The process used 31.25 ms of CPU time during the sample.

On the same Windows host, eight Home idle samples per build compared an earlier Vulkan debug build with the current debug build. Median working set went from 127.12 to 127.11 MiB. Median private bytes rose from 141.96 to 143.37 MiB. Each sample window used 62.5 ms of process CPU time.

The standard APK passed eight Home returns in each theme on an isolated API 35 x86-64 emulator. All 16 kept the same `SurfaceView` and restored the traffic card position for that theme. The recording had 1,216 decoded frames, including 964 with both panels visible, and zero detected black frames. It also passed forwarding 1,320,000 bytes each way, dashboard save, cancel, and reset, navigation to Rules and Logs, and subscription rollback. Earlier PLK110 and isolated emulator runs detected zero black frames across 1,589 and 1,335 frames respectively.

The standard Android debug APK uses `com.blueokanna.arcadiaplus.future.debug`. The APK passed V2 signature and 16 KiB ZIP alignment checks. Its ARM64, ARMv7, and x86-64 libraries passed 16 KiB ELF segment alignment checks. The SHA-256 is `A475DBDF2E75BEB03A1AB347D667691111BF0D733BAA31D0E0CD513792B7E7DC`.

The API 35 emulator passed Android VPN consent, tunneled HTTP forwarding, interface removal, reconnect, and shutdown. A PNG and a synthetic camera frame both passed QR confirmation and import checks. A scheduled subscription saved a new revision while the existing listener served traffic. Restarting the proxy activated the new listener. The standard APK saved a DNS override and resolved a profile hosts entry after the next proxy start.

The dual-backend Linux x86-64 build cross-compiled and linked as an ELF64 executable. The dual-backend Apple Silicon macOS build passed its cross-compilation check. The Windows-hosted Zig linker rejected `-exported_symbols_list`. Simulated GNOME GSettings passed proxy activation, restore, failed-write rollback, and external-change checks. The iOS Swift sources and C bridge header passed syntax checks. A full iOS build requires the Xcode iOS SDK.

The unsigned HarmonyOS release HAP contains the ARM64 native host and uses `com.blueokanna.arcadiaplus.future`. Its SHA-256 is `819A504988B3262A0F405D302ECE7217817ED44DD247A56309B85E9CE0EB27F1`.

| PLK110 ARM64 debug builds at 90 Hz | Home PSS, median of five samples | Scroll buffer gap, P95 | Vulkan frame callback, P95 |
| --- | ---: | ---: | ---: |
| Baseline | 154,493 KiB | 11.46 ms | 2.09 ms |
| Updated renderer and Android host | 135,747 KiB | 11.57 ms | 5.11 ms |

The paired run used the same device, package ID, and gestures. SurfaceFlinger logged 463 baseline and 452 updated buffer intervals, with a median of 11.07 ms in both builds. Home PSS fell by 12.1%. This rendering comparison predates Android VPN and QR image import. [Validation guide](docs/routing-and-android-validation.md)

The optimized ARM64 validation package recorded 455 scrolling buffer intervals on the PLK110 at an active 90 Hz. Their median was 11.07 ms and P95 was 11.29 ms. The 457 presentation intervals in the display frame timeline had a median and P95 of 11.07 ms. Vulkan draw callbacks took 1.15 ms at P95. Five Home idle samples had median RSS of 235.50 MiB and PSS of 92.14 MiB. A separate nine-second idle trace recorded zero Vulkan draw callbacks. The in-app display mode stayed at 90 Hz when requesting 120 Hz through the refresh-rate settings and through a temporary `cmd display` preference. The tests restored the device's rotation and refresh-rate settings.

The RustSec audit fails on vulnerabilities, unsound dependencies, and yanked releases. The native lockfiles report maintenance advisories for `ttf-parser`, `zbus_names`, `zvariant`, and `zvariant_derive`. [Audit workflow](.github/workflows/security.yml)

iOS and HarmonyOS VPN, DNS upstream editing, custom speed testing, wallpaper options, and screen-by-screen visual parity remain open. Runtime coverage is pending for the current PLK110 build, iOS, signed HarmonyOS, Linux Mesa, macOS Metal, Windows AMD and Intel, desktop system proxy and TUN, and IPv6 clipboard copying. Mobile installation identifiers carry over from the native branch. [Historical interface reference](docs/images/README.md)

[License](LICENSE)
