# ArcadiaPro

[中文](README.md) · [Build](#build) · [Validation](#validation)

ArcadiaPro is a proxy client built on Corduit and RecurseX. It imports portable Corduit, Mihomo, and sing-box profiles through the system document picker, serves local HTTP, SOCKS5, and mixed listeners, and exposes policy groups, connections, rule hits, and logs.

The native frontend under `native/` links the ArcadiaPlus core, `lib-arcadiaplus`. Its dependency graph excludes Flutter, Dart, Calivene, egui, wgpu, and GPUI. The legacy client is maintained under [ArcadiaPlus](https://github.com/blueokanna/ArcadiaPlus/tree/dev).

A worker validates profiles up to 16 MiB and atomically replaces the active profile in the application data directory. On startup, ArcadiaPro binds listeners to loopback and registers its bundled GeoIP database before Corduit builds the routing table. Home displays upload and download rates, cumulative and per-route traffic totals, and traffic history. While the proxy runs, the client supports rule, global, and direct routing, policy selection, latency probes, and connection termination.

Requests shows active connections and DNS query history. Rule diagnostics and logs open on dedicated pages. On Windows, Settings can select a running HTTP or mixed listener as the current user's system proxy. On stopping the proxy or closing the app normally, Corduit restores settings still owned by the session.

## Architecture

| Platform | Interface | Vulkan presentation |
| --- | --- | --- |
| Windows and Linux | Retained Rust component tree, winit windows, Taffy layout | Win32, Wayland, or X11 Vulkan surfaces |
| macOS | Shared desktop component tree | MoltenVK and `CAMetalLayer` |
| Android 7.0 or later | Jetpack Compose | `SurfaceView` supplies an `ANativeWindow` for `VK_KHR_android_surface` |
| iOS 15 or later | SwiftUI | MoltenVK and `VK_EXT_metal_surface` |
| HarmonyOS NEXT | ArkUI | `XComponent` texture and `VK_OHOS_surface` |

The renderer manages Vulkan devices, swapchains, and frame synchronization through ash. Instanced signed-distance primitives draw rounded geometry, gradients, strokes, and softened backdrops. cosmic-text shapes text, and Swash rasterizes monochrome and color glyphs. The interface follows Material 3 Expressive color, shape, and spring motion conventions. Mobile hosts share navigation semantics, page data, and palette values. Platform frameworks provide controls and document authorization. Rust renders the traffic canvas.

Animations use monotonic time and can retarget the navigation indicator and traffic curves while they are moving. The renderer tracks damage per swapchain image and supplies incremental presentation regions where the driver supports them. Mobile hosts pause traffic rendering and retain the last frame while another destination is open. Static views wait for input, model updates, or a scheduled frame. A dedicated worker handles profile parsing, listener startup, diagnostics, and latency probes.

## Build

The repository pins Rust `1.97.0`. Run these commands from the repository root.

### Windows, macOS, and Linux

Windows requires the MSVC C++ tools, Windows SDK, and a Vulkan driver. Linux requires the Vulkan loader and driver, with development libraries for Wayland, X11, and xkbcommon. On macOS, install the Xcode toolchain and run `bash native/ios/fetch-moltenvk.sh` to install the pinned MoltenVK distribution.

```sh
cargo build --manifest-path native/desktop/Cargo.toml --release --locked
```

The executable is `native/desktop/target/release/arcadiapro`, or `arcadiapro.exe` on Windows.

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

Install DevEco Studio with the native SDK. Set `DEVECO_SDK_HOME` and add `node`, `ohpm`, and `hvigorw` to `PATH`.

```sh
rustup target add aarch64-unknown-linux-ohos
python native/harmony/build-rust.py
cd native/harmony
ohpm install --all
hvigorw assembleHap -p product=default -p module=entry@default -p buildMode=release
```

The Rust build script also accepts `--ndk` to select the SDK. The HAP is under `native/harmony/entry/build/default/outputs/default/`. Device installation uses a DevEco signing configuration.

## Validation

```sh
cargo test --manifest-path rust/Cargo.toml --locked --no-default-features --features native --tests
cargo test --manifest-path native/Cargo.toml --features desktop --locked --lib
```

The core suite passed 78 tests, with five marked ignored. Native frontend tests cover spring timing, preservation of the active profile after a failed import, the traffic card layout, and return navigation from diagnostics. Windows x64 testing exercised the Vulkan window, all five destinations, and wide and narrow Home layouts. System proxy switching still requires a live settings test. The Android debug APK supports ARM64, ARMv7, and x86-64. Testing on a PLK110 covered document picker import, listener startup, loopback forwarding, traffic counters, and listener shutdown. Recordings of eight returns to Home in each theme showed no black frames in the traffic canvas.

HarmonyOS produced an unsigned ARM64 HAP and awaits device validation. The iOS Swift sources passed syntax parsing. Xcode builds, signing, and device execution remain unverified. Linux and macOS desktops still require runtime validation.

An eight-second Perfetto trace on the PLK110 recorded zero Vulkan draw callbacks with Home visible and the proxy stopped. During loopback forwarding in the debug build, SurfaceFlinger latched chart buffers at a median interval of 16.6 ms and a P95 of 16.9 ms. A 120 Hz display interval is 8.33 ms. Sustained 120 Hz presentation remains unverified. [Validation guide](docs/routing-and-android-validation.md)

The RustSec audit fails on vulnerabilities, unsound dependencies, and yanked releases. The native lockfiles report maintenance advisories for `ttf-parser`, `zbus_names`, `zvariant`, and `zvariant_derive`. [Audit workflow](.github/workflows/security.yml)

This version provides local listeners. Device-wide VPN and TUN, system proxy integration on Linux and macOS, multi-profile management, subscription updates, QR workflows, advanced settings, and screen-by-screen visual parity remain migration work. Mobile installation identifiers carry over from the native branch. The app and desktop executable use the ArcadiaPro name. [Historical interface reference](docs/images/README.md)

[License](LICENSE)
