<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/AcadiaPlusDark.jpg">
    <img src="assets/AcadiaPlusLight.jpg" width="112" height="112" alt="ArcadiaPlus">
  </picture>
</p>

<h1 align="center">ArcadiaPlus</h1>
<p align="center">A Flutter interface for proxy routing and connections powered by Rust.</p>
<p align="center">
  <a href="README.md">中文</a> ·
  <a href="https://github.com/blueokanna/ArcadiaPlus/releases">Downloads</a> ·
  <a href="#interface-preview">Interface preview</a> ·
  <a href="#development">Development</a> ·
  <a href="#contributing">Contributing</a>
</p>
<p align="center">
  <a href="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml"><img src="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

ArcadiaPlus is a proxy client for desktop and mobile devices. Its Material 3 Expressive interface supports subscription management, node selection, DNS settings and connection diagnostics. Corduit 0.4.4 routes and forwards traffic through the platform’s native system proxy or VPN integration. Page transitions and control animations follow the system’s reduced-motion setting.

The project provides a client and its source code, not proxy servers, nodes or subscriptions. Clash-style profiles are translated into the semantics supported by the current engine. ArcadiaPlus is not a complete replacement for Mihomo.

## Features

| Area | Capabilities |
| --- | --- |
| Profiles | Subscription and local configuration import, updates, nodes and policy groups |
| Routing | Rule, global and direct modes with domain, IP, port, process and logical rules. Node-only profiles can use default routing data from Loyalsoldier and MetaCubeX |
| DNS | Fake-IP and real-address modes, encrypted upstreams, domain policies and optional local recursion through RecurseX |
| Diagnostics | Connection details, rule hits, DNS activity, logs and separate direct/proxy traffic counters |
| Interface | English and Chinese, light and dark themes, dynamic colors, custom backgrounds and responsive layouts |
| Native integration | Android VPN and Quick Settings tile, Windows system proxy and Wintun, Linux and macOS system proxy |

### Encrypted DNS

Profiles without DNS settings and the default DNS override use AliDNS over IPv4 DoH and IPv6 DoT. Quick add offers AliDNS DoQ over both address families (UDP 853), Quad9 threat blocking, Control D Malware, and AdGuard Standard, which also blocks ads and trackers. These presets have no adult-content category filter. To keep threat blocking consistent, use the same filtering policy for primary and fallback resolvers.

Bootstrap resolvers support encrypted endpoints with IPv4 or IPv6 addresses. DoT and DoQ can connect to an IP and verify the hostname in `tls://[2400:3200::1]:853#dns.alidns.com` or `quic://[2400:3200::1]:853#dns.alidns.com`. The current engine requires the DoH or DoH3 certificate to match the destination IP.

Fake-IP uses an IPv4 address pool. With IPv6 enabled, use real-address mode or `fake-ip-filter` for real AAAA answers. Reconnect the VPN after changing the DNS mode or filter list so the tunnel applies the updated client DNS policy.

