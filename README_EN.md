<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/AcadiaPlusDark.jpg">
    <img src="assets/AcadiaPlusLight.jpg" width="112" height="112" alt="ArcadiaPlus">
  </picture>
</p>

<h1 align="center">ArcadiaPlus</h1>
<p align="center">Cross-platform proxy client · Flutter interface · Rust routing and forwarding</p>
<p align="center">
  <a href="README.md">中文</a> ·
  <a href="https://github.com/blueokanna/ArcadiaPlus/releases">Downloads</a> ·
  <a href="#windows-proxy-setup">Windows proxy setup</a> ·
  <a href="#performance-measurements">Performance</a> ·
  <a href="#interface-preview">Interface preview</a> ·
  <a href="#development">Development</a> ·
  <a href="#contributing">Contributing</a>
</p>
<p align="center">
  <a href="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml"><img src="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

ArcadiaPlus combines subscription management, outbound selection, DNS policy and connection diagnostics in a single client. Its Flutter interface uses Material 3 Expressive and respects the system’s reduced-motion preference. Corduit, the Rust engine, evaluates routing rules and forwards connections. Native modules integrate with the system proxy and VPN APIs.

Users supply their own servers, nodes and subscriptions. ArcadiaPlus translates Clash-format profiles into Corduit configurations. Protocol, rule and policy group support varies by engine version. Review conversion warnings after importing a profile.

## Windows proxy setup

1. Open **Profiles**, import a subscription or local file and select the active profile. The dashboard service card opens Profiles when no profile is selected.
2. Select a routing mode on the dashboard. For global routing, open **Proxies · GLOBAL** and check the selected member. If the member is another policy group, verify its outbound as well.
3. Start the service from the dashboard. Confirm that **System Proxy** is enabled. When automatic setup is disabled, enable it manually or configure individual applications to use the local mixed port.
4. Establish a new connection and verify the destination and outbound in **Connections**. Existing TCP connections retain their routes. Close any reused browser connections before testing a mode change.

| Mode | Routing for new connections | Verification |
| --- | --- | --- |
| Rule | The first matching rule in profile order determines the outbound. `DIRECT` uses the local network. | Open **Rule diagnostics** for hit counts and rule set status. |
| Global | The selected member of `GLOBAL` determines the outbound. `DIRECT` connects directly and `REJECT` blocks the connection. | Check **Proxies · GLOBAL** and the connection details. |
| Direct | Connections use the local network. | Inspect the connection details. |

**System Proxy** applies to applications that honor the Windows proxy settings. Destinations on the bypass list may connect directly. ArcadiaPlus checks the local listener and saves the original WinINET configuration. If it detects an external change before writing, it cancels setup. After applying the new settings, it reads them back for verification. On service stop, normal exit or recovery after an unexpected exit, it restores the previous settings only if it still manages the current configuration.

**TUN** uses Wintun to capture traffic through system routes and requires administrator privileges. Routing mode and traffic capture are independent settings. Selecting **Global** leaves TUN activation under separate control. UWP loopback exemptions are managed by package family. LAN listeners require inbound credentials.

## Features

| Area | Capabilities |
| --- | --- |
| Profiles | Subscription and local configuration import, updates, nodes and policy groups |
| Routing | Rule, global and direct modes with domain, IP, port, process and logical rules. Node-only profiles can use default routing data from Loyalsoldier and MetaCubeX |
| DNS | Fake-IP and real-address modes, encrypted upstreams, domain policies and optional local recursion through RecurseX |
| Diagnostics | Connection details, rule hits, DNS activity, logs and separate direct/proxy traffic counters |
| Interface | English and Chinese, light and dark themes, dynamic colors, custom backgrounds and responsive layouts |
| Native integration | Android VPN and Quick Settings tile, Windows system proxy and Wintun, Linux and macOS system proxy |

### Domain filtering

Enable the shared blocklist in **Settings → Network → Domain filtering**. `example.com` matches one hostname. `*.example.com` matches the apex and its subdomains. Enter internationalized names in Punycode. The filter applies across profiles and supports local filtering without an imported profile. It takes precedence over subscription routing rules for new connections whose hostnames reach Corduit. Traffic bypassing the proxy, IP-only destinations and established connections are unaffected. Linux TUN requires the engine's native Global mode. Use the local HTTP or SOCKS proxy for domain filtering on Linux.

