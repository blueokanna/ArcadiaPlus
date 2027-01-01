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

Download the package for your platform from the [latest stable release](https://github.com/blueokanna/ArcadiaPlus/releases/latest) and check its digest against `SHA256SUMS` for that version. [All releases](https://github.com/blueokanna/ArcadiaPlus/releases)

- **Windows x64**. Run the `*-windows-x64-setup.exe` installer or extract the `*-windows-x64-portable.zip` archive and launch `arcadiaplus.exe`. Both include the MSVC runtime. During upgrades, Windows Restart Manager closes instances holding files open, and Setup launches the app through Windows Shell when installation finishes.
- **Android 7.0 (API 24) or later**. Choose `*-android-arm64-v8a-release.apk` for 64-bit ARM or `*-android-armeabi-v7a-release.apk` for 32-bit ARM. Use the universal `*-android-release.apk` for x86_64 or if the architecture is unknown. Matching Debug packages are available for development.

**Use the universal APK on x86_64 devices and emulators.** It includes native x86_64 libraries. Installing an ARM split can trigger instruction translation. Some translated runs crashed at startup or exceeded 300 MB of process memory. If you installed an ARM Release split by mistake, install the universal Release APK with the same version and signing key over it to keep your data.

If an older Windows installer reports `CreateProcess failed; code 740`, open **Properties → Compatibility** for `arcadiaplus.exe`. Clear **Run this program as an administrator** if it is selected to launch ArcadiaPlus with the current user’s permissions. [Windows launch validation](docs/routing-and-android-validation.md#windows-安装与启动)

## Windows proxy setup

1. Open **Profiles**, import a subscription or local file and select the active profile. The dashboard service card opens Profiles when no profile is selected.
2. Select a routing mode on the dashboard. For global routing, open **Proxies · GLOBAL** and check the selected member. If the member is another policy group, verify its outbound as well.
3. Start the service from the dashboard. Confirm that **System Proxy** is enabled. When automatic setup is disabled, enable it manually or configure individual applications to use the local mixed port.
4. Establish a new connection and verify the destination and outbound in **Requests → Connections**. Existing TCP connections retain their routes. Close any reused browser connections before testing a mode change.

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
| Interface | Material 3 Expressive, [navigation finishes and petal backgrounds](#themes-backgrounds-and-navigation), dynamic colours, custom fonts and a responsive dashboard with saved visibility and spacing |
| Native integration | Android VPN and Quick Settings tile, Windows system proxy and Wintun, Linux and macOS system proxy |

### Import and back up a profile

HTTP(S) subscriptions refresh automatically every 120 minutes by default. Each subscription has its own editable interval. Files, clipboard text and subscription responses can contain UTF-8 Mihomo YAML, sing-box JSON or JSONC, Surge configuration text, newline-separated share links or a Base64 list. The size limit is 16 MiB. On HarmonyOS the app reads the authorized file using the system document picker and stores a local copy.

The URL field, clipboard and QR scanner accept HTTP(S) links and installation links such as `clash://install-config`, `mihomo://install-config`, `surge:///install-config` and `sing-box://import-remote-profile`. Pass the percent-encoded subscription address in `url`. Import preserves the order of signed parameters and repeated keys. Failed updates retain the saved profile.

#### Profile formats and updates

ArcadiaPlus detects the format from the content. It keeps the source text of complete profiles and translates nodes, groups and routes in a working copy. Share links, node lists and OpenVPN client files generate standalone profiles. Compatibility depends on the transport and routing features available in Corduit.

| Source | Supported features and limits |
| --- | --- |
| Mihomo / Clash | YAML anchors and merge keys, `use`, `include-all`, `include-all-proxies`, `include-all-providers`, `filter`, `exclude-filter`, `exclude-type` and provider name rewrites. An explicit `empty-fallback` can supply a destination when a group is empty. `dialer-proxy` supports static TCP chains compatible with the engine. |
| sing-box | Common outbounds, `selector`, `urltest`, static `detour`, `route.final`, logical predicates, private IP matching, binary SRS rule sets, domain-based DNS routing and single-peer WireGuard default routes. Supported transports include WebSocket, HTTPUpgrade, gRPC and HTTP/2 over TLS. Local files can declare `mixed`, `socks` and `http` listeners on loopback. System WireGuard interfaces, multiple peers and arbitrary route actions are unsupported. |
| Surge | `.conf` files with `[Proxy]`, `[Proxy Group]`, `[Rule]`, `[Host]` and selected `[General]` settings. Group latency cutoffs, per-policy probe settings, scripts, rewrites and MITM are unsupported. |

Mihomo and Surge rules and groups can refer to named `direct` and `reject` policies. ArcadiaPlus excludes these policies from node probes and the automatically generated `GLOBAL` group. Interface bindings and routing marks on these policies are unsupported. [Surge built-in policies and aliases](https://manual.nssurge.com/policies/built-in.html)

`proxy-providers` accepts inline nodes and HTTP(S) lists. HTTP providers support `header`, `size-limit` and `proxy: DIRECT`. Other named download routes and decryption with `age-secret-key` are unsupported. Both `size-limit` (bytes) and `interval` (seconds) accept nonnegative integers or decimal integer strings. Cross-origin redirects strip custom headers. On first import, a timeout, network interruption or transient server error can trigger a fallback to the provider’s own `payload`. Certificate and authentication failures do not trigger this fallback.

A profile picked from disk can use relative paths within its directory tree when the system supplies the source file path. External nodes cannot inherit access to local certificate files.

Importing or manually refreshing a profile fetches all external lists. With automatic updates enabled, each list with a positive `interval` in seconds also refreshes on its own schedule. The app checks once a minute while active and when a mobile device returns to the app. List updates leave the parent subscription’s next refresh time unchanged. A failed validation keeps the previous working copy. The source profile retains its external references.

Quoted usernames and passwords in Mihomo nodes remain strings. Unquoted numbers follow Mihomo’s YAML conversion rules. For example, `"000010"` keeps all six digits, while `000010` is an octal number and becomes `8`. The original profile text is preserved.

Static and provider nodes accept `tfo: false`, `mptcp: false`, `ip-version: dual`, `routing-mark: 0` and empty strings for `interface-name` and `name-cert-verify`. If any of these options still requires unsupported behavior after provider overrides, the import fails and the saved profile remains intact.

Mihomo `load-balance` groups default to `consistent-hashing` and also accept `round-robin` and `sticky-sessions`. Custom `hash-key` values are unsupported. Automatic groups default to a 300-second probe interval. The default `url-test` tolerance is 0 ms.

Corduit treats HTTP status codes 200 through 399 as successful probes. If a group or an enabled provider health check specifies `expected-status`, the importer accepts only ranges equivalent to 200 through 399 and reports incompatible values. The Rules page flags `lazy` and `max-failed-times` settings that do not take effect in automatic groups. Provider probe scheduling and some transport and DNS options differ from Mihomo.

To bound import time, node filters and name rewrites reject patterns with backreferences, nested repetition or excessive backtracking. Replacement strings can still reference capture groups such as `$1`. [Mihomo providers](https://wiki.metacubex.one/en/config/proxy-providers/)

Provider `override-expr` supports literal assignments and deletions on selected node fields, conditional assignments by node type, port or name, and prefixes or suffixes on names. Other expressions are rejected during import.

In sing-box profiles, `urltest` defaults to a three-minute interval and a 50 ms tolerance. The `ip_is_private` and `source_ip_is_private` conditions match destination and source addresses respectively. They include private, loopback, link-local, multicast and unspecified addresses. Evaluating an IP condition does not trigger a DNS lookup. [sing-box routing rules](https://sing-box.sagernet.org/configuration/route/rule/)

Surge imports use the global `proxy-test-url` and `test-timeout` for node probes. Corduit measures a new HTTP connection, while Surge can score a reused connection. With `persistent=true`, a `load-balance` group assigns requests by destination host. For other `load-balance` groups Corduit rotates members in order, while Surge picks a member at random. [Surge testing rules](https://manual.nssurge.com/policy-groups/parameters.html)

With two or more profiles, open **Reorder profiles** in the toolbar. Drag a handle, use the arrow buttons or sort by name, last update or expiry. The order is stored by profile ID, so it survives restarts and retains updates to subscription metadata. A failed save keeps the draft open. Reordering preserves the active profile.

Choose **Profiles → Add Profile → Scan QR code** to import a subscription URL, node share link or supported profile document. Android, iOS, macOS and HarmonyOS NEXT support live camera scanning. All six platforms, including Windows and Linux, decode photos and screenshots on the device. Review and confirm the source before saving a profile or connecting to a subscription server.

Photos are limited to 16 MiB and 24 million pixels, with neither side exceeding 8,192 pixels. An Android worker decodes the image at up to 1,600 pixels on the longer side and uses the camera scanner’s offline library. Only QR text reaches Dart. The worker releases the bitmap and removes the temporary file after scanning.

Copy the complete Clash Meta or VLESS subscription URL from the provider. If the response is a web page, check that the address points to the subscription feed and the token is still valid. Keep subscription URLs and node links private because they may contain credentials.

<details>
<summary>Node formats, OpenVPN, WebDAV and tunnel options</summary>

The address field accepts `ss`, `vmess`, `vless`, `trojan`, `socks`, `socks5`, `anytls`, `hy2`, `hysteria2`, `tuic`, `sudoku`, `naive+https` and `naive+quic` links. ArcadiaPlus creates a `Proxy` selector and a `MATCH,Proxy` rule. If a VLESS node fails validation, the app shows its position and the affected field. You can review the remaining nodes before saving a new profile. A failed refresh keeps the previous profile and its routing rules.

Create a local node profile from **Custom nodes** in the Profiles toolbar or the **Add Profile** menu. Enter protocol settings, paste one share link per line or supply Clash YAML, JSON or an OpenVPN client profile. The profile has its own `Proxy` selector. **Manage nodes** on the profile card opens a draft for adding, editing, moving and removing nodes. Drag a handle or use the node’s move commands. Validation and write failures keep the draft open. The raw editor preserves options that the form cannot represent. Use the source editor for profiles with custom groups or routes.

For WireGuard, enter the server, port, local private key, peer public key and at least one tunnel address. You can supply both IPv4 and IPv6 addresses. The pre-shared key, MTU, three reserved bytes and tunnel DNS servers are optional. Protect your backups because the local profile includes the private key and any pre-shared key.

For OpenVPN, import an `.ovpn` or `.conf` file, paste a client document or enter a subscription URL. Each `remote` becomes a selectable TCP or UDP exit. Embed `<ca>`, `<cert>`, `<key>`, `<tls-auth>` and `<tls-crypt>` as needed. Only one control key is allowed. With a bare `auth-user-pass`, check the displayed servers before entering credentials. ArcadiaPlus saves them in the local profile. Manual updates can prompt again. Automatic updates that need a login keep the previous revision. The importer rejects external files, scripts, plugins, unsupported certificate constraints and compression.

**Import from WebDAV** takes an HTTPS file URL. Enter a username and password or leave the username blank for a bearer token. Credentials apply to the current transfer only. **Back up to WebDAV** uploads the stored source profile, which can contain proxy passwords. Replacing a file requires a strong ETag and confirmation. Review the remote document again if it changes during the operation.

On Android, subscription and rule downloads use system name resolution by default. HTTPS connections verify certificates against the original hostname. With strict DNS enabled, the importer identifies encrypted resolution failures. Startup distinguishes profile validation failures, missing rule sets and edits made while rules are being prepared.

**TLS security** — Import and refresh preserve the boolean setting `skip-cert-verify: true` on supported nodes, including Hysteria 2. Manual imports and refreshes report the affected count. Skipping verification prevents server authentication and exposes connections to interception. New nodes verify certificates by default. The setting applies only to the selected transport. HTTPS subscription downloads still verify server certificates. WebDAV downloads preserve node verification settings. WebDAV uploads reject profiles that request a bypass.

The `1.1.5+4` [synthetic subscription test](test/subscription_roundtrip_test.dart) covers file import, a subscription URL from a QR payload, reload and refresh. Corduit on Windows validated a configuration with 48 VLESS REALITY Vision nodes, 33 Hysteria 2 nodes, three source groups and 514 rules. Refresh preserved the source, all 33 bypass settings and leading zeros in passwords. A later update changed one setting and left the file copy intact.

The [private subscription replay](docs/benchmarks/2027-01-01-import-and-glass.json) used the earlier `1.1.5+3` policy, which forced certificate verification on for 33 nodes. It replayed the subscription response over loopback.

An earlier live HTTPS import on Windows x64 accepted 81 nodes from a private subscription. After retries, 79 reached the probe endpoint. The two remaining failures were a timeout and a TLS error, with their causes still undetermined. The mixed listener returned HTTP 204 through both protocols in Global mode. A Rule mode request returned HTTP 204 and matched a configured rule. The [live test summary](docs/benchmarks/2027-01-01-windows-subscription-and-memory.json) contains aggregate counts. Individual node logs are unavailable for independent review.

VLESS links accept `flow=xtls-rprx-vision`, `flow=xtls-rprx-vision-udp443` and `packetEncoding=xudp`. The native bridge checks transport compatibility offline using synthetic endpoints. Subscriptions use inline PEM for tunnel certificates and keys. SSH requires a pinned `host-key`. [Protocols and listeners](#protocols-and-listeners)

Use the provider's subscription link. HTML login pages cannot be imported. REALITY Vision uses TCP (`raw` or `tcp`), a `pbk` public key and an optional `sid` with an even number of hex digits up to 16. Quote short IDs in Clash YAML to keep leading zeroes. The app preserves the boolean `reality-opts.support-x25519mlkem768` capability flag in the source. Corduit authenticates REALITY with X25519 and does not implement hybrid X25519MLKEM768.

For proxied DoH, use the same declared `#Group` on all primary DoH URLs and set `proxy-server-nameserver` for the node addresses. This mode rejects fallback and local DNSSEC. Failed queries return an error through the selected route. DNS policies accept grouped providers such as `rule-set:ads,trackers` and local empty answers with `rcode://success`. For `IP-ASN` rules, place `GeoLite2-ASN.mmdb` next to the executable or set `CORDUIT_ASN_DB` before launch.

On Windows, HTTPS rule downloads can use another application's active loopback proxy, respecting bypass entries. This leaves Windows settings and the subscription download path unchanged.

Corduit 0.5.3 supports a native single-path Tsubasa v2 IP tunnel. In `proxies`, specify `type: tsubasa`, `server`, `port`, `password` and either `ip` or `ipv6`. Set both for dual stack. Use inner host addresses without prefix lengths. The default `mtu` is 1280 bytes. IPv4 accepts 576–1500 bytes and IPv6 requires at least 1280. In a relay chain, place Tsubasa first and use a distinct unicast IP address in a configured family for the second hop.

For Tsubasa streams, hybrid key exchange, error correction, multipath or Nowhere, use the official client's loopback SOCKS5 listener. With desktop TUN capture, add the external client's remote endpoint to `tun.route-exclude-address` as an IPv4 `/32` or IPv6 `/128` to retain its physical route. The profile supplies the interface, MTU, routes and DNS interception settings. Enable capture in the app. [Corduit transports](https://github.com/blueokanna/Corduit/blob/main/wiki/Transports.md#tsubasa-and-nowhere)

</details>

### Create a copy with WASM

Profile transforms use WebAssembly exclusively. Choose **Create copy with WASM** and select a reviewed local `.wasm` module. It must export `memory`, `alloc` and `transform` and can read the entire profile, including credentials. The default runtime accepts modules up to 4 MiB and limits fuel and linear memory. Review proxy, group, rule and DNS changes before saving the copy. Closing the preview discards the result.

Desktop releases use `arcadia-core` for **Unbounded mode**. Confirm the module review for each run. The worker receives the profile through anonymous pipes and preserves the Clash format. Closing the preview terminates the worker. The module, request and result each have a 16 MiB limit. Removing fuel and linear-memory limits can exhaust system memory. Mobile builds always use the bounded runtime. After a local desktop build, run `python scripts/stage_profile_worker.py <bundle-directory>`.

[WASM ABI](https://github.com/blueokanna/Corduit/blob/main/wiki/Profile-Workflows.md)
<details>
<summary>Sniffing, Age keys, custom rules and Quantumult X</summary>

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

</details>

### Encrypted DNS

New installations and fields missing from older settings use the defaults below. Upgrades preserve explicit choices. Strict mode takes precedence over conflicting settings.

| DNS setting | Default | Behaviour |
| --- | --- | --- |
| Prefer encrypted DNS | On | Upgrades recognised public resolvers to verified encrypted endpoints operated by the same provider. Private and unsupported resolvers retain their configured transport, which may be plaintext |
| Recursive Resolver | On | RecurseX listens on loopback when the service starts. Ordinary lookups try local recursion first and use the configured upstreams on failure |
| Block plaintext DNS (strict) | Off | Enforces encrypted upstreams, disables local recursion and blocks incompatible plaintext resolution paths |

**The default policy can still send plaintext DNS queries.** RecurseX starts at the DNS root and queries servers over UDP or TCP port 53. Enable strict mode when all DNS transport must be encrypted. Profiles that isolate DNS through a proxy group, a physical network or dedicated encrypted routing omit the local resolver from that upstream group. The HarmonyOS VPN extension uses the configured upstreams and does not start RecurseX in the UI process.

<details>
<summary>Strict mode, LAN discovery, upstreams and Fake-IP</summary>

In strict mode the standard Android VPN captures IPv4, IPv6, LAN unicast and ArcadiaPlus traffic. Corduit handles UDP and TCP port 53. Rule and Global modes reject connections bypassing the resolver on ports 53 and 853. Lookups and bootstrap use encrypted endpoints with certificate verification and return a DNS error on failure.

LocalSend and mDNS discovery stay on the physical network. The Android VPN excludes IPv4 and IPv6 multicast and IPv4 limited broadcast even with LAN capture or strict DNS enabled. If discovery works but transfers fail, check unicast rules for the peer, firewall permissions and Wi-Fi client isolation. [Android routes](android/app/src/main/kotlin/com/blueokanna/arcadiaplus/VpnRoutes.kt)

The official LocalSend 1.19.1 app transferred files in both directions on [two API 35 emulators](docs/benchmarks/2026-12-30-android-api35-localsend-0.5.2-hot19.json) without a VPN, with the ordinary VPN and with strict DNS. All six files traveled over IPv4 and matched the originals byte for byte. [Verify files on two Android devices](scripts/verify_android_localsend.py)

Strict mode upgrades known public resolvers to encrypted endpoints from the same operator and removes plaintext subscription bootstrap addresses `114.114.114.114` and `114.114.115.115`. Split DNS groups retain compatible upstreams. If a group has none, matching queries fail locally to keep private names out of public DNS. Replace incompatible primary, fallback or custom bootstrap servers in DNS settings.

With the VPN off, strict mode still encrypts DNS for dashboard lookups, update checks, installer downloads, subscriptions and rule sets. New connections and redirects use the current policy and fail without a system DNS fallback. When the standard VPN is connected, updates and downloads resolve names through the verified ArcadiaPlus VPN network. Use HTTPS subscription URLs to protect the contents as well.

**Scope** is limited to ArcadiaPlus when capture is off. Corduit connects directly to encrypted resolvers, which may see a different source address from the proxy exit. Applications using their own DoH follow HTTPS routing. If Android Private DNS specifies a provider hostname and lookups fail, select **Automatic** in Android settings. [Dual-stack packet counts and failure tests](docs/routing-and-android-validation.md#修复后的全设备计数)

Profiles without DNS settings and the default DNS override configure AliDNS over IPv4 DoH and IPv6 DoT as upstreams. Ordinary queries try local recursion first when available. Quick add offers AliDNS DoQ over both address families (UDP 853), Quad9 threat blocking, Control D Malware, and AdGuard Standard, which also blocks ads and trackers. These presets have no adult-content category filter. If you rely on upstream threat blocking, turn off local recursion and use the same filtering policy for primary and fallback resolvers.

DoH, DoH3, DoT and DoQ can connect to an IP and verify a hostname, as in `https://223.5.5.5/dns-query#dns.alidns.com` or `tls://[2400:3200::1]:853#dns.alidns.com`. An IP certificate identity must match the destination address. In strict mode, configure an explicit encrypted IP bootstrap endpoint for hostname-only split DNS servers. This keeps private resolver names out of automatically selected public resolvers.

ArcadiaPlus defaults to Fake-IP when the profile leaves the mode unspecified. Profiles can declare a mode, and **Override DNS** applies the local choice. Startup checks that the Fake-IP pool is an IPv4 `/16` through `/24` and that the tunnel captures the range. An unusable pool falls back to Redir-Host with the configured upstreams and encryption policy. Corduit accepts both `normal` and `redir-host` for the same real-address mode, displayed as Redir-Host in Settings.

Fake-IP allocates IPv4 leases. With IPv6 enabled, use Redir-Host or a `fake-ip-filter` entry to obtain real AAAA records. Reconnect the VPN after changing the DNS mode or filters to apply the client DNS policy. The current Corduit release returns `SERVFAIL` when its active Fake-IP pool exhausts its leases. If saving or migrating DNS settings fails, the application retains the previously saved encryption policy.

See the [Encrypted DNS directory](https://encrypteddns.pages.dev/) and the endpoint documentation from [AliDNS](https://www.alidns.com/), [Quad9](https://quad9.net/service/service-addresses-and-features/), [Control D](https://docs.controld.com/docs/free-dns), and [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/).

</details>

## Interface preview

The gallery includes 24 previews across six layouts, two languages and two themes. The Flutter test runner on Windows rendered an idle service, zero traffic and synthetic dual-stack reports. The 1440 × 960 desktop layout shows all six cards at once. Phones use a single column. [Full gallery and capture method](docs/images/README.md) · [Glass navigation measurements](#windows-glass-navigation-and-memory)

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

<img src="docs/images/tablet-en-light.png" width="640" alt="Full tablet dashboard at 1024 by 1792">

The tablet preview uses the Android target layout. HarmonyOS NEXT has a dedicated Flutter SDK and native extension. [HarmonyOS NEXT build and validation guide](ohos/README.md)

</details>

## Standalone desktop core

Build `arcadia-core` on Windows, macOS or Linux. It loads local Clash or native Corduit profiles in YAML, JSON, TOML or RustBinary. Validate a profile with `--check`, or run it with `--config` and stop it with `Ctrl+C`. On macOS and Linux, `SIGTERM` also stops the core.

<details>
<summary>Build commands, profile conversion and runtime options</summary>

```sh
cargo build --manifest-path rust/Cargo.toml --locked --release --features standalone --bin arcadia-core
./rust/target/release/arcadia-core --check /path/to/profile.yaml
./rust/target/release/arcadia-core --config /path/to/profile.yaml
```

On Windows, `rust\target\release\arcadia-core.exe` requires the MSVC runtime. TUN uses Corduit’s built-in Wintun backend and requires administrator privileges and a supported signed driver. Relative resource paths resolve against the working directory.

The standalone core runs WASM offline on YAML or JSON profiles. `--transform` uses the app budget and preserves the source format. `--transform-trusted` allows 16 MiB modules, 256 MiB of linear memory and 2.4 billion fuel. `--transform-unbounded` removes instruction and memory budgets. Run only reviewed modules in a process you can terminate. Both trusted modes emit Corduit JSON and report usage to stderr. Profile input and output have a 16 MiB limit. The proxy stays stopped. Output can contain credentials.

```sh
./rust/target/release/arcadia-core --transform-trusted policy.wasm profile.yaml > generated.json
./rust/target/release/arcadia-core --transform-unbounded policy.wasm profile.json > reviewed.json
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

</details>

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

Before preparing a stopped-VPN probe, Android refreshes the DNS snapshot of the active physical network. While ArcadiaPlus VPN is running, the VPN service publishes its underlying network’s DNS. HarmonyOS sends live probes to the active VPN extension using its session ID.

Android uses Courierust 1.1.4 to verify HTTPS probe targets. When a server appends a cross-signed CA and the normal path fails, the verifier checks for a trusted local self-signed root with the same subject, algorithm and public key. Signature, validity, CA usage, path length, name constraints and hostname checks remain in effect.

An ARM64 Release diagnostic build on PLK110 (Android API 37) used two local HTTP proxies to probe Google, Cloudflare and Apple. All 12 HTTPS probes across two runs succeeded, with a CONNECT request and upstream connection recorded for each. Two Microsoft endpoints failed certificate verification. Direct checks on the device also reported hostname mismatches. ArcadiaPlus VPN was stopped. Live validation of the private subscription on the phone remains pending. [Device samples and diagnostic APK checksums](docs/benchmarks/2027-01-01-probes-and-previews.json) · [Earlier HTTP loopback tests](docs/benchmarks/2027-01-01-plk110-release.json)

<details>
<summary>Earlier Android builds, DNS probes and profile latency tests</summary>

An earlier [Android Debug integration build](docs/routing-and-android-validation.md#android-构建) used the adjacent Corduit 0.5.2 checkout and included ARM64, ARMv7 and x86_64. All 19 native libraries across the two 64-bit ABIs passed 16 KiB alignment checks. Removing unused ZIP space reduced that APK to 389,547,869 bytes while preserving the content hashes of all 1,302 entries. Both APKs passed [VPN handover](docs/routing-and-android-validation.md#android-api-35-的-vpn-与切网) and [strict DNS checks](docs/benchmarks/2026-12-30-android-api35-strict-0.5.2-hot19.json) on API 35 x86_64 emulators. The earlier [Debug and locally signed Release tests](docs/benchmarks/2026-12-28-android-api35-corduit-0.5.1.json) used Corduit 0.5.1.

To reproduce a preselected latency test, select a subscription or local profile, stop the VPN and relaunch the app. In **Proxies**, test a group and then touch and hold a probe-capable node. Use `adb shell dumpsys connectivity` to confirm that the probes run with the ArcadiaPlus VPN stopped. Use the loopback fixture and the independent device probe for DNS traffic checks. [Loopback fixture](scripts/android_vpn_fixture.py) · [Device probe](scripts/verify_android_device.py)

An earlier ARM64 Release build on PLK110 (Android API 37) completed single-node and batch tests with Kitty while the VPN was stopped. A Windows native bridge regression verified latency testing with a custom loopback profile and real-address fallback for an invalid Fake-IP pool. [PLK110 results](docs/benchmarks/2026-12-29-plk110-preselected-latency.json) · [Native regression test](test/configured_proxy_engine_test.dart)

An earlier Android 15 x86_64 emulator build imported a local profile through the system file picker. With the VPN stopped, the Proxies page reported **15 ms** for an HTTP 204 response from a local CONNECT fixture reached through ADB reverse forwarding.

On the same emulator, the VPN used a profile that omitted `enhanced-mode` with **Override DNS** off. The independent probe started after a two-second delay. Both rounds of UDP and TCP queries returned `198.18.20.107`. The second round reached the expected upstream using the existing lease before querying DNS again. The IPv4, IPv6 and rejection checks passed, and the test released the VPN. The status card showed RecurseX listening on loopback. The physical network stayed unchanged and the test did not trace recursive queries to root servers. On an earlier APK, a probe without a startup delay received `EPERM` on its first UDP send. [Probe results and APK checksums](docs/benchmarks/2026-12-29-navigation-effects.json) · [Default mode test procedure](docs/routing-and-android-validation.md#android-切网与-fake-ip-租约)

To rerun the native regression on Windows, set `CALIVENE_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` to the Release output directory and run `flutter test test/configured_proxy_engine_test.dart`.

</details>

**Settings → Network Settings → Network capture** shows the engine’s SolidTCP stack. Changing DNS interception reconnects a running VPN.

| Mode | DNS handling | Allowed in strict mode |
| --- | --- | --- |
| Hijack (default) | Capture UDP/TCP 53 and return real addresses or Fake-IP according to the DNS policy | Yes |
| Native | Capture UDP/TCP 53 and resolve real addresses and other supported records | Yes |
| Auto | Capture UDP address queries on port 53. Other records and TCP can reach the original destination | No |
| Disabled | Use the network’s DNS servers | No |

When the UI reattaches, ArcadiaPlus checks the VPN session, configuration fingerprint and routing mode. In Global mode the strict DNS rejection rules still take precedence over the `GLOBAL` outbound.

Tap the Android Quick Settings tile to connect the active profile or disconnect the VPN. Before the initial acknowledgment, a tap opens the app. On systems that support the tile preferences action, long-press the tile to open the main screen. The collapsed VPN notification shows upload and download rates. Expand it for tunnel byte totals and the underlying network’s IPv4 and IPv6 addresses. ColorOS Fluid Cloud presentation depends on the ROM and system settings.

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
| Android | Updates prefer the matching ARM Release APK and can use the universal APK from older manifests. The system installer requires a matching signature and a higher `versionCode` |
| iOS | If the release includes an Ad Hoc IPA, use Apple Configurator on a Mac to install it on a device registered in the profile. Enable Developer Mode if prompted. In-app IPA installation is unavailable |
| HarmonyOS NEXT | Install a signed HAP through the applicable distribution channel or DevEco. The app displays the release and installation guidance |

Package availability depends on each release's build and signing configuration. [Releases](https://github.com/blueokanna/ArcadiaPlus/releases) · [HarmonyOS signing and installation](ohos/README.md)

## Profile updates and routing diagnostics

ArcadiaPlus checks for subscription updates at launch and while running, using each subscription’s saved interval. It checks for rule updates every 15 minutes. After the initial acknowledgment, Android schedules a background rule update every 24 hours, subject to network availability. Changed rules trigger a live reload. The client checks cached file contents against their digests on offline startup, after a download failure and after a `304` response. It reports an error if a required set has no valid copy.

The exit card starts a lookup as it approaches the viewport and cancels outstanding requests when it leaves the prefetch area or the user leaves Home. Checks run directly while stopped. Android strict mode encrypts these DNS lookups. Running checks use the confirmed HTTP listener and pause when capture state is uncertain. Providers see the request’s exit address. Address lookups may use CheckIP, IPQuery, ipify or IP.SB. Different destinations can use different exits. [CheckIP](https://checkip.com/)

The exit card shows IPv4 and IPv6 on separate rows. Scroll long addresses horizontally or copy the entire address. The card includes the location, network classification, ASN, ownership, confidence, source and observation time when available. It distinguishes overall risk from single-source ratings and flags unrated addresses. The Human and Bot percentages describe HTTP requests observed by Cloudflare Radar for the ASN.

The dotted globe takes visual cues from [Roughly Here](https://roughlyhere.com/) and renders [Natural Earth land data](https://www.naturalearthdata.com/about/terms-of-use/) offline. A pulse marks the estimated exit location. Arcs show direction and intensity using measured transfer rates. Their endpoints at the rim have no geographic meaning. Where space allows, drag horizontally to rotate the globe. It holds its position when released.

Active counts use the connection list’s tracker. Cumulative connections, retained UDP mappings and half-open TCP connections are separate. In a Windows loopback test, closing 2,016 SOCKS5 relays in batches took the active count from 2,016 to 1 and then 0. See the [device validation notes](docs/routing-and-android-validation.md).

Android resumes normal routing when the VPN disconnects. Corduit 0.4.8 encloses IPv6 literals in brackets in both the `CONNECT` request target and the `Host` header sent to an HTTP proxy. Windows preserves the selected routing mode during TUN cleanup.

On import, the application checks that routing rules reference declared outbounds and rule sets. The engine validates subscription changes and manual edits with their rule sets before saving. If validation or saving fails, the previous profile, traffic quota and cached rules remain available. If the subscription changes while the editor is open, the application prevents the older draft from overwriting the new version.

### Protocols and listeners

**About → Supported Protocols** lists outbound protocols and variants for the running core. The directory groups names alphabetically and wraps them to the available width. Each initial stays with the first entry in its group.

<details>
<summary>Corduit 0.5.3 protocols, listeners, relay chains and rule formats</summary>

In [layout tests](test/sniffer_age_test.dart) with the bundled fonts and Corduit 0.5.1, the directory height fell from 956 to 522 dp at a viewport width of 412 dp and from 2,797 to 1,770 dp at 320 dp with 2× text scaling. The tests also check that every name appears in order and fits within the directory. [Measurements and previews at four widths](docs/images/README.md#settings--设置)

| Corduit 0.5.3 | Configuration support |
| --- | --- |
| Proxy outbounds | AnyTLS, GOST Relay, Hysteria v1/v2, Mieru, ShadowQUIC, Shadowsocks 2017 and 2022, ShadowsocksR, ShadowTLS v1–v3, Snell v3–v6, SSH, Sudoku, TCP relay, Trojan, TUIC v4/v5, VLESS with Vision and XUDP, VMess |
| HTTP and SOCKS outbounds | HTTP/HTTPS CONNECT, MASQUE CONNECT-IP and CONNECT-UDP, NaiveProxy over HTTP/2 or HTTP/3, SOCKS4/4a/5 |
| VPN and mesh outbounds | AmneziaWG, AnyConnect CSTP, EasyTier, GlobalProtect GPST, IKEv2, OpenVPN, SSTP, Tailscale, Tsubasa v2 (IP), WireGuard |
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

Text and YAML `payload` lists with `behavior: classical` support process names and paths, port ranges, network protocols, hostname types and nested `AND`, `OR` and `NOT` conditions. Specify the outbound in the referring `RULE-SET` rule. The app reads simple lists line by line and uses the full YAML parser for complex documents. Up to three downloads can run concurrently. Decoding and index validation run one at a time, and results retain declaration order.

On Android, a native worker streams simple domain lists of at least 128 KiB. At 32,768 entries it builds an SRS v1 index and returns only the count and SHA-256 digest to Dart. Complex YAML, wildcards and mixed rules go through the full parser from the beginning of the file. Replacement files must pass validation before publication.

For HLS downloads, inspect both playlist and media-segment domains. Fake-IP helps retain domain identity behind shared CDN addresses. It cannot recover names hidden by an application's own DoH or cached real IPs. See the [routing validation notes](docs/routing-and-android-validation.md) for limitations and testing instructions.

</details>

## Layout and rendering

**Settings → Interface font** offers the system font, HarmonyOS Sans, HarmonyOS Sans with Google Sans Flex, and imported fonts. The mixed option uses HarmonyOS Sans for Chinese and Google Sans Flex for its supported scripts and numerals. Import a TTF, OTF or a ZIP containing those fonts. The selected file may be up to 16 MiB and the extracted font data up to 48 MiB. The selection and imported files stay on the device. HarmonyOS Sans is bundled from Huawei’s official font package. [Font source](https://developer.huawei.com/consumer/cn/design/resource-V1/) · [Font license](assets/fonts/LICENSE-HarmonyOSSans.txt)

The bottom bar and sidebar list Home, Proxies, Profiles, Requests and Settings in that order. Tap or drag to switch pages. The bottom bar highlights the active page in warm orange by default. **Requests** shows connection details and DNS queries. Open **Settings → View Logs** for runtime logs.

Home shows the Corduit controls, Quick Actions, Service Status, Traffic Statistics, Exit IP Assessment and Network Speed Test. Open **Dashboard layout** to choose visible cards and set the spacing to 12 dp (Comfortable) or 8 dp (Compact).

Layout tests cover 320 dp at double text scale, phones, tablets and wide windows. Exit IP tests verify that the full IPv6 address is available on the card and through the copy action. [Dashboard tests](test/dashboard_ui_test.dart) · [Dual-stack exit tests](test/checkip_test.dart)

Windows primary navigation keeps only the active page mounted and preserves scroll offsets separately. The runner requests a high-performance GPU from the Flutter engine. Adapter selection depends on Windows and the graphics driver. The proxy browser builds nodes and policy groups on demand and renders flags from bundled assets.

Android explicitly enables hardware acceleration and Impeller. In Release builds, Flutter chooses Vulkan or OpenGL ES according to the operating system, device and driver. The process startup log identifies the selected backend in the `Using the Impeller rendering backend` message. The Android feature list reports device capabilities only.

In **Settings**, choose Automatic, List or Grid independently for **Add Profile layout** and **Node layout**. The compact import panel accepts URLs, files, clipboard contents, QR codes and WebDAV. The sniffer form and **Generate Age key** page adapt to the available width and text size. Menus, selection states and button presses use Material 3 Expressive shapes, colour roles and spring motion with support for reduced motion.

Select a profile to test a group or hold a node to test it individually, even with the VPN off. Probes use the selected group’s URL and timeout. An explicit test URL in the app settings overrides the group URL. Up to four probes run concurrently. Results include failure categories such as timeout, DNS, certificate or HTTP status. Nested groups use their selected route, and relay groups report end-to-end latency. After a group test, tap **Lowest latency** in a manual selector to switch to the fastest responding member. Ties follow profile order.

### Themes, backgrounds and navigation

<details>
<summary>Dynamic colours, wallpapers, navigation finishes and memory policy</summary>

**Settings → Theme Style → Custom colour** accepts hue, saturation and brightness adjustments, a six-digit hexadecimal value with or without `#`, or three RGB values from 0 to 255. The preview, sliders and valid inputs stay in sync. Saving generates light and dark Material 3 Expressive palettes. Cancelling leaves the current theme unchanged. [Colour picker preview](docs/images/README.md#settings--设置)

Dynamic colour can use system colours, the desktop wallpaper or an equal blend of their seeds. Enabling it temporarily locks preset and custom colours and retains the saved seed. Android reads its wallpaper palette from the system. Windows, macOS and GNOME sample the desktop image, with the in-app wallpaper as a fallback. Image sampling uses a thumbnail with a maximum edge of 32 pixels.

**Settings → Wallpaper** offers three backgrounds. Choose **None** for a plain surface, **Material 3 Expressive** for the default petals, or **Custom image** for a local picture. Two gradient shapes rotate in opposite directions. The preview and page share a 32-second morph cycle. Choose a flower, eight-leaf clover, twelve petals or four-leaf clover as the starting shape. Turn off **Morph and rotate** to keep that shape fixed. Switching backgrounds preserves the imported image, framing, zoom, blur and dimming. Removing a wallpaper deletes only the app’s copy.

Image backgrounds use a palette-aware contrast scrim. Menus and modal surfaces remain opaque. Source images are limited to 16 MiB, 16,777,216 pixels and an 8,192-pixel longest edge. The app saves a single-frame PNG with a maximum edge of 1,536 pixels. The window background and framing preview share a decoded frame. The app evicts that size from the image cache when both views have released it.

| Wallpaper blur | Maximum decoded edge | Maximum edge at the lowest cache budget |
| --- | ---: | ---: |
| σ < 8 | 1,536 px | 768 px |
| σ ≥ 8 | 768 px | 512 px |

**Settings → Navigation appearance** includes a draggable live preview. The bottom bar and side rail support five finishes. The default Material 3 Expressive bar floats above the bottom safe area with an adjustable gap. Lists scroll behind the capsule and leave room to reach the last item. All five finishes support custom wallpapers. [Glass and solid finish comparisons](docs/images/README.md#android-15)

| Finish | Backdrop rendering |
| --- | --- |
| Material 3 Expressive (default) | Opaque bar with rounded icons and a pill-shaped indicator in the theme’s tertiary colour, warm by default. Uses no backdrop filter |
| Liquid Glass | The capsule blurs the live backdrop. Separate fragment shaders add edge refraction, colour dispersion and highlights to the capsule and moving indicator. Local Gaussian blur and highlights remain available while the shader loads or if it is unavailable |
| Gaussian blur | Samples within the rounded capsule. The selection applies a second pass at half the configured σ. Setting σ to zero disables blur |
| Aero Glass | Both layers apply Gaussian blur and a saturation matrix, then add gradient reflections |
| Solid | Uses opaque theme colours and disables backdrop filters |

Blur σ ranges from 0 to 32 and defaults to 12. Tint strength defaults to 35% and indicator elasticity to 70%. The gap above the bottom safe area ranges from 0 to 96 dp and defaults to 12 dp. Short windows limit the gap. Scroll padding and floating actions adapt to the measured bar height. Portrait tablets use bottom navigation. Wide desktop windows and landscape tablets use a side rail by default. Enable **Bottom bar on wide screens** to use the capsule. The desktop rail shows the app icon with 12 dp corners. High contrast uses solid navigation and static petals.

The indicator follows the pointer and highlights each destination it passes. Releasing it snaps to the nearest item and performs the same navigation as a tap. Cancelling returns the indicator to the current route. Reduced motion disables spring transitions and stops the petals from morphing and rotating. Secondary pages use the route’s transition timeline. Anchored choice menus close with their page. [Compare a drag, release and tap on Android](docs/images/README.md#drag-and-release--拖动与松手)

On Android and iOS, presses, selection and active scrolling use system haptic feedback. Traffic statistics keep updating while the app is visible without input focus, including under a picture-in-picture window. UI sampling and animation pause when the window is hidden, and traffic sampling resumes as soon as it becomes visible. The native proxy continues processing traffic. Android notification statistics update independently while the screen is on.

Decoded images use up to 6 MiB and 32 entries on mobile or 12 MiB and 64 entries on desktop. Cache limits halve at 135 MiB RSS. At 240,000,000 bytes the app evicts reclaimable images and limits the cache to 1 MiB and eight entries. The navigation capsule keeps the selected finish and the indicator reuses its filtered backdrop. The second limit lifts below 215,000,000 bytes. Large rule builds can trigger early cache reductions.

An OS memory warning temporarily switches navigation to a solid colour and pauses petal and globe animations. Address lookups continue for both IP families while the app skips additional risk and ASN requests. The selected finish and animations return after two visible samples without further warnings. Hiding the window releases the wallpaper layer and cached images and suspends sampling.

Android reuses one Flutter engine for the UI. Logs, connections, DNS queries and rules stop polling when another page covers them. Rust orders connections, filters logs and DNS queries, and searches rules. The UI reads at most 20 rows per request. The rules page replaces cached rows as you scroll, including beyond row 5,000. DNS searches cover the latest 80 records. A worker reads proxy metadata from disk. Leaving the Proxies page releases that metadata and any probe-only engine. DNS policies that need the rule index still use the full profile for probes.

For indexed profiles, Android verifies the entire file in blocks and omits the rule table from previews for the proxy list and eligible offline probes. VPN startup and routing always use the full profile. On PLK110, parsing 100,000 synthetic rules took 258–314 ms in two runs. Reading the indexed preview took 4.6–9.5 ms in two separate runs. The process RSS high-water mark increased by 42.0–43.6 MB and 0.39–0.79 MB respectively. [Method and individual samples](docs/benchmarks/2027-01-01-probes-and-previews.json)

</details>

### Dashboard components and frame budget

Home accounts for the navigation rail, safe areas and text scaling, with a maximum content width of 1,480 dp. Wide layouts pair the engine with traffic, Quick Actions with Service Status, and exit details with the speed test. Narrow windows and large text switch to one column. Hidden cards leave no gaps. The engine button uses a spring transition for its corners. Download and upload use primary and tertiary tones, with direct and proxy session totals below.

<details>
<summary>32 service checks, measurement paths and public servers</summary>

**Service Status** covers 32 endpoints across Essentials, Streaming & Media, Social & Messaging, and Search & Development. Essentials includes Disney+, Google, GitHub, Gemini, Claude, Muse AI, YouTube and ChatGPT. Select a mark to test one endpoint, use the header button to test the group or choose **Test all services** from the group menu. Each tile shows the brand mark and latency to the first HTTPS response headers. Tooltips provide the service name, HTTP status or connection error. A screen reader reads those details from the same button it activates. [Service endpoints](lib/src/services/dashboard_services.dart) · [Brand sources](assets/service_marks/SOURCES.md)

Service checks include DNS, connection and TLS setup. HTTP 4xx and 5xx responses retain their measured latency. Results describe endpoint reachability on the selected path. Up to three checks run at once with a six-second deadline per request. Under memory pressure, active requests finish and the remaining checks run one at a time. Checks continue while Home remains visible behind a system dialog. Leaving Home or hiding the app cancels the checks. Changing routes also clears previous results.

**Network speed test** is the last dashboard card. Choose **Test direct** to test the direct path. With the proxy running, choose **Test proxy** and search for a TCP outbound if several are available. Each path keeps its own result and uses a single HTTPS connection for exit metadata, an 8 MiB download and a 2 MiB upload. The card shows the Cloudflare site city and code separately from the exit IP, ISP and city when available. Both paths can share an exit. [Live engine test](test/core_speed_live_test.dart)

If a proxy is reachable only over IPv6, map its hostname to a single IPv6 address in `dns.proxy-server-hosts`. The mapping applies only to proxy connections. Enabling **Override DNS** discards the profile's mapping. Allow IPv6 resolution to request AAAA records for hostnames. [DNS import tests](test/dns_startup_policy_test.dart)

**Current route** connects directly while the engine is stopped. When running, it uses the active HTTP or mixed listener and follows routing rules. Automatic selection shortlists up to three servers with the fastest valid HTTPS responses. It then samples up to 1 MiB from each in turn, tries the highest measured download rate first and falls back if the transfer fails. Manual selection limits bandwidth tests to the chosen server. Samples, retries and the final test share a limit of 12 MiB down and 4 MiB up. When a public node lacks exit details, the app queries a separate service and identifies the source.

LibreSpeed nodes in Czechia, Japan and the United States support uploads and downloads. Intercon in Russia and the Aliyun and Tsinghua mirrors in mainland China offer download tests. **Settings → Advanced Config** accepts a self-hosted HTTPS LibreSpeed backend. The card retains the download reading when upload is unavailable. Leaving Home, losing focus, an OS memory warning or a route change stops the bandwidth test.

| Component property | Specification |
| --- | --- |
| Colour | Material `ColorScheme` container and foreground roles. The two memory indicators use the primary and tertiary colours |
| Typography | Home title at 29 sp, weight 800. Engine title at 22 sp, weight 700. Section headings at 18 sp, weight 600. Readings use tabular figures |
| Geometry | 28 dp card corners and 12 dp standard or 8 dp compact gaps. Narrow screens use 14 dp horizontal and 12 dp vertical padding, wide screens use 16 dp |
| Hierarchy | Tonal elevation with zero added card shadows. Material buttons own interaction states. Text wraps to the available width and text scale |

</details>

Memory updates immediately on becoming visible and every three seconds thereafter. The left gauge shows live allocations tracked by the Rust allocator in this process. The right estimates the remainder by subtracting that value from process RSS. Both use the **300,000,000-byte** process target. Allocated and resident bytes differ, so missing samples and negative differences appear as `—`. The HarmonyOS VPN extension requires separate process measurements.

The memory target guides cache sizing and visual effects. Service startup has no fixed RSS cutoff. Hiding the window stops sampling and releases cached images. If a memory warning is active before the app loads an imported font, it uses the system font for that launch and preserves the file and preference.

The display refresh rate sets the frame budget for building and rasterizing the UI. During sustained overruns, petals and exit markers update at 10 Hz while keeping their rotation and pulse periods. Entrance and panel animations take at most 160 ms. Navigation uses at most one blur pass capped at σ 8. Liquid Glass keeps highlights and suspends refraction. Stable frame timings restore the usual effects and update rate. Starting or stopping the core pauses the petals. The system’s reduced-motion setting always takes precedence.

Flutter’s platform embedder selects the applicable Vulkan, OpenGL ES or Metal backend. On Android, `VpnService.Builder.establish()` returns a file descriptor for the virtual interface. Corduit reads packets in userspace and forwards them through native sockets. Android’s tethering offload serves traffic between the modem and Wi-Fi or USB. The current VPN interface provides no verifiable NPU offload path. [Impeller](https://docs.flutter.dev/perf/impeller) · [Android VpnService](https://developer.android.com/reference/android/net/VpnService) · [Android tethering offload](https://source.android.com/docs/core/data/tethering-offload)

<details>
<summary>Historical builds and early navigation tests</summary>

### Corduit 0.5.2 integration tests with a sibling checkout

On [Windows x64](docs/routing-and-android-validation.md#windows-x64-的实际代理路径), Flutter passed 768 tests and skipped 14. The default and all-feature DLLs each passed 57 native integration tests. The tests inspected live connections for Shadowsocks, Snell and direct routing and checked the protocol directory at four window widths after switching engine versions.

The unsigned [HarmonyOS ARM64](docs/routing-and-android-validation.md#harmonyos-arm64) Release HAP passed VPN extension, bridge and asset checks. Flutter-OHOS passed 189 focused tests on the Windows host and skipped one. Device authorization and VPN traffic still require testing on hardware.

### Earlier glass navigation build

Static analysis and all 110 Python tests passed on Windows. The full Flutter suite passed 746 tests and skipped five that require external rule snapshots, a Quantumult X corpus or live indexes. A native loopback test covered traffic sampling while visible without focus, while hidden and after the window became visible again. Widget tests covered a 320 dp viewport, 2× text scaling, reduced motion, high contrast, memory pressure, drag cancellation and recovery from failed preference writes.

The [navigation contrast test](test/navigation_appearance_test.dart) used minimum tint, the default theme and three custom seeds. It sampled light themes over black and dark themes over white. The lowest contrast ratio between the label colour and its sampled background across all four finishes was **4.65∶1**. This result applies to the tested palettes, positions and rendering environment.

An Ubuntu 24.04.5 LTS x64 virtual machine built the Linux Release bundle and passed 149 UI and service tests and 15 routing tests. The 13 memory policy tests in the UI suite passed again after a change to test timer cleanup. The standalone worker and window startup under Xvfb passed verification. The window test used software GL without an accessibility bus. Linux hardware acceleration and screen readers remain unverified.

For this earlier build, the HarmonyOS compatibility project passed static analysis and 341 targeted tests. One test requiring a host native library was skipped. The unsigned ARM64 HAP passed document channel, VPN extension, Rust bridge and asset checks. Apple platform checks at that time covered Swift parsing and `Info.plist` validation.

The isolated Android ARM64 and x64 Release APKs passed signature, JNI export and 16 KiB alignment checks. All 41 JVM tests passed. Release Lint reported zero errors and 18 warnings covering resources, platform compatibility, native library loading and API usage.

An earlier isolated ARM64 APK was verified on a PLK110 running Android 17 (API 37). At 1272 × 2772 and 560 dpi, the five bottom navigation buttons had adjacent accessibility bounds with a minimum side of 65.43 dp. A snapshot of Android’s vibration history recorded 27 completed `SEGMENT_FREQUENT_TICK` events, 14 `SEGMENT_TICK` events and one `CONFIRM` event from the test package. These records confirm system execution of haptic requests.

#### Android 15 emulator

Both x86_64 runs used host graphics. The Release APK ran on Impeller OpenGL ES with the emulator’s Vulkan feature disabled. The second run enabled Vulkan in the emulator and requested `ImpellerBackend=vulkan` only in the isolated Profile APK. The application startup log confirmed Impeller Vulkan. The emulator reported an NVIDIA RTX A4000 Laptop GPU. The build modes and emulator settings differ, so the memory samples cannot isolate backend overhead.

| Sample | Release · OpenGL ES | Profile · Vulkan |
| --- | ---: | ---: |
| Changed preview pixels, Liquid Glass σ 0 to 16 | 115,049 | 116,265 |
| Changed bottom bar pixels, same adjustment | 143,420 | 143,531 |
| Changed bar pixels during the first swipe relative to the initial frame | 96,320 | 96,711 |
| Changed pixels in the animated petal preview over two seconds | 20,734 | 22,625 |
| PSS / RSS, one sample before the warning | 112,703 KiB / 223,504 KiB | 202,381 KiB / 306,824 KiB |

Both builds imported a 960 × 540 PNG through the system picker and switched among all four finishes. Increasing the bottom gap moved the lower edge of the Settings button from screen row 2,165 to row 2,046. Both the position and the Aero Glass selection persisted across a cold start. In the 950 × 430 wallpaper preview, two captures of the static clover taken one second apart were identical. After switching to a plain background and reselecting the saved image, the preview matched the first import pixel for pixel.

On both backends the 928 × 174 navigation region matched its initial state after three scroll round trips. Injecting `RUNNING_LOW` switched the bar to a solid surface. After 11 seconds it matched the initial capture pixel for pixel. For samples taken 11 seconds apart after returning from the file picker, the difference fell from 153,829 pixels in the earlier Release build to zero after the fix. The Vulkan Profile pair also matched exactly. [Scrolling, memory warning and picker comparisons](docs/images/README.md#scrolling-and-recovery--滚动与恢复)

A separate [shader test](docs/images/README.md#android-shader-test--android-着色器测试) measured refraction with emulator Vulkan support enabled for both runs. Startup logs showed that Release automatically selected OpenGL ES and Profile used the requested Vulkan backend. The test toggled each filter independently and swapped the background colours. The change in red minus blue reversed sign at **3,866** pixels along the capsule’s lower rim on OpenGL ES and **3,862** on Vulkan. Both runs recorded **553** such pixels on the indicator. With blur disabled, colour boundaries at rows 16, 44 and 72 moved to rows 15, 44 and 73 on both surfaces. The centre stayed fixed and the outer boundaries each moved one pixel outwards.

The Release build also underwent colour input tests. Enabling dynamic colours disabled both preset themes and the custom colour control. With dynamic colours off, dragging the hue slider changed `#19A873` to `#19A8A8`. A channel value of 256 disabled Save. Entering RGB `(25, 168, 115)` restored `#19A873`, which persisted after saving and restarting. Navigating to Home closed the theme mode menu on the Settings page.

The Release build carried a local HTTP CONNECT stream through the mixed proxy port. While video played in picture-in-picture, the dashboard download total rose from 1.6 MB to 3.2 MB. After pressing the system Home button, the VPN stayed active and the notification download total increased from 861 B to 1.1 kB. The dashboard showed 9.3 MB on return. The dashboard measures proxy traffic and the notification measures tunnel traffic. The two counters cover different streams. [Build checksums and verification scope](docs/benchmarks/2026-12-29-navigation-effects.json)

</details>

### Rule and GeoIP caching

An Android worker stages rule files in app-private storage, hashes cached files and streams large, simple domain lists. A background Dart isolate reads other local files. Both paths reuse a read buffer of at most 64 KiB and check the initial file size and running byte count. Complex YAML uses the full parser. Simple domain lists with at least 32,768 entries compile to SRS v1 in bounded blocks. On Windows and HarmonyOS, rollback snapshots are hashed and compressed in a single UTF-8 pass.

The cache lookup uses the SHA-256 digest of each incoming MRS or SRS file. On a cache miss, the bridge passes the staged path to a native worker, which reads at most 32 MiB and validates the format, behavior and count. The rule service caches up to 64 validated counts keyed by digest, format and behavior. Cache publication verifies the destination before replacing a damaged copy.

Windows and Linux open the packaged GeoIP database in place. On Android 7.0 (API 24) and later, a background worker uses a 64 KiB buffer to compare the installed file’s length and CRC32 with the APK entry. A matching file stays in place. If content changes or the local copy is damaged, the worker verifies and syncs a temporary file in the same directory, then calls `rename(2)` to replace the database atomically. A failed rename leaves the original file in place. Standard APKs avoid loading the entire file into Dart. When the base APK lacks the entry, the app falls back to the Flutter asset loader. Corduit validates the database format.

## Performance measurements

### Profile writes

Source files, provider snapshots and WebDAV uploads use UTF-8 blocks of up to 16,384 UTF-16 code units. On Windows x64, each method wrote and flushed a 16 MiB file in six separate Dart AOT processes per input. The table shows median elapsed time and median growth in `ProcessInfo.maxRss` during the write. Each process verified the entire file after sampling. The benchmark excludes parsing and network transfers. [Benchmark](scripts/benchmark_profile_write.dart) · [All 24 samples](docs/benchmarks/2027-01-01-profile-write.json)

| Input | Peak growth, whole file | Peak growth, blocks | Time, whole file | Time, blocks |
| --- | ---: | ---: | ---: | ---: |
| ASCII | 16.86 MB | 0.41 MB | 95.7 ms | 166.3 ms |
| Chinese text and emoji | 37.04 MB | 3.79 MB | 86.9 ms | 117.7 ms |

### Windows x64 Release rule loading and memory pressure

The `1.1.5+4` [benchmark](scripts/verify_memory_budget.dart) loaded 150,001 synthetic domain entries in six separate processes. All 16 concurrent loopback requests matched in each run. Three runs injected a memory warning after the proxy started. The image cache limit dropped to 1 MiB and forwarding continued. Host RAM was unrestricted. Three additional loopback probe runs detected HTTP 503 and returned in 251, 249 and 261 ms for a 250 ms deadline. Each run released the engine after closing the probe and rule views. [Individual readings and build checksums](docs/benchmarks/2027-01-01-dev-release.json)

| Workload | Process peak RSS by run (MB) | Median peak (MB) |
| --- | --- | ---: |
| Load rules and forward requests | 205.60 / 184.34 / 184.76 | 184.76 |
| Load rules, inject a warning and forward requests | 189.07 / 184.71 / 186.40 | 186.40 |

### Android 15 development build validation

The `1.1.5+4` ARM64 and x86_64 splits used Release compilation and an Android Debug test certificate. All ten native libraries in each APK passed 16 KiB alignment checks. Verification covered the VPN JNI interface and 121 Calivene exports. Tests used ADB to install each APK and checked its SHA-256 on the device. [Build checksums and measurements by run](docs/benchmarks/2027-01-01-dev-release.json)

The Windows Flutter suite used the native bridge and an independent sing-box 1.14.11 test peer. All 1,405 tests across 90 files passed with no skips. Rust passed 78 tests, the Courierust certificate checks passed 20 and the Android JVM suite passed 56. Android Release Lint reported 11 warnings and no errors.

#### Installation and profile import

The separate `ArcadiaPlus Dev` package uses application ID `com.blueokanna.arcadiaplus.dev1154`. It installed alongside the standard ARM64 package on the same emulator with a distinct UID. All 339 Flutter assets and ten native libraries matched byte for byte. Only the Dev app imported a profile and ran HTTPS probes over both protocols. After its removal, the original APK checksum was unchanged and the original app had no profile directory. The apps store their data separately. Starting either app’s system VPN can replace the current VPN.

The unmodified ARM64 split reached Home on three cold launches under ARM translation on an x86_64 emulator. The selected state matched each of the five navigation destinations. Process peak RSS before navigation was 211.45, 250.81 and 268.12 MB. A separate fresh install created two local profiles with three SOCKS5 nodes. After moving a node, sorting profiles by name and changing their order manually, a cold restart preserved the IDs, active profile, selector order and proxy list order. Translation results apply only to this emulator.

Both splits decoded standard and inverted QR codes from the system picker and prompted for a single profile when the image contained two codes. The loopback subscription server received zero requests before approval or on cancellation and one request after approval. Both splits removed the staged images. The [synthetic subscription](test/subscription_roundtrip_test.dart) contained 48 VLESS nodes, 33 Hysteria2 nodes, three groups and 514 rules. The saved files matched the response SHA-256 at import (41,430 bytes) and after a cold restart and refresh (41,431 bytes). The update changed one node’s certificate setting, reducing the count of nodes with verification disabled from 33 to 32. This check made no connections to the synthetic nodes.

Three additional fresh installs under ARM64 translation imported Mihomo YAML with an HTTP node provider and name prefix, sing-box JSONC with an explicit default member, and a Surge profile with `proxy-test-url`. All three saved files retained the Chinese comments and CRLF line endings and matched their response SHA-256. Both proxies in each format completed an HTTPS probe to `www.gstatic.com`. Separate [Windows loopback tests](test/profile_compatibility_test.dart) verified selection isolation between profiles with identically named groups, the initial route, manual switching and explicit domain rules.

#### HTTPS latency and certificate verification

Separate installs imported a URL profile with two independent HTTP proxies. With the VPN stopped, each group on the Proxies page tested its own HTTPS target. Each reading corresponded to one CONNECT request and one upstream connection. The test listeners relayed TLS unchanged. Times include emulator and ADB forwarding overhead.

| Target | ARM64 translation, two proxies (ms) | Native x86_64, two proxies (ms) |
| --- | ---: | ---: |
| `www.gstatic.com` | 546 / 554 | 113 / 126 |
| `cp.cloudflare.com` | 621 / 904 | 727 / 554 |

Each split also imported a synthetic subscription with VLESS REALITY Vision and Hysteria2. The host ran sing-box 1.14.11 with ephemeral credentials. Each protocol forwarded HTTPS through a separate listener. All eight probes produced one upstream connection on the expected listener. Timings on the Proxies page include emulator and host forwarding overhead.

| Target | ARM64 translation, Vision / Hysteria2 (ms) | Native x86_64, Vision / Hysteria2 (ms) |
| --- | ---: | ---: |
| `www.gstatic.com` | 563 / 587 | 201 / 282 |
| `cp.cloudflare.com` | 1,058 / 954 | 707 / 702 |

A separate control used two nodes pointing to the same Hysteria2 server with a self-signed certificate. With verification enabled, all four probes reported an invalid certificate and opened no upstream connection. With `skip-cert-verify: true`, all four succeeded. The second target reversed the order of the nodes in the group.

A local HTTPS target then presented the same self-signed certificate as the Hysteria2 peer, with a matching DNS name. Both splits tested it through Vision and Hysteria2. All four probes reached the target and started a TLS handshake. The Proxies page reported an invalid certificate every time, and the target received zero HTTP requests. The proxy exception did not extend to the HTTPS target. These checks used controlled peers without a private subscription.

#### Batch latency tests with 81 nodes

The synthetic profile contained 48 VLESS REALITY Vision and 33 Hysteria2 nodes, three manual groups and 514 rules. One fresh install per split saved all 41,908 bytes of its response unchanged. Each identity had its own local HTTP 204 listener. Both runs produced 81 requests, one per identity. After scrolling through all 81 results, the suggested node matched the minimum latency. Batch time runs from the tap command to the last response, excluding scrolling. Peak RSS includes startup, import and scrolling. Timings describe local batch processing only.

| Environment | Batch (ms) | Median per node (ms) | Range per node (ms) | Peak RSS before import / at end (MB) |
| --- | ---: | ---: | ---: | ---: |
| Native x86_64 | 1,146 | 28 | 6–114 | 222.61 / 242.88 |
| ARM64 translation | 2,717 | 78 | 22–394 | 323.28 / 352.98 |

On a separate emulator with about 1,216 MiB of memory, each split completed four cycles in one process. Each cycle opened Proxies, tested all 81 identities and returned to Profiles. Every identity reached its listener once per cycle. The previous recommendation was absent on re-entry. The table shows process-wide socket descriptor counts and RSS 3.2 seconds after returning to Profiles. ADB requested a memory trim after leaving Proxies in cycles two and four. Delivery was unconfirmed. Descriptor counts returned to baseline on both splits. RSS after leaving Proxies rose in each ARM64 translation cycle.

| Environment | Sockets before / after test / after leaving | RSS after leaving by cycle (MB) | Process peak RSS (MB) |
| --- | ---: | ---: | ---: |
| Native x86_64 | 10 / 76 / 10 | 169.94 / 161.14 / 158.83 / 164.04 | 191.85 |
| ARM64 translation | 11 / 77 / 11 | 158.02 / 188.90 / 203.38 / 222.09 | 260.75 |

Two fresh installs then ran eight consecutive batches without leaving Proxies. Each split received 648 responses. After every batch the socket count was 76 on native x86_64 and 77 under ARM64 translation. Leaving Proxies brought the counts back to 10 and 11. Both processes survived seven seconds in the background and resumed, with peak RSS of 199.47 and 274.87 MB respectively. These runs and the four-cycle runs in the table all reached their peaks before import.

#### VPN and process memory

Each split completed four runs on a dual-core x86_64 emulator with about 1,216 MiB of guest memory. Each run covered cold launch, import, VPN connection, traffic in picture-in-picture and in the background, foreground recovery and shutdown. Launch time is the Activity `TotalTime` from `am start -W`. Peak RSS comes from `VmHWM`. PSS was sampled separately after connection. Each pair follows run order and uses decimal MB.

| Split and import | Cold launch (ms) | Process peak RSS (MB) | Connected PSS (MB) |
| --- | ---: | ---: | ---: |
| x86_64, URL | 3,596 / 2,030 | 189.08 / 190.75 | 55.64 / 65.91 |
| x86_64, rule file | 2,693 / 3,145 | 192.02 / 195.04 | 88.54 / 91.83 |
| ARM64 translation, URL | 10,680 / 7,640 | 214.59 / 220.02 | 77.98 / 59.11 |
| ARM64 translation, rule file | 5,558 / 3,232 | 273.97 / 319.68 | 119.36 / 191.11 |

All four file imports compiled the 4,838,932-byte source with 150,001 entries into the same 15,196-byte SRS v1 file. All 16 concurrent requests matched the last domain in each run. Each split completed eight service checks during its first URL run. Six returned HTTP responses and the remaining two reported timeouts or connection failures. One ARM64 attempt lost ADB connectivity during picture-in-picture. The table uses the complete rerun through shutdown.

All eight runs reached their peak before import. The second ARM64 file run exceeded 300 MB at the first-use notice. With saved profiles, separate memory warning and background recovery tests peaked at 203.36 MB on x86_64 and 397.75 MB under ARM64 translation. Both kept the same process and VPN through resume. Separate mapping runs peaked at 206.13 and 347.00 MB respectively. The translated process exceeded the budget in several runs. The short background tests do not measure long-term eviction on vendor devices.

Three further offline cold launches per split stopped at the first-use notice. Each recorded 125 process status samples and two mapping snapshots. Peak RSS ranged from 282.03 to 307.20 MB under ARM64 translation and from 183.15 to 189.57 MB on native x86_64. In the first snapshot after Activity launch returned, `memfd` entries without Dalvik, JIT or `ndk_translation` labels accounted for 91.28–100.23 MB of RSS under translation and zero on x86_64. Neither split had mapped the Rust bridge at that point. Mapping RSS can count the same physical page more than once and cannot establish how much memory the app can reclaim.

#### Android domain rule parsing

The [isolated benchmark](scripts/verify_memory_budget.dart) alternated between Android native parsing and Dart parsing for four runs per parser in each series. A second x86_64 series used the same two APKs in the opposite order. Both paths used the same Rust library for that architecture and 150,001 synthetic entries. The Dart control raised the file size threshold for native parsing and kept native file staging and digest checks. Each run used a fresh install and an offline cold start. Process logs confirmed which parser ran. All 16 parallel loopback requests matched per run. Preparation time excludes fixture generation. Peak RSS covers startup through shutdown. The table reports medians.

| Environment | Parser | Preparation (ms) | Process peak RSS (MB) | Runs over 300 MB |
| --- | --- | ---: | ---: | ---: |
| Native x86_64, Dart first | Android | 1,110 | 209.80 | 0 / 4 |
| Native x86_64, Dart first | Dart | 884 | 206.65 | 0 / 4 |
| Native x86_64, Android first | Android | 1,085 | 223.13 | 0 / 4 |
| Native x86_64, Android first | Dart | 1,017 | 204.89 | 0 / 4 |
| ARM64 translation | Android | 452 | 409.34 | 3 / 4 |
| ARM64 translation | Dart | 1,088 | 423.68 | 3 / 4 |

The Android parser was faster under ARM64 translation and slower in both native x86_64 series. An ADB package check timed out after the seventh measurement on the first attempt at the second x86_64 series. The table uses the complete eight-run repeat. All six over-budget ARM64 runs exceeded 300 MB before rule preparation, so the difference in peak RSS cannot be attributed to the parser.

Separate checks of the [collector](scripts/benchmark_android_rules.py) used an emulator with about 1,972 MiB of memory. The final two cold launches per split peaked at 244.04 and 241.49 MB on native x86_64 and 456.82 and 464.90 MB under ARM64 translation. Four earlier ARM64 launches peaked at 423.67, 464.53, 418.68 and 466.48 MB. All six ARM64 launches exceeded 300 MB at the first-use notice. The [per-run report](docs/benchmarks/2027-01-01-dev-release.json) includes the digest of each collector version. Current RSS and peak RSS are sampled separately. The budget uses `ProcessInfo.maxRss`.

### PLK110 Release memory

ADB installed the `1.1.5+4` ARM64 parallel build on a PLK110 and verified the APK checksum on the device. The first Activity cold start took 210 ms. All five navigation destinations and a loopback subscription import passed. The Proxies page measured Google and Cloudflare over HTTPS through an HTTP CONNECT relay at 153 and 581 ms. Process peak RSS was 261.17 MB at Home after the cold launch and 317.85 MB after both probes.

A separate rule benchmark used the same Rust bridge as the parallel build. Process logs confirmed the native Android parser in all three runs. Preparing 150,001 domain rules took 75.800, 84.658 and 82.204 ms, with all 16 concurrent requests matching each time. Process peak RSS was 310.71, 302.58 and 312.17 MB. All three exceeded the 300 MB target. The parallel build stayed installed, and the benchmark app was removed. [Physical device results](docs/benchmarks/2027-01-01-plk110-dev1154.json)

On January 1, 2027, three cold starts on a PLK110 running Android API 37 used an isolated ARM64 Release package with Impeller Vulkan. This baseline predates the floating Material bar and native domain index. Each run loaded 150,001 synthetic domain entries and matched all 16 concurrent loopback requests. The device’s existing VPN stayed connected. The test used the ArcadiaPlus loopback listener with its VPN off. [Raw samples and APK checksum](docs/benchmarks/2027-01-01-plk110-release.json)

| Metric | Median | Range |
| --- | ---: | ---: |
| Dashboard RSS before provider preparation | 296.1 MB | 295.9–298.7 MB |
| Dashboard PSS at that stage | 136.6 MB | 134.2–136.8 MB |
| RSS while the listener was running | 330.0 MB | 322.5–335.5 MB |
| PSS while the listener was running | 169.9 MB | 162.3–174.5 MB |
| PSS immediately after stopping the listener | 170.0 MB | 162.4–174.5 MB |
| Peak RSS reported by `ProcessInfo.maxRss` | 329.4 MB | 322.1–334.8 MB |

All three earlier runs exceeded the 300 MB peak RSS target before provider preparation began. The measured range includes the reported 332 MB reading. One MB is 1,000,000 bytes. RSS counts shared resident pages, and PSS apportions them across processes. The Rust allocator reported about 2.6 MB of live allocations during the running sample. The instantaneous and peak counters were sampled separately.

A [separate device diagnostic](docs/benchmarks/2027-01-01-probes-and-previews.json) covered Home, navigation, profile previews and HTTPS probes. Dashboard RSS measured 278.63 and 262.58 MB, with file-backed pages accounting for 62.95% and 64.82% respectively. Final peaks were 307.68 and 296.11 MB. The native library predates the socket timeout classification fix. The VPN remained off and these runs omitted the 150,001-entry rule workload.

### Mobile navigation and large rule sets

The updated build passed two [navigation checks](docs/routing-and-android-validation.md#五项导航) on a private display on the PLK110. Each run visited all five pages in order and returned to Home. Page titles and accessibility selection states matched each step.

Before the navigation update, an isolated ARM64 Release build on a PLK110 recorded process peaks of 269.70 and 261.47 MB during two dashboard launch and scroll runs on a private display. The device's existing VPN continued to handle traffic.

An Android 15 emulator with about 1,216 MiB of guest RAM completed two runs each with a standard profile and a profile containing 150,001 rules. Process peaks ranged from 187.04 to 192.65 MB across cold launch, VPN forwarding, picture-in-picture playback, background transfer and shutdown. All eight service checks returned results after a [memory warning](docs/images/android-15-service-checks-trim.png). A separate cold launch with the saved profile peaked at 213.92 MB and retained the same process and VPN network on resume. The OS did not kill the app during these tests.

On Windows x64, Corduit loaded eight Loyalsoldier snapshots with 368,312 entries. Counts matched each source file, and loopback proxies confirmed one match and one fallback per snapshot. Two separate runs prepared one million synthetic domain rules in 3.287 and 2.765 seconds. After a hot reload, the first, middle and last entries and three negative cases took the expected routes. Timing and compression depend on the data. [Test conditions and results](docs/routing-and-android-validation.md#2026-12-31-移动导航与大规则集复测) · [Recorded measurements](docs/benchmarks/2026-12-31-navigation-and-rules.json)

<details>
<summary>Initial 1.1.5+3 development builds · App memory, frame times and network tests</summary>

Local builds measured on 2026-12-31 use peak working set on Windows and the highest recorded `VmHWM` across stages on Android. One MB is 1,000,000 bytes. **Some processes exceeded the 300 MB target.**

| Android environment | Workload | `7b19ae4` (MB) | `b6ffe66` (MB) |
| --- | --- | ---: | ---: |
| PLK110 · ARM64 Release · Vulkan | Isolated package, private display, dashboard launch and scroll | 277.00 / 264.19 | 275.18 / 268.43 |
| Android 15 emulator · x86_64 Release | URL import, VPN, picture-in-picture, background forwarding and shutdown | 244.06 / 246.76 | 243.99 / 244.52 |
| Same emulator · x86_64 Release | Local file import, 150,001 rules and 16 concurrent loopback echoes with the same VPN sequence | 227.93 / 254.41 | 230.06 / 251.38 |
| Same emulator · x86_64 Debug | URL import with the same VPN sequence | 658.62 / 661.07 | 657.42 / 656.54 |
| Same emulator · x86_64 Debug | Local file import, 150,001 rules and 16 concurrent loopback echoes with the same VPN sequence | 507.65 / 621.60 | 444.43 / 642.18 |

Each pair shows two runs. `b6ffe66` includes the [animation fix](docs/routing-and-android-validation.md#android-测速节点与动态背景). At the first-use notice, Debug had already peaked at 484.22–498.74 MB before the fix and 444.43–497.94 MB after it. The emulator used locally signed x86_64 APKs.

Long-pressing the Quick Settings tile opened ArcadiaPlus in light and dark mode on Android 11 and 15 emulators. Android 15 initially marked the tile unavailable. In a separate test with VPN consent, tapping the tile started the VPN from a cold process. Four trips to Home and back kept the same process and tunnel. Another tap disconnected the VPN. The initial and repeat runs peaked at 242.86 and 243.65 MB respectively. [Tile and memory trim tests](docs/routing-and-android-validation.md#快捷设置磁贴)

An Android 15 upgrade from `1.1.5+2` used universal Release APKs signed with the same local test certificate. The app UID, active profile ID and profile file digest stayed unchanged. Both versions forwarded loopback traffic and stopped the VPN successfully. [Upgrade and ABI checks](docs/routing-and-android-validation.md#android-覆盖升级与架构对照)

In the first batch, translated ARM64 Release on the Android 15 emulator peaked at 407.63 MB on Home. The native x86_64 libraries in the universal APK peaked at 224.00 MB. Translated ARMv7 Debug crashed with `SIGSEGV` on Android 11. Under full ARMv7 system emulation on Android 7.0, Release peaked at 87.98 MB on Home and Debug reached 339.02 MB before Home could be verified. On separate Android 7.0 ARMv7 boots, both `b6ffe66` builds reached Home. Startup peaks were 89.04 MB for Release and 357.38 MB for Debug. These startup checks ran with the VPN off.

The PLK110 test package shared the ARM64 Release APK’s Rust library and used a different Dart AOT and test host. It had separate storage and was removed afterward. The device retained its installed applications and active VPN. The test left VPN control with the existing client and used no personal subscription.

In a separate Release run on the emulator, the Aliyun current-route test displayed an exit IP, ISP and location before and after connecting. Cloudflare Hong Kong measured 55.8 Mbps down and 12.4 Mbps up over the direct path, and 177.4 Mbps down and 24.0 Mbps up through the selected loopback HTTP CONNECT proxy. These single samples verify routing and display behavior. Comparing network performance requires repeated measurements.

Windows x64 used isolated Release diagnostics with a shared runner and Flutter engine. Each version loaded its own Dart AOT and Rust DLL. The initial comparison used `7b19ae4` for `1.1.5+3`. Each workload alternated between versions for six runs per version. The table shows medians of process peaks and per-run raster P95 values.

| Workload | 1.1.5+2 peak (MB) | 1.1.5+3 peak (MB) | Raster P95 (ms), previous → current |
| --- | ---: | ---: | ---: |
| 150,001 rules, all 16 requests matched | 179.24 | 178.77 | — |
| Animated petals, 10 page transitions | 190.29 | 194.19 | 6.94 → 6.99 |
| Image wallpaper, 10 page transitions | 195.95 | 191.96 | 7.50 → 8.42 |

We also ran three alternating pairs per workload with `7b19ae4` and `b6ffe66`. Median peaks for `b6ffe66` were 179.38 MB for rules, 195.72 MB for petals and 196.21 MB for wallpaper.

In the initial comparison, median peak memory with an image wallpaper fell by about 4 MB. Frames exceeding the 60 Hz budget during build or rasterization increased from 45/1,634 to 61/1,548. The host ran other tasks during testing. The wallpaper and preview shared a decoded frame, and all three test sizes left zero cached bytes after release.

Windows probed 32 public services. Direct connections received 15 HTTP responses. A local Corduit listener with `MATCH,DIRECT` received 12. Counts include error responses. Aliyun downloads completed on both paths. Intercon in Russia completed only on the direct path. Prague completed on neither. A separate Calivene integration test returned download, upload, exit IP, ISP and city for both direct and selected proxy paths.

After the animation fix, the full Flutter integration run passed 1,286 tests across 84 files with no skips. The [Android 15 import test](docs/routing-and-android-validation.md#android-订阅导入与错误恢复) verified signed query parameters and error messages for five HTTP errors and an HTML login page. Six consecutive failures left the profile list empty. A valid link then imported successfully and the VPN forwarded loopback traffic.

The pinned corpus contained 100,052 rules in 17 Quantumult X filter lists. Three live indexes and three rule files passed validation through an IPv4 proxy scoped to the test process. A separate public IPv6 DNS over TLS test timed out.

[Per-run data, build hashes and scope](docs/benchmarks/2026-12-31-corduit-0.5.3-application.json) · [Windows test harness](scripts/verify_memory_budget.dart)

</details>

### 1.1.5+3 development build · Standalone cores on Windows x64

On 2026-12-31 five standalone cores ran the same SOCKS5 loopback workload on a Windows 11 host. ArcadiaPlus binaries came from the local Windows archive and the published `1.1.5+2` package. The table gives medians across five rounds. New connections matched rule 1 or 10,001. Reused connections matched the last rule with 256-byte payloads for latency and 64 KiB for throughput. Memory is peak process working set in the reuse test.

| Core | First rule P95 (ms) | Last rule P95 (ms) | Reused P95 (μs) | Throughput (MiB/s) | Peak (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| ArcadiaPlus 1.1.5+3 · Corduit 0.5.3 | 2.013 | 1.956 | 120.3 | 360.82 | 15.42 |
| ArcadiaPlus 1.1.5+2 · Corduit 0.5.2 | 22.833 | 25.712 | 115.9 | 335.44 | 14.64 |
| Concord 0.1.1 | 1.741 | 1.809 | 118.9 | 298.91 | 18.37 |
| mihomo 1.19.36 | 1.729 | 3.775 | 121.3 | 294.35 | 30.69 |
| sing-box 1.14.11 | 1.726 | 4.208 | 126.8 | 306.67 | 130.20 |

Both development builds lowered new-connection latency relative to `1.1.5+2`. In the table above, reuse latency rose by 4.4 μs, throughput rose by 7.6% and peak working set increased by 0.78 MiB. Reuse throughput fell by 1.8% in the earlier build. The host ran other tasks during testing, and the throughput change varied in direction. Results apply only to this loopback workload. Full VPN clients and public networks require separate measurements.

[Packaged core samples and hashes](docs/benchmarks/2026-12-31-corduit-0.5.3-packaged-windows.json) · [Earlier build](docs/benchmarks/2026-12-31-corduit-0.5.3-windows.json) · [Benchmark driver](scripts/benchmark_standalone_windows.py)

<details>
<summary>Published 1.1.5+2 and historical measurements</summary>

### 1.1.5+2 · Corduit 0.5.2

**Some process peaks exceeded 300 MB.** On Android emulators, native x86_64 Release from the published universal APK peaked at 248.40 MB across 14 measurements. Every measured native x86_64 Debug and translated ARM64 process exceeded the budget.

**Two Windows metrics regressed from 1.1.5+1.** In the five-core loopback comparison, first-rule P95 for new connections rose from 0.96 to 24.78 ms. Separate navigation tests with default settings and animated petals showed raster P95 rising from 2.837 to 7.201 ms. Both comparisons use medians across runs. Host load varied during the UI tests.

[`v1.1.5+2`](https://github.com/blueokanna/ArcadiaPlus/releases/tag/v1.1.5%2B2) points to `f92dc9c`. The [release workflow](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52782094648) and [tag dependency audit](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52782094602) passed. All 14 downloads matched the GitHub digests and all 12 entries in `SHA256SUMS` matched the files. The update manifest lists eight targets, including the three Android Release APKs. [Samples, digests and scope](docs/benchmarks/2026-12-30-corduit-0.5.2-release.json)

All six APKs passed v2 signature and 16 KiB ZIP alignment checks. The three Release APKs retained the previous signing certificate with SHA-256 fingerprint `3983a19e4b3c963b03cb5708774e0b08b3503f5a0fc92037f13d8789c3ef3e51`. Debug builds used a separate certificate. Each ARMv7 and ARM64 split matched the Flutter assets and native libraries for its ABI in the corresponding universal APK.

| Android 1.1.5+2 downloads | Release | Debug |
| --- | ---: | ---: |
| ARMv7 (32-bit) | [99.93 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-armeabi-v7a-release.apk) | [180.01 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-armeabi-v7a-debug.apk) |
| ARM64 (64-bit) | [108.78 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-arm64-v8a-release.apk) | [224.16 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-arm64-v8a-debug.apk) |
| Universal (includes x86_64) | [204.84 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-release.apk) | [391.25 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-debug.apk) |

The table shows APK download sizes. The previous universal APKs were 202.51 MB for Release and 385.50 MB for Debug.

The standalone workers from the Windows and Linux archives passed profile validation, WASM limits, cancellation, SOCKS5 routing and shutdown tests. All 353 Linux bundle files matched across the DEB and archive. The unsigned HarmonyOS HAP and Android APKs used version code `101050002`. Physical HarmonyOS VPN behavior remains unverified. The Apple platforms passed [CI builds](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52773191163). This release has no Apple packages.

#### Process memory in the published universal APKs

The same Android 15 x86_64 emulator ran the two GitHub Release APKs in separate batches. Each workload used two cold starts per version with fresh storage. Every run checked picture-in-picture traffic, background VPN operation, foreground recovery and shutdown. The rule workload also verified 16 concurrent echoes. Peaks come from `VmHWM`, with 1 MB equal to 1,000,000 bytes. The sample is small and grouped by version.

| Workload | 1.1.5+1 median peak | 1.1.5+2 median peak | Both 1.1.5+2 peaks |
| --- | ---: | ---: | ---: |
| Standard VPN | 242.69 MB | 243.20 MB | 242.57 and 243.84 MB |
| VPN with 150,001 rules | 238.40 MB | 237.26 MB | 226.12 and 248.40 MB |

In a separate upgrade test the previous APK offered the update. After dismissing the prompt, the test installed the verified universal APK in place with ADB. The version code increased from `101050001` to `101050002`. The UID and private test file survived, and Home displayed all three speed controls.

#### The 300 MB budget for published APKs

On x86 and x86_64 emulators, 12 of 31 measured processes running the published `1.1.5+2` APKs exceeded 300 MB. Each process contributes its highest reading. The groups cover different combinations of startup, upgrades, VPN and speed tests. Failed starts without readings, full ARM system emulation, the isolated phone test and local builds are recorded separately.

| Execution | Highest process peak | Over budget / measured |
| --- | ---: | ---: |
| Native x86_64 Release | 248.40 MB | 0 / 14 |
| Native x86_64 Debug | 589.73 MB | 3 / 3 |
| Translated ARMv7 Release | 280.56 MB | 0 / 5 |
| Translated ARM64 Release | 417.38 MB | 6 / 6 |
| Translated ARM64 Debug | 1,122.61 MB | 3 / 3 |

Measurements include shared resident pages and any in-process translation overhead. ARMv7 Debug crashed under translation on Android 11 before a Home peak could be measured.

#### Cold starts on both published versions

The same Android 15 x86_64 image ran both versions in separate batches. Each APK ran twice after fresh installs, with the order reversed in round two. The table gives median cumulative `VmHWM` at the first-use notice and on Home in the same process. The previous universal APK used an explicit ABI. The new version used the universal APK for native x86_64 and the ARM64 split for translation.

| Execution | First-use notice, +1 → +2 | Home, +1 → +2 |
| --- | ---: | ---: |
| Native x86_64 Release | 204.70 → 205.91 MB | 222.01 → 223.69 MB |
| Native x86_64 Debug | 499.72 → 504.22 MB | 537.57 → 548.47 MB |
| Translated ARM64 Release | 352.48 → 353.43 MB | 400.04 → 403.62 MB |
| Translated ARM64 Debug | 773.43 → 792.80 MB | 955.58 → 1,060.70 MB |

Native Debug peaked at 589.73 MB on the new version. In both rounds, both Debug packages and translated ARM64 Release already exceeded 300 MB at the notice, before the core logged successful initialization. The difference between cumulative peaks cannot isolate the cost of the core.

All four translated ARM64 Debug launches across both versions exceeded the Android Activity Manager wait time. The test subsequently verified the notice, Home and core initialization in all four.

#### Full ARM system emulation

The emulator used host OpenGL at 360 × 720 and 160 dpi. Each run verified the installed APK against the published split digest, confirmed the dashboard and core initialization, and recorded process `VmHWM` at that point. Each row covers one offline cold start without VPN traffic. These readings do not estimate memory use on physical ARM devices.

| System | Split | Process peak |
| --- | --- | ---: |
| Android 7.0 | ARMv7 Release | 87.68 MB |
| Android 7.0 | ARMv7 Debug | 355.00 MB |

The emulator requested two CPUs. Android reported one online CPU.

On the first Android 7.0 ARMv7 attempt installation succeeded but APK readback failed. In a later attempt the Android watchdog killed the system process while the window service was blocked. With GPU emulation disabled, the published ARMv7 Release APK installed and matched its digest. Flutter could not select an EGL configuration and aborted with `SIGABRT` while creating the rendering surface.

Android System UI stopped responding and the window service blocked while installing ARMv7 Debug after Release. On a fresh emulator instance with Debug alone, `am start -W` timed out. Home subsequently appeared, and the same app process logged the Dart VM service and successful core initialization on the first attempt. The peak exceeded the budget by 55,004,416 bytes.

**Across all emulators**, including these two ARMv7 cold starts, 13 of 33 measured processes running the published APKs exceeded the budget. The workloads and group sizes differ. These counts cannot predict how often devices in use will exceed the budget.

The Android 7.1 ARM64 emulator no longer logged a framebuffer allocation error with the smaller display, but Android still failed to boot. The test stopped at the ninth `zygote` start, before APK installation.

#### ARM translation and upgrades on x86 systems

On Android 11 x86_64 the published ARMv7 Release split opened Home with a peak of 269.62 MB. Translation raised `SIGSEGV` in ARMv7 Debug and `SIGILL` in both ARM64 builds. The previous universal APKs reproduced all three failures with the same ABIs selected. On a separate 32-bit x86 image, the translated ARMv7 Release split reached 280.56 MB at startup and Debug again raised `SIGSEGV`.

The signed upgrade tests installed the previous universal APK with ARMv7 on Android 11 and ARM64 on Android 15. Upgrading to the matching split opened Home and initialized the core in both cases. In separate tests, installing the same-version universal Release APK over each ARM split switched both systems to native x86_64. Peaks fell from 263.65 to 211.63 MB on Android 11 and from 415.94 to 234.49 MB on Android 15. All four installations retained the app UID and private test file.

#### Isolated test on a physical ARM64 phone

An Android 17 phone ran a separately signed test app with its own package ID. All ten native libraries matched the published ARM64 Release APK byte for byte, including Dart AOT, Flutter and Rust. Of 341 Flutter assets, 332 matched exactly. The differences involved license text, source notes and the native asset manifest. Android denied Activity launch on the private display, so a `Presentation` hosted the `FlutterView` at 1272 × 2772 and 560 dpi.

All four runs used Impeller Vulkan, initialized the core and exposed all three speed controls after scrolling. The first two runs peaked at 271.79 and 261.32 MB. After matching capitalized English headings and sampling midway through each scroll, both repeats detected all six dashboard sections and peaked at 286.40 and 262.48 MB. Process peaks included the instrumentation runner and excluded the separate display service. This test did not cover production Activity startup, in-place upgrades or VPN forwarding on the phone.

#### Public speed tests in the published universal APK

An Android 15 emulator used an AliDNS IPv4 test profile without changing system DNS. With the VPN running, both paths displayed the exit IP, operator and region reported by the test server. Only the selected `ViaRule` proxy sent Cloudflare requests through the local CONNECT listener. The two runs reached different sites. Rates describe the individual paths at the time of each test.

| Cloudflare site | Direct down / up | Direct HTTPS latency | Selected proxy down / up | Proxy HTTPS latency | Process peak for the run |
| --- | ---: | ---: | ---: | ---: | ---: |
| Hong Kong | 43.7 / 11.0 Mbps | 32 ms | 138.7 / 27.6 Mbps | 96 ms | 228.87 MB |
| London | 23.9 / 6.03 Mbps | 270 ms | 24.8 / 1.92 Mbps | 653 ms | 230.15 MB |

Current-route downloads from the Aliyun mirror reached 190.1 and 191.1 kbps with the VPN stopped and running. The repeat reached 259.3 and 240.9 kbps respectively. The first run captured the separate IP lookup label only with the VPN stopped. After scrolling farther, the repeat captured the IP, operator and region in both states. The lookup and mirror may match different routing rules. All four bilibili probes returned HTTP 200.

#### Published Windows packages and other standalone cores

We ran `arcadia-core.exe` from both GitHub portable archives alongside three other standalone cores, rotating their launch order across five rounds. Each process loaded the same 10,001 IP-CIDR rules. A blocking loopback client warmed up 20 times per position, then timed 200 new SOCKS5 connections with a 256-byte echo each. Established connections matched the last rule. After warmup each carried 400 echoes of 256 bytes and 512 of 64 KiB. The table reports medians across rounds. Rates count one verified payload per round trip. These tests exclude Flutter, VPN capture and public networks.

| Standalone core | Fresh P95, first / last | Established 256-byte P95 | Established 64 KiB echo rate | Established peak working set |
| --- | ---: | ---: | ---: | ---: |
| ArcadiaPlus 1.1.5+1 | 0.96 / 0.99 ms | 73.3 μs | 509.63 MiB/s | 14.22 MiB |
| ArcadiaPlus 1.1.5+2 | 24.78 / 25.18 ms | 77.2 μs | 522.52 MiB/s | 14.65 MiB |
| Concord 0.1.1+3 | 1.49 / 1.39 ms | 82.3 μs | 423.52 MiB/s | 18.40 MiB |
| mihomo 1.19.36 | 1.40 / 2.10 ms | 86.7 μs | 408.51 MiB/s | 30.93 MiB |
| sing-box 1.14.11 | 1.26 / 2.06 ms | 90.8 μs | 416.49 MiB/s | 130.02 MiB |

**Tail latency rose substantially for new Windows connections.** In four separate alternating rounds with only the two published ArcadiaPlus workers, first / last rule P95 rose from 1.04 / 1.08 to 16.05 / 16.20 ms. Two rounds with the published DLLs showed a rise in median first-rule P95 from 1.15 to 25.09 ms with blocking sockets and from 16.66 to 31.33 ms with Python timeout sockets.

In the two-worker comparison, established small-echo P95 rose from 92.45 to 105.50 μs. The 64 KiB rate fell from 443.59 to 387.48 MiB/s. The two comparisons moved in opposite directions on throughput, so the measurements do not establish a consistent gain.

<details>
<summary>Post-release fixes, layout regressions and local diagnostics</summary>

#### Post-release source checks

The changes in [PR #5](https://github.com/blueokanna/ArcadiaPlus/pull/5) came after `v1.1.5+2`. The Android updater prefers the universal package on systems that list x86_64 first. Narrow screens reserve space for the address and copy button. Large text can wrap IPv4 addresses between octets. Current-route measurements fill in missing operator and location details only for the same IP. If the lookup fails, the speed remains visible with a separate notice about the missing exit information.

All ten [integration jobs](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52791152742) passed for `fb1e48f`, with test signatures on all eight APKs. A later local merge of `9f132ef` and `dd3e7a8` passed 833 Flutter and 69 Rust tests, with 15 and five skipped respectively. HarmonyOS passed 179 focused tests and the unsigned ARM64 HAP passed version, asset and native library checks.

`c9ecee4` fixed missing operator details when two providers use different spellings of the same IPv6 address. It preserves the first spelling and keeps different addresses and address families separate. The merge with `ed6ba5e` passed 839 Flutter tests, 352 dashboard cases and 49 checks with the published Windows native libraries. The respective skip counts were 16, zero and one. All [ten CI jobs](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52807465869) checked out merge commit `1af28a2` and passed, with test signatures on eight APKs.

The HarmonyOS suite for the same merge passed 223 tests and skipped two. The unsigned HAP passed version, asset and native checks. An Ubuntu 24.04 VM ran the same Rust sources with 69 passes and five ignored tests.

Rust DNS filtering, rule windows, search, configuration fingerprint formatting and HarmonyOS paging use only `core` and `alloc`. The isolated `no_std` module passed four tests and compiled for `thumbv7em-none-eabi` and `aarch64-unknown-none`. Files, platform bridges and network runtimes still use `std`.

Dependency lockfiles match the release. An offline RustSec snapshot with 1,712 advisories yielded no matches or warnings for 213 dependencies. The release OSV check found no matching advisories for 130 hosted Pub packages.

We rendered all 24 Chinese and English dashboard previews again using offline fixtures. The phone, tablet and desktop PNGs in both themes were byte-identical to the images in the release tag.

We locally built eight test-signed APKs for each merge tree, `accc656d` and `6163664e`, covering Debug and Release for ARMv7, ARM64, x86_64 and universal. Each run passed 41 JVM tests. Release Lint reported 18 warnings and no errors in each. Native libraries and Flutter assets in each split matched its universal APK. The two trees shared identical native sources, so the second build reused the verified Rust JNI libraries.

On the Android 15 emulator, the local x86_64 Release from `6163664e` measured 32.5 / 7.69 Mbps down / up directly and 104.1 / 30.2 Mbps via `ViaRule` at Cloudflare Hong Kong. The Aliyun mirror returned 181.1 kbps with the VPN stopped and 184.2 kbps with it running. All four tests displayed the exit IP, operator and location. In a separate run the local proxy returned HTTP 502 for both exit lookups. The UI retained the 266.3 kbps download result and showed an exit lookup warning.

Across two rounds the median process peaks were 243.27 MB for standard VPN and 231.94 MB with 150,001 rules. The highest peak across these speed and VPN tests was 252.16 MB. Both rule runs matched the last rule and completed 16 concurrent echoes. Separate checks verified that the button recovered after a cancelled press, the memory reading refreshed and the exit IP appeared inline.

#### Android Debug memory comparison

Four Debug builds used the same local Android host and Flutter 3.50.4 on an Android 15 x86_64 emulator. The first three ran the Dart code from `6163664e`. Each build ran twice after fresh installs, reversing the order in round two. The table shows median process `VmHWM`.

| Configuration | Dart kernel file | First-use notice | Home or single widget |
| --- | ---: | ---: | ---: |
| Default packaging | 127.81 MB | 516.64 MB | 560.93 MB |
| Uncompressed kernel and isolate snapshot | 127.81 MB | 505.90 MB | 586.28 MB |
| Omit embedded source text | 65.87 MB | 367.60 MB | 414.16 MB |
| Single text widget | 53.27 MB | — | 329.26 MB |

All eight measurements exceeded 300 MB, with a maximum of 593.22 MB. The single-widget run retained the Android host and plugins, skipped Home and did not call Corduit from Dart. Omitting embedded sources affects debugging. The published APKs retain their original settings. The emulator restarted partway through round one. A separate launch wait timed out before any memory sample.

#### Windows service probes and current-route speed tests

The Windows diagnostic build probed 32 services directly and through a local `MATCH,DIRECT` listener. The paths returned 15 and 13 HTTP responses respectively, including 12 and 10 with 2xx status. The listener forwarded traffic directly. A response alone does not establish full service availability.

| Windows current-route tests | Direct down / up, Mbps | Local listener down / up, Mbps |
| --- | ---: | ---: |
| Aliyun | 0.18 / — | 0.18 / — |
| Tsinghua mirror | 99.44 / — | 103.26 / — |
| Intercon, Russia | 2.72 / — | 16.66 / — |
| Tokyo | 43.17 / 0.87 | 41.98 / 0.86 |
| New York | 18.51 / — | — / — |
| Prague, two attempts | — / — | — / — |
| Automatic, Tokyo | 48.61 / 13.67 | 88.93 / 8.46 |

A dash means no reading. The first three endpoints are download-only and returned the exit IP, operator and location on both paths. Neither Prague attempt returned a rate. The manual Tokyo test reported only the exit IP through the listener. Automatic selection reached Tokyo with all three fields on both paths.

#### Windows UI comparison of the two release tags

Flutter 3.50.4 compiled the Release diagnostic entry point from each tag. Each used its own published Rust DLL and worker, with a shared isolated runner and renderer at 1184 × 761 and 60 Hz. Each start used fresh preferences. A local proxy rejected update checks for the test processes. Four pairs alternated order per workload, with ten transitions per navigation run. Values are medians across runs.

| Workload | Process peak, +1 → +2 | Process CPU time, +1 → +2 | Frame build P95, +1 → +2 | Raster P95, +1 → +2 |
| --- | ---: | ---: | ---: | ---: |
| 150,001 rules | 164.71 → 172.25 MB | 3.305 → 3.031 s | — | — |
| Animated petals | 170.12 → 187.97 MB | 5.883 → 8.539 s | 2.678 → 9.327 ms | 2.837 → 7.201 ms |
| Image wallpaper | 180.72 → 192.79 MB | 5.016 → 5.984 s | 3.277 → 2.320 ms | 5.925 → 6.210 ms |

Both versions used the same frame selection and timing calculations. Only the newer diagnostic checked at runtime that the petals advanced and that the wallpaper path matched the test image.

Median host CPU use during the petal runs was 78.3% and 91.8% respectively. Concurrent work may have affected the results. We repeated the affected groups after one navigation interruption and two timeouts. The JSON includes these interruptions and a comparison using previously saved preferences.

At 60 Hz, frames exceeding the 16.67 ms budget in either build or raster rose from 10 of 1,482 to 52 of 1,385 with animated petals. With an image wallpaper the count fell from 27 of 1,091 to 10 of 1,122.

Changing only the navigation effect on the newer build with petals gave median raster P95 of 21.580 ms for liquid glass and 4.447 ms for solid navigation. Median host CPU use exceeded 93% in both groups. Liquid glass varied widely at 6.23, 6.56, 42.69 and 36.60 ms across four runs.

Two more batches rotated four settings across four rounds each. Host CPU readings were 75.0% and 89.9% before batch A. After readings of 31.1% and 29.5%, batch B repeated all 16 starts in reverse order. Paired values show A / B. Each batch reports medians for memory, time and CPU use, and totals for frame counts.

| Navigation with animated petals | Process peak, MB | Raster P95, ms | Host CPU | A over budget / total | B over budget / total |
| --- | ---: | ---: | ---: | ---: | ---: |
| Previous default | 175.04 / 169.59 | 2.940 / 2.234 | 89.7% / 34.5% | 26 / 1,487 | 13 / 1,493 |

Median frame build P95 in A / B was 3.087 / 1.778 ms for the previous default and 2.938 / 1.927 ms for the new liquid glass setting.
| New liquid glass | 188.28 / 188.47 | 6.545 / 5.214 | 83.6% / 39.1% | 10 / 1,506 | 17 / 1,441 |

Median frame build P95 in A / B was 3.087 / 1.778 ms for the previous default and 2.938 / 1.927 ms for the new liquid glass setting.
| New Gaussian blur | 185.99 / 184.76 | 6.123 / 4.318 | 85.2% / 27.2% | 26 / 1,459 | 1 / 1,510 |

Median frame build P95 in A / B was 3.087 / 1.778 ms for the previous default and 2.938 / 1.927 ms for the new liquid glass setting.
| New solid | 175.55 / 175.76 | 4.147 / 3.170 | 79.4% / 29.9% | 30 / 1,446 | 8 / 1,475 |

Median frame build P95 in A / B was 3.087 / 1.778 ms for the previous default and 2.938 / 1.927 ms for the new liquid glass setting.

In both batches, median raster P95 with the new liquid glass default exceeded the previous default. The share of frames over budget moved in opposite directions. Solid navigation reached 21.43 ms in the third round of A. Host CPU use reached 96.9% in the last round of B. Both batches retain every sample.

#### Release candidate

Candidate `f92dc9c` passed [all ten CI jobs](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52773191163) and the [Rust dependency audit](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52773191388). This commit kept the application code from the landscape fix in `71dab6b` and corrected the HarmonyOS build number. Both `module.json` and `pack.info` in the downloaded CI HAP contained version code `101050002`.

On Windows, 791 Flutter tests passed and 14 were skipped. A separate dashboard run covered 220 combinations of 11 locales, ten window sizes and two themes. All six cards entered the initial viewport at 1440 × 960. The last 3 dp of the speed card in Russian were visible after scrolling. Regression tests cover column changes at 963 / 964 and 1099 / 1100 dp, and at 1537 / 1538 dp with 1.5× text scaling.

The extended regression suite passed all 352 combinations of 16 sizes, 11 locales and two themes. Run `flutter test --dart-define=DASHBOARD_ALL_LOCALES=true test/dashboard_ui_test.dart --plain-name "expressive shell"` to check scrolling, columns, landscape insets and navigation to Profiles.

Windows x64 cold launches alternated between the December 29 dashboard baseline and `9e8e55e`. Both used the same Flutter renderer and [diagnostic entry point](scripts/verify_memory_budget.dart), with Corduit 0.5.1 and 0.5.2 respectively. The table reports the lifetime peak working set of each process.

| Windows Release workload | Pairs | Median peak, baseline → new | Highest new peak |
| --- | ---: | ---: | ---: |
| 150,001 rules | 4 | 174.82 → 190.46 MB | 193.91 MB |
| 1,000,001 rules | 3 | 202.13 → 208.88 MB | 209.76 MB |
| Petal navigation | 3 | 197.67 → 189.51 MB | 190.79 MB |
| Wallpaper navigation | 3 | 195.33 → 197.73 MB | 199.43 MB |

All 16 concurrent echoes matched in each rule run. Across ten transitions per navigation run, median raster P95 fell from 7.156 to 6.134 ms with petals and rose from 7.079 to 7.137 ms with wallpaper. Other builds shared the host. The small sample describes these workloads only.

Of 32 HTTPS services, 17 returned HTTP responses directly and 13 through the local listener. Prague completed both transfers. Aliyun and Russia’s Intercon completed downloads. All three returned an exit address, operator and region over both paths. The local listener used a `DIRECT` rule.

A separate Cloudflare test used the native bridge from the Windows portable archive. An initial run timed out with system DNS. With an IPv4 AliDNS DoH test configuration, Hong Kong measured 72.07 / 149.21 Mbps down / up directly and 47.71 / 5.32 Mbps through an IPv6 CONNECT proxy. This DNS choice applies only to the test. Public rates depend on time and route.

#### Android process memory

The Android 15 x86_64 emulator ran two cold launches each of the December 29 dashboard baseline and `9e8e55e` per workload. Each run cleared app data, started the VPN, checked picture-in-picture traffic and background tunneling, returned to the foreground and stopped the VPN. The rule workload also checked that 16 concurrent echoes matched the last entry. Peak memory comes from process `VmHWM`, with 1,024 bytes per KiB.

| Android Release workload | Baseline median peak | New median peak | Both new peaks |
| --- | ---: | ---: | ---: |
| Standard VPN | 243.75 MB | 221.46 MB | 227.58 and 215.33 MB |
| VPN with 150,001 rules | 239.52 MB | 249.67 MB | 246.99 and 252.35 MB |

The emulator used two virtual CPUs and Impeller OpenGL ES. It raised the requested 1,792 MiB of RAM to 2,560 MiB. An ADB cleanup failure interrupted the standard VPN series. The first completed baseline sample was retained and the remaining three runs were completed after restarting the emulator. All native x86_64 peaks in this table were below 300 MB. Physical devices, other renderers and larger inputs still need separate measurements.

The Home speed controls were also tested at 160 dpi. Both Cloudflare paths failed on the first attempt. A second run used an active VPN and AliDNS IPv4 resolution for the test profile and the local CONNECT peer. Download / upload reached 22.0 / 8.91 Mbps directly through Hong Kong and 25.6 / 1.93 Mbps through London with `ViaRule`. Both paths displayed the exit IP, operator and region reported by the test server. The current route measured 181.9 and 183.7 kbps from the Aliyun mirror before and after VPN startup, with exit details from separate lookups.

Two more paired runs used the local APK with the landscape fix. The median peak for the standard VPN was 244.61 MB on the baseline and 245.91 MB with the fix. With rules loaded, the medians were 238.81 and 250.76 MB. Both paths reached Hong Kong on the repeat speed test. Download / upload measured 48.3 / 9.15 Mbps directly and 253.3 / 34.7 Mbps through the selected proxy. Only the latter contacted the local CONNECT listener. Public transfer rates describe that run alone.

An Android 11 x86_64 emulator ran ARM code through `libndk_translation`. All four local ARM splits passed installation, ABI and digest checks. ARMv7 Release opened Home. ARMv7 Debug raised `SIGSEGV`, and both ARM64 builds raised `SIGILL`. The previous universal APKs from GitHub reproduced all three failures with the same ABIs selected. Translation results alone cannot establish compatibility with physical ARM devices.

**ARM translation pushed whole-process memory above the 300 MB budget.** Both local ARM64 splits opened Home and initialized the core on an Android 15 x86_64 emulator. Release showed a peak of 381.6 MB on its first run. Another cold launch recorded a `VmHWM` of 433.18 MB for Release and a separate Debug run reached 863.82 MB. The previous official release reached 395.09 MB with ARM64 selected. Using native x86_64 libraries on the same image, the previous and local Release builds reached 222.04 and 225.67 MB. The translated ARMv7 Release runs on Android 11 reached 277.11 and 258.85 MB respectively. Each measurement used a separate launch and includes any translation overhead.

In separate tests we installed the local universal APK over each ARM split with the same version and signing key. The peak fell from 397.63 to 212.62 MB on Android 15 and from 266.73 to 216.76 MB on Android 11. Both systems selected x86_64 automatically and preserved the UID and a private test file. These emulator measurements cannot predict memory use on physical ARM devices.

#### Windows standalone cores

The [fresh connection benchmark](scripts/benchmark_standalone_windows.py) used 10,001 IP-CIDR rules and blocking I/O, with 20 warmups and 200 timed echoes per run. The table reports the median P95 of four runs in the second batch. The established connection test matched the last rule and timed 400 echoes of 256 bytes and 512 echoes of 64 KiB per connection. It reports medians over five runs. The rate counts one payload per round trip and includes local client and server costs. The test excludes VPN capture, application UI and public networks.

| Core | Fresh P95, first / last | Established P95 | Established echo rate | Established test peak working set |
| --- | ---: | ---: | ---: | ---: |
| Arcadia · Corduit 0.5.2 | 25.486 / 24.452 ms | 0.157 ms | 240.75 MiB/s | 14.59 MiB |
| Concord 0.1.1+3 | 1.471 / 1.542 ms | 0.155 ms | 243.93 MiB/s | 18.29 MiB |
| mihomo 1.19.36 | 1.508 / 2.293 ms | 0.187 ms | 148.67 MiB/s | 30.54 MiB |
| sing-box 1.14.11 | 1.287 / 2.518 ms | 0.186 ms | 119.21 MiB/s | 128.81 MiB |

In a paired comparison against the December 29 baseline, fresh connection P95 on the first rule rose from 1.421 ms to 16.341 ms. Most of the delay occurred before the SOCKS5 CONNECT reply. In an isolated `socket2` experiment, querying `peer_addr()` immediately after connecting took over 10 ms in 130 of 400 trials. This identifies a possible contributor to the delay.

The [native bridge benchmark](scripts/benchmark_proxy_latency.py) loaded both DLLs for two runs per rule position. First-rule median P95 rose from 2.05 to 24.71 ms with blocking sockets and fell from 25.85 to 25.56 ms with Python timeout sockets. The client I/O mode affects the comparison.

A repeat with the same binaries measured first-rule fresh P95 at 2.58 ms on the previous build and 23.63 ms on the new one. Established 256-byte echo P95 was 0.143 and 0.135 ms respectively. The 64 KiB echo rates were 267.02 and 253.34 MiB/s.

Four more paired runs compared the GitHub `v1.1.5+1` portable archive with the local landscape build. Fresh connection P95 for the first / last rule rose from 1.381 / 1.422 to 16.105 / 15.817 ms. Established small echo P95 fell from 91.9 to 89.6 μs, and 64 KiB echo throughput rose from 442.75 to 519.81 MiB/s. To reproduce these measurements, place the executables in the repository root on Windows.

To repeat the published comparisons, use the worker and DLL from each Windows portable archive. Name the `1.1.5+1` files `previous.exe` and `previous.dll` and keep the original names from `1.1.5+2`. The first two commands run four rounds each. The next two run five rounds each.

```powershell
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe --baseline ./previous.exe --blocking-io --samples fresh-pair.json
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe --baseline ./previous.exe --established --samples established-pair.json
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe ./concord.exe ./mihomo.exe --baseline ./previous.exe --sing-box ./sing-box.exe --blocking-io --samples fresh-five.json
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe ./concord.exe ./mihomo.exe --baseline ./previous.exe --sing-box ./sing-box.exe --established --samples established-five.json
python scripts/benchmark_proxy_latency.py ./rust_lib_arcadiaplus.dll ./mihomo.exe --baseline-dll ./previous.dll --blocking-io --samples bridge.json
```

</details>

<details>
<summary>Historical dashboard Release results</summary>

### December 29, 2026 service and Release memory baseline

The Windows x64 Release comparison reused the Flutter renderer, Corduit bridge and diagnostic runner from the previous build, with alternating launch order. Each rule run completed 16 concurrent echoes and each rendering run exercised 10 page transitions. Peak memory is the process lifetime working-set high-water mark. One MB is 1,000,000 bytes. [Samples and build digests](docs/benchmarks/2026-12-29-dashboard-v4.json)

| Windows workload | Pairs | Highest peak, previous → current | Median peak, previous → current |
| --- | ---: | ---: | ---: |
| 150,001 rules | 4 | 189.01 → 182.60 MB | 174.88 → 180.02 MB |
| 1,000,001 rules | 3 | 205.86 → 202.06 MB | 199.00 → 191.40 MB |
| Petal navigation | 3 | 185.06 → 187.99 MB | 184.18 → 186.74 MB |
| Wallpaper navigation | 3 | 190.34 → 192.21 MB | 187.68 → 192.08 MB |

Median raster P95 moved from 6.208 to 4.761 ms with petals and from 5.168 to 5.324 ms with wallpaper. Median process CPU time for 150,001 rules moved from 3.023 to 3.141 seconds. Other platform builds and tests shared the host during sampling.

The Windows service check attempted 32 requests per path and received 17 HTTP responses directly and 16 through the Corduit listener. The complete run peaked at 195.18 MB, and an interrupted run peaked at 215.30 MB. Prague completed download and upload over both paths, and Aliyun and Intercon completed downloads. All three returned an exit address, operator and region on both paths, with a maximum peak of 179.00 MB. The listener used a `DIRECT` outbound. [HTTP results and transfer measurements](docs/benchmarks/2026-12-29-dashboard-v4.json)

The Android emulator exposed the bilibili name, latency and tap action in one control. The endpoint returned HTTP 200 in 256 ms directly and 238 ms through the VPN profile’s HTTP CONNECT upstream. Aliyun downloads reached 407.4 kbps and 629.5 kbps on those respective paths. The process peaked at 238.29 MB. The direct capture exposed the separate IP lookup source. The VPN capture recorded its path and the corresponding lookup requests. [Android accessibility and upstream evidence](docs/benchmarks/2026-12-29-dashboard-v4.json)

The Android VPN comparison used a dedicated API 35 x86_64 emulator with Impeller OpenGL ES, two vCPUs and 1,792 MiB of RAM. Each run verified traffic during picture-in-picture, background connectivity, foreground recovery and VPN teardown. Each rule run also completed 16 concurrent echoes. [Per-run `VmHWM` and APK digests](docs/benchmarks/2026-12-29-dashboard-v4.json)

| Android workload | Pairs | Highest `VmHWM`, previous → current | Median, previous → current |
| --- | ---: | ---: | ---: |
| Standard VPN | 1 | 251.06 → 249.79 MB | — |
| VPN and 150,001 rules | 2 | 258.24 → 254.88 MB | 243.45 → 252.73 MB |

The highest measured process peak for the new Release builds was **254.88 MB**, leaving **45.12 MB** under the 300 MB budget across the Windows and Android emulator workloads above.

Windows static analysis passed. Flutter passed 758 tests with five skips, and Python passed all 110 tests. The catalogue menu passed checks in all 11 locales at 320 dp with double text scale and high contrast. Ubuntu x64 passed 100 UI and service tests, 15 routing tests and the Xvfb window check. HarmonyOS passed 100 UI and service tests and 17 network and VPN lifecycle tests. RustSec and OSV Pub returned zero matching advisories for the locked dependencies. [Verification and build digests](docs/benchmarks/2026-12-29-dashboard-v4.json)

### Initial dashboard diagnostics record

On Windows x64, the current and previous builds alternated cold launches with the same Flutter renderer, Corduit bridge and diagnostic runner. Peak memory is the lifetime working-set high-water mark for one process. One MB is 1,000,000 bytes. Each rule run completed 16 concurrent echoes and each rendering run exercised 10 navigation transitions.

| Windows Release workload | Previous maximum peak | Current maximum peak |
| --- | ---: | ---: |
| 150,001 rules, 4 pairs | 182.68 MB | 176.89 MB |
| 1,000,001 rules, 3 pairs | 203.78 MB | 205.39 MB |
| Petal navigation, 3 pairs | 181.44 MB | 185.65 MB |
| Wallpaper navigation, 3 pairs | 188.48 MB | 192.65 MB |

Median raster P95 moved from 4.678 to 4.520 ms for petals and from 5.789 to 5.360 ms for wallpaper. Median process CPU time moved from 6.156 to 6.625 seconds and from 4.594 to 4.859 seconds, respectively. [Per-run samples and build digests](docs/benchmarks/2026-12-29-dashboard-v3.json)

The Windows Release completed two-way HTTPS transfers to Prague, Tokyo and New York, both directly and through the Corduit listener. Aliyun and Intercon completed downloads on both paths. The highest process peak during speed testing was **181.69 MB**. The listener used a `DIRECT` outbound rule. Rates are single-stream samples for the public servers during the test window. [Server results and rule hit counts](docs/benchmarks/2026-12-29-dashboard-v3.json)

The isolated Android Release completed Aliyun downloads with the VPN stopped and running. The accessibility tree exposed the rates and IP lookup source. The active VPN used the HTTP CONNECT upstream selected by the test profile. The process peaked at **249.21 MB** during the speed test. [UI results and upstream requests](docs/benchmarks/2026-12-29-dashboard-v3.json)

Android API 35 x86_64 used the same isolated emulator with Impeller OpenGL ES, 2 vCPUs and 1,792 MiB of RAM. The paired workloads verified picture-in-picture, background traffic and VPN teardown. Each rule run also completed 16 concurrent echoes. The second rule pair reversed build order after a cold boot of the same emulator configuration. The record preserves the final package and initial candidate samples separately. [Per-run samples and APK digests](docs/benchmarks/2026-12-29-dashboard-v3.json)

| Android Release workload | Previous max `VmHWM` | Current max `VmHWM` | Median, previous → current |
| --- | ---: | ---: | ---: |
| Standard VPN, one pair | 252.45 MB | 244.71 MB | — |
| VPN and 150,001 rules, two pairs | 251.86 MB | 255.61 MB | 240.35 → 242.48 MB |

Windows static analysis passed. Flutter passed 756 tests with five skips, and Python passed 110. The Ubuntu x64 Release passed 98 UI and service tests, 15 routing tests and the Xvfb window check. The HarmonyOS compatibility project passed 98 Flutter tests and 17 network and VPN lifecycle tests. Package checks passed for the isolated Android APKs and the unsigned HarmonyOS ARM64 build. RustSec and OSV Pub returned zero matching advisories. [Verification record and build digests](docs/benchmarks/2026-12-29-dashboard-v3.json)

### Previous dashboard Release validation

Peak RSS covers the lifetime of one process. Windows records peak working set, and Android records `VmHWM`. One MB is 1,000,000 bytes, with a 300 MB budget. RSS includes shared mappings. PSS, system GPU allocations and other processes have separate accounting.

The Windows x64 comparison used the same launcher, Flutter engine, Corduit bridge and NVIDIA RTX A4000 Laptop GPU. Launch pairs alternated build order. The two rule workloads used four and three pairs respectively, with GeoIP loaded and all 16 concurrent loopback requests matching on each run. Each visual workload used three pairs of ten page transitions at 144 Hz.

| Windows workload | Median peak RSS, previous → current | Highest peak, previous → current | Median raster P95, previous → current |
| --- | ---: | ---: | ---: |
| 150,001 rules | 188.20 → 185.15 MB | 189.03 → 186.55 MB | — |
| 1,000,001 rules | 203.45 → 198.35 MB | 205.11 → 199.62 MB | — |
| Animated petals | 184.45 → 182.25 MB | 184.49 → 184.04 MB | 4.362 → 3.982 ms |
| Wallpaper | 189.03 → 189.95 MB | 189.07 → 190.21 MB | 4.275 → 4.276 ms |

Median process CPU time in the wallpaper workload rose from 3.375 to 5.125 seconds, with substantial variation across the three pairs. [Per-run samples and build digests](docs/benchmarks/2026-12-29-dashboard-v2.json)

The Android comparison used a dedicated API 35 x86_64 emulator with two vCPUs and 1,792 MiB of guest RAM. Each run cleared the isolated package’s data, imported a synthetic profile and started the standard VPN. The combined workload loaded 150,001 local rules and verified 16 concurrent echoes for the final domain entry in the source file. Checks covered dashboard counters under picture-in-picture, VPN traffic and notification counters in the background, sampling on return and VPN release on stop.

| Android Release workload | Median peak RSS, previous → current | Highest peak, previous → current |
| --- | ---: | ---: |
| Standard VPN | 247.09 → 242.36 MB | 248.16 → 243.13 MB |
| Standard VPN and 150,001 rules | 242.47 → 258.99 MB | 256.82 → 265.62 MB |

Both builds used Impeller OpenGL ES. Each workload used two cold-start pairs with alternating build order. The second standard VPN pair ran after an emulator restart with the same configuration. Every combined run completed all echoes. That dashboard revision reached its highest peak during VPN startup, leaving 34.38 MB of headroom against the 300 MB budget. [Per-run samples and APK digests](docs/benchmarks/2026-12-29-dashboard-v2.json)

A separate Release run verified the inline address, RSS updates and the primary button’s press and cancellation behavior. Pressing changed 2,557 pixels of the outline mask in its 359 × 143 pixel region. Cancelling restored the initial mask. [UI checks](docs/benchmarks/2026-12-29-dashboard-v2.json)

An earlier measurement of the previous build recorded peaks of 204.46 MB with one million rules on Windows, 245.27 MB with standard VPN on Android and 275.12 MB with the offline Android rule workload. A single Android Profile run forced Vulkan and reached 285.39 MB. [Previous build samples and digests](docs/benchmarks/2026-12-29-dashboard.json)

The Windows Flutter suite passed 750 tests and skipped five. All 110 Python tests passed. The Ubuntu x64 Release passed 92 UI and service tests, 15 routing tests and the standalone core checks. Xvfb software rendering logged two startup frame timeouts and then rendered content in the 1200 × 800 window. The HarmonyOS compatibility project passed 92 Flutter tests and 17 network and VPN lifecycle tests. The unsigned ARM64 package passed static inspection. Apple checks covered Swift syntax, plists and entitlements. RustSec and OSV Pub returned zero matching advisories. [Build, test and audit record](docs/benchmarks/2026-12-29-dashboard-v2.json)

</details>

### Standalone core comparison

The December 29, 2026 Windows x64 comparison ran Arcadia `arcadia-core`, Concord, mihomo and sing-box. The measured Arcadia binary matched the SHA-256 digest of that day’s Windows bundle executable. Each process loaded 10,001 IP-CIDR rules and handled 20 warm-up and 200 measured SOCKS5 connections through its mixed listener, with a 256-byte loopback echo. There were four runs per I/O mode and rule position. Latencies are medians of the individual run P95 values. The working-set range spans the median peaks across the four cases. [Per-run samples and binary digests](docs/benchmarks/2026-12-29-dashboard.json) · [Benchmark driver](scripts/benchmark_standalone_windows.py)

| Standalone core | Blocking Winsock P95, first / last | Python timeout socket P95, first / last | Peak working set |
| --- | ---: | ---: | ---: |
| Arcadia 1.2.0 / Corduit 0.5.1 | 0.770 / 0.885 ms | 15.949 / 16.028 ms | 14.12–14.19 MiB |
| Concord 0.1.1 | 0.846 / 0.888 ms | 16.298 / 16.566 ms | 18.40–18.47 MiB |
| mihomo 1.19.36 | 0.978 / 1.569 ms | 16.364 / 17.002 ms | 30.92–31.57 MiB |
| sing-box 1.14.11 | 0.951 / 1.760 ms | 16.324 / 16.814 ms | 129.17–129.89 MiB |

With blocking I/O and a last-rule match, Arcadia and Concord had median P95 values 0.003 ms apart, with overlapping per-run ranges. The workload covers standalone cores forwarding local TCP. The dashboard, VPN, remote proxy throughput and mobile power consumption each need their own workload.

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

On December 29, 2026, the isolated Windows x64 Release [benchmark](scripts/verify_memory_budget.dart) ran on an NVIDIA RTX A4000 Laptop GPU with Flutter 3.50.4, Impeller OpenGL ES and Corduit 0.5.1. Three independent processes each loaded 150,001 rules and matched all 16 concurrent loopback requests. Median peak RSS was **170.15 MiB**. All three runs stayed below the 300,000,000-byte process budget and exceeded the historical 150 MiB threshold.

A separate comparison ran the same workload eight times each with the previous glass navigation build and the current Dart AOT build. The Windows runner, Flutter engine and native bridge were identical, and launch order alternated between pairs. A separate virtual machine started during the fourth pair. Median peak RSS through rule preparation fell from 170.83 MiB to 169.50 MiB. Across the full run, including concurrent requests and cleanup, median peak RSS rose from **174.40 MiB** to **177.71 MiB**. This workload used the default petals without a wallpaper image and showed no reduction in process peak memory.

Each run below covered ten transitions in a 1184 × 761 window at 144 Hz. A frame counted once if either the build or raster phase exceeded one refresh interval (approximately 6.94 ms).

| Workload | Frames | Build P95 | Raster P95 | Over budget |
| --- | ---: | ---: | ---: | ---: |
| 1080 × 720 wallpaper, Settings to five secondary pages and back | 336 | 1.720 ms | 5.659 ms | 11 |
| Animated petals, Home to Settings and back | 487 | 1.910 ms | 4.397 ms | 7 |

The table covers runs after platform builds finished and the emulator exited. During an earlier run with concurrent builds and a Linux VM, the same wallpaper benchmark recorded a raster P95 of 23.149 ms and 34 over-budget frames out of 307. These samples cannot isolate the cost of individual workloads or filters. The [historical 60 Hz measurements](docs/benchmarks/2026-12-29-wallpaper-navigation.json) used a different frame budget.

The [pixel test](scripts/verify_glass.dart) supplied a simulated RSS of 370,000,000 bytes to the cache policy and scrolled the backdrop by 160 pixels in 20 steps. The red-minus-blue value at a fixed point inside the capsule changed from `-51` to `40`. After a simulated memory warning and two samples without a new warning, the filters recovered. Scrolling back to the top restored the value to `-51`.

The test toggled each refractive shader independently, held the tint and gradient layers constant and swapped the two background colours. The measured difference reversed at **530 pixels** along the indicator’s lower rim and **3,859 pixels** along the capsule’s lower rim. With blur disabled on a 300 × 88 surface, horizontal colour boundaries at rows 16, 44 and 72 moved to rows 15, 44 and 73. The centre stayed fixed.

The test sampled four pixels to either side of a colour boundary. Increasing σ from 0 to 16 reduced the absolute difference in red-minus-blue values across the capsule from `62` to `14` for Liquid Glass and from `63` to `15` for Gaussian blur. Aero Glass measured `14` at σ 16. The solid surface measured `0`. In a separate indicator test, increasing local Gaussian σ from 0 to 8 reduced the difference from `100` to `43`. The Liquid Glass indicator applies only refraction to the underlying surface and measured `94` at both settings. [Raw measurements, methodology and build checksums](docs/benchmarks/2026-12-29-navigation-effects.json)

#### Wallpaper decoding memory

One Windows Release binary included both the wallpaper decoder from revision `3cc1285` and the current implementation. Two views shared a 1,536 × 1,536 PNG (7,080,032 bytes). For each blur setting, four pairs of fresh processes alternated launch order. The table reports medians. Peak growth measures the increase from the blank first frame until both views displayed the image.

| Blur | Decoder process peak RSS, before → after | Peak growth, before → after | Image cache after both views closed, before → after |
| --- | ---: | ---: | ---: |
| σ = 0 | 97.91 MiB → 91.21 MiB | 33.00 MiB → 25.54 MiB | 9 MiB → 0 |
| σ = 18 | 98.73 MiB → 92.06 MiB | 33.22 MiB → 26.76 MiB | 4 MiB → 0 |

Peak RSS fell by about 6.8% in both decoder workloads. Peak growth relative to the blank first frame fell by 22.6% and 19.4%, respectively. Other builds were running on the host. These processes excluded the dashboard, rule sets and VPN. A separate `--wallpaper-cache` check measured 9 MiB for a sharp frame, 2.25 MiB for a blurred frame and 1 MiB for a blurred frame at the lowest cache budget. A zero cache count means Flutter no longer retains that frame.

<details>
<summary>Reproduce the measurements on Windows x64</summary>

After installing the locked dependencies, run these PowerShell commands from the repository root. The benchmark uses a separate data directory. Keep the window visible, enable system animations and record the refresh rate. The final command restores the application entry point in the Release directory.

```powershell
flutter build windows --release --no-pub --target scripts/verify_memory_budget.dart
if ($LASTEXITCODE) { throw 'Benchmark build failed' }
$runner = 'build/windows/x64/runner/Release/arcadiaplus.exe'
try {
  foreach ($mode in @('', '', '', '--wallpaper-frames', '--glass', '--frames', '--wallpaper-cache')) {
    if ($mode) { & $runner $mode | Out-Host }
    else { & $runner | Out-Host }
    if ($LASTEXITCODE) { throw "Benchmark failed $mode" }
  }
} finally {
  flutter build windows --release --no-pub --target lib/main.dart
}
```

The first three launches measure peak process RSS. The next four measure wallpaper transitions, glass pixels, navigation with animated petals and decoded wallpaper caching, in that order. Renderers without shader filter support report `shaderSupported` as `false` and omit refraction displacement measurements.

Pass `--memory-pressure` to the benchmark executable to exercise cache trimming and loopback forwarding in the same process. A completed check reports `memoryPressureVerified` in the `ARCADIA_MEMORY` record.

The diagnostic build also accepts `--service-status` and `--network-speed --server=aliyun`. Keep the window focused and capture the `ARCADIA_SERVICES` and `ARCADIA_SPEED` records. Both modes test directly first and then through a temporary Corduit listener with a `DIRECT` rule.

To reproduce the separate decoder comparison, run `python scripts/benchmark_wallpaper.py` from a Git checkout containing revision `3cc1285`. The [script](scripts/benchmark_wallpaper.py) generates a deterministic input, writes all 16 samples to `build/wallpaper-memory.json` and rebuilds the application entry point.

</details>

#### Historical comparisons

On December 28, 2026, eight alternating pairs of Windows x64 Release builds used Corduit 0.5.1 from crates.io, Fastun 0.2.0 and Rust 1.97.0. Each process loaded the dashboard, GeoIP and 150,001 domain rules. All 16 concurrent loopback requests hit the rule set in every run. Median peak RSS moved from **151.58 MiB** (147.45–161.48 MiB) to **147.85 MiB** (145.85–162.41 MiB). Five of the eight updated runs met the historical 150 MiB threshold. [Measurements and build checksums](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

In four paired Windows runs per format, the same native library validated 480,000 domains through the bytes and staged file APIs. Median peak RSS growth during validation fell from **68.03 to 50.72 MiB** for SRS and **79.29 to 54.17 MiB** for MRS. In four more pairs, streaming rollback compression and fingerprinting reduced median peak RSS growth from **78.64 to 59.71 MiB** for an 11,415,783-byte configuration. All restored documents matched the original bytes. [Samples](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json) · [Reproduction](docs/routing-and-android-validation.md#binary-rule-validation)

In an earlier comparison using a shared sibling-source Corduit library, three alternating pairs moved median peak RSS from **157.33 MiB** to **148.66 MiB**. The three later runs peaked at **162.72, 146.97 and 148.66 MiB**. [Historical samples](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

The same historical build recorded 365 frames over ten switches between Home and Settings at 1184 × 761 and 60 Hz. Build and raster P95 were **1.953 ms** and **1.792 ms**. Both phases stayed within the frame budget throughout this run. [Frame results](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

[Recorded measurements and checksums for benchmark sources and public rule fixtures](docs/benchmarks/2026-12-19-windows-glass.json)

An earlier Windows x64 Release [frame benchmark](scripts/verify_memory_budget.dart) used an isolated home directory and the Impeller OpenGL ES backend. Ten switches between Home and Settings at 1184 × 761 and 60 Hz yielded 359 frames. Build and raster P95 were **1.525 ms** and **1.547 ms**. The preceding run yielded 361 frames with P95 values of 5.378 ms and 1.933 ms. Neither phase exceeded 16.67 ms in either run.

On that earlier build, the [glass pixel test](scripts/verify_glass.dart) scrolled the backdrop by 160 pixels in a 390 × 600 window. The red-minus-blue value at a fixed point in the capsule changed from `-59` to `46`. The test toggled refraction alone, keeping the gradient and highlights constant. When the background colours swapped positions, the measured difference reversed at **544 pixels** along the lower rim.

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

Build the Android RSS workload with `flutter build apk --release --target-platform android-arm64 --target scripts/verify_memory_budget.dart`. Use `android-x64` for an x86_64 emulator. Install the isolated benchmark APK on the test device and grant notification permission to `com.blueokanna.arcadiaplus.memorybench`.

```sh
python scripts/benchmark_android_rules.py --serial <serial> --apk <installed-benchmark-apk> --rounds 3 --output rules.json
```

The [collector](scripts/benchmark_android_rules.py) checks the installed APK digest before and after the runs and restarts only the isolated benchmark. It pairs `ARCADIA_MEMORY_STAGES` and `ARCADIA_MEMORY` with the same Android process start and checks for a cold launch, 150,001 entries and 16 concurrent hits. `providerMicros` measures rule preparation alone. `peakRssBytes` covers the entire process. The report includes PSS when available and omits device serials, process IDs and raw logs. For a custom `DOMAIN_COUNT`, set `--entries` to that count plus one for the final loopback rule.

To run the stopped-VPN latency fixture instead, add `--dart-define=VERIFY_PROFILE_LATENCY=true` to the same build command. Check the `ARCADIA_LATENCY` record for the single and batch readings, failure categories and engine teardown results. [Fixture source](scripts/verify_memory_budget.dart)

For the historical dashboard PSS comparison, install the x86_64 APK produced by `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64` and the MetaClash x86_64 release on a dedicated emulator. The local ArcadiaPlus build used the Android debug signing certificate. Disable networking, clear both test applications’ data and grant identical notification permissions. Run `python scripts/benchmark_android_dashboard.py <serial>`. The script alternately starts and force-stops both applications.

</details>

</details>

## Development

The main build uses Flutter **3.50.2** and Dart **3.14.2**. Rust CI pins **1.97.0**, and Android CI uses JDK **17** and NDK **28.2.13676358**. The lockfiles record the resolved dependencies.

Dart and Rust use [Calivene 1.1.0](https://pub.dev/packages/calivene). The generated bindings are checked in. After changing the Rust API, run `calivene_codegen generate` with version 1.1.0 at the repository root using [calivene.yaml](calivene.yaml).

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
| Android | `flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64,android-x64` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| iOS (unsigned build) | `flutter build ios --release --no-codesign` |
| Linux | `flutter build linux --release` |

Windows builds require Visual Studio’s **Desktop development with C++** workload, the MSVC redistributable files and permission to create Flutter plugin symlinks. Both the Android classifier and CargoKit engine use Rust 1.97.0. Install the `armv7-linux-androideabi`, `aarch64-linux-android` and `x86_64-linux-android` targets.

After building the Windows release, run the same native import tests as CI from the repository root. They use synthetic nodes and loopback servers to check format conversion, subscription refresh, group order, routing and WASM. No private subscription URL is required.

```powershell
python scripts/check_profile_assets.py build/windows/x64/runner/Release
python scripts/stage_profile_worker.py build/windows/x64/runner/Release
flutter test --no-pub --concurrency=1 `
  --dart-define=RULESET_NATIVE_LIBRARY=build/windows/x64/runner/Release/rust_lib_arcadiaplus.dll `
  --dart-define=PROFILE_WORKER_TEST=build/windows/x64/runner/Release/arcadia-core.exe `
  test/ordered_routes_test.dart test/profile_resources_test.dart test/subscription_panels_test.dart `
  test/profile_compatibility_test.dart test/subscription_roundtrip_test.dart test/mihomo_overrides_test.dart
```

With sing-box installed locally, run the [protocol interoperability tests](test/proxy_protocol_probe_test.dart). They were verified with version 1.14.11. The certificate test covers default, enabled and disabled verification on a Hysteria2 peer. An HTTPS target presents the same self-signed certificate to check that the proxy exception never extends to the target. The batch test checks that each of 48 VLESS REALITY Vision and 33 Hysteria2 identities reaches its own loopback listener exactly once. Recommending the fastest node leaves the selector unchanged. Only the test processes receive the temporary credentials. The tests require no internet access or VPN.

```powershell
$peer = (Get-Command sing-box.exe -CommandType Application).Source
flutter test --no-pub `
  --dart-define=RULESET_NATIVE_LIBRARY=build/windows/x64/runner/Release/rust_lib_arcadiaplus.dll `
  "--dart-define=ARCADIA_SING_BOX=$peer" test/proxy_protocol_probe_test.dart
```

The Android classifier uses `no_std`. [Rule pagination, search and physical DNS filtering](rust/src/portable.rs) compiled as Rust libraries for two bare-metal targets, `thumbv7em-none-eabi` and `aarch64-unknown-none`, using only `core` and `alloc`. Post-release checks also covered configuration fingerprint formatting and HarmonyOS message pagination. Platform bridges, file access and network runtimes require `std`.

Run the following commands from the repository root to reproduce the Android JVM tests and release lint checks in CI. On Windows, use `.\gradlew.bat` in place of `./gradlew`.

```sh
flutter build apk --debug --no-pub --split-per-abi --target-platform android-arm,android-arm64,android-x64
flutter build apk --release --no-pub --split-per-abi --target-platform android-arm,android-arm64,android-x64
dart --packages=build/rust_lib_arcadiaplus/build/build_tool/.dart_tool/package_config.json rust_builder/cargokit/build_tool/tool/verify_courierust.dart
cd android
./gradlew :app:testDebugUnitTest :app:lintRelease
```

`verify_courierust.dart` tests the Android [cross-signature fix](rust/patches/courierust_cross_sign.rs) on the host and verifies that Corduit and RecurseX share the same Courierust build. It uses an isolated source copy and lockfile. Release lint checks the app module against its minimum Android API level. On failure, GitHub Actions uploads available reports as `android-release-lint`. [CI workflow](.github/workflows/ci.yml)

### Engine sources and local development

[rust/Cargo.toml](rust/Cargo.toml) pins Corduit `0.5.3` from crates.io for desktop, standalone and mobile builds. The [lockfile](rust/Cargo.lock) also pins Fastun `0.2.0`, Tokio `1.55.1`, RecurseX `0.2.7`, Courierust `1.1.4` and NextJson `0.1.6`. Run these checks from the ArcadiaPlus root.

```powershell
python scripts/check_engine_dependencies.py
cargo test --manifest-path rust/Cargo.toml --all-features --locked
```

For a local Corduit checkout beside ArcadiaPlus, use the [sibling configuration](.cargo/sibling-corduit.toml). Run `cargo --config .cargo/sibling-corduit.toml generate-lockfile --manifest-path rust/Cargo.toml` once to create its separate lockfile. Verify the resolution with `python scripts/check_engine_dependencies.py --sibling-corduit`. [Validation notes](docs/routing-and-android-validation.md)

To also develop NextJson locally, place `ArcadiaPlus`, `Corduit` and `NextJson` under the same parent directory. Use the following configuration to generate a separate lockfile at `.build/local-engines/Cargo.lock`.

```powershell
Set-Content .cargo/local-engines.toml 'include = ["sibling-engines.toml"]' -Encoding ascii
cargo +stable generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable test --manifest-path rust/Cargo.toml --all-features --locked
```

The [Cargo override](.cargo/sibling-engines.toml) selects the local sources. Move `.cargo/local-engines.toml` out of the configuration directory before an official build and run `python scripts/check_engine_dependencies.py`. Both builds may report the same version numbers. Verify the resolved package sources in Cargo metadata.

Set `ANDROID_HOME` to the SDK directory and `ANDROID_NDK_NM` to the `llvm-nm` executable in the pinned NDK. Run this check from the repository root.

```sh
python scripts/verify_android_apks.py --llvm-nm "$ANDROID_NDK_NM"
```

The verifier checks four APKs in each mode for signatures, versions, ABIs, Flutter runtime, JNI, speed test exports, classifier and assets. ARMv7 requires 4 KiB alignment. ARM64 and x86_64 require 16 KiB. The [release workflow](.github/workflows/release.yml) stages two ARM variants and the universal APK in both modes, six files in total. The update manifest lists only the three Release packages. Official Release builds must use the `v1.1.5+1` signing certificate. Debug builds must use a different key. Pass `--release-certificate-sha256` to check an expected fingerprint locally.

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

Core dependencies include Flutter, Rust, Calivene, Corduit and RecurseX. See [pubspec.yaml](pubspec.yaml) and [rust/Cargo.toml](rust/Cargo.toml) for versions and enabled features.

### Additional Term Adopted by the Licensor

On first launch, ArcadiaPlus displays the following disclaimer in the system font. The notice follows the device’s primary language and uses the script or region to select Simplified or Traditional Chinese. It falls back to English for unsupported languages. **I understand the risks** saves the acknowledgment on the device. Subsequent launches open the main screen directly. **Exit** closes the app and leaves the notice pending. Clearing the app’s data resets the acknowledgment.

The section below is an addition by the licensor named in the Required Notice in [LICENSE](LICENSE). It is not part of the official PolyForm Noncommercial License 1.0.0 text, and it neither widens nor replaces any license granted under that license.

#### No Responsibility for Unlawful Use

As far as the law allows, the licensor takes no responsibility and accepts no liability, of any kind and under any legal claim, for any use of the software that is unlawful, or for any loss, damage, cost, penalty, sanction or other consequence arising from any other person or entity using the software, or any change or new work based on it, to break the law — in any jurisdiction, whether or not the licensor knew of that use, and whether or not the licensor could have prevented it. Using the software to break the law is not a permitted purpose, and doing so is a violation of these terms.