See the [Encrypted DNS directory](https://encrypteddns.pages.dev/) and the endpoint documentation from [AliDNS](https://www.alidns.com/), [Quad9](https://quad9.net/service/service-addresses-and-features/), [Control D](https://docs.controld.com/docs/free-dns), and [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/).

## Interface preview

On **2026-12-11**, the Flutter test runner on Windows rendered the current dashboard across six target layouts, two languages and two themes. All 24 images show a stopped service with no active profile and zero traffic. [Full gallery and capture method](docs/images/README.md)

### Desktop

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/windows-en-dark.png">
  <img src="docs/images/windows-en-light.png" width="100%" alt="Windows target layout showing service status, routing controls and traffic statistics">
</picture>

<details>
<summary>macOS and Linux target layouts</summary>

| macOS | Linux |
| --- | --- |
| ![macOS dark layout preview](docs/images/macos-en-dark.png) | ![Linux light layout preview](docs/images/linux-en-light.png) |

Each image uses the Flutter layout for the indicated desktop platform.

</details>

### Mobile and tablet

| Android · Light | iOS · Dark |
| --- | --- |
| <img src="docs/images/android-en-light.png" width="300" alt="Android light mobile layout"> | <img src="docs/images/ios-en-dark.png" width="300" alt="iOS dark mobile layout; application interface only"> |

<details>
<summary>Tablet layout and HarmonyOS NEXT</summary>

<img src="docs/images/tablet-en-light.png" width="640" alt="Responsive tablet layout at 1024 by 1366">

The tablet preview uses the Android target layout. HarmonyOS NEXT has a dedicated Flutter SDK and native extension. [HarmonyOS NEXT build and validation guide](ohos/README.md)

</details>

## Platform support

Available installation packages are listed under each version in [Releases](https://github.com/blueokanna/ArcadiaPlus/releases).

| Platform | Implementation | Limits |
| --- | --- | --- |
| Android | Dual-stack `VpnService`, Quick Settings tile, live traffic notification and background rule updates | First use requires VPN consent. Public IPv6 reachability depends on the underlying network, proxy node and destination |
| Windows | System proxy and Wintun | TUN requires elevation and validation on the target Windows environment |
| Linux | GNOME `gsettings` system proxy and IPv4 TUN | TUN currently accepts global mode only and requires privileges; automatic setup is not guaranteed on other desktops |
| macOS | System proxy through `networksetup` | No Network Extension; no system-wide full-tunnel VPN |
| iOS | Flutter application UI | No Packet Tunnel Extension; not represented as a working VPN client |
| HarmonyOS NEXT | `VpnExtensionAbility` and Rust data-path integration | Dedicated toolchain; authorization, tunnel and routing still require device validation |

The Android Quick Settings tile starts or stops the current profile. The collapsed VPN notification shows upload and download rates. Expand it for tunnel byte totals and the underlying network’s IPv4 and IPv6 addresses. ColorOS Fluid Cloud presentation depends on the ROM and system settings.

## Getting started

1. Download a package for your system and architecture from [Releases](https://github.com/blueokanna/ArcadiaPlus/releases).
2. Import an existing subscription or local profile and review its nodes and policy-group selections.
3. Select a routing mode, then enable the system proxy or VPN/TUN appropriate to your platform.
4. Confirm routing in connection details. Retain sanitized logs and reproduction steps when reporting a problem.

On Windows, ArcadiaPlus checks that the local HTTP listener is reachable before it applies and verifies the Windows system proxy. Stopping the service or closing the app restores the settings it took over. After an unexpected exit, the next launch restores settings that are still managed by ArcadiaPlus. The UWP loopback tool shows app names supplied by Windows and manages exemptions by package family. LAN proxy listeners require inbound credentials.

Subscriptions with automatic updates enabled refresh at launch and on their configured intervals. The running app checks for due rules every 15 minutes. Android also schedules a network-connected background job every 24 hours. Changed rules trigger a live reload. If a download fails, the client uses the last validated copy or reports a missing required set.

System proxy settings affect applications that honor them. Rule mode honors `DIRECT` rules and groups that select `DIRECT`. In global mode, the `GLOBAL` group’s current selection determines the outbound. The dashboard checks the exit address through the active local HTTP proxy and pauses checks when the service disconnects or the listener is unavailable. A separate Android probe can check DNS resolution through the system VPN and compare public IPv4 and IPv6 addresses with the expected exits. [Android device verification script](scripts/verify_android_device.py)

Android resumes normal routing when the VPN disconnects. When Corduit 0.4.4 forwards an IPv6 literal from an HTTP listener to an HTTP or HTTPS node, the node may reject the `CONNECT` request because the address is missing brackets.

For HLS downloads, inspect both playlist and media-segment domains. Fake-IP helps retain domain identity behind shared CDN addresses; it cannot recover names hidden by an application's own DoH or cached real IPs. See the [routing validation notes](docs/routing-and-android-validation.md) for limitations and testing instructions.

## Development

The main build uses Flutter **3.50.2** and Dart **3.14.2**. Rust CI pins **1.97.0**, and Android CI uses JDK **17** and NDK **28.2.13676358**. The lockfiles record the resolved dependencies.

```sh
git clone https://github.com/blueokanna/ArcadiaPlus.git
cd ArcadiaPlus
flutter pub get --enforce-lockfile
flutter analyze
flutter test
cargo test --manifest-path rust/Cargo.toml --locked
```

Install Flutter's native build prerequisites on the appropriate host before building:

| Target | Command |
| --- | --- |
| Android | `flutter build apk --release` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| Linux | `flutter build linux --release` |

Windows builds require Visual Studio's Desktop development with C++ workload and permission to create Flutter plugin symlinks. CargoKit uses `--locked` in every build mode. Commit the Rust lockfile with dependency updates.

Before distributing Android builds, also run `python scripts/check_android_page_sizes.py build/app/outputs/flutter-apk/app-release.apk`. The [release workflow](.github/workflows/release.yml) records signing, packaging and dependency setup. A successful local build is not necessarily a signed distribution artifact.

### Repository map

```text
lib/src/                     Flutter screens, state, configuration and services
packages/arcadia_expressive/  Shared interaction and motion components
rust/src/                    Engine bridge, diagnostics and platform entry points
rust/tests/                  Rust integration tests
android/ · windows/ · linux/ · macos/ · ios/  Native hosts
ohos/                        HarmonyOS NEXT host and VPN extension
test/                        Dart tests and documentation rendering
scripts/                     Build checks, icon generation and device validation
```

## Contributing

Contributions are welcome in the form of reproducible reports, focused fixes, device validation and documentation improvements. Useful areas include routing and DNS edge cases, HLS and long-connection verification, native tunnel integration, accessibility and localization.

Interface changes should include updated previews; networking changes should identify the matched rule, actual outbound and test environment. Do not include subscription URLs, passwords, tokens or private node information in issues, logs or images.

## License and dependencies

Source code is provided under **PolyForm Perimeter License 1.0.1 with repository-specific additional terms**. [LICENSE](LICENSE) defines the permissions and conditions for modification and distribution. Third-party fonts, GeoIP data, Wintun and other bundled resources retain their own licenses.

Core dependencies include Flutter, Rust, Flutter Rust Bridge, Corduit and RecurseX. See [pubspec.yaml](pubspec.yaml) and [rust/Cargo.toml](rust/Cargo.toml) for versions and enabled features.