### Encrypted DNS

Profiles without DNS settings and the default DNS override use AliDNS over IPv4 DoH and IPv6 DoT. Quick add offers AliDNS DoQ over both address families (UDP 853), Quad9 threat blocking, Control D Malware, and AdGuard Standard, which also blocks ads and trackers. These presets have no adult-content category filter. To keep threat blocking consistent, use the same filtering policy for primary and fallback resolvers.

Bootstrap resolvers support encrypted endpoints with IPv4 or IPv6 addresses. DoT and DoQ can connect to an IP and verify the hostname in `tls://[2400:3200::1]:853#dns.alidns.com` or `quic://[2400:3200::1]:853#dns.alidns.com`. The current engine requires the DoH or DoH3 certificate to match the destination IP.

Fake-IP uses an IPv4 address pool. With IPv6 enabled, use real-address mode or `fake-ip-filter` for real AAAA answers. Reconnect the VPN after changing the DNS mode or filter list so the tunnel applies the updated client DNS policy. If saving or migrating DNS settings fails, the application retains the previously saved encryption policy.

See the [Encrypted DNS directory](https://encrypteddns.pages.dev/) and the endpoint documentation from [AliDNS](https://www.alidns.com/), [Quad9](https://quad9.net/service/service-addresses-and-features/), [Control D](https://docs.controld.com/docs/free-dns), and [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/).

## Interface preview

On **2026-12-13**, the Flutter test runner on Windows rendered the dashboard across six target layouts, two languages and two themes. All 24 images show a stopped service with no active profile and zero traffic. [Full gallery and capture method](docs/images/README.md)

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
| <img src="docs/images/android-en-light.png" width="300" alt="Android light mobile layout"> | <img src="docs/images/ios-en-dark.png" width="300" alt="iOS interface in dark mode"> |

<details>
<summary>Tablet layout and HarmonyOS NEXT</summary>

<img src="docs/images/tablet-en-light.png" width="640" alt="Responsive tablet layout at 1024 by 1366">

The tablet preview uses the Android target layout. HarmonyOS NEXT has a dedicated Flutter SDK and native extension. [HarmonyOS NEXT build and validation guide](ohos/README.md)

</details>

## Platform support

Available installation packages are listed under each version in [Releases](https://github.com/blueokanna/ArcadiaPlus/releases).

| Platform | Implementation | Limits |
| --- | --- | --- |
| Android | Dual-stack `VpnService`, optional root TCP capture, Quick Settings tile, live traffic notification and background rule updates | The standard VPN requires consent on first use. The root switch appears after UID 0 and firewall verification. Enabling it stops the VPN and captures only IPv4 TCP. Use the standard VPN for IPv6 or UDP |
| Windows | System proxy and Wintun | TUN requires elevation and validation on the target Windows environment |
| Linux | GNOME `gsettings` system proxy and IPv4 TUN | TUN requires privileges and global mode. Other desktop environments may require manual proxy configuration |
| macOS | System proxy through `networksetup` | The app lacks a Network Extension for a system-wide full-tunnel VPN |
| iOS | Flutter application UI | VPN support requires a Packet Tunnel Extension, which is currently unavailable |
| HarmonyOS NEXT | `VpnExtensionAbility` and Rust data-path integration | Requires a dedicated toolchain. Authorization, tunneling and routing still require device validation |

The standard Android VPN works without root. Startup and recovery read local capture state without invoking `su`. Dismissing the system consent dialog ends the current request. Android retries tunnel establishment a limited number of times after consent. Once Rust starts processing packets, Android checks the tunnel descriptor and saves the session before reporting a connection.

Home and Settings → Network Settings share the same VPN start and stop sequence. Android closes a new tunnel if Flutter does not confirm packet processing within 15 seconds. Selecting root capture disables the VPN switch until capture is off and cleanup is complete.

When the UI reattaches, Flutter reads the VPN state, file descriptor and configuration fingerprint in one platform call. Corduit supplies the active routing mode. Opening Network Settings only reads the current state. It neither resumes a session nor computes a fingerprint. A mode change updates the router and Android network stack in one Corduit call while the tunnel stays connected.

The Android Quick Settings tile starts or stops the current profile. The collapsed VPN notification shows upload and download rates. Expand it for tunnel byte totals and the underlying network’s IPv4 and IPv6 addresses. ColorOS Fluid Cloud presentation depends on the ROM and system settings.

### Android root backend

**Root mode stops the standard VPN.** `iptables REDIRECT` captures only new IPv4 TCP connections. IPv6 and UDP traffic, including typical UDP DNS queries, follows system routes and may reach the internet directly. Keep the standard `VpnService` enabled for dual-stack or UDP coverage.

Opening Advanced Settings checks for UID 0 through `su` and tests connection tracking, UID matching, local address exclusion and port redirection in a temporary chain detached from `OUTPUT`. The switch appears only after all checks pass. When you enable capture, the app waits for Android to confirm that a separate foreground service has started. Corduit then binds an IPv4 loopback listener. The app excludes its own sockets and local destinations inside `ARCPLUS_<uid>` before attaching that chain to `OUTPUT`. If Android denies the service request, the app installs no redirect. Reopening settings during capture checks live rules without rewriting them. The preference lasts for the current session.

Before installing rules, the app records the firewall executable path in private storage. Shutdown and rollback remove the redirect, close the listener, then clear the record. If rule removal fails, the listener stays open and VPN fallback waits for cleanup. The Quick Settings tile stays unavailable while the app reads this record, while capture is active and while cleanup is pending.

A forced process exit can leave rules pointing to a closed port. Reopen Advanced Settings and retry cleanup. The app checks the saved path against its allowlist and verifies UID 0. The record never reactivates capture. JVM tests cover process recreation, command failures and rollback. An API 35 emulator confirmed that the switch stayed hidden without authorization, the foreground service started and stopped, and its notification disappeared on shutdown. Traffic forwarding, authorization providers, ROMs and SELinux policies still require validation on rooted devices.

## Application updates

The client selects the package for the current platform from the release manifest. It validates the release tag, artifact name and SHA-256 digest before handing the local file to the system installer. The release page remains available as a separate action.

| Platform | Installation |
| --- | --- |
| Windows | An installer-managed installation opens the local setup executable and closes the running application normally. Portable installations use a local ZIP for manual replacement |
| Linux | Debian installations use PackageKit with the local `.deb`. Archive installations surface the verified local artifact path |
| macOS | macOS Installer opens the verified `.pkg`. The DMG supports manual application replacement in Finder |
| Android | The system installer handles the APK and requires a compatible signing key and a higher `versionCode` |
| HarmonyOS NEXT | Install a signed HAP through the applicable distribution channel or DevEco. The app displays the release and installation guidance |

Package availability depends on each release's build and signing configuration. [Releases](https://github.com/blueokanna/ArcadiaPlus/releases) · [HarmonyOS signing and installation](ohos/README.md)

## Profile updates and routing diagnostics

Subscriptions with automatic updates enabled refresh at launch and on their configured intervals. The running app checks for due rules every 15 minutes. Android also schedules a network-connected background job every 24 hours. Changed rules trigger a live reload. The client checks cached file contents against their digests on offline startup, after a download failure and after a `304` response. It reports an error if a required set has no valid copy.

The dashboard checks the exit address through the local HTTP proxy. Checks pause when the service disconnects or the listener becomes unavailable. In rule mode, different destinations may use different exits. Inspect individual connection details to determine the route. The [Android verification script](scripts/verify_android_device.py) checks DNS resolution through the system VPN and compares public IPv4 and IPv6 addresses with the expected exits.

Android resumes normal routing when the VPN disconnects. Corduit 0.4.7 encloses IPv6 literals in brackets in both the `CONNECT` request target and the `Host` header sent to an HTTP proxy. Windows preserves the selected routing mode during TUN cleanup.

On import, the application checks that routing rules reference declared outbounds and rule sets. The engine validates subscription changes and manual edits with their rule sets before saving. If validation or saving fails, the previous profile, traffic quota and cached rules remain available. If the subscription changes while the editor is open, the application prevents the older draft from overwriting the new version.

The bridge supports Shadowsocks, VMess, VLESS, Trojan, Hysteria2, TUIC, WireGuard, HTTP (including HTTPS proxies with `tls: true`) and SOCKS5. The node list and the engine configuration apply the same filters. Both exclude SSR, Snell and Hysteria v1. An update fails if a rule explicitly targets an excluded node, a group loses all members or a relay chain loses a hop. Groups cannot currently import dynamic proxy providers through `use`.

For HLS downloads, inspect both playlist and media-segment domains. Fake-IP helps retain domain identity behind shared CDN addresses. It cannot recover names hidden by an application's own DoH or cached real IPs. See the [routing validation notes](docs/routing-and-android-validation.md) for limitations and testing instructions.

## Desktop rendering

Windows primary navigation keeps only the active page mounted and preserves scroll offsets separately. The runner requests a high-performance GPU from the Flutter engine. Adapter selection depends on Windows and the graphics driver. The proxy browser builds nodes and policy groups on demand and renders flags from bundled assets. Haptic feedback controls are available on Android and iOS.

The navigation capsule clips Gaussian blur to its rounded outline and adds an Aero-style translucent gradient and specular highlights. When the renderer supports `ImageFilter.shader`, the selected indicator samples the live backdrop each frame. Its curved surface displaces those samples to create Liquid Glass-style refraction. If the shader is unavailable, the blur and gradient remain. High contrast disables both filters and uses an opaque surface.

Dragging starts at the indicator’s current position. The gesture uses the actual cell width and reverses direction in right-to-left layouts. Only the painted position is clamped, so the indicator stays aligned when the pointer moves back from beyond an edge. Releasing snaps to the nearest item. Cancelling keeps the current route.

Flutter retains up to 6 MiB or 32 decoded images on mobile and 12 MiB or 64 images on desktop, whichever limit comes first. While the app is visible and the cache contains images, it samples process RSS every five seconds and clears the cache at 135 MiB. Backgrounding the app clears the cache and suspends polling. The Release benchmark uses a 150 MiB acceptance threshold. Cache eviction cannot cap RSS allocated by the Flutter engine, system libraries or native networking code. Measure the Release build on the target device.

Heavily blurred wallpapers decode at up to 1024 pixels on the longer side. Domain validation scans the original string and writes exact-match prefixes into a reusable 64 KiB output buffer. SRS encoding updates offsets in place. Windows and HarmonyOS retain compressed rollback snapshots.

A background isolate streams each incoming MRS file through SHA-256. The rule service caches up to 64 successful entry counts by full digest and rule type. It retains no payload bytes. A cache hit avoids another full transfer through Flutter Rust Bridge. Changed content, a different rule type, eviction or a fresh process triggers native validation of the incoming file. Publication still checks the destination and replaces damaged copies with the validated file.

Windows and Linux open the packaged GeoIP database in place. On Android 7.0 (API 24) and later, a background worker uses a 64 KiB buffer to compare the installed file’s length and CRC32 with the APK entry. A matching file stays in place. If content changes or the local copy is damaged, the worker verifies and syncs a temporary file in the same directory, then calls `rename(2)` to replace the database atomically. A failed rename leaves the original file in place. Standard APKs avoid loading the entire file into Dart. When the base APK lacks the entry, the app falls back to the Flutter asset loader. Corduit validates the database format.

## Performance measurements

### Android cold starts and peak RSS

[Six cold starts and APK checksums](docs/benchmarks/2026-12-20-android-rss.json) were recorded on one Android API 35 emulator with x86_64 Release builds, two cores, 2560 MiB of RAM, a 1080 × 2340 display at 440 dpi and host GLES. Vulkan and external networking were disabled. The test installed the builds in A/B, B/A, A/B order, clearing benchmark storage and granting notification permission before each launch. A used the previous Dart asset loader and domain validator. B used native GeoIP installation and scanned domain labels in place. Both used Corduit 0.4.7.

| Median peak process RSS through each stage | A | B |
| --- | ---: | ---: |
| Dashboard and GeoIP ready | 227.4 MiB | 220.9 MiB |
| Rule set ready | 233.5 MiB | 232.3 MiB |
| Full workload | 243.7 MiB | 245.9 MiB |

Every run loaded 150,001 entries and matched all 16 concurrent loopback requests. B peaked at 246.4, 245.9 and 238.8 MiB. **All three runs exceeded the 150 MiB budget.** The lower startup peak did not carry through to the full workload. VPN and root capture were off. Process RSS includes shared mappings. PSS and the native heap counter measure different quantities. These emulator results cannot predict memory use on ARM64 hardware.

### Windows glass navigation and memory

[Recorded measurements and checksums for benchmark sources and public rule fixtures](docs/benchmarks/2026-12-19-windows-glass.json)

The Windows x64 Release [frame benchmark](scripts/verify_memory_budget.dart) used an isolated home directory and the Impeller OpenGL ES backend. Ten switches between Home and Settings at 1184 × 761 and 60 Hz yielded 359 frames. Build and raster P95 were **1.525 ms** and **1.547 ms**. The preceding run yielded 361 frames with P95 values of 5.378 ms and 1.933 ms. Neither phase exceeded 16.67 ms in either run.

The [glass pixel test](scripts/verify_glass.dart) scrolled the backdrop by 160 pixels in a 390 × 600 window. The red-minus-blue value at a fixed point in the capsule changed from `-59` to `46`. The test toggled refraction alone, keeping the gradient and highlights constant. When the background colors swapped positions, the measured difference reversed at **544 pixels** along the lower rim. Blur, refraction and shader support checks passed on this machine.

Historical runs each loaded 150,001 domain entries and matched all 16 loopback requests. Peak process RSS reached **183.0, 187.4 and 195.3 MiB**, with a median of 187.4 MiB. Those measurements exceed the current 150 MiB validation budget and cannot certify the current budget. The cache policy is now tighter. A new Release benchmark must cover the dashboard, GeoIP, rule loading, concurrent requests and root/VPN lifecycle before the budget can be claimed.

### Historical benchmarks

Tests ran on 12–13 December 2026 on Windows 11 x64 (10.0.26300) with an Intel Core i7-11850H, Flutter 3.50.2 and Rust 1.100.1. The ArcadiaPlus 1.1.2+3 Release builds used Corduit 0.4.5 and NextJson 0.1.6 from crates.io. The [raw samples and build checksums](docs/benchmarks/2026-12-12-corduit-0.4.5.json) are recorded separately from the [earlier local source measurements](docs/benchmarks/2026-12-12.json).

**Windows routing and memory.** Two separate processes saved and restored global mode, listener ports and the selected `GLOBAL` member. The first HTTP request after restart reached the local test server through the mixed port. A separate run loaded the dashboard, the GeoIP database and 150,001 domain entries. All 16 concurrent HTTP requests matched the intended rule set. Peak process RSS reached **191.9 MiB** (201,199,616 bytes). This historical measurement exceeds the current 150 MiB validation budget and cannot certify the current budget.

**Windows connection latency.** Mihomo v1.19.33, bundled with Clash Verge 2.5.10, ran independently with a temporary configuration. All three engines used 10,001 `IP-CIDR` rules. Matches routed directly to a loopback echo server. Unmatched requests were rejected. Each measurement included a new TCP connection, SOCKS5 negotiation and a 256-byte echo. The test rotated the engine order and recorded 200 samples per engine after 20 warm-up requests each.

| Matching rule | Corduit 0.4.4 | Corduit 0.4.5 | Mihomo | Mean host CPU usage |
| --- | ---: | ---: | ---: | ---: |
| 1 | 76.73 / 78.60 | 15.08 / 16.59 | 15.79 / 16.89 | 42.0% |
| 10,001 | 76.47 / 78.22 | 14.37 / 16.66 | 2.18 / 17.20 | 31.5% |

Times are median / P95 in milliseconds. The archived bridge DLL used Corduit 0.4.4 and NextJson 0.1.5. In the three-way comparison, the new build had lower medians than the archived build in both cases. Mihomo recorded a lower median for the last rule. Two further runs compared the current engines using the same rules and requests.

| Conditions | Matching rule | Corduit 0.4.5 | Mihomo | Mean host CPU usage |
| --- | --- | ---: | ---: | ---: |
| During the Android build | 1 | 1.06 / 16.20 | 1.36 / 16.45 | 75.8% |
| During the Android build | 10,001 | 1.17 / 16.94 | 9.48 / 48.86 | 96.6% |
| After compilation and emulator shutdown | 1 | 1.07 / 15.72 | 1.91 / 17.46 | 66.5% |
| After compilation and emulator shutdown | 10,001 | 1.28 / 15.93 | 7.95 / 16.97 | 60.4% |

Corduit 0.4.5 recorded lower medians and P95 values than Mihomo in both two-engine runs. Host load and rotation order differed from the three-way comparison, and the median ranking for the last rule changed. The 2,800 timed loopback connections cannot establish remote proxy latency, encrypted tunnel throughput or Clash Verge interface performance.

**Windows core working sets.** The same last-match workload ran in a Rust process hosting the bridge DLL and a standalone Mihomo process, both without a graphical interface. Each of three runs started fresh processes and issued 220 requests per engine. Median peak working sets were **17.9 MiB** for Corduit and **34.1 MiB** for Mihomo. After five idle seconds, the corresponding medians were **15.6 MiB** and **34.1 MiB**.

**Windows navigation.** Each run switched between the dashboard and Settings ten times in a 1184 × 761 pixel window at 60 Hz. Both runs captured 360 frames. P95 build times were 2.61 and 2.00 ms. P95 raster times were 2.81 and 2.78 ms. Neither stage exceeded 16.67 ms in any recorded frame. Mean host CPU usage was 58.3% and 53.5%.

**Android offline dashboard.** Both runs used the same two APKs on an Android 17 emulator (API 37, x86_64, four cores, 1080 × 2400, SwiftShader). Each run started with both applications’ data cleared, VPN disabled and identical notification permissions. One warm-up per application preceded five cold starts each, alternating the launch order. Launch time came from `TotalTime` in `am start -W`. Foreground memory was the sum of PSS across each application's processes ten seconds after launch.

| Application | Mean host CPU usage | Median cold start | Median foreground PSS |
| --- | ---: | ---: | ---: |
| ArcadiaPlus 1.1.2 | 99.2% | 2,332 ms | 88.8 MiB |
| MetaClash 2.11.37.Meta | 99.2% | 1,986 ms | 70.4 MiB |
| ArcadiaPlus 1.1.2 | 57.5% | 1,186 ms | 91.3 MiB |
| MetaClash 2.11.37.Meta | 57.5% | 797 ms | 70.6 MiB |

The host was near capacity in the first run, so the comparison was repeated after restarting the emulator. ArcadiaPlus took 346 and 389 ms longer to launch at the median and used 18.5 and 20.7 MiB more foreground PSS than MetaClash. Differences use the unrounded measurements. The timings cover cold Activity launches on the emulator and exclude VPN setup.

**Android VPN routing.** A separate application ran [18 offline checks across six scenarios](docs/routing-and-android-validation.md) through Android's `VpnService`. All 16 forwarded connections returned the expected upstream response. Neither rejected connection produced a corresponding `CONNECT` request at either test server. Two cold starts restored global mode and the selected group member respectively. The system released `tun0` after each of three disconnects.

**Scope.** A dual-stack loopback test distinguished upstream responses in rule and global modes, after TUN cleanup and after a live configuration reload. The default encrypted DNS configuration and public DoH tests passed. Public IPv6 DoT connections to `[2400:3200::1]:853` timed out. WinINET ownership and recovery tests used a simulated platform channel. Validation did not cover Wintun adapter creation, the system-wide public exit address or physical Android devices.

<details>
<summary>Reproducing the measurements</summary>

Use the default crates.io dependencies and run these commands in PowerShell with Python 3.11 or later. The benchmark uses a separate application data directory. Run the write and verification phases in sequence and check that their process IDs differ. Set `$mihomo` to the Mihomo executable bundled with Clash Verge and `$baseline` to the archived Corduit 0.4.4 bridge DLL. Omit `--baseline-dll $baseline` if the earlier build is unavailable.

```powershell
python scripts/check_engine_dependencies.py
flutter build windows --release --target scripts/verify_memory_budget.dart
$dir = 'build/windows/x64/runner/Release'
& "$dir/arcadiaplus.exe" --write-global | Out-Host
& "$dir/arcadiaplus.exe" --verify-global | Out-Host
1..3 | ForEach-Object { & "$dir/arcadiaplus.exe" | Out-Host }
& "$dir/arcadiaplus.exe" --glass | Out-Host
& "$dir/arcadiaplus.exe" --frames | Out-Host
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --baseline-dll $baseline --samples first.json
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --baseline-dll $baseline --match-last --samples last.json
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --samples pair-first.json
python scripts/benchmark_proxy_latency.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --match-last --samples pair-last.json
python scripts/benchmark_windows_memory.py "$dir/rust_lib_arcadiaplus.dll" $mihomo --samples working-set.json
flutter build windows --release
```

Mean host CPU usage was calculated as `100 × (1 − ΔIdle / (ΔKernel + ΔUser))` from Windows `GetSystemTimes` counters sampled before and after each command, including setup and cleanup.

Build the Android RSS workload with `flutter build apk --release --target-platform android-x64 --split-per-abi --target scripts\verify_memory_budget.dart`. Install the x86_64 APK on a dedicated offline emulator. Before each run, clear data for `com.blueokanna.arcadiaplus.memorybench` and grant it notification permission. Run `adb -s <serial> shell am start -S -W -n com.blueokanna.arcadiaplus.memorybench/com.blueokanna.arcadiaplus.MainActivity`. Verify that `LaunchState` is `COLD` and read `ARCADIA_MEMORY` from that process’s logcat output. Check the entry, request and hit counts before comparing `peakRssBytes` with `budgetBytes`.

For the historical dashboard PSS comparison, install the x86_64 APK produced by `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64` and the MetaClash x86_64 release on a dedicated emulator. The local ArcadiaPlus build used the Android debug signing certificate. Disable networking, clear both test applications’ data and grant identical notification permissions. Run `python scripts/benchmark_android_dashboard.py <serial>`. The script alternately starts and force-stops both applications.

</details>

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

Each platform requires Flutter's native build tools on the corresponding host system.

| Target | Command |
| --- | --- |
| Android | `flutter build apk --release` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| Linux | `flutter build linux --release` |

Windows builds require Visual Studio's Desktop development with C++ workload and permission to create Flutter plugin symlinks. CargoKit uses `--locked` in every build mode.

### Engine sources and local development

[Cargo.lock](rust/Cargo.lock) pins the crates.io releases of Corduit `0.4.7`, RecurseX `0.2.7`, Courierust `1.1.3`, NextJson `0.1.6` and nextjson-derive `0.1.6`. Corduit includes the Android transparent listener API, so a standard build needs no sibling checkout. The bridge and engine share the same JNI and DNS dependencies. The Corduit protocol core supports `no_std + alloc`. The full engine and Flutter bridge use `std` for sockets, threads and system interfaces.

For local development across repositories, place `ArcadiaPlus`, `Corduit` and `NextJson` under the same parent directory. Run the following PowerShell commands from the ArcadiaPlus root to generate a separate lockfile at `.build/local-engines/Cargo.lock`.

```powershell
Set-Content .cargo/local-engines.toml 'include = ["sibling-engines.toml"]' -Encoding ascii
cargo +stable generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable test --manifest-path rust/Cargo.toml --all-features --locked
```

The [Cargo override](.cargo/sibling-engines.toml) selects the local sources. Move `.cargo/local-engines.toml` out of the configuration directory before an official build and run `python scripts/check_engine_dependencies.py`. Both builds may report the same version numbers. Verify the resolved package sources in Cargo metadata.

Before distributing Android builds, also run `python scripts/check_android_page_sizes.py build/app/outputs/flutter-apk/app-release.apk`. The [release workflow](.github/workflows/release.yml) covers dependency setup, signing and packaging. Verify the signature before public distribution.

Tag pushes and manual releases skip macOS by default. To include macOS, run **Stable App Release** manually from the default branch with `build_macos` checked before pushing a tag. The release includes PKG, DMG and ZIP artifacts. The update manifest lists the PKG and DMG.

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

Contributions are welcome in the form of reproducible reports, focused fixes, device validation and documentation improvements. Useful areas include routing and DNS edge cases, HLS and long-connection verification, native tunnel integration, accessibility and localization. If you have any issues, please hand in [GitHub Issues](https://github.com/blueokanna/ArcadiaPlus/issues).

Interface changes should include updated previews. Networking changes should identify the matched rule, actual outbound and test environment. Do not include subscription URLs, passwords, tokens or private node information in issues, logs or images.

<a href="https://star-history.com/#blueokanna/ArcadiaPlus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=blueokanna/ArcadiaPlus&type=Date&theme=dark">
    <img alt="Star history" src="https://api.star-history.com/svg?repos=blueokanna/ArcadiaPlus&type=Date" width="640">
  </picture>
</a>

## License and dependencies

Source code is provided under **PolyForm Perimeter License 1.0.1 with repository-specific additional terms**. [LICENSE](LICENSE) defines the permissions and conditions for modification and distribution. Third-party fonts, GeoIP data, Wintun and other bundled resources retain their own licenses.

Core dependencies include Flutter, Rust, Flutter Rust Bridge, Corduit and RecurseX. See [pubspec.yaml](pubspec.yaml) and [rust/Cargo.toml](rust/Cargo.toml) for versions and enabled features.
