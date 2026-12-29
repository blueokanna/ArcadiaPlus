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
  <a href="#installation">Installation</a> ·
  <a href="#windows-proxy-setup">Windows proxy setup</a> ·
  <a href="#performance-measurements">Performance</a> ·
  <a href="#interface-preview">Interface preview</a> ·
  <a href="#development">Development</a> ·
  <a href="#contributing">Contributing</a>
</p>
<p align="center">
  <a href="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml"><img src="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

ArcadiaPlus is a cross-platform proxy client with subscription management, policy routing, encrypted DNS and connection diagnostics. Corduit handles rule matching and traffic forwarding in Rust. Native modules integrate with each platform’s system proxy and VPN APIs. The Flutter interface uses Material 3 Expressive and follows the system’s reduced-motion setting.

In **Profiles**, add a Clash subscription, import a file or paste a share link. ArcadiaPlus translates the profile to Corduit’s configuration format and reports compatibility warnings for protocols, rules and policy groups.

## Installation

Download the package for your platform and verify its SHA-256 digest against the release manifest. [Releases](https://github.com/blueokanna/ArcadiaPlus/releases)

- **Windows x64**. Run the `*-windows-x64-setup.exe` installer or extract the `*-windows-x64-portable.zip` archive and launch `arcadiaplus.exe`. Both include the MSVC runtime. During upgrades, Windows Restart Manager closes instances holding files open, and Setup launches the app through Windows Shell when installation finishes.
- **Android**. Install the Release APK on Android 7.0 (API 24) or later. In-place updates require a matching signing key and a higher `versionCode`.

If an older Windows installer reports `CreateProcess failed; code 740`, open **Properties → Compatibility** for `arcadiaplus.exe`. Clear **Run this program as an administrator** if it is selected to launch ArcadiaPlus with the current user’s permissions. [Windows launch validation](docs/routing-and-android-validation.md#windows-安装与启动)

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
| Profiles | Subscription URLs and scheduled updates, QR codes, files, clipboard, share links, WebDAV import and backup |
| Routing | Rule, global and direct modes with domain, IP, port, process and logical rules. Node-only profiles can use default routing data from Loyalsoldier and MetaCubeX |
| DNS | Fake-IP and real-address modes, encrypted upstreams, domain policies and optional local recursion through RecurseX |
| Diagnostics | Connection details, rule hits, DNS activity, logs and separate direct/proxy traffic counters |
| Interface | Material 3 Expressive, dynamic colors, custom fonts and backgrounds and a responsive dashboard with saved section order, visibility and spacing |
| Native integration | Android VPN and Quick Settings tile, Windows system proxy and Wintun, Linux and macOS system proxy |

### Import and back up a profile

HTTP(S) subscriptions refresh automatically every 120 minutes by default. Each subscription has its own editable interval. Files, clipboard text and subscription responses can contain UTF-8 Clash YAML, JSON, newline-separated share links or a Base64 list. The size limit is 16 MiB. On HarmonyOS the app reads the authorized file using the system document picker and stores a local copy. Cancelling the picker leaves the profiles unchanged.

Choose **Profiles → Add Profile → Scan QR code** to import a subscription URL, node share link or supported profile document. Android, iOS, macOS and HarmonyOS NEXT support live camera scanning. Photo and screenshot import is available across all six platforms, including Windows and Linux. Images are decoded on the device. Review and confirm the source before saving a profile or connecting to a subscription server. Photos are limited to 16 MiB and 24 million pixels.

The address field accepts `ss`, `vmess`, `vless`, `trojan`, `socks5`, `hy2`, `hysteria2`, `sudoku`, `naive+https` and `naive+quic` links. ArcadiaPlus parses them locally and puts the nodes in the manual `Proxy` selector with a final `MATCH,Proxy` rule. An unsupported link rejects the entire list. A failed refresh retains the previous profile.

**Import from WebDAV** takes an HTTPS file URL. Enter a username and password or leave the username blank for a bearer token. Credentials apply to the current transfer only. **Back up to WebDAV** uploads the stored source profile, which can contain proxy passwords. Replacing a file requires a strong ETag and confirmation. Review the remote document again if it changes during the operation.

On Android, subscription and rule downloads use system name resolution by default. HTTPS connections verify certificates against the original hostname. With strict DNS enabled, the importer identifies encrypted resolution failures. Startup distinguishes profile validation failures, missing rule sets and edits made while rules are being prepared.

VLESS links accept `flow=xtls-rprx-vision`, `flow=xtls-rprx-vision-udp443` and `packetEncoding=xudp`. The native bridge checks transport compatibility offline using synthetic endpoints. Subscriptions use inline PEM for tunnel certificates and keys. SSH requires a pinned `host-key`. [Protocols and listeners](#protocols-and-listeners)

Use the provider's subscription link. HTML login pages cannot be imported. REALITY Vision uses TCP (`raw` or `tcp`), a `pbk` public key and an optional `sid` with an even number of hex digits up to 16. Quote short IDs in Clash YAML to keep leading zeroes. The app preserves the boolean `reality-opts.support-x25519mlkem768` capability flag in the source. Corduit authenticates REALITY with X25519 and does not implement hybrid X25519MLKEM768.

For proxied DoH, use the same declared `#Group` on all primary DoH URLs and set `proxy-server-nameserver` for the node addresses. This mode rejects fallback and local DNSSEC. Failed queries return an error through the selected route. DNS policies accept grouped providers such as `rule-set:ads,trackers` and local empty answers with `rcode://success`. For `IP-ASN` rules, place `GeoLite2-ASN.mmdb` next to the executable or set `CORDUIT_ASN_DB` before launch.

On Windows, HTTPS rule downloads can use another application's active loopback proxy, respecting bypass entries. This leaves Windows settings and the subscription download path unchanged.

Tsubasa and Nowhere can be reached through the loopback SOCKS5 listener of their official clients. For desktop TUN capture, add each client's remote transport address to `tun.route-exclude-address` as an IPv4 `/32` or IPv6 `/128` so its transport retains the physical route. The Flutter client carries desktop interface, MTU, route and DNS interception options into Corduit. Enable capture explicitly in the app. Corduit 0.5.1 indexes inline destination CIDRs that can be matched without initiating DNS while preserving first-match order. [Corduit transports](https://github.com/blueokanna/Corduit/blob/main/wiki/Transports.md#tsubasa-and-nowhere)

### Create a copy with WASM

Choose **Create copy with WASM** in the profile menu and open a reviewed local `.wasm` (up to 4 MiB) or UTF-8 `.js` (up to 1 MiB). The script can read the entire profile, including credentials and merged custom rules. The app runs one transform at a time within Corduit's instruction and linear-memory budgets. Review the proxy, group and rule counts and any change to DNS, then name and save the copy. Closing the preview discards the result.

Windows, macOS and Linux release bundles ship `arcadia-core` for **Unbounded mode**. Confirm the review for each run. The worker receives the configuration over anonymous pipes and preserves the Clash format. Closing the preview terminates the process. This mode removes Corduit's fuel and linear-memory budgets. A runaway script can exhaust system memory. WASM files may be up to 16 MiB, JavaScript up to 1 MiB, and the request and result each up to 16 MiB. Mobile builds use the bounded runtime. For a local desktop build, run `python scripts/stage_profile_worker.py <bundle-directory>` after `flutter build`. [Worker staging](scripts/stage_profile_worker.py)

JavaScript executes exclusively inside the packaged QuickJS WASM guest. Define a synchronous or async `main(config)`, or export `main` or a default function from a single ES module. The entry point must return a profile object. The Rust guest uses fresh memory, a clock snapshot and a random seed for each call. Console messages are discarded to protect credentials. External modules, files, networking, browser APIs and Surge/Loon host APIs are unavailable to the script. The Python build script verifies the QuickJS and toolchain archives and rejects any guest with host imports. [WASM ABI](https://github.com/blueokanna/Corduit/blob/main/wiki/Profile-Workflows.md) · [Guest build](scripts/profile-js/build.py) · [QuickJS license](assets/QuickJS-LICENSE.txt)

```js
function main(config) {
  config.rules = ["DOMAIN,ads.example.org,REJECT", ...(config.rules ?? [])];
  return config;
}
```

### Sniffing and Age keys

In **Settings → Sniffer Settings**, select a strategy and configure ports and destination overrides separately for HTTP, TLS and QUIC. Enter a comma-separated list of ports and ranges such as `80, 8080-8880`. Valid ports run from `1` through `65535`. Leave a port field blank or select **Use profile** to inherit the corresponding value. Save the settings and reload the profile to apply them.

The sniffer reads the HTTP `Host` header or the hostname exposed in a TLS or QUIC handshake without a root certificate. **Override destination** uses that hostname for the connection and preserves the original destination port. **Force DNS Mapping** is independent of the protocol overrides. The converter preserves hostnames and wildcards in `skip-domain`. Device names containing spaces are excluded from hostname matching.

**Settings → Generate Age key** supports X25519, MLKEM768-X25519 and OpenSSH Ed25519. The private key is unencrypted and hidden by default. Leaving the page or moving the app to the background clears the current key. Copies can remain on the system clipboard. Store the private key separately.

### Domain filtering

Enable the shared blocklist in **Settings → Network → Domain filtering**. `example.com` matches one hostname. `*.example.com` matches the apex and its subdomains. Enter internationalized names in Punycode. The filter applies across profiles and supports local filtering without an imported profile. It takes precedence over subscription routing rules for new connections whose hostnames reach Corduit. Traffic bypassing the proxy, IP-only destinations and established connections are unaffected. Use the local HTTP or SOCKS proxy for domain filtering on Linux.

### Per-profile custom routing

Open **Profiles → More → Custom rules** to type YAML, JSON, TOML or one rule per line, import a file or enter an HTTPS URL. Android, iOS and HarmonyOS also support QR scanning. Documents can be up to 2 MiB. Choose **Parse current text** to assign a target to conditions without an action. Entries under `rules` keep their order and precede subscription rules. `rule-providers` accepts inline payloads and HTTPS sources. Local provider names must be distinct from subscription provider names. The shared domain blocklist retains precedence. Global and Direct modes keep their routing policies.

The import menu searches [Surge Modules](https://son.zhiaon.top/), [Surge rules](https://son.zhiaon.top/rules) and [ClashModule](https://0x0021.github.io/ClashModule/). Loading an index reads metadata only. Confirm the individual download to preview it. The editor imports Surge/Loon `[Rule]`, `[Host]` IP mappings and `server:` resolver policies, HTTPS `DOMAIN-SET` and `RULE-SET`. Review remote addresses before saving, when required providers are fetched. Mixed modules list omitted sections for confirmation. This workflow never installs certificates, rewrites HTTP or runs remote scripts. Predicates such as `USER-AGENT` depend on HTTP metadata visible to the engine.

`[General]` entries such as `always-real-ip = %APPEND% *.push.example.org`, the `%INSERT%` form and `dns_exclusion_list` add whole-host Fake-IP exclusions. The importer preserves previous exclusions and rejects whitelist mode. In `[Host]`, `server:` accepts embedded `*` and `?` patterns. Overlapping resolver policies keep their original order. The importer rejects static mappings that would shadow an earlier resolver policy.

DNS presets include Cloudflare, Google, Quad9, AliDNS, DNSPod and AdGuard. MetaCubeX presets cover ads, private networks, Chinese domains and Chinese IP ranges. A minimal TOML document is `rules = ["DOMAIN-SUFFIX,example.org,REJECT"]`.

The save path validates rule syntax, outbound references and provider files. Subscription refreshes validate the incoming profile together with the saved local rules. Clear the editor and save to remove the local rules. Inline providers reuse their normalized files after verification of both the input content and the cached file.

### Quantumult X resources

Paste an installation link, JSON or `[filter_remote]` and `[rewrite_remote]` sections. The app reads the catalog locally and downloads a resource only after selection and confirmation. Disabled entries and rewrites requiring HTTP authorization are unavailable in the routing menu. The device ID is checked locally for this import only.

Single-policy filters that fit the `classical` grammar become `qx-filter` providers. Review the target before saving. `force-policy` replaces every action, including direct and reject. Redirects, malformed updates and unauthorized action changes leave the last verified cache intact. The default interval is one day, with a 60-second minimum. The running app checks for due updates every 15 minutes. Negative intervals, device restrictions, mixed actions, `USER-AGENT` or `GEOIP` produce a one-time copy in source order.

With `REJECT` explicitly selected, the pinned ClashModule snapshot yielded 100,052 rules across 17 filters, with 13 refreshable providers and four one-time copies. Implicit wildcards in 41 suffix rules matched within a single DNS label. Previewing all preloaded filters on Windows x64 took 89.80 ms at P50 and 100.65 ms at P95. Timing excludes downloads, caching and engine loading. [Benchmark](scripts/benchmark_qx.dart) · [Samples and checksums](docs/benchmarks/2026-12-26-windows-qx-preview.json)

`[dns]` supports plain DNS, DoH, DoQ, split DNS, static addresses, exact aliases, `no-ipv6` and `no-system`. The Android and HarmonyOS VPN processes supply the physical network's current DNS addresses. `server=/lan.example/system` and `[Host]` entries using `server:system` fail closed when those addresses are unavailable. Physical DNS uses UDP port 53 and remains subject to strict encryption settings. A `no-system` import fails if an existing split rule requires system DNS.

### Encrypted DNS

**Block plaintext DNS (strict)** is off by default. Enable **Prefer encrypted DNS** to make the strict switch available. App updates preserve saved choices. In strict mode the standard Android VPN captures IPv4, IPv6, LAN and ArcadiaPlus traffic. Corduit handles UDP and TCP port 53. Rule and Global modes reject connections bypassing the resolver on ports 53 and 853. Lookups and bootstrap use encrypted endpoints with certificate verification and return a DNS error on failure.

Strict mode upgrades known public resolvers to encrypted endpoints from the same operator and removes plaintext subscription bootstrap addresses `114.114.114.114` and `114.114.115.115`. Split DNS groups retain compatible upstreams. If a group has none, matching queries fail locally to keep private names out of public DNS. Replace incompatible primary, fallback or custom bootstrap servers in DNS settings.

With the VPN off, strict mode still encrypts DNS for dashboard lookups, update checks, installer downloads, subscriptions and rule sets. New connections and redirects use the current policy and fail without a system DNS fallback. When the standard VPN is connected, updates and downloads resolve names through the verified ArcadiaPlus VPN network. Use HTTPS subscription URLs to protect the contents as well.

**Scope** is limited to ArcadiaPlus when capture is off. Corduit connects directly to encrypted resolvers, which may see a different source address from the proxy exit. Applications using their own DoH follow HTTPS routing. If Android Private DNS specifies a provider hostname and lookups fail, select **Automatic** in Android settings. [Dual-stack packet counts and failure tests](docs/routing-and-android-validation.md#修复后的全设备计数)

Profiles without DNS settings and the default DNS override use AliDNS over IPv4 DoH and IPv6 DoT. Quick add offers AliDNS DoQ over both address families (UDP 853), Quad9 threat blocking, Control D Malware, and AdGuard Standard, which also blocks ads and trackers. These presets have no adult-content category filter. To keep threat blocking consistent, use the same filtering policy for primary and fallback resolvers.

DoH, DoH3, DoT and DoQ can connect to an IP and verify a hostname, as in `https://223.5.5.5/dns-query#dns.alidns.com` or `tls://[2400:3200::1]:853#dns.alidns.com`. An IP certificate identity must match the destination address. In strict mode, configure an explicit encrypted IP bootstrap endpoint for hostname-only split DNS servers. This keeps private resolver names out of automatically selected public resolvers.

ArcadiaPlus defaults to Fake-IP when the profile leaves the mode unspecified. Profiles can declare a mode, and **Override DNS** applies the local choice. Startup checks that the Fake-IP pool is an IPv4 `/16` through `/24` and that the tunnel captures the range. An unusable pool falls back to Redir-Host with the configured upstreams and encryption policy. Corduit accepts both `normal` and `redir-host` for the same real-address mode, displayed as Redir-Host in Settings.

Fake-IP allocates IPv4 leases. With IPv6 enabled, use Redir-Host or a `fake-ip-filter` entry to obtain real AAAA records. Reconnect the VPN after changing the DNS mode or filters to apply the client DNS policy. The current Corduit release returns `SERVFAIL` when its active Fake-IP pool exhausts its leases. If saving or migrating DNS settings fails, the application retains the previously saved encryption policy.

See the [Encrypted DNS directory](https://encrypteddns.pages.dev/) and the endpoint documentation from [AliDNS](https://www.alidns.com/), [Quad9](https://quad9.net/service/service-addresses-and-features/), [Control D](https://docs.controld.com/docs/free-dns), and [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/).

## Interface preview

On **2026-12-20**, the Flutter test runner on Windows rendered the dashboard across six target layouts, two languages and two themes. All 24 offline previews show a stopped service with no active profile, zero traffic and no public IP or risk score. [Full gallery and capture method](docs/images/README.md)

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

## Standalone desktop core

Build `arcadia-core` on Windows, macOS or Linux. It loads local Clash or native Corduit profiles in YAML, JSON, TOML or RustBinary. Validate a profile with `--check`, or run it with `--config` and stop it with `Ctrl+C`. On macOS and Linux, `SIGTERM` also stops the core.

```sh
cargo build --manifest-path rust/Cargo.toml --locked --release --features standalone --bin arcadia-core
./rust/target/release/arcadia-core --check /path/to/profile.yaml
./rust/target/release/arcadia-core --config /path/to/profile.yaml
```

On Windows the executable is `rust\target\release\arcadia-core.exe` and requires the MSVC runtime. For TUN, place the matching architecture's `wintun.dll` next to the executable. Relative resource paths are resolved against the working directory.

The standalone core accepts YAML or JSON for `.wasm` and JSON for `.js` through the embedded QuickJS WASM guest. `--transform` uses the app's resource budget and preserves the output dialect. `--transform-trusted` accepts reviewed local modules up to 16 MiB with up to 256 MiB of linear memory and 2.4 billion fuel. `--transform-unbounded` removes the engine's instruction and memory budgets. Run only reviewed code in a process you can terminate externally. Runaway scripts can hang or exhaust memory. Both trusted modes emit native Corduit JSON and report usage on stderr. The 16 MiB profile and 1 MiB JavaScript limits and output validation still apply. Transforms leave the proxy stopped. Output may contain credentials.

```sh
./rust/target/release/arcadia-core --transform-trusted policy.wasm profile.yaml > generated.json
./rust/target/release/arcadia-core --transform-unbounded policy.js profile.json > reviewed.json
./rust/target/release/arcadia-core --check generated.json
```

Merge a rules file or mixed module of up to 2 MiB into a profile copy. `--rules-copy` reads YAML, JSON, TOML or TXT rules with explicit actions. `--module-copy` parses Surge and Loon modules. Both commands read the selected local files and generate a complete profile only after validation. HTTPS inspection and remote script execution remain disabled during the copy.

```sh
./rust/target/release/arcadia-core --rules-copy rules.toml profile.yaml > rules-review.json
./rust/target/release/arcadia-core --module-copy local.sgmodule profile.yaml > review.json
```

Keep the review files private. They can contain proxy credentials, private links and script arguments. The `json` field holds the merged Corduit profile as a string. `report` summarizes the changes. The optional `http` and `report.tasks` fields describe HTTP actions and tasks. The host must authorize these separately and bind reviewed WASM replacements through the local `profile_http_module` or `profile_tasks` API. Remote JS references remain inactive.

The Windows x64 Release comparison loaded 10,001 CIDR rules and tested a match at the first and last rule. Each process completed 20 warm-up and 200 timed SOCKS5 connections with a 256-byte loopback echo. Launch order rotated across four runs per case. The table gives the four-run medians with blocking Winsock I/O and kernel send and receive deadlines. [Samples and checksums for both I/O modes](docs/benchmarks/2026-12-25-windows-socks5-p95.json)

| Matching rule | Arcadia peak / P95 | Concord v0.1.1+3 peak / P95 | Mihomo v1.19.36 peak / P95 |
| --- | ---: | ---: | ---: |
| 1 | 13.79 MiB / 0.696 ms | 18.38 MiB / 0.803 ms | 31.05 MiB / 0.768 ms |
| 10,001 | 13.83 MiB / 0.693 ms | 18.34 MiB / 0.738 ms | 31.20 MiB / 1.243 ms |

With the same blocking driver, the archived Arcadia build recorded P95 values of 0.881 and 0.839 ms. With Python's original timeout sockets, the new Arcadia build recorded 31.347 and 30.830 ms and trailed both peers. The I/O mode affects observed tail latency. These runs cover direct loopback traffic. [Earlier three-run comparison](docs/benchmarks/2026-12-25-windows-standalone.json)

On 2026-12-26 we repeated the workload with a local Corduit 0.5.0 build, rotating launch order across three runs per case. The table shows the median of the three P95 values. Arcadia had the lowest P95 with blocking Winsock and the highest with Python timeout sockets. Other builds were running on the host. These Windows loopback runs exclude encrypted tunnels, mobile power use and WAN throughput. [Per-run results and binary checksums](docs/benchmarks/2026-12-26-windows-socks5.json) · [Benchmark script](scripts/benchmark_standalone_windows.py)

| Client I/O and matched rule | Arcadia 1.1.9 | Mihomo 1.19.35 | sing-box 1.14.11 |
| --- | ---: | ---: | ---: |
| Blocking Winsock, first | 1.39 ms | 1.89 ms | 2.09 ms |
| Blocking Winsock, last | 1.73 ms | 4.22 ms | 4.11 ms |
| Python timeout, first | 24.23 ms | 16.56 ms | 18.02 ms |
| Python timeout, last | 25.90 ms | 24.58 ms | 23.91 ms |

## Platform support

Available installation packages are listed under each version in [Releases](https://github.com/blueokanna/ArcadiaPlus/releases).

| Platform | Implementation | Limits |
| --- | --- | --- |
| Android | Dual-stack `VpnService`, optional Root capture, Quick Settings tile, live traffic notification and background rule updates | Use the standard VPN for dual-stack or general UDP proxying. Root capture handles new public IPv4 TCP connections with a separate strict DNS guard |
| Windows | WinINET system proxy and Wintun | TUN requires elevation. An elevated restart waits for the previous instance to exit. Start the service and enable TUN again in the elevated instance |
| Linux | GNOME `gsettings` system proxy and native Corduit TUN | TUN requires access to `/dev/net/tun` and permission to configure routes. Capture applies to address families with a usable physical route. Other desktops can configure the proxy manually. Domain filtering uses the local proxy listener |
| macOS | System proxy through `networksetup` and native Corduit `utun` | Native TUN requires permission to configure the interface and routes. System proxy setup preserves active settings from other clients. This build has no Network Extension |
| iOS 14 or later | Flutter application UI and local proxy engine | Network settings show local proxy support. This build has no Packet Tunnel Extension |
| HarmonyOS NEXT | `VpnExtensionAbility` and Rust data-path integration | Requires a dedicated toolchain. Authorization, tunneling and routing still require device validation |

The standard Android VPN starts and stops with the proxy and works without root. Home shows profile loading, Corduit startup and network capture progress. If ArcadiaPlus detects another VPN, it cancels startup to preserve the existing tunnel. Android closes a new tunnel if packet processing remains unconfirmed after 15 seconds.

A physical network change clears stale DNS entries and cancels pending dials while retaining valid Fake-IP mappings. Existing TCP connections may need to reconnect. Android confirms startup and shutdown per session and waits for the packet worker to exit before closing the tunnel. [Handover test procedure](docs/routing-and-android-validation.md#android-切网与-fake-ip-租约)

The Debug and locally signed Release APKs started and stopped the VPN on an API 35 x86_64 emulator. An independent probe verified IPv4 and IPv6 routing and DNS over UDP and TCP before and after disabling Wi-Fi. The previously assigned Fake-IP address still routed after the change. [Emulator results](docs/benchmarks/2026-12-28-android-api35-corduit-0.5.1.json)

To reproduce a preselected latency test, select a subscription or local profile, stop the VPN and relaunch the app. In **Proxies**, test a group and then touch and hold a probe-capable node. Use `adb shell dumpsys connectivity` to confirm that the probes run with the ArcadiaPlus VPN stopped. Use the loopback fixture and the independent device probe for DNS traffic checks. [Loopback fixture](scripts/android_vpn_fixture.py) · [Device probe](scripts/verify_android_device.py)

The ARM64 Release test package on PLK110 (Android API 37) completed single-node and batch tests with Kitty while the VPN was stopped. A Windows native bridge regression reproduced stopped-service probing with a custom loopback profile and verified real-address fallback for an invalid Fake-IP pool. [PLK110 results](docs/benchmarks/2026-12-29-plk110-preselected-latency.json) · [Native regression test](test/configured_proxy_engine_test.dart)

To rerun the native regression on Windows, set `FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` to the Release output directory and run `flutter test test/configured_proxy_engine_test.dart`.

**Settings → Network Settings → Network capture** shows the engine’s SolidTCP stack. Changing DNS interception reconnects a running VPN.

| Mode | DNS handling | Allowed in strict mode |
| --- | --- | --- |
| Hijack (default) | Capture UDP/TCP 53 and return real addresses or Fake-IP according to the DNS policy | Yes |
| Native | Capture UDP/TCP 53 and resolve real addresses and other supported records | Yes |
| Auto | Capture UDP address queries on port 53. Other records and TCP can reach the original destination | No |
| Disabled | Use the network’s DNS servers | No |

When the UI reattaches, ArcadiaPlus checks the VPN session, configuration fingerprint and routing mode. In Global mode the strict DNS rejection rules still take precedence over the `GLOBAL` outbound.

After the initial acknowledgment, the Android Quick Settings tile connects the active profile or disconnects the VPN. Before acknowledgment, the tile opens the app. The collapsed VPN notification shows upload and download rates. Expand it for tunnel byte totals and the underlying network’s IPv4 and IPv6 addresses. ColorOS Fluid Cloud presentation depends on the ROM and system settings.

### Android Root capture and Tailscale

Root capture leaves the Android VPN slot free. Before enabling capture in **Advanced Config**, ArcadiaPlus verifies UID 0 through `su` and checks firewall support. Compatible kernels use the fixed eBPF classifier packaged in the APK. Equivalent iptables subnet rules take over if attachment fails. [eBPF classifier source](android/app/src/main/rust/arcadia_bpf.rs)

TCP redirection excludes local and LAN destinations, `100.64.0.0/10`, ArcadiaPlus and the Tailscale UID when available. Traffic on `tun+`, `tailscale+` and `wg+` interfaces and Tailscale’s own DNS remain under the original tunnel’s control. Public traffic routed through a Tailscale exit node also bypasses Root capture.

Strict DNS redirects remaining IPv4 UDP/TCP 53 queries to Corduit on loopback. It blocks external IPv4 and IPv6 traffic on ports 53 and 853 outside the permitted paths and permits the engine’s encrypted upstreams. Startup fails if dual-stack filtering is unavailable. Other IPv6 and UDP traffic follows system routes. Reconnect after changing Root DNS settings.

ArcadiaPlus records the firewall executable and enabled protections before applying rules. Closing the app task removes the redirects before stopping the listeners. If the app process exits unexpectedly, the root helper cleans up the rules and eBPF pin when its app connection closes. If cleanup remains pending, reopening the app retries it and defers standard VPN capture.

If Root capture was active when you closed the app, it resumes on reopening when root access is available. Manually disconnecting keeps the Root preference for the next manual connection. An API 35 emulator verified eBPF redirection, DNS loopback, TCP recovery after disconnection and routing exemptions for a separate test VPN. Root managers on physical devices and coexistence with a live Tailscale tunnel still need device testing. [Test procedure and evidence](docs/routing-and-android-validation.md#root-与其他-vpn)

## Application updates

The client selects the package for the current platform from the release manifest. It validates the release tag, artifact name and SHA-256 digest before handing the local file to the system installer. The release page remains available as a separate action.

| Platform | Installation |
| --- | --- |
| Windows | An installer-managed installation opens the local setup executable and closes the running application normally. Portable installations use a local ZIP for manual replacement |
| Linux | Debian installations use PackageKit with the local `.deb`. Archive installations surface the verified local artifact path |
| macOS | macOS Installer opens the verified `.pkg`. The DMG supports manual application replacement in Finder |
| Android | The system installer handles the APK and requires a compatible signing key and a higher `versionCode` |
| iOS | If the release includes an Ad Hoc IPA, use Apple Configurator on a Mac to install it on a device registered in the profile. Enable Developer Mode if prompted. In-app IPA installation is unavailable |
| HarmonyOS NEXT | Install a signed HAP through the applicable distribution channel or DevEco. The app displays the release and installation guidance |

Package availability depends on each release's build and signing configuration. [Releases](https://github.com/blueokanna/ArcadiaPlus/releases) · [HarmonyOS signing and installation](ohos/README.md)

## Profile updates and routing diagnostics

ArcadiaPlus checks for subscription updates at launch and while running, using each subscription’s saved interval. It checks for rule updates every 15 minutes. After the initial acknowledgment, Android schedules a background rule update every 24 hours, subject to network availability. Changed rules trigger a live reload. The client checks cached file contents against their digests on offline startup, after a download failure and after a `304` response. It reports an error if a required set has no valid copy.

When stopped, the dashboard contacts [CheckIP](https://checkip.com/) directly to check the current public address. Strict mode on Android also encrypts these DNS lookups. Running checks use the active HTTP listener and pause if the listener is unavailable or capture state is uncertain. Lookup services see the request’s exit address. Additional address checks may contact IPQuery, ipify and IP.SB. Different destinations can use different exits.

The dashboard prioritizes network usage consensus and overall risk. Below the traffic chart, details include the single-source IP type, ASN, owner, location and risk score. Estimated purity is `100 − risk score`, using overall risk when available. Human/Bot percentages describe the entire ASN. Public snapshots and traffic data can be delayed or unavailable. Missing fields display `—`.

Active counts use the connection list’s tracker. Cumulative connections, retained UDP mappings and half-open TCP connections are separate. In a Windows loopback test, closing 2,016 SOCKS5 relays in batches took the active count from 2,016 to 1 and then 0. See the [device validation notes](docs/routing-and-android-validation.md).

Android resumes normal routing when the VPN disconnects. Corduit 0.4.8 encloses IPv6 literals in brackets in both the `CONNECT` request target and the `Host` header sent to an HTTP proxy. Windows preserves the selected routing mode during TUN cleanup.

On import, the application checks that routing rules reference declared outbounds and rule sets. The engine validates subscription changes and manual edits with their rule sets before saving. If validation or saving fails, the previous profile, traffic quota and cached rules remain available. If the subscription changes while the editor is open, the application prevents the older draft from overwriting the new version.

### Protocols and listeners

**About → Supported Protocols** lists the outbound protocols and variants available in the running core. The directory groups entries by initial and sorts each group alphabetically.

| Corduit 0.5.1 | Configuration support |
| --- | --- |
| Proxy outbounds | AnyTLS, GOST Relay, Hysteria v1/v2, Mieru, ShadowQUIC, Shadowsocks 2017 and 2022, ShadowsocksR, ShadowTLS v1–v3, Snell v3–v6, SSH, Sudoku, TCP relay, Trojan, TUIC v4/v5, VLESS with Vision and XUDP, VMess |
| HTTP and SOCKS outbounds | HTTP/HTTPS CONNECT, MASQUE CONNECT-IP and CONNECT-UDP, NaiveProxy over HTTP/2 or HTTP/3, SOCKS4/4a/5 |
| VPN and mesh outbounds | AmneziaWG, AnyConnect CSTP, EasyTier, GlobalProtect GPST, IKEv2, OpenVPN, SSTP, Tailscale, WireGuard |
| Routing | `DIRECT`, `REJECT`, `rematch`, manual selection, URL test, fallback, load balance, smart and ordered relay |
| Local listeners | GOST Relay, HTTP, mixed, Shadowsocks, Snell, SOCKS5, TLS inspection, Trojan, VLESS. REDIRECT and TPROXY require Linux or Android |

**External controller.** To connect a dashboard, set the address (for example, `127.0.0.1:9090`) and secret together under **Settings → Basic Config → External Control**, or define `external-controller` and `secret` in the same Clash profile. All addresses require a nonempty secret consisting of visible ASCII characters from `0x21` through `0x7E`. Quote all-numeric secrets in YAML. A bare port or `:port` binds to all IPv4 interfaces.

When a local controller address is set, ArcadiaPlus uses only the local secret. If the address is invalid or the secret is missing or malformed, the client reports a conversion warning and disables the controller. HTTP, SOCKS and mixed listeners can still start. Stop and start the proxy service after changing the controller address or secret.

Declare explicit listeners under `listeners` or `inbounds` in a file imported through the local document picker. Each entry has a `type`, a unique `tag` or `name`, an IP `listen` address and a `port`. The default address is `127.0.0.1`. Keep protocol options at the entry level. LAN bindings require Allow LAN. HTTP, SOCKS5, mixed and TLS inspection listeners also require proxy credentials on LAN bindings. REDIRECT and TPROXY need host routing and the corresponding kernel privileges. The platform capture controls own TUN activation. [Corduit configuration](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Configuration.md)

`anyconnect` (`cstp`) uses the raw `webvpn` session value in `cookie`. `globalprotect` (`gpst`) uses `username` and the raw `authcookie`. Complete gateway login and session renewal outside ArcadiaPlus. Both outbounds verify the gateway certificate before sending credentials. Exported profiles include the session values. [Gateway transport options](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.md#anyconnect-cstp)

In rule mode, Corduit routes private, loopback and link-local IP destinations directly unless a rule rejects them. For services reachable through an SSL VPN gateway, preserve the service name in the proxy request and route it to the tunnel with a domain rule. When the gateway supplies DNS, the tunnel uses it to resolve the name and checks the negotiated routes. [Protocol validation](docs/routing-and-android-validation.md#2026-12-28-协议适配与内存复测)

Enable SOCKS4a UDP with `udp-over-tcp: true` and match `udp-over-tcp-version` to the server. To configure OpenVPN control protection in a subscription, supply the `tls-auth` or `tls-crypt` v1 key inline. [OpenVPN control options](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.md#openvpn-control-channel)

NaiveProxy requires a valid TLS certificate. `naive+https` uses HTTP/2 and `naive+quic` uses HTTP/3. The client supports padding types 1 and 0 and legacy servers that return only `Padding`. Type 1 frames the first eight records independently in each direction, then passes through the remaining bytes.

MASQUE negotiates HTTP/2 or HTTP/1.1 by default. Pin one protocol with `alpn: [h2]` or `alpn: [http/1.1]`. Both node types verify the proxy certificate. An IP proxy address requires a certificate hostname in `sni`.

- `masque` and `connect-udp` carry UDP only and have no HTTP latency probe. Set `alpn: [h3]` for HTTP/3. Negotiated HTTP/3 Datagrams carry up to 1,150 UDP payload bytes, subject to a smaller peer limit. Peers without datagram support use capsules. DNS upstreams using `masque://` still use HTTP/1.1.
- `connect-ip` carries TCP and UDP and can probe HTTP latency inside the tunnel. The proxy must assign an address and advertise a route to the destination. IPv4 and IPv6 use separate tunnels with a 1,280-byte MTU. UDP associations reuse the selected address and source port. The engine checks each packet against current routes, which apply only inside the process. The sibling engine passed dual-stack loopback tests with the Xray 26.11.9 HTTP/2 server. HTTP/3 is unavailable for this node type.

`type: relay` connects 2–8 distinct static nodes in `proxies` order. The first hop can use transports that establish their own sessions, including Hysteria, WireGuard, CSTP and GPST. IP tunnels require a compatible unicast IP at hop 2. Later hops use stream-based transports such as plain SOCKS5, HTTP CONNECT or plugin-free Shadowsocks 2017/2022. UDP requires a compatible UDP-over-TCP exit. Set `disable-udp: true` on a group to disable its UDP path. The proxy page shows hop order and end-to-end latency. [Relay constraints](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.md#failover-and-ordered-chains)

WireGuard, IKEv2, SSTP, Tailscale and EasyTier reach HTTP probe targets over TCP inside the tunnel. WireGuard accepts `ip` and `ipv6` together for dual-stack tunnel addresses, with TCP and UDP sharing the same tunnel. IKEv2 supports PSK, certificate and EAP-MSCHAPv2 authentication. SSTP supports PAP, MS-CHAPv2 and EAP-MSCHAPv2. Tailscale supports its control plane and static WireGuard peers. EasyTier supports classic and `secure-mode` meshes.

ShadowTLS nodes with `ss-opts` and Shadowsocks nodes using the `shadow-tls` plugin support HTTP latency probes. Shadowsocks 2022 requires fixed-length Base64 keys. AES suites support SIP023 identity keys in addition to the user key. [Shadowsocks 2022](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.md#shadowsocks-2022)

TUIC uses NewReno. Hysteria 2 `up` caps new TCP and UDP payloads across one connection. `down` advertises the receive rate to the server. Both use Mbps. Mieru carries UDP over TCP. SSH UDP requires server-side TUN forwarding. Snell v6 peers must agree on the mode. `unsafe-raw` carries plaintext.

Subscription and custom rules can mix strings and actions such as `{match: 'NETWORK,udp', action: route, outbound: datagrams}`. `route` requires an existing outbound. `direct` and `reject` take no outbound. `match` accepts logical conditions and rule-set references. `no-resolve` applies to destination CIDRs, `GEOIP` and `RULE-SET`. Local rules run first, and the first match wins.

Subscriptions and custom rules accept inline `WASM,<hex module>,<outbound>`. Declare reusable modules under `wasm-scripts` and call them with `SCRIPT,<name>,<outbound>`. `SUB-RULE,(<condition>),<table>` dispatches to `sub-rules` and resumes at the following rule on a miss. A `rematch` action restarts matching with an updated `target-rematch-name` or `target-sub-rule`. Use `REMATCH-NAME` to match the resulting metadata. Corduit enforces a shared limit of 64 WebAssembly modules and 4 MiB of module input across all tables. [Routing predicate ABI](https://github.com/blueokanna/Corduit/blob/main/wiki/Profile-Workflows.md)

For external sing-box SRS v1–5 files, specify `format: srs` or `format: binary`. Without an explicit format, the app checks the file path, URL and SRS signature. Use `behavior: classical` for compound conditions. `domain` and `ipcidr` require a single condition of the declared type. Each file is limited to 32 MiB and 2,097,152 entries. Failed validation preserves the last valid copy.

For HLS downloads, inspect both playlist and media-segment domains. Fake-IP helps retain domain identity behind shared CDN addresses. It cannot recover names hidden by an application's own DoH or cached real IPs. See the [routing validation notes](docs/routing-and-android-validation.md) for limitations and testing instructions.

## Desktop rendering

**Settings → Interface font** offers the system font, HarmonyOS Sans, HarmonyOS Sans with Google Sans Flex, and imported fonts. The mixed option uses HarmonyOS Sans for Chinese and Google Sans Flex for its supported scripts and numerals. Import a TTF, OTF or a ZIP containing those fonts. The selected file may be up to 16 MiB and the extracted font data up to 48 MiB. The selection and imported files stay on the device. HarmonyOS Sans is bundled from Huawei’s official font package. [Font source](https://developer.huawei.com/consumer/cn/design/resource-V1/) · [Font license](assets/fonts/LICENSE-HarmonyOSSans.txt)

Open **Dashboard layout** and drag a card by its handle. On phones, press and hold the handle before moving the card. You can hide optional cards or switch to compact spacing. The connection control stays available. Phones and large text use a single column, and wide windows use two columns. The device saves the order, visibility and spacing. The editor and section transitions use Material 3 Expressive motion and follow the system's reduced-motion preference.

Windows primary navigation keeps only the active page mounted and preserves scroll offsets separately. The runner requests a high-performance GPU from the Flutter engine. Adapter selection depends on Windows and the graphics driver. The proxy browser builds nodes and policy groups on demand and renders flags from bundled assets.

In **Settings**, choose Automatic, List or Grid independently for **Add Profile layout** and **Node layout**. The compact import panel accepts URLs, files, clipboard contents, QR codes and WebDAV. The sniffer form and **Generate Age key** page adapt to the available width and text size. Menus, selection states and button presses use Material 3 Expressive shapes, colour roles and spring motion with support for reduced motion.

Test nodes from subscriptions or local profiles as soon as a profile is selected. The latency button tests the selected group, and touching and holding a node tests it individually. Probes use the configured HTTP or HTTPS target and run up to four at a time. Results show milliseconds, icons and colours for fast, moderate, slow and failed probes. Relay groups show end-to-end latency.

**Settings → Theme Style** contains preset themes, a custom hexadecimal seed colour and dynamic colour. Dynamic colour can use system colours, the desktop wallpaper or an equal blend of their seeds. With dynamic colour enabled, the panel remains accessible and disables applying presets or custom colours. Android reads its wallpaper palette from the system. Windows, macOS and GNOME sample the desktop image, with the in-app wallpaper as a fallback. Image sampling uses a thumbnail with a maximum edge of 32 pixels.

The default background draws a continuously morphing Material 3 petal shape on a solid surface. Wallpaper mode applies a palette-aware contrast scrim and uses opaque menus and modal surfaces. Image import and decoding limit source files to 16 MiB, approximately 16.8 million pixels and an 8,192-pixel edge. If an existing image exceeds these limits, the app uses a solid background and the image can be replaced in wallpaper settings. The app stores a single frame with a maximum edge of 1,536 pixels. Blurred and memory-constrained rendering use 1,024- and 768-pixel limits, respectively.

The navigation indicator follows the pointer, highlighting the destinations it passes. Release snaps to the nearest item and performs the same navigation as a tap. Cancelling returns the indicator to the current route. The capsule clips blur to its rounded outline and applies refraction to the stationary indicator on renderers with shader support. Wallpaper and high-contrast modes use opaque navigation surfaces. Secondary pages use the route’s transition timeline. Anchored choice menus close with their page.

On Android and iOS, presses, selection and active scrolling use system haptic feedback. Traffic statistics keep updating while the app is visible without input focus, including under a picture-in-picture window. UI sampling and animation pause when the window is hidden, and traffic sampling resumes as soon as it becomes visible. The native proxy continues processing traffic. Android notification statistics update independently while the screen is on.

Flutter limits its decoded image cache to 6 MiB and 32 entries on mobile or 12 MiB and 64 entries on desktop. It samples process RSS every five seconds in the foreground. At 135 MiB it reduces the image cache budget. In the background the app releases the wallpaper and retained images and suspends memory sampling. The Release benchmark checks lifetime peak RSS against 300,000,000 bytes.

The isolated Windows x64 Release benchmark loaded 150,001 rules and recorded 16 requests and 16 rule hits per run. Median peak RSS was 158.71 MiB, 0.52 MiB above the previous run series with the same workload. All three runs met the memory budget. With wallpaper enabled, ten transitions across five secondary pages produced 289 frames. Build and raster P95 were 2.614 ms and 3.484 ms, respectively. Four frames exceeded 16.67 ms in at least one phase. [Build command and measurements](docs/benchmarks/2026-12-29-wallpaper-navigation.json)

The full Windows Flutter suite passed 718 tests with five skipped. A native loopback test covered traffic sampling while visible without focus, while hidden and after the window became visible again. The Android ARM64 and x64 test APKs passed signature, JNI export, 16 KiB alignment and asset checks. The targeted HarmonyOS suite passed 137 tests with one skipped. The unsigned ARM64 HAP passed document channel, VPN extension, Rust bridge and asset checks.

The Android 15 x64 emulator verified wallpaper import through the system picker, the dynamic colour lock, custom colour persistence across restart and menu dismissal when leaving a page. While video played in picture-in-picture, the dashboard download total rose from 1.7 MB to 3.6 MB. After pressing Home, the tunnel download total in the notification rose from 5.0 kB to 6.5 kB. The dashboard showed 8.0 MB when the app returned to the foreground. [Build checksums and verification scope](docs/benchmarks/2026-12-29-wallpaper-navigation.json)

Text rule providers normalize into a reusable 64 KiB output buffer. Large domain providers compile to SRS in bounded blocks and reuse the key buffer while writing each matcher. On Windows and HarmonyOS, rollback snapshots are hashed and compressed in a single UTF-8 pass.

A background isolate hashes each incoming MRS or SRS file. On a cache miss, the bridge passes the staged path to a native worker, which reads at most 32 MiB and validates the format, behavior and count. The rule service caches up to 64 validated counts keyed by digest, format and behavior. Cache publication verifies the destination before replacing a damaged copy.

Windows and Linux open the packaged GeoIP database in place. On Android 7.0 (API 24) and later, a background worker uses a 64 KiB buffer to compare the installed file’s length and CRC32 with the APK entry. A matching file stays in place. If content changes or the local copy is damaged, the worker verifies and syncs a temporary file in the same directory, then calls `rename(2)` to replace the database atomically. A failed rename leaves the original file in place. Standard APKs avoid loading the entire file into Dart. When the base APK lacks the entry, the app falls back to the Flutter asset loader. Corduit validates the database format.

## Performance measurements

### Corduit rule loading from source

On December 20, 2026, two Corduit 0.4.8 builds on Windows x64 with Rust 1.97.0 read text rules incrementally. Building the domain index one level at a time reduced median peak working set from **129.43 to 43.42 MiB** for 300,000 suffixes and from **291.18 to 119.59 MiB** for one million. All 16 runs recorded 50,000 hits in 100,000 lookups. Load and lookup times overlapped between builds. Corduit records the isolated process measurements in `benches/rule-index-windows-x64-2026-12-20.txt`. The Android measurements cover the whole app separately.

These measurements used historical Corduit 0.4.8 source builds. That release removed display-only DNS lookups for HTTP CONNECT and SOCKS5.

Since Corduit 0.4.8, the app checks the converted rules and DNS policy before preparing `Country.mmdb`. A nonempty table containing only `MATCH,DIRECT`, `GEOIP,LAN` or `GEOIP,PRIVATE` can skip loading the database. Country rules in nested conditions or sub-tables, implicit CN bypass with an empty table and country filtering on fallback DNS require it. A live reload prepares the database before applying a policy that first needs it.

In Android strict mode, dashboard and maintenance lookups also check the fallback DNS country filter while stopped or using Root capture. A lookup that requires the filter fails if the database cannot be registered. Profile conversion produces the engine JSON, fingerprint and rollback metadata in one background task, avoiding a second JSON parse for the snapshot.

On the same Windows x64 host, two Corduit 0.4.8 readers held the bundled `Country.mmdb` open together. Sharing the bytes after a full content check reduced the median peak working set from **20.08 MiB to 12.58 MiB**. Load times overlapped. This test covers only the two database readers. The Corduit repository records all eight runs in `benches/geo-database-windows-x64-2026-12-20.txt`.

### CheckIP detail parsing

The dashboard extracts the Nuxt snapshot as the CheckIP response arrives. The entire decompressed page remains capped at 1.5 MiB. On Windows x64, Dart 3.14.2 AOT processed a saved 533,850-byte public page in 16 KiB chunks. Four fresh processes per method each ran five warmups and 50 timed parses. The median of the four P50s fell from **6.52 ms** for whole-page decoding to **4.09 ms** for streaming extraction. Median peak process RSS fell from **56.16 MiB** to **23.54 MiB**. Other builds ran on the same host. These measurements exclude network requests, Flutter and VPN operation. [Benchmark](scripts/benchmark_checkip.dart) · [400 samples and file digests](docs/benchmarks/2026-12-20-checkip-windows.json)

### Android cold starts and peak RSS

On December 20, 2026, a networked API 35 x86_64 emulator installed and cold-started two historical Release builds of ArcadiaPlus 1.1.3+2 in A/B, B/A, A/B order. A used the Corduit 0.4.7 published dependency and B used the Corduit 0.4.8 sibling source. Each run retained app data and used strict Native DNS with a small split DNS profile and `MATCH,DIRECT`. Android `am start -W` reports activity launch time as `TotalTime`. The test then started the VPN separately. The final rerun recorded the APK digest, displayed source, VPN network identifier and RSS at all three stages. [All six runs and APK checksums](docs/benchmarks/2026-12-20-android-vpn.json)

| Historical median of three runs | Historical Corduit 0.4.7 from crates.io | Historical Corduit 0.4.8 from source |
| --- | ---: | ---: |
| Cold activity launch | 1789 ms | 1707 ms |
| RSS after dashboard lookup with VPN off | 208.4 MiB | 208.0 MiB |
| RSS with VPN connected | 226.7 MiB | 218.0 MiB |
| RSS two seconds after disconnecting | 226.3 MiB | 216.4 MiB |
| Peak RSS from launch through the last sample | 231.2 MiB | 221.2 MiB |

All six runs connected and disconnected successfully. **Process RSS exceeded 150 MiB even before the VPN started.** CheckIP appeared in five of six observations with the VPN off and all six with it on. The launch times overlap, and the small samples and network variability prevent attributing a speedup to the engine. The [memory breakdown and test procedure](docs/routing-and-android-validation.md#普通-vpn-冷启动与内存复测) include shared and private pages. The offline measurements below used different device settings and a different workload.

### Offline rule loading on Android

Three alternating pairs of API 35 x86_64 Release runs used Corduit 0.5.1 on an offline emulator. Each run loaded 150,001 domain rules and matched 16 concurrent loopback requests. Median peak RSS was **268.70 MiB** before the changes and **269.28 MiB** afterward. All six completed runs met the 300,000,000-byte gate. A fourth pair ended on an ADB timeout. [Measurements and APK checksums](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

[Six cold starts and APK checksums](docs/benchmarks/2026-12-20-android-rss.json) were recorded on one Android API 35 emulator with x86_64 Release builds, two cores, 2560 MiB of RAM, a 1080 × 2340 display at 440 dpi and host GLES. Vulkan and external networking were disabled. The test installed the historical builds in A/B, B/A, A/B order, clearing benchmark storage and granting notification permission before each launch. A used the previous Dart asset loader and domain validator. B used native GeoIP installation and scanned domain labels in place. Both used Corduit 0.4.7 at the time.

| Median peak process RSS through each stage | A | B |
| --- | ---: | ---: |
| Dashboard and GeoIP ready | 227.4 MiB | 220.9 MiB |
| Rule set ready | 233.5 MiB | 232.3 MiB |
| Full workload | 243.7 MiB | 245.9 MiB |

Every run loaded 150,001 entries and matched all 16 concurrent loopback requests. B peaked at 246.4, 245.9 and 238.8 MiB. **All three runs exceeded the 150 MiB budget.** The lower startup peak did not carry through to the full workload. VPN and root capture were off. Process RSS includes shared mappings. PSS and the native heap counter measure different quantities. These emulator results cannot predict memory use on ARM64 hardware.

### Windows glass navigation and memory

Eight alternating pairs of Windows x64 Release builds used Corduit 0.5.1 from crates.io, Fastun 0.2.0 and Rust 1.97.0. Each process loaded the dashboard, GeoIP and 150,001 domain rules. All 16 concurrent loopback requests hit the rule set in every run. Median peak RSS moved from **151.58 MiB** (147.45–161.48 MiB) to **147.85 MiB** (145.85–162.41 MiB). Five of the eight updated runs met the historical 150 MiB threshold. [Measurements and build checksums](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

In four paired Windows runs per format, the same native library validated 480,000 domains through the bytes and staged file APIs. Median peak RSS growth during validation fell from **68.03 to 50.72 MiB** for SRS and **79.29 to 54.17 MiB** for MRS. In four more pairs, streaming rollback compression and fingerprinting reduced median peak RSS growth from **78.64 to 59.71 MiB** for an 11,415,783-byte configuration. All restored documents matched the original bytes. [Samples](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json) · [Reproduction](docs/routing-and-android-validation.md#binary-rule-validation)

In an earlier comparison using a shared sibling-source Corduit library, three alternating pairs moved median peak RSS from **157.33 MiB** to **148.66 MiB**. The three later runs peaked at **162.72, 146.97 and 148.66 MiB**. [Historical samples](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

The same historical build recorded 365 frames over ten switches between Home and Settings at 1184 × 761 and 60 Hz. Build and raster P95 were **1.953 ms** and **1.792 ms**. Both phases stayed within the frame budget throughout this run. [Frame results](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

[Recorded measurements and checksums for benchmark sources and public rule fixtures](docs/benchmarks/2026-12-19-windows-glass.json)

The Windows x64 Release [frame benchmark](scripts/verify_memory_budget.dart) used an isolated home directory and the Impeller OpenGL ES backend. Ten switches between Home and Settings at 1184 × 761 and 60 Hz yielded 359 frames. Build and raster P95 were **1.525 ms** and **1.547 ms**. The preceding run yielded 361 frames with P95 values of 5.378 ms and 1.933 ms. Neither phase exceeded 16.67 ms in either run.

The [glass pixel test](scripts/verify_glass.dart) scrolled the backdrop by 160 pixels in a 390 × 600 window. The red-minus-blue value at a fixed point in the capsule changed from `-59` to `46`. The test toggled refraction alone, keeping the gradient and highlights constant. When the background colors swapped positions, the measured difference reversed at **544 pixels** along the lower rim. Blur, refraction and shader support checks passed on this machine.

On December 25, 2026, three Windows x64 Release runs with Corduit 0.4.9 and Tokio 1.55.0 loaded the dashboard, GeoIP and 150,001 domain entries. All 16 concurrent loopback requests matched in each run. Peak process RSS reached **159.90, 157.88 and 158.14 MiB**, exceeding the **150 MiB** budget each time. The three-run median was 165.96 MiB before chunked rule reads and 158.14 MiB afterward. [Raw samples and build checksums](docs/benchmarks/2026-12-25-windows-corduit-0.4.9.json)

In four alternating pairs on the same day, the existing chunked reader peaked at **158.16–162.28 MiB**, with a **159.84 MiB** median. Avoiding temporary substrings in the YAML scan produced more variable results and moved the median by less than 1 MiB. The existing reader was retained. All eight runs exceeded 150 MiB. [Paired samples](docs/benchmarks/2026-12-25-windows-app-memory-ab.json)

The December 19 runs with the same workload peaked at 183.0, 187.4 and 195.3 MiB. [Historical samples](docs/benchmarks/2026-12-19-windows-glass.json)

### Historical benchmarks

Tests ran on 12–13 December 2026 on Windows 11 x64 (10.0.26300) with an Intel Core i7-11850H, Flutter 3.50.2 and Rust 1.100.1. The ArcadiaPlus 1.1.2+3 Release builds used Corduit 0.4.5 and NextJson 0.1.6 from crates.io. The [raw samples and build checksums](docs/benchmarks/2026-12-12-corduit-0.4.5.json) are recorded separately from the [earlier local source measurements](docs/benchmarks/2026-12-12.json).

**Windows routing and memory.** Two separate processes saved and restored global mode, listener ports and the selected `GLOBAL` member. The first HTTP request after restart reached the local test server through the mixed port. A separate run loaded the dashboard, the GeoIP database and 150,001 domain entries. All 16 concurrent HTTP requests matched the intended rule set. Peak process RSS reached **191.9 MiB** (201,199,616 bytes) in that build.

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

Use the repository's locked engine dependencies and run these commands in PowerShell with Python 3.11 or later. The benchmark uses a separate application data directory. Run the write and verification phases in sequence and check that their process IDs differ. Set `$mihomo` to the Mihomo executable bundled with Clash Verge and `$baseline` to the archived Corduit 0.4.4 bridge DLL. Omit `--baseline-dll $baseline` if the earlier build is unavailable.

```powershell
python scripts/check_engine_dependencies.py
flutter build windows --release --target scripts/verify_memory_budget.dart
$dir = 'build/windows/x64/runner/Release'
1..3 | ForEach-Object { & "$dir/arcadiaplus.exe" | Out-Host }
& "$dir/arcadiaplus.exe" --glass | Out-Host
& "$dir/arcadiaplus.exe" --frames | Out-Host
& "$dir/arcadiaplus.exe" --wallpaper-frames | Out-Host
& "$dir/arcadiaplus.exe" --write-global | Out-Host
& "$dir/arcadiaplus.exe" --verify-global | Out-Host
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
| iOS (unsigned build) | `flutter build ios --release --no-codesign` |
| Linux | `flutter build linux --release` |

Windows builds require Visual Studio’s **Desktop development with C++** workload, the MSVC redistributable files and permission to create Flutter plugin symlinks. On Android, Gradle builds the `no_std` classifier with Rust 1.97.0 and the pinned NDK. CargoKit builds the engine with the `stable` toolchain and `--locked`. Install the `armv7-linux-androideabi`, `aarch64-linux-android` and `x86_64-linux-android` targets for both toolchains.

Run the following commands from the repository root to reproduce the Android JVM tests and release lint checks in CI. On Windows, use `.\gradlew.bat` in place of `./gradlew`.

```sh
flutter build apk --debug --no-pub
cd android
./gradlew :app:testDebugUnitTest :app:lintRelease
```

Release lint checks the app module against its minimum Android API level. On failure, GitHub Actions uploads available reports as `android-release-lint`. [CI workflow](.github/workflows/ci.yml)

### Engine sources and local development

A standard build locks Corduit `0.5.1`, Fastun `0.2.0`, Tokio `1.55.1`, RecurseX `0.2.7`, Courierust `1.1.3` and NextJson `0.1.6`. Corduit owns the Fastun dependency. The released Corduit and Fastun packages correspond to source commits `6a6464f` and `9dae468`, respectively. Validation, initialization and reload use the same profile decoder, and the bridge and engine share the JNI and DNS dependencies. [Dependency lockfile](rust/Cargo.lock)

To build with Corduit `0.5.1` source, place its checkout beside ArcadiaPlus. Run the following commands from the ArcadiaPlus root. Cargo uses an independent lockfile and continues to resolve the locked Fastun release. [Local Cargo configuration](.cargo/sibling-corduit.toml)

```powershell
$lock = '.build/sibling-corduit/Cargo.lock'
if (!(Test-Path $lock)) {
  New-Item -ItemType Directory -Force (Split-Path $lock) | Out-Null
  Copy-Item rust/Cargo.lock $lock
}
cargo +stable --config .cargo/sibling-corduit.toml update --manifest-path rust/Cargo.toml -p corduit --precise 0.5.1
python scripts/check_engine_dependencies.py --sibling-corduit
cargo +stable --config .cargo/sibling-corduit.toml test --manifest-path rust/Cargo.toml --locked
```

To use the same source in a Flutter build, put `include = ["sibling-corduit.toml"]` in the local `.cargo/local-engines.toml` before running the platform build command. Build the desktop app and worker with the same Cargo configuration. Release builds use `rust/Cargo.lock`. The local integration check verifies the Corduit path and the sources of the shared dependencies. [Validation notes](docs/routing-and-android-validation.md)

To also develop NextJson locally, place `ArcadiaPlus`, `Corduit` and `NextJson` under the same parent directory. Use the following configuration to generate a separate lockfile at `.build/local-engines/Cargo.lock`.

```powershell
Set-Content .cargo/local-engines.toml 'include = ["sibling-engines.toml"]' -Encoding ascii
cargo +stable generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable test --manifest-path rust/Cargo.toml --all-features --locked
```

The [Cargo override](.cargo/sibling-engines.toml) selects the local sources. Move `.cargo/local-engines.toml` out of the configuration directory before an official build and run `python scripts/check_engine_dependencies.py`. Both builds may report the same version numbers. Verify the resolved package sources in Cargo metadata.

Before distributing Android builds, add `toolchains/llvm/prebuilt/<host>/bin` from the pinned NDK to `PATH` and run the following command.

```sh
python scripts/check_android_page_sizes.py --llvm-nm llvm-nm --classifier-dir build/app/generated/arcadia-classifier build/app/outputs/flutter-apk/app-release.apk
```

This checks 16 KiB alignment for 64-bit libraries, JNI exports for each ABI, the classifier loader descriptor and the absence of the Windows driver. The script compares the packaged `Country.mmdb`, the bundled fonts and their licenses byte for byte with the current checkout. Each classifier must match the Rust library built by Gradle for that ABI, either as built or after `llvm-strip --strip-unneeded` from the same NDK. The [release workflow](.github/workflows/release.yml) covers dependency setup, signing and packaging. Verify the signature before public distribution.

When changing the version in `pubspec.yaml`, add release notes for the same version in `CHANGELOG.md`. Include the build number in the heading, as in `## 1.1.3+3`. Run `python scripts/check_release_notes.py` before committing to check the version, heading and entries. [Changelog](CHANGELOG.md)

Manual releases create the remote version tag for the build commit before compilation and check it again before publishing. If a build fails, rerun it to reuse the same tag. To release a different commit, update the version and its release notes. [Release workflow](.github/workflows/release.yml)

Tag-triggered releases skip Apple installers. When running **Stable App Release** manually from the default branch, `build_macos` and `build_ios` are independent and default to off. Enabling macOS produces a PKG, DMG and ZIP.

Enable `build_ios` to build and verify the arm64 iOS device app. With all signing secrets present, the workflow exports, verifies and publishes an Ad Hoc IPA for registered devices. With missing secrets, it verifies the unsigned `.app` and the other platforms can still publish. Enable `require_signed_ios` when the release must include the IPA. This option also enables the iOS build.

Set the repository Actions secrets `IOS_DISTRIBUTION_CERTIFICATE_BASE64` to the Apple Distribution PKCS#12 with its private key, `IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` to its password, and `IOS_AD_HOC_PROFILE_BASE64` to the profile for `com.blueokanna.arcadiaplus`. The profile must include the certificate and target devices. Once the secrets are present, signing, export and verification errors block publication. [Release workflow](.github/workflows/release.yml)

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

Use GitHub Issues to report defects or propose features. Include the app and OS versions, reproduction steps and relevant logs for defects. [GitHub Issues](https://github.com/blueokanna/ArcadiaPlus/issues)

Interface changes should include updated previews. Networking changes should identify the matched rule, actual outbound and test environment. Do not include subscription URLs, passwords, tokens or private node information in issues, logs or images.

<a href="https://star-history.com/#blueokanna/ArcadiaPlus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=blueokanna/ArcadiaPlus&type=Date&theme=dark">
    <img alt="Star history" src="https://api.star-history.com/svg?repos=blueokanna/ArcadiaPlus&type=Date" width="640">
  </picture>
</a>

## License and dependencies

Source code is provided under the **PolyForm Noncommercial License 1.0.0**. The permissions and conditions for modification and distribution are set out in [LICENSE](LICENSE). Third-party fonts, GeoIP data, Wintun and other bundled resources retain their respective licenses.

Core dependencies include Flutter, Rust, Flutter Rust Bridge, Corduit and RecurseX. See [pubspec.yaml](pubspec.yaml) and [rust/Cargo.toml](rust/Cargo.toml) for versions and enabled features.

### Additional Term Adopted by the Licensor

On first launch, ArcadiaPlus displays the following disclaimer in the system font. The notice follows the device’s primary language and uses the script or region to select Simplified or Traditional Chinese. It falls back to English for unsupported languages. **I understand the risks** saves the acknowledgment on the device. Subsequent launches open the main screen directly. **Exit** closes the app and leaves the notice pending. Clearing the app’s data resets the acknowledgment.

The section below is an addition by the licensor named in the Required Notice in [LICENSE](LICENSE). It is not part of the official PolyForm Noncommercial License 1.0.0 text, and it neither widens nor replaces any license granted under that license.

#### No Responsibility for Unlawful Use

As far as the law allows, the licensor takes no responsibility and accepts no liability, of any kind and under any legal claim, for any use of the software that is unlawful, or for any loss, damage, cost, penalty, sanction or other consequence arising from any other person or entity using the software, or any change or new work based on it, to break the law — in any jurisdiction, whether or not the licensor knew of that use, and whether or not the licensor could have prevented it. Using the software to break the law is not a permitted purpose, and doing so is a violation of these terms.
