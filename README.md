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
  <a href="#安装">安装</a> ·
  <a href="#windows-代理设置">Windows 代理设置</a> ·
  <a href="#性能实测">性能实测</a> ·
  <a href="#界面预览">界面预览</a> ·
  <a href="#开发">开发</a> ·
  <a href="#参与贡献">参与贡献</a>
</p>
<p align="center">
  <a href="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml"><img src="https://github.com/blueokanna/ArcadiaPlus/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
</p>

ArcadiaPlus 是跨平台代理客户端，提供订阅管理、策略路由、加密 DNS 和连接诊断。Rust 内核 Corduit 负责规则匹配和流量转发，原生模块接入各平台的系统代理与 VPN。Flutter 界面采用 Material 3 Expressive，动效遵循系统的减少动画设置。

在「配置」中添加 Clash 订阅、导入本地文件或粘贴节点链接。客户端将配置转换为 Corduit 格式，导入后可查看协议、规则和策略组的转换警告。

## 安装

从[最新正式版](https://github.com/blueokanna/ArcadiaPlus/releases/latest)下载适合设备的安装包，按同一版本的 `SHA256SUMS` 核对文件摘要。[历史版本](https://github.com/blueokanna/ArcadiaPlus/releases)

- **Windows x64**：运行 `*-windows-x64-setup.exe`，或解压 `*-windows-x64-portable.zip` 后运行 `arcadiaplus.exe`。两种包均随附 MSVC 运行库。覆盖安装时，Windows Restart Manager 负责关闭占用文件的旧实例，安装完成后通过 Windows Shell 启动应用。
- **Android 7.0（API 24）及以上**。64 位 ARM 系统选 `*-android-arm64-v8a-release.apk`，32 位 ARM 系统选 `*-android-armeabi-v7a-release.apk`。x86_64 或架构不确定时选通用包 `*-android-release.apk`。对应的 Debug 包用于调试。

**x86_64 设备和模拟器请使用通用包。** 该包包含原生 x86_64 库。单独安装 ARM 包时，系统可能通过指令转译运行应用，实测曾出现启动崩溃和进程峰值超过 300 MB 的情况。误装 ARM Release 分包时，可用同版本、同签名的通用 Release 包覆盖安装。请保留应用数据。

若旧版 Windows 安装器报错 `CreateProcess failed; code 740`，请打开 `arcadiaplus.exe` 的「属性 → 兼容性」。如果勾选了「以管理员身份运行此程序」，取消勾选后可按当前用户权限启动。[Windows 启动验证](docs/routing-and-android-validation.md#windows-安装与启动)

## Windows 代理设置

1. 进入「配置」，导入订阅或本地文件，选中需要启用的配置。尚未选择配置时，首页服务卡片可直接打开配置页。
2. 在首页选择路由模式。使用全局代理时，打开「代理 · GLOBAL」，核对当前成员。若该成员仍为策略组，继续核对其实际出口。
3. 点击首页启动按钮。服务启动后确认「系统代理」已开启。关闭自动接管时，可手动开启该开关，或在应用内显式指定本地代理地址与混合端口。
4. 建立新连接，在「请求 → 连接」中核对目标和出口。切换模式不会迁移现有 TCP 连接。浏览器复用连接时，应先断开相应连接再进行验证。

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
| 配置管理 | URL 订阅与自动更新、二维码、本地文件、剪贴板、节点链接、WebDAV 导入与备份 |
| 策略路由 | 规则、全局与直连模式，支持域名、IP、端口、进程与逻辑规则。仅含节点的订阅可使用 Loyalsoldier 和 MetaCubeX 的默认分流数据 |
| DNS | Fake-IP 与真实地址模式、加密上游、域名策略，以及可选的 RecurseX 本地递归解析 |
| 连接诊断 | 连接详情、规则命中、DNS 活动、日志及直连／代理流量统计 |
| 界面 | Material 3 Expressive、[导航材质与花瓣背景](#主题背景与导航)、动态配色、自定义字体及手机、平板和桌面的响应式布局 |
| 系统集成 | Android VPN 与快捷设置磁贴、Windows 系统代理与 Wintun、Linux 与 macOS 系统代理 |

### 配置导入与备份

HTTP(S) 订阅默认每 120 分钟自动更新一次，可在单项订阅的编辑页修改。文件、剪贴板和订阅正文支持 UTF-8 编码的 Mihomo YAML、sing-box JSON 或 JSONC、Surge 配置、逐行节点链接和 Base64 列表，大小上限为 16 MiB。鸿蒙通过系统文档选择器读取授权文件，保存本地副本。

地址栏、剪贴板和二维码支持 HTTP(S) 链接、`clash://install-config`、`mihomo://install-config`、`surge:///install-config` 和 `sing-box://import-remote-profile` 等安装链接。用 `url` 传递完整编码的订阅地址，签名参数顺序和重复项会保留。更新失败时保留已有配置。

#### 配置格式与更新

应用根据正文识别格式，保留完整配置的源文本，在运行副本中转换节点、策略组和规则。分享链接、纯节点列表和 OpenVPN 客户端文件会生成独立配置。各格式的可用功能取决于 Corduit 支持的传输与路由语义。

| 来源 | 支持范围与限制 |
| --- | --- |
| Mihomo / Clash | 支持 YAML 锚点与合并键、`use`、`include-all`、`include-all-proxies`、`include-all-providers`、`filter`、`exclude-filter`、`exclude-type` 和提供器名称改写。策略组筛选后为空时，可显式指定 `empty-fallback`。`dialer-proxy` 支持内核可执行的静态 TCP 链。 |
| sing-box | 支持常用出站、`selector`、`urltest`、静态 `detour`、`route.final`、逻辑条件、私有 IP 匹配、二进制 SRS 规则集、按域名分流的 DNS 及单对端 WireGuard 默认路由。支持 WebSocket、HTTPUpgrade、gRPC 和基于 TLS 的 HTTP/2 传输。仅本地文件可声明回环地址上的 `mixed`、`socks` 和 `http` 监听。暂不支持系统级 WireGuard 接口、多对端和任意路由动作。 |
| Surge | 支持 `.conf` 中的 `[Proxy]`、`[Proxy Group]`、`[Rule]`、`[Host]` 和部分 `[General]` 选项。暂不支持按延迟筛选组成员、节点级探测设置、脚本、HTTP 改写和 MITM。 |

Mihomo 和 Surge 的规则与策略组可引用自定义名称的 `direct` 和 `reject`。这两类策略不参与节点测速，也不会进入应用自动生成的 `GLOBAL` 组。暂不支持为这些策略指定网络接口或路由标记。[Surge 内置策略与别名](https://manual.nssurge.com/policies/built-in.html)

`proxy-providers` 支持内联节点和 HTTP(S) 列表。HTTP 提供器可设置 `header`、`size-limit` 和 `proxy: DIRECT`，暂不支持指定其他下载出口或用 `age-secret-key` 解密列表。`size-limit`（字节）与 `interval`（秒）可写为非负整数或十进制整数字符串。跨源重定向时会移除自定义请求头。首次导入遇到超时、网络暂时不可用或服务端临时错误时，可使用提供器声明的 `payload`。证书错误和身份验证失败不会触发此回退。

通过系统选择的本地配置文件可引用同一目录树内的相对路径，前提是系统能提供源文件路径。外部节点不能借用主配置的本地证书读取权限。

导入或手动刷新时，应用会读取全部外部节点列表。启用自动更新后，声明了正数 `interval`（秒）的列表还会按各自的周期更新。运行期间每分钟检查一次，移动端恢复前台时也会检查。仅更新节点列表不会推迟主订阅的刷新时间。校验失败会保留上一次可用的运行副本，源配置中的引用保持不变。

Mihomo 节点中带引号的用户名和密码按原字符串使用，未加引号的数字按 Mihomo 的 YAML 数值规则转换。例如，`"000010"` 保留六位字符，`000010` 作为八进制数转换为 `8`。源文件中的写法保持不变。

静态节点和提供器节点都接受 `tfo: false`、`mptcp: false`、`ip-version: dual`、`routing-mark: 0`，以及值为空字符串的 `interface-name` 和 `name-cert-verify`。提供器改写完成后，若这些选项仍要求内核无法执行的非默认行为，导入会失败并保留原配置。

Mihomo 的 `load-balance` 默认使用 `consistent-hashing`，也可指定 `round-robin` 或 `sticky-sessions`。不支持自定义 `hash-key`。自动策略组默认每 300 秒探测一次，`url-test` 的默认延迟容差为 0 毫秒。

Corduit 的 HTTP 探测将 200 至 399 视为成功。策略组或已启用的提供器健康检查若指定 `expected-status`，其范围必须与 200 至 399 等价，否则导入会提示不兼容。规则页会提示自动策略组中未生效的 `lazy` 和 `max-failed-times` 设置。提供器的独立健康检查和部分传输、DNS 选项与 Mihomo 有差异。

为限制导入时的计算量，节点筛选和名称改写会拒绝反向引用、嵌套重复及回溯开销过高的正则表达式。替换文本可以用 `$1` 等引用捕获组。[Mihomo 提供器](https://wiki.metacubex.one/config/proxy-providers/)

提供器的 `override-expr` 支持为部分节点字段赋予字面值或删除字段，也可按节点类型、端口、名称设置条件，或为节点名称增添前后缀。导入时会拒绝其他表达式。

sing-box 的 `urltest` 默认每 3 分钟探测一次，延迟容差为 50 毫秒。`ip_is_private` 和 `source_ip_is_private` 分别匹配目标和源地址，涵盖私网、回环、链路本地、多播及未指定地址。IP 条件本身不会触发额外的 DNS 查询。[sing-box 路由规则](https://sing-box.sagernet.org/zh/configuration/route/rule/)

Surge 配置的节点探测使用全局 `proxy-test-url` 和 `test-timeout`。Corduit 测量新建 HTTP 连接，Surge 可使用复用连接的响应时间评分。`load-balance` 设置 `persistent=true` 时按目标主机分配节点，其他情况使用轮询，与 Surge 的随机分配有差异。[Surge 探测参数](https://manual.nssurge.com/policy-groups/parameters.html)

配置页有两项或更多配置时，可打开工具栏的「配置排序」。支持拖动、上下移动，也可按名称、最近更新或到期时间排序。顺序按配置 ID 保存，重启后继续生效，并保留并发刷新取得的订阅信息。保存失败时保留排序草稿。排序不会切换当前配置。

进入「配置 → 添加配置 → 扫码导入」。六个平台均可选择照片或截图，Android、iOS、macOS 与 HarmonyOS NEXT 还支持摄像头取景。应用在本机识别二维码，接受 HTTP(S) 订阅地址、节点分享链接和受支持的配置正文。核对来源并确认后才会保存配置或连接订阅服务器。

照片上限为 16 MiB、2400 万像素，单边不超过 8192 像素。Android 在后台将照片解码为长边不超过 1600 像素的位图，复用相机扫码的离线识别库，仅向 Dart 返回二维码文本。识别结束后释放位图并清理临时文件。

从服务商后台复制完整的 Clash Meta 或 VLESS 订阅地址。若提示链接返回网页，请检查是否复制了官网或登录页，以及订阅令牌是否仍有效。订阅地址和节点链接都可能包含凭据，请勿公开分享。

<details>
<summary>节点格式、OpenVPN、WebDAV 与隧道选项</summary>

地址栏支持 `ss`、`vmess`、`vless`、`trojan`、`socks`、`socks5`、`anytls`、`hy2`、`hysteria2`、`tuic`、`sudoku`、`naive+https` 和 `naive+quic` 链接。应用将节点加入手动选择组 `Proxy`，末条规则为 `MATCH,Proxy`。VLESS 节点校验失败时，界面会显示序号和出错字段。首次导入可核对并确认保留的节点。订阅更新失败时保留上一版节点、策略组和规则。

通过配置页工具栏或「添加配置」内的「自定义节点」新建本地配置。可填写协议和服务器信息，也可粘贴逐行分享链接、Clash YAML、JSON 或 OpenVPN 客户端配置。本地配置使用独立的 `Proxy` 组。配置卡片上的「管理节点」可添加、编辑、拖动、上下移动或删除节点，确认保存后统一生效。校验或写入失败时保留草稿。表单无法完整表示节点选项时，源码编辑保留原有字段。含手工策略组或路由的配置由配置编辑器维护。

WireGuard 表单要求填写服务器、端口、本机私钥、对端公钥和至少一个隧道地址。可同时填写 IPv4 和 IPv6 地址。预共享密钥、MTU、三个保留字节和隧道内 DNS 均为可选项。私钥和预共享密钥随本地配置保存，请妥善保管备份。

OpenVPN 支持 `.ovpn`、`.conf`、配置正文和订阅地址。每条 `remote` 生成一个可选的 TCP 或 UDP 出口。按需内嵌 `<ca>`、`<cert>`、`<key>`、`<tls-auth>` 和 `<tls-crypt>`，后两者只能选一项。若 `auth-user-pass` 要求交互登录，请先核对界面列出的服务器。账号密码随本地配置保存。手动更新时可重新填写，自动更新需要登录时会保留旧配置。导入器拒绝外部文件、脚本、插件、无法执行的证书约束及压缩选项。

「从 WebDAV 导入」接受 HTTPS 文件地址。用用户名和密码登录，使用 Bearer 令牌时留空用户名。凭据仅用于本次操作。「备份到 WebDAV」上传已保存的源配置，可能包含节点密码。覆盖已有文件需要服务器返回强 ETag，并由用户确认。远端版本变化时请先核对文件内容。

Android 默认通过系统解析订阅和规则下载所需的域名，HTTPS 连接按原始主机名校验证书。启用严格 DNS 后，订阅导入会单独报告加密解析失败。启动时，配置校验失败、规则集缺失和准备期间的配置变更会分别提示。

**TLS 安全提示**　导入和更新会保留受支持节点上的布尔值 `skip-cert-verify: true`，包括 Hysteria 2。手动导入或刷新时会显示受影响的节点数。跳过校验后无法验证服务器身份，连接可能遭到拦截。新建节点默认校验证书。此选项只影响相应节点，HTTPS 订阅下载仍会校验服务器证书。WebDAV 下载保留节点的校验设置，上传会拒绝要求跳过校验的配置。

`1.1.5+4` 的[合成订阅回归](test/subscription_roundtrip_test.dart)覆盖文件导入、二维码中的订阅 URL、重载与刷新。Windows 上的 Corduit 通过了 48 个 VLESS REALITY Vision 节点、33 个 Hysteria 2 节点、3 个源策略组和 514 条规则的配置校验。刷新后原文、33 项跳过校验设置和密码前导零均保留。订阅随后修改一项开关，本地文件副本保持不变。

`1.1.5+3` 的[订阅回环记录](docs/benchmarks/2027-01-01-import-and-glass.json)采用旧版导入策略，曾对 33 个节点强制开启证书校验。该测试通过回环接口重放订阅响应。

此前在 Windows x64 通过 HTTPS 导入私有订阅中的 81 个节点，复测后 79 个节点可达。其余两个节点分别出现超时和 TLS 失败，原因待核验。全局模式下，两种协议均经混合端口转发并收到 HTTP 204。规则模式也返回了 HTTP 204，并命中配置中的一条规则。[实网测试摘要](docs/benchmarks/2027-01-01-windows-subscription-and-memory.json)仅保留汇总数据，未留存可独立复核的逐节点日志。

VLESS 分享链接支持 REALITY、`flow=xtls-rprx-vision`、`flow=xtls-rprx-vision-udp443` 和 `packetEncoding=xudp`。Vision 使用原始 TCP，接受 `type=tcp` 和 `type=raw`。REALITY 的 `pbk` 为公钥，`sid` 为最多 16 位的偶数长度十六进制短 ID，允许留空。Clash 配置可使用 `reality-opts`，建议给短 ID 加引号，例如 `short-id: '0012'`。导入完整配置会保留原策略组与规则。

`reality-opts.support-x25519mlkem768` 接受布尔值。ArcadiaPlus 在订阅原文中保留这个可选能力标记。当前 Corduit 使用 X25519 并验证 REALITY 服务端身份，尚不提供 X25519MLKEM768 混合密钥交换。

经代理查询的主 DoH 地址须使用同一已声明的 `#策略组名`，并通过 `proxy-server-nameserver` 解析节点域名。此模式拒绝 `fallback` 和本地 DNSSEC，所选代理失败时返回查询错误。DNS 分流支持 `rule-set:ads,trackers` 等规则集组合和 `rcode://success` 本地空应答。使用 `IP-ASN` 时，将 `GeoLite2-ASN.mmdb` 放在可执行文件旁，或在启动前设置 `CORDUIT_ASN_DB`。

Windows 首次下载 HTTPS 规则集时可使用系统中已启用的其他本机回环代理，并遵循绕过列表。该逻辑不更改 Windows 代理设置，订阅地址的下载方式保持不变。

客户端使用合成节点离线校验内核的传输能力。订阅中的隧道证书和私钥须使用内联 PEM。SSH 须配置固定的 `host-key`。[协议与监听](#协议与监听)

Corduit 0.5.3 可直接接入 Tsubasa v2 单路径 IP 隧道。在 `proxies` 中指定 `type: tsubasa`、`server`、`port`、`password`，并填写 `ip` 或 `ipv6`，双栈可同时填写。隧道内地址不带前缀长度。`mtu` 默认为 1280，IPv4 允许 576 至 1500，启用 IPv6 后下限为 1280。用作多跳入口时，第二跳须填写隧道支持的单播 IP，且不得与本机隧道地址相同。

Tsubasa 流模式、混合密钥交换、纠错、多路径和 Nowhere 通过官方客户端的回环 SOCKS5 端口接入。启用桌面 TUN 时，在 `tun.route-exclude-address` 中为外部客户端的远端传输地址添加 IPv4 `/32` 或 IPv6 `/128`，保留上游物理路由。接口、MTU、路由和 DNS 接管参数由配置传入，在应用中开启接管。[Corduit 传输说明](https://github.com/blueokanna/Corduit/blob/main/wiki/Transports.zh-CN.md#tsubasa-与-nowhere)

</details>

### 用 WASM 生成副本

配置转换仅使用 WebAssembly。选择「用 WASM 生成副本」，打开已审查的本地 `.wasm` 模块。模块须导出 `memory`、`alloc` 和 `transform`，可以读取完整配置及其中的凭据。默认模块上限为 4 MiB，运行时限制指令数和线性内存。核对节点、策略组、规则和 DNS 后保存副本。关闭预览会丢弃结果。

桌面发行包使用 `arcadia-core` 提供「无预算模式」。每次须确认已审查模块。进程通过匿名管道接收配置，保留 Clash 格式，关闭预览即终止。模块、请求和结果分别限制为 16 MiB。此模式取消指令和线性内存预算，失控模块可能耗尽系统内存。移动端始终使用受限模式。桌面本地构建后运行 `python scripts/stage_profile_worker.py <bundle-directory>`。

[WASM ABI](https://github.com/blueokanna/Corduit/blob/main/wiki/Profile-Workflows.md)
<details>
<summary>嗅探、Age 密钥、自定义规则与 Quantumult X</summary>

### 嗅探与 Age 密钥

在「设置 → 嗅探设置」中选择嗅探策略，分别为 HTTP、TLS 和 QUIC 指定端口及目标地址覆盖方式。端口支持逗号分隔的单个端口和闭区间，例如 `80, 8080-8880`，有效范围为 `1–65535`。端口留空或开关选择「沿用配置」时，该项使用当前配置的值。保存后重新加载配置即可生效。

嗅探从 HTTP `Host` 请求头或 TLS、QUIC 握手中读取可见的主机名，无需安装根证书。启用「覆盖目标地址」后，内核使用该主机名建立连接，保留原目标端口。「强制嗅探 DNS 映射」可单独启用。转换时保留 `skip-domain` 中的主机名和通配模式，带空格的设备名称不参与匹配。

「设置 → 生成Age密钥」支持 X25519、MLKEM768-X25519 和 OpenSSH Ed25519。私钥未经加密，默认隐藏。页面关闭或应用离开前台时会清除当前密钥，已复制的内容仍可能留在系统剪贴板。请单独保管私钥。

### 域名过滤

在「设置 → 网络 → 域名过滤」启用全局拒绝列表。`example.com` 精确匹配单个主机名，`*.example.com` 匹配根域名及其子域名。国际化域名使用 Punycode。列表适用于所有配置，也支持未导入配置时启动本地过滤服务。它对进入 Corduit 且可识别域名的新连接生效，优先于订阅路由规则。系统代理旁路流量、纯 IP 目标和已建立的连接不受此列表影响。Linux 上可通过本地 HTTP/SOCKS 代理使用域名过滤。

### 配置级自定义规则

在「配置 → 更多 → 自定义规则」输入 YAML、JSON、TOML 或逐行 TXT，也可从文件或 HTTPS 链接导入。Android、iOS 和鸿蒙还支持扫码。规则文档上限为 2 MiB。仅含条件的列表可通过「解析当前输入」指定策略。`rules` 按填写顺序插入订阅规则之前。`rule-providers` 支持内联载荷和 HTTPS 来源，名称须与订阅声明区分。全局域名拒绝列表保留最高优先级。全局模式与直连模式遵循各自的路由策略。

导入菜单可搜索 [Surge Modules](https://son.zhiaon.top/)、[Surge 规则集](https://son.zhiaon.top/rules) 和 [ClashModule](https://0x0021.github.io/ClashModule/)。目录只读取元数据，选择并确认后才下载正文。支持 Surge/Loon 的 `[Rule]`、`[Host]` 静态 IP 与 `server:` 分域解析、HTTPS `DOMAIN-SET` 和 `RULE-SET`。检查预览中的远程地址，保存时会下载需要的规则集。混合模块会提示需跳过的段，确认后才会写入草稿。此入口不会安装证书、改写 HTTP 或运行远程脚本。`USER-AGENT` 等规则只能匹配内核实际可见的 HTTP 信息。

`[General]` 下的 `always-real-ip = %APPEND% *.push.example.org`、`%INSERT%` 和 `dns_exclusion_list` 可追加按完整主机名匹配的 Fake-IP 排除项。现有排除项会保留，白名单模式下拒绝合并。`[Host]` 中的 `server:` 支持内嵌 `*` 和 `?`，重叠的分域解析策略按原文顺序匹配。静态映射如果会覆盖在前的解析策略，导入会提示冲突。

DNS 预设包括 Cloudflare、Google、Quad9、AliDNS、DNSPod 和 AdGuard。MetaCubeX 预设提供广告域名、私有地址、中国域名和中国 IP 规则集。TOML 示例可直接粘贴为 `rules = ["DOMAIN-SUFFIX,example.org,REJECT"]`。

保存前会校验规则语法、出口引用与规则集文件。原订阅文件保持独立，订阅刷新会连同已保存的自定义规则一起校验。清空编辑器并保存即可移除本地规则。内联规则集在内容和本地文件通过校验后复用已生成的索引输入文件。

### Quantumult X 资源

可粘贴安装链接、JSON 或 `[filter_remote]` 和 `[rewrite_remote]` 片段。目录在本机解析，选中并确认后才下载。已停用的项目和需要 HTTP 授权的重写无法从路由菜单安装。设备标识仅用于本次本地校验。

单一策略且可表示为 `classical` 的规则保存为 `qx-filter` 规则集。`force-policy` 会覆盖所有动作，包括直连和拒绝。保存前请核对目的策略。刷新时拒绝跳转、无效正文和未经授权的动作变化，保留已验证的缓存。默认间隔为一天，最低 60 秒，应用运行期间每 15 分钟检查到期项。负间隔、设备限制、多策略、`USER-AGENT` 或 `GEOIP` 会改为按原顺序一次性导入。

固定 ClashModule 快照在显式指定 `REJECT` 后共导入 17 份、100,052 条规则，其中 13 份可刷新、4 份为一次性副本。41 条后缀规则中的隐式通配符只匹配单个 DNS 标签。Windows x64 上预览全部预载文本的 P50 为 89.80 ms，P95 为 100.65 ms。计时不含下载、缓存和内核加载。[复测脚本](scripts/benchmark_qx.dart) · [原始样本及校验值](docs/benchmarks/2026-12-26-windows-qx-preview.json)

`[dns]` 支持普通 DNS、DoH、DoQ、分域解析、静态地址、精确别名、`no-ipv6` 和 `no-system`。Android 和鸿蒙 VPN 进程根据当前物理网络提供 DNS。`server=/lan.example/system` 与 `[Host]` 中的 `server:system` 只使用当前物理 DNS，地址不可用时解析失败。物理 DNS 使用 UDP 53，仍受严格加密策略限制。`no-system` 与已有系统分域规则冲突时会拒绝合并。

</details>

### 加密 DNS

新安装及旧配置缺失的字段采用下列默认值。升级时保留已明确保存的开关状态。严格模式优先于与其冲突的设置。

| DNS 设置 | 默认状态 | 生效范围 |
| --- | --- | --- |
| 优先加密 DNS | 开启 | 将可识别的公共上游升级为同一运营方的加密端点并校验证书。私有地址和无法升级的解析器保留原传输方式，可能使用明文 |
| 本机递归解析 | 开启 | 服务启动时，RecurseX 在回环地址监听。常规解析优先使用本机递归，失败时由配置的上游接替 |
| 禁止明文 DNS（严格） | 关闭 | 启用后强制开启加密优先、关闭本机递归，并拒绝不符合要求的明文解析路径 |

**默认配置仍可能发送明文 DNS 查询。** RecurseX 从根服务器开始递归查询，使用 UDP/TCP 53。要求全程加密时，请启用严格模式。通过指定代理组、物理网络或独立加密策略解析的配置不会额外插入本机递归地址。HarmonyOS VPN 扩展当前使用配置中的上游，未启动界面进程中的 RecurseX。

<details>
<summary>严格模式、局域网发现、上游与 Fake-IP</summary>

普通 Android VPN 在严格模式下同时接管双栈、局域网单播和应用自身流量。UDP/TCP 53 交给 Corduit，规则与全局模式均拒绝绕过解析器的 53 和 853 端口连接。解析和引导只使用经过证书校验的加密端点，失败时返回解析错误。

LocalSend 和 mDNS 等服务的发现报文保留在物理网络。即使开启局域网接管或严格 DNS，Android VPN 也会排除 IPv4、IPv6 组播和 IPv4 受限广播。若能发现设备但无法传输，请检查目标地址的单播规则、防火墙和无线接入点的客户端隔离设置。[Android 路由实现](android/app/src/main/kotlin/com/blueokanna/arcadiaplus/VpnRoutes.kt)

官方 LocalSend 1.19.1 在[两台 API 35 模拟器](docs/benchmarks/2026-12-30-android-api35-localsend-0.5.2-hot19.json)上通过无 VPN、普通 VPN 和严格 DNS 三组双向传输。六份文件均与原件逐字节一致，文件传输使用 IPv4。[真机复测步骤](docs/routing-and-android-validation.md#android-双端-localsend-文件校验)

严格模式会将已知公共解析器升级到同一运营方的加密端点，移除订阅中的 `114.114.114.114` 和 `114.114.115.115` 明文引导。分域组只保留兼容的上游。没有可用上游的分域查询在本机失败，避免私有域名进入公共解析器。若主解析器、备用解析器或自定义引导仍不兼容，请在 DNS 设置中指定加密端点。

未连接时，严格模式仍为首页探测、检查更新、下载安装包、刷新订阅和规则集提供加密解析。新建连接和重定向都按当前策略解析，失败时不会回退到系统 DNS。普通 VPN 连接后，更新与下载只通过已验证的本应用 VPN 网络解析。订阅内容的传输安全取决于 URL，请优先使用 HTTPS。

**保护范围** 停机时不接管系统及其他应用。Corduit 直连加密解析器，解析器看到的来源地址可能与代理出口不同。应用自带 DoH 遵循 HTTPS 路由。Android「私人 DNS」指定提供商时，系统可能拒绝在此 VPN 上解析，可改用「自动」。[双栈报文计数与故障测试](docs/routing-and-android-validation.md#修复后的全设备计数)

订阅未配置 DNS，或启用「覆盖 DNS」并使用默认列表时，配置的上游为阿里云公网 DNS 的 IPv4 DoH 和 IPv6 DoT。本机递归可用时，普通查询优先使用本机递归。快捷添加提供阿里云 IPv4／IPv6 DoQ（UDP 853）、Quad9 恶意域名拦截、Control D Malware 和 AdGuard 标准版（同时拦截广告与跟踪）。这些预设均未启用成人内容分类过滤。如需依赖上游进行恶意域名拦截，请关闭本机递归，并为主用和备用列表选择相同的过滤策略。

DoH、DoH3、DoT 和 DoQ 均支持指定连接 IP 和证书域名，如 `https://223.5.5.5/dns-query#dns.alidns.com` 或 `tls://[2400:3200::1]:853#dns.alidns.com`。使用 IP 作为证书标识时，它必须与连接地址一致。严格模式下，若分域解析器只提供主机名，请显式配置带 IP 的加密引导，以免私有解析器名称交给自动选择的公共上游。

未指定模式时，ArcadiaPlus 优先使用 Fake-IP。启用「覆盖 DNS」时应用本机模式，否则沿用配置显式声明的模式。启动准备阶段检查 Fake-IP 的 IPv4 地址池是否在 `/16` 至 `/24` 范围内，以及是否与隧道排除路由重叠。地址池不可用时自动采用 Redir-Host，继续使用配置中的上游与加密策略。Corduit 将旧配置中的 `normal` 和 `redir-host` 解析为同一种真实地址模式，设置中统一显示为 Redir-Host。

Fake-IP 使用 IPv4 地址池。启用 IPv6 后，可用 Redir-Host 或通过 `fake-ip-filter` 为指定域名查询真实 AAAA 记录。在 VPN 运行期间更改 DNS 模式或过滤列表后，需重新连接以应用客户端 DNS 策略。当前 Corduit 版本在运行中耗尽 Fake-IP 租约时会返回 `SERVFAIL`。保存或迁移 DNS 设置失败时，应用沿用已保存的加密策略。

端点资料见 [Encrypted DNS 目录](https://encrypteddns.pages.dev/)、[阿里云公网 DNS](https://www.alidns.com/)、[Quad9](https://quad9.net/service/service-addresses-and-features/)、[Control D](https://docs.controld.com/docs/free-dns) 和 [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/)。

</details>

## 界面预览

首页图集涵盖六种布局、中英文和明暗主题，共 24 张。Windows 上的 Flutter 测试运行器使用停机、零流量和合成双栈报告渲染。1440 × 960 的桌面预览可同时看到六个模块。手机预览保留单栏阅读顺序。[完整图集与生成方法](docs/images/README.md) · [玻璃导航实测](#windows-玻璃导航与内存复测)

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

<img src="docs/images/tablet-zh-light.png" width="640" alt="1024 × 1792 平板完整首页预览">

平板图采用 Android 目标布局。HarmonyOS NEXT 使用专用 Flutter SDK 与原生扩展。[HarmonyOS NEXT 构建与验证](ohos/README.md)

</details>

## 桌面裸核

Windows、macOS 和 Linux 可在目标主机上构建 `arcadia-core`。它直接加载 Corduit 的本地 Clash 或原生配置，支持 YAML、JSON、TOML 和 RustBinary。`--check` 只校验配置。用 `--config` 启动后，可按 `Ctrl+C` 停止。macOS 和 Linux 也接受 `SIGTERM`。

<details>
<summary>构建命令、配置转换与运行参数</summary>

```sh
cargo build --manifest-path rust/Cargo.toml --locked --release --features standalone --bin arcadia-core
./rust/target/release/arcadia-core --check /path/to/profile.yaml
./rust/target/release/arcadia-core --config /path/to/profile.yaml
```

Windows 下的 `rust\target\release\arcadia-core.exe` 需要 MSVC 运行库。TUN 使用 Corduit 内置的 Wintun 后端，需要管理员权限和受支持的签名驱动。相对资源路径以工作目录为基准。

独立内核可离线执行 WASM，支持 YAML 和 JSON 配置。`--transform` 沿用应用预算并保留原格式。`--transform-trusted` 允许 16 MiB 模块、256 MiB 线性内存和 24 亿 fuel。`--transform-unbounded` 取消内核的指令和内存预算，仅适合已审查的模块，应在可终止的独立进程中运行。后两种模式输出 Corduit JSON，在标准错误报告用量。配置输入输出受 16 MiB 限制。转换不会启动代理，输出可能包含凭据。

```sh
./rust/target/release/arcadia-core --transform-trusted policy.wasm profile.yaml > generated.json
./rust/target/release/arcadia-core --transform-unbounded policy.wasm profile.json > reviewed.json
./rust/target/release/arcadia-core --check generated.json
```

裸核可把不超过 2 MiB 的规则文件或混合模块合并到配置副本。`--rules-copy` 读取带动作的 YAML、JSON、TOML 或 TXT 规则，`--module-copy` 解析 Surge 和 Loon 模块。两个命令读取指定的本地文件，全部通过校验后才输出完整配置。复制期间保持 HTTPS 解密和远程脚本执行关闭。

```sh
./rust/target/release/arcadia-core --rules-copy rules.toml profile.yaml > rules-review.json
./rust/target/release/arcadia-core --module-copy local.sgmodule profile.yaml > review.json
```

请妥善保管审阅文件，其中可能包含节点凭据、私有链接和脚本参数。`json` 字段是合并后的 Corduit 配置字符串。`report` 记录变更，`http` 和 `report.tasks` 分别列出 HTTP 操作和任务声明。需要运行这些操作时，宿主必须单独授权并通过本地 `profile_http_module` 或 `profile_tasks` 绑定已审阅的 WASM。远程 JS 地址不会自动执行。

Windows x64 Release 对照加载 10,001 条 CIDR 规则，分别命中首条和末条。每个进程预热 20 次，计时 200 次 SOCKS5 建连与 256 字节回显。每组四轮，各内核轮换启动顺位。表中为使用 Winsock 阻塞 I/O 和系统收发超时的中位数。[两种 I/O 模式的样本和校验值](docs/benchmarks/2026-12-25-windows-socks5-p95.json)

| 命中规则 | Arcadia 峰值 / P95 | Concord v0.1.1+3 峰值 / P95 | Mihomo v1.19.36 峰值 / P95 |
| --- | ---: | ---: | ---: |
| 1 | 13.79 MiB / 0.696 ms | 18.38 MiB / 0.803 ms | 31.05 MiB / 0.768 ms |
| 10,001 | 13.83 MiB / 0.693 ms | 18.34 MiB / 0.738 ms | 31.20 MiB / 1.243 ms |

同一阻塞 I/O 条件下，旧 Arcadia 的 P95 为 0.881 和 0.839 ms。沿用原先的 Python 超时套接字时，新 Arcadia 为 31.347 和 30.830 ms，两项均慢于对端。结果显示尾延迟受测试端 I/O 模式影响。这组数据覆盖本机直连路径。[此前三轮样本](docs/benchmarks/2026-12-25-windows-standalone.json)

2026-12-26 用本地 Corduit 0.5.0 再测同一负载，每组轮换启动顺序跑三轮。下表列出三轮 P95 的中位数。阻塞模式下 Arcadia 两项耗时都更短，Python 超时模式下两项都更长。当时机器上还有其他编译任务。测试只覆盖 Windows 本机直连，没有测量加密隧道、移动设备功耗或公网吞吐量。[每轮数据与二进制校验值](docs/benchmarks/2026-12-26-windows-socks5.json) · [测试脚本](scripts/benchmark_standalone_windows.py)

| 客户端 I/O 与命中位置 | Arcadia 1.1.9 | Mihomo 1.19.35 | sing-box 1.14.11 |
| --- | ---: | ---: | ---: |
| Winsock 阻塞，首条 | 1.39 ms | 1.89 ms | 2.09 ms |
| Winsock 阻塞，末条 | 1.73 ms | 4.22 ms | 4.11 ms |
| Python 超时，首条 | 24.23 ms | 16.56 ms | 18.02 ms |
| Python 超时，末条 | 25.90 ms | 24.58 ms | 23.91 ms |

</details>

## 平台支持

各平台提供的安装包见对应版本的 [Releases](https://github.com/blueokanna/ArcadiaPlus/releases)。

| 平台 | 当前实现 | 使用边界 |
| --- | --- | --- |
| Android | 双栈 `VpnService`、可选 Root 透明代理、快捷设置磁贴、实时流量通知和后台规则更新 | 需要双栈或通用 UDP 代理时使用普通 VPN。Root 模式接管新建的公网 IPv4 TCP，另有独立的严格 DNS 保护 |
| Windows | WinINET 系统代理、Wintun | TUN 需要管理员权限。提权重启会先等旧实例完成退出，管理员实例中需重新启动服务并启用 TUN |
| Linux | GNOME `gsettings` 系统代理、Corduit 原生 TUN | TUN 需要访问 `/dev/net/tun` 和修改系统路由的权限。可用的物理出口决定接管的地址族。其他桌面环境可手动配置代理。域名过滤使用本地代理入口 |
| macOS | `networksetup` 系统代理、Corduit 原生 `utun` | `utun` 及路由配置需要相应权限。系统代理遇到其他客户端正在使用的设置时会保留原配置。当前应用包未集成 Network Extension |
| iOS 14 及以上 | Flutter 应用界面、本地代理引擎 | 当前应用包未集成 Packet Tunnel Extension，网络设置只显示本地代理能力 |
| HarmonyOS NEXT | `VpnExtensionAbility` 与 Rust 数据面接入 | 使用专用工具链，仍需真机验证授权、隧道和分流 |

Android 普通 VPN 无需 Root，随代理自动启停。首页依次显示加载配置、启动 Corduit 和建立网络接管。检测到其他 VPN 时，应用会停止本次启动，避免替换现有隧道。新隧道若在 15 秒内未确认开始处理数据包，Android 会将其关闭。

切换物理网络时，Corduit 清除旧 DNS 缓存、取消进行中的拨号，并保留有效的 Fake-IP 映射。原有 TCP 连接可能需要重连。Android 按会话确认启动和停止，关闭隧道前先等待数据包线程退出。[切网复测方法](docs/routing-and-android-validation.md#android-切网与-fake-ip-租约)

Android 在 VPN 停止时准备节点探测前，会刷新当前物理网络的 DNS 快照。ArcadiaPlus VPN 运行期间，由 VPN 服务发布底层网络的 DNS。HarmonyOS 则按会话编号将在线探测交给当前 VPN 扩展执行。

Android 使用 Courierust 1.1.4 验证 HTTPS 探测目标。服务端附带交叉签名 CA 时，若常规路径校验失败，应用会检查本地信任库中主体、算法和公钥一致的自签名根。签名、有效期、CA 用途、路径长度、名称约束和主机名检查仍然生效。

PLK110（Android API 37）上的 ARM64 Release 诊断包通过两个本地 HTTP 代理分别探测 Google、Cloudflare 和 Apple。两轮共 12 次 HTTPS 探测均成功，每次均记录到 CONNECT 和上游连接。两个微软地址在代理探测中未通过证书校验，设备直连也报告主机名不匹配。测试期间 ArcadiaPlus VPN 停止。手机上的真实订阅线路仍待验证。[真机数据与测试包摘要](docs/benchmarks/2027-01-01-probes-and-previews.json) · [早期 HTTP 回环测试](docs/benchmarks/2027-01-01-plk110-release.json)

<details>
<summary>历史 Android 联调、DNS 探针与预选测速复测</summary>

早期使用相邻 Corduit 0.5.2 源码的 [Android Debug 联调包](docs/routing-and-android-validation.md#android-构建)覆盖 ARM64、ARMv7 和 x86_64。两个 64 位 ABI 的 19 个原生库均通过 16 KiB 对齐检查。清理 ZIP 空隙后，联调包为 389,547,869 字节，1,302 个条目的内容摘要不变。增量包与重排包均在 API 35 x86_64 模拟器上通过[普通模式切网](docs/routing-and-android-validation.md#android-api-35-的-vpn-与切网)与[严格 DNS 验证](docs/benchmarks/2026-12-30-android-api35-strict-0.5.2-hot19.json)。此前的 [Debug 与本地签名 Release 实测](docs/benchmarks/2026-12-28-android-api35-corduit-0.5.1.json)使用 Corduit 0.5.1。

复测预选测速时，先启用一个订阅或本地配置，停止 VPN 并重新打开应用。在「代理」页运行一次组测速，再长按可探测的单个节点。可用 `adb shell dumpsys connectivity` 确认测速期间没有建立 ArcadiaPlus VPN。DNS 数据面可用独立回环配置和设备探针验证。[回环配置](scripts/android_vpn_fixture.py) · [设备探针](scripts/verify_android_device.py)

此前的 ARM64 Release 测试包在 PLK110（Android API 37）上完成了 VPN 停止时的 Kitty 单节点和批量测速。Windows 原生桥接测试覆盖了自定义配置的回环测速及无效 Fake-IP 地址池的回退。[PLK110 测速记录](docs/benchmarks/2026-12-29-plk110-preselected-latency.json) · [原生回归](test/configured_proxy_engine_test.dart)

此前的 Android 15 x86_64 测试包通过系统文件选择器导入本地配置。在 VPN 停止时，代理页显示单次延迟 **15 ms**，通过 ADB 反向转发连接的本地 HTTP CONNECT 服务返回 HTTP 204。

同一模拟器在「覆盖 DNS」关闭时，使用省略 `enhanced-mode` 的配置启动 VPN。独立探针延迟 2 秒启动，两轮 UDP 和 TCP 查询均返回 `198.18.20.107`。第二轮在再次查询前通过原租约连接了指定出口。IPv4、IPv6 和拒绝规则均通过验证，测试结束后 VPN 已释放。状态卡显示 RecurseX 在回环地址监听。该测试未切换物理网络，也未追踪到根服务器的递归查询。此前另一版 APK 的零延时探针曾在首次发送 UDP 数据报时收到 `EPERM`。[测试记录与 APK 校验值](docs/benchmarks/2026-12-29-navigation-effects.json) · [默认模式复测步骤](docs/routing-and-android-validation.md#android-切网与-fake-ip-租约)

复测 Windows 原生路径时，将 `CALIVENE_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` 指向 Windows Release 输出目录，再运行 `flutter test test/configured_proxy_engine_test.dart`。

</details>

「设置 → 网络设置 → 网络接管」显示当前内核提供的 SolidTCP 堆栈。更改 DNS 接管模式会重连运行中的 VPN。

| 模式 | DNS 处理 | 允许严格模式 |
| --- | --- | --- |
| Hijack（默认） | 接管 UDP/TCP 53，按配置返回真实地址或 Fake-IP | 是 |
| Native | 接管 UDP/TCP 53，返回真实地址并解析其他支持的记录 | 是 |
| Auto | 接管 UDP 53 地址查询，其他记录及 TCP 可发往原目标 | 否 |
| Disabled | 使用系统网络的 DNS | 否 |

重新打开界面时，应用核对 VPN 会话、配置指纹与路由模式。切换到全局模式时，严格 DNS 的拒绝规则仍优先于 `GLOBAL` 出口。

首次确认免责条款后，轻触 Android 快捷设置磁贴可连接当前配置或断开 VPN。首次确认前，轻触磁贴打开应用。支持磁贴偏好操作的系统可长按磁贴进入主界面。VPN 通知折叠时显示实时上下行速率，展开后显示本次隧道的累计流量及底层网络的 IPv4、IPv6 地址。ColorOS 流体云的呈现取决于 ROM 与系统设置。

### Android Root 与 Tailscale

Root 接管不占用 Android VPN 槽位。在「高级配置」启用前，应用通过 `su` 验证 UID 0 并检查防火墙能力。支持 eBPF 的内核使用随 APK 安装的固定分类器，挂接不可用时使用等效的 iptables 网段规则。[eBPF 分类器源码](android/app/src/main/rust/arcadia_bpf.rs)

TCP 重定向排除本机、局域网、`100.64.0.0/10`、ArcadiaPlus 和可识别的 Tailscale UID。`tun+`、`tailscale+`、`wg+` 接口及 Tailscale 自身的 DNS 路径保留给原隧道。使用 Tailscale 出口节点时，经该隧道的公网流量也会绕过 Root 代理。

严格 DNS 将其余 IPv4 UDP/TCP 53 重定向到 Corduit 回环监听器，阻断未经接管的 IPv4 和 IPv6 53、853 流量，同时允许内核使用加密上游。缺少双栈过滤能力时启动失败。其他 IPv6 和 UDP 流量使用系统路由。修改 Root DNS 后需要重连。

应用在安装规则前写入清理记录。结束应用任务时先解除重定向，再关闭监听器。进程意外结束时，Root 辅助进程在应用连接断开后清理防火墙规则和 eBPF pin。若清理未完成，重新打开应用会重试，期间暂停普通 VPN 接管。

重新打开应用且 Root 授权可用时，会恢复退出前正在运行的 Root 接管。手动断开会保留 Root 选项，供下次手动连接使用。API 35 模拟器已验证 eBPF 重定向、DNS 回环、断开后的 TCP 恢复和测试 VPN 的路由豁免。真机 Root 管理器和实际 Tailscale 会话仍需设备验证。[测试方法与证据](docs/routing-and-android-validation.md#root-与其他-vpn)

## 应用更新

客户端按发行清单选择平台安装包，校验发行标签、产物名和 SHA-256 摘要后移交系统安装程序。发行页链接是独立操作。

| 平台 | 安装方式 |
| --- | --- |
| Windows | 已通过安装程序部署的版本打开本地安装程序，并正常退出应用。便携版使用本地 ZIP 手动替换 |
| Linux | Debian 安装版将 `.deb` 交给 PackageKit。压缩包安装提供本地产物路径 |
| macOS | 使用系统安装程序打开 `.pkg`。也可通过 DMG 中的应用程序手动替换 |
| Android | 优先选择与运行架构匹配的 ARM Release 包，旧版清单可回退至通用包。系统安装程序要求签名匹配且 `versionCode` 更高 |
| iOS | 若发行页提供 Ad Hoc IPA，在 Mac 上用 Apple Configurator 安装到描述文件已登记的设备。按设备提示开启开发者模式。应用内不直接安装 IPA |
| HarmonyOS NEXT | 通过对应的分发渠道或 DevEco 安装已签名的 HAP。应用内显示发行信息与安装说明 |

实际可用的安装包取决于该版本的构建和签名配置。[发行页](https://github.com/blueokanna/ArcadiaPlus/releases)、[HarmonyOS 签名与安装](ohos/README.md)

## 配置更新与出口诊断

应用在启动和运行期间按各订阅的刷新间隔检查更新，运行期间每 15 分钟检查一次到期规则。首次确认免责条款后，Android 会登记周期为 24 小时的后台规则更新任务，由系统在网络可用时调度。规则内容变化后，运行中的服务热重载。离线启动、下载失败或服务器返回 `304` 时，应用会核对缓存文件的内容摘要。缺少有效的必需规则时显示错误。

出口卡接近可视范围时开始查询，离开首页或滚出预取范围后取消未完成的请求。停机时直接查询，Android 严格模式使用加密解析。运行时查询经过已确认的 HTTP 监听器，接管状态不明确时暂停。查询服务可看到请求的出口地址，补充查询可能使用 IPQuery、ipify 和 IP.SB。分流下各目标可能使用不同出口。[CheckIP](https://checkip.com/)

出口 IP 卡分行显示 IPv4 和 IPv6。长地址支持横向滚动和完整复制。卡片按可用数据展示位置、网络用途、ASN、归属、置信度、来源和时间。多源聚合标为综合风险，单源结果标为单源风险。Human/Bot 比例对应 Cloudflare Radar 在该 ASN 观察到的 HTTP 请求。缺少评级时显示未评级状态。

点阵地球参考 [Roughly Here](https://roughlyhere.com/)，使用 [Natural Earth 陆地数据](https://www.naturalearthdata.com/about/terms-of-use/)离线绘制。脉冲光点标出出口 IP 的估计位置。弧线按实测上下行速率表示流量方向和强度，边缘端点仅作示意。宽度允许时可横向拖动地球，松手后保持当前位置。

活动连接与连接列表使用同一跟踪器。累计建连数、待回收的 UDP 映射与 TCP 半连接不计入活动数。Windows 回环测试中，2,016 条 SOCKS5 连接分批关闭后，活动数依次为 2,016、1 和 0。参见[设备验证与复测步骤](docs/routing-and-android-validation.md)。

Android VPN 断开后，系统恢复正常路由。Corduit 0.4.8 在发往 HTTP 代理的 `CONNECT` 请求和 `Host` 请求头中为 IPv6 字面地址保留方括号。Windows 在清理 TUN 时保留用户选择的代理模式。

导入时，应用检查规则引用的出口和规则集是否已声明。更新订阅或手动保存配置时，应用会将变更后的配置及其规则集交给内核校验。校验或保存失败时保留原配置、流量信息和规则缓存。编辑期间若订阅内容发生变化，应用会阻止旧草稿覆盖新版。

### 协议与监听

「关于 → 支持的协议」按当前内核版本列出出站协议及其变体。目录按首字母分组，名称随可用宽度换行，组标始终与该组首项相邻。

<details>
<summary>Corduit 0.5.3 协议表、监听、多跳与规则格式</summary>

使用内置字体与 Corduit 0.5.1 运行[布局测试](test/sniffer_age_test.dart)时，412 dp 宽度下的目录高度由 956 dp 降至 522 dp。320 dp 宽度、2 倍字号下，目录高度由 2,797 dp 降至 1,770 dp。测试同时检查名称顺序、完整性与布局边界。[四组尺寸与界面预览](docs/images/README.md#settings--设置)

| Corduit 0.5.3 | 配置支持 |
| --- | --- |
| 代理出站 | AnyTLS、GOST Relay、Hysteria v1/v2、Mieru、ShadowQUIC、Shadowsocks 2017 与 2022、ShadowsocksR、ShadowTLS v1–v3、Snell v3–v6、SSH、Sudoku、TCP Relay、Trojan、TUIC v4/v5、VLESS（含 Vision 与 XUDP）、VMess |
| HTTP 与 SOCKS 出站 | HTTP/HTTPS CONNECT、MASQUE CONNECT-IP 与 CONNECT-UDP、NaiveProxy HTTP/2 与 HTTP/3、SOCKS4/4a/5 |
| VPN 与组网出站 | AmneziaWG、AnyConnect CSTP、EasyTier、GlobalProtect GPST、IKEv2、OpenVPN、SSTP、Tailscale、Tsubasa v2（IP）、WireGuard |
| 路由 | `DIRECT`、`REJECT`、`rematch`、手动选择、URL 测试、故障转移、负载均衡、智能选择与有序多跳 |
| 本地监听 | GOST Relay、HTTP、混合代理、Shadowsocks、Snell、SOCKS5、TLS 检查、Trojan、VLESS。REDIRECT 和 TPROXY 适用于 Linux 与 Android |

**外部控制器**用于管理代理。使用控制面板时，在「设置 → 基本配置 → 外部控制」中同时设置监听地址（例如 `127.0.0.1:9090`）和密钥，或在同一份 Clash 配置中声明 `external-controller` 与 `secret`。密钥应为非空字符串，仅允许 `0x21` 至 `0x7E` 的可见 ASCII 字符。纯数字密钥在 YAML 中需加引号。仅填写端口或使用 `:端口` 会监听所有 IPv4 接口。

本地设置指定控制器地址后，应用只读取同一处的密钥。地址无效、密钥缺失或格式错误时，应用会在转换警告中标明控制器已停用，HTTP、SOCKS 和混合代理仍按配置启动。修改控制器地址或密钥后，请停止并重新启动代理服务。

通过本地文件选择器导入含 `listeners` 或 `inbounds` 的配置。每个监听项声明 `type`、唯一的 `tag` 或 `name`、`listen` 地址与 `port`，默认监听 `127.0.0.1`。协议选项直接写在监听项内。非回环绑定需要启用「允许局域网连接」。HTTP、SOCKS5、混合代理和 TLS 检查的局域网绑定还需要入站凭据。REDIRECT 与 TPROXY 依赖宿主转发规则和内核权限。TUN 由系统接管入口启动。[Corduit 配置规范](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Configuration.md)

AnyConnect 使用 `anyconnect` 或 `cstp`，`cookie` 填写 `webvpn` 的原始会话值。GlobalProtect 使用 `globalprotect` 或 `gpst`，分别填写 `username` 和原始 `authcookie`。网关登录和续期在客户端外完成。两种出站均在提交凭据前校验网关证书。配置导出包含会话凭据。[网关传输参数](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.zh-CN.md#anyconnect-cstp)

规则模式下，Corduit 对私网、回环和链路本地 IP 采用直连，命中拒绝规则时拒绝。访问 SSL VPN 网关内的服务时，在代理请求中保留域名，并用域名规则选择该隧道。网关提供 DNS 时，隧道使用该 DNS 解析并检查协商的路由。[协议验证](docs/routing-and-android-validation.md#2026-12-28-协议适配与内存复测)

SOCKS4a 可用 `udp-over-tcp: true` 转发 UDP，`udp-over-tcp-version` 须与服务端一致。在订阅中配置 OpenVPN 控制通道保护时，须内联 `tls-auth` 或 `tls-crypt` v1 密钥。[OpenVPN 控制通道](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.zh-CN.md#openvpn-控制通道)

NaiveProxy 强制校验 TLS 证书。`naive+https` 使用 HTTP/2，`naive+quic` 使用 HTTP/3。客户端支持填充类型 1 和 0，也兼容仅返回 `Padding` 的旧版服务端。类型 1 在收发两个方向各处理前 8 条记录，随后传输原始字节。

MASQUE 默认协商 HTTP/2 或 HTTP/1.1。可用单项列表 `alpn: [h2]` 或 `alpn: [http/1.1]` 限定协议。代理使用 IP 地址时须用 `sni` 指定证书名称。两种节点均校验证书。

- `masque` 和 `connect-udp` 仅转发 UDP，不提供 HTTP 测速。可用 `alpn: [h3]` 选择 HTTP/3。双方启用 HTTP/3 数据报时，单包 UDP 载荷最多 1,150 字节，另受对端限制。未协商数据报时使用 Capsule。DNS 上游的 `masque://` 仍使用 HTTP/1.1。
- `connect-ip` 转发 TCP 和 UDP，可经隧道进行 HTTP 测速。代理须分配地址并通告目标路由。IPv4 和 IPv6 分别建隧道，内层 MTU 为 1,280 字节。UDP 关联复用已选地址和源端口，内核逐包检查路由。路由只在进程内生效。Corduit 0.4.8 已与 Xray 26.11.9 的 HTTP/2 服务端完成双栈回环互通。暂不支持 HTTP/3。

`type: relay` 按 `proxies` 顺序连接 2 至 8 个互异的静态节点。首跳可使用 Hysteria、WireGuard、CSTP、GPST 等独立建连的传输。IP 隧道要求第二跳使用兼容的单播 IP。后续跳使用普通 SOCKS5、HTTP CONNECT、无插件的 Shadowsocks 2017/2022 等基于流的传输。UDP 转发要求末跳支持 UDP-over-TCP。策略组可设 `disable-udp: true`。节点页显示跳序和端到端延迟。[多跳约束](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.zh-CN.md#故障切换与多跳代理)

WireGuard、IKEv2、SSTP、Tailscale 和 EasyTier 节点通过隧道内的 TCP 会话访问 HTTP 测速目标。WireGuard 可分别用 `ip` 和 `ipv6` 声明双栈内网地址，TCP 与 UDP 共用握手和会话。IKEv2 支持 PSK、证书和 EAP-MSCHAPv2，SSTP 支持 PAP、MS-CHAPv2 和 EAP-MSCHAPv2，Tailscale 支持控制面与静态 WireGuard 对端，EasyTier 支持普通和 `secure-mode` 组网。

配置 `ss-opts` 的 ShadowTLS 节点及使用 `shadow-tls` 插件的 Shadowsocks 节点支持 HTTP 测速。Shadowsocks 2022 使用定长 Base64 密钥。AES 套件支持在用户密钥之前配置 SIP023 身份密钥。[Shadowsocks 2022](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/wiki/Transports.zh-CN.md#shadowsocks-2022)

TUIC 使用 NewReno。Hysteria 2 的 `up` 限制单连接发送的新 TCP 与 UDP 载荷速率，`down` 向服务端通告接收速率，单位为 Mbps。Mieru 通过 TCP 承载 UDP。SSH UDP 依赖服务端 TUN 转发。Snell v6 要求两端使用相同的 `mode`，`unsafe-raw` 传输明文。

订阅和自定义规则可混用字符串与结构化动作，例如 `{match: 'NETWORK,udp', action: route, outbound: datagrams}`。`route` 必须指定已有出口，`direct` 和 `reject` 不接受 `outbound`。`match` 支持逻辑组合及规则集引用，`no-resolve` 仅适用于目标地址段、`GEOIP` 和 `RULE-SET`。本地规则优先，首次匹配生效。

订阅和自定义规则支持内联 `WASM,<模块十六进制>,<出口>`。可在 `wasm-scripts` 声明复用模块，通过 `SCRIPT,<名称>,<出口>` 调用。`SUB-RULE` 进入 `sub-rules`，未命中时继续匹配当前表的下一条规则。`rematch` 更新 `target-rematch-name` 或 `target-sub-rule` 并重新选路，后续规则可通过 `REMATCH-NAME` 匹配该名称。内核将各表的 WebAssembly 模块合计限制为 64 个、4 MiB。[路由谓词接口](https://github.com/blueokanna/Corduit/blob/main/wiki/Profile-Workflows.zh-CN.md)

外部 sing-box SRS v1–5 规则集可使用 `format: srs` 或 `format: binary`，省略格式时按 `.srs` 路径、URL 或文件签名识别。复合条件使用 `behavior: classical`。`domain` 和 `ipcidr` 仅接受相应的单一条件。单个文件上限 32 MiB，最多 2,097,152 个计数条目。校验失败保留最近一次有效版本。

文本和 YAML `payload` 中的 `classical` 条目支持进程名与路径、端口范围、网络协议、主机名类型以及 `AND`、`OR`、`NOT` 组合。条目只写匹配条件，出口由引用它的 `RULE-SET` 指定。常规列表逐行读取，复杂 YAML 交给完整解析器。最多同时下载三个规则集，解码和索引校验依次执行，结果保留配置声明顺序。

Android 在原生工作线程上分块读取至少 128 KiB 的简单域名列表。达到 32,768 条后，直接生成 SRS v1 索引，只将条数与 SHA-256 摘要返回 Dart。复杂 YAML、通配符和混合规则从文件开头重新解析。新文件通过校验后才会替换缓存。

HLS 下载应分别检查播放列表与媒体分片域名。Fake-IP 有助于保留共享 CDN 地址背后的域名，但不能恢复应用自带 DoH 或缓存真实 IP 中隐藏的域名。相关边界与测试方法见[分流验证记录](docs/routing-and-android-validation.md)。

</details>

## 界面布局与渲染

「设置 → 界面字体」提供系统字体、HarmonyOS Sans、HarmonyOS Sans 与 Google Sans Flex 混排，以及导入字体。混排用 HarmonyOS Sans 显示中文，Google Sans Flex 显示其覆盖的外文与数字。可导入 TTF、OTF 或含这些字体的 ZIP 包。源文件上限为 16 MiB，ZIP 解压后的字体总量上限为 48 MiB。字体选择和导入文件保存在本机。随附 HarmonyOS Sans 源自华为官方字体包。 [字体来源](https://developer.huawei.com/consumer/cn/design/resource-V1/) · [许可协议](assets/fonts/LICENSE-HarmonyOSSans.txt)

底部导航和宽屏侧栏依次为「首页、代理、配置、请求、设置」。点按或拖动可切换页面，底栏默认以暖橙色突出当前页。「请求」提供连接详情和 DNS 查询记录。运行日志位于「设置 → 查看日志」。

首页依次展示 Corduit 控制、快捷操作、服务状态、流量统计、出口 IP 评估和网络测速。右上角的「首页布局」可调整卡片显隐和间距。舒展模式间距为 12 dp，紧凑模式为 8 dp。

布局回归覆盖 320 dp 双倍字号、手机、平板和宽屏窗口，并检查长 IPv6 地址展示与完整复制。[首页布局测试](test/dashboard_ui_test.dart) · [双栈出口测试](test/checkip_test.dart)

Windows 主导航切换时只挂载当前页面，滚动位置单独保存。启动时向 Flutter 引擎请求高性能 GPU，实际选用的适配器取决于 Windows 和显卡驱动。节点和策略组按需构建，旗帜由本地图形资源渲染。

Android 显式启用硬件加速和 Impeller。Release 由 Flutter 引擎根据系统版本、设备与驱动能力选择 Vulkan 或 OpenGL ES。运行后端以对应进程启动日志中的 `Using the Impeller rendering backend` 为准。系统声明支持 Vulkan 仅表明设备具备相应能力。

「设置」中的「添加配置布局」和「节点布局」可分别选择自动、列表或网格。添加配置面板可导入 URL、文件、剪贴板、二维码及 WebDAV。嗅探表单与「生成Age密钥」页根据窗口尺寸和字号重排。菜单、选择状态及按钮按压采用 Material 3 Expressive 形状、状态色和弹簧动画，并遵循系统的减少动态效果设置。

选定配置后即可在「代理」页测试当前组，或长按节点单独测试，无需先连接 VPN。探测使用当前组的地址与超时，应用中显式设置的测速地址优先。最多同时探测四个节点。失败时显示超时、DNS、证书或 HTTP 状态等原因。嵌套组沿当前选定的线路探测，代理链显示端到端延迟。手动选择组完成整组测试后，可点按「最低延迟」切换至响应最快的成员。延迟相同时优先显示配置中靠前的节点。

### 主题、背景与导航

<details>
<summary>动态配色、壁纸、导航材质与内存策略</summary>

**设置 → 主题风格 → 自定义色彩** 支持拖动色相、饱和度和明度滑杆，输入 `#RRGGBB` 或六位十六进制色值，也可分别填写 0–255 的 RGB 分量。预览、滑杆和有效输入实时同步。保存时才生成亮色与暗色的 Material 3 Expressive 配色，取消编辑会保留原主题。[取色器预览](docs/images/README.md#settings--设置)

动态配色支持系统色、桌面壁纸色和各占 50% 的混合色。开启后，预置主题与自定义色暂时锁定，已保存的基色仍然保留。Android 读取系统提供的壁纸色，Windows、macOS 和 GNOME 从桌面图片取色，应用内壁纸可作为后备来源。图片取色使用长边不超过 32 像素的缩略图。

**设置 → 壁纸** 提供空白、Material 3 Expressive 和自定义图片三种背景。默认背景包含两组反向旋转的渐变花瓣，预览和页面共享 32 秒的变形周期。可选择花朵、八叶草、十二瓣或四叶草作为起始形状，关闭「动态变形与旋转」后固定显示所选形状。切换背景会保留已导入的图片及其裁剪、缩放、模糊与调光设置。删除壁纸仅移除应用保存的副本。

图片背景使用随配色调整的对比度保护层，菜单和模态面板采用实色表面。源图上限为 16 MiB、16,777,216 像素及 8,192 像素长边。应用保存长边不超过 1,536 像素的单帧 PNG。窗口背景和构图预览共享解码帧。当两处都不再使用该尺寸时，应用移除对应的图片缓存。

| 壁纸模糊强度 | 常规解码长边上限 | 最低缓存预算下的长边上限 |
| --- | ---: | ---: |
| σ < 8 | 1,536 px | 768 px |
| σ ≥ 8 | 768 px | 512 px |

**设置 → 导航栏外观** 提供可拖动的实时预览。底栏和侧栏支持五种材质。默认的 Material 3 Expressive 底栏采用悬浮胶囊，列表可在其下方滚动，末项留出完整的操作空间。底部间距可调，五种材质均支持自定义壁纸。[玻璃与实色材质对比](docs/images/README.md#android-15)

| 材质 | 背景处理 |
| --- | --- |
| Material 3 Expressive（默认） | 不透明底栏与圆润图标，选中项使用主题第三色调的胶囊指示器。默认主题为暖色，无背景滤镜 |
| Liquid Glass | 胶囊实时模糊背景，胶囊与移动指示器各自通过片元着色器产生边缘折射、色散和高光。着色器尚未就绪或不可用时保留局部高斯模糊和高光 |
| 高斯模糊 | 胶囊在圆角边界内采样背景。选中项对下方的胶囊独立应用一半的 σ。设为 0 时关闭模糊 |
| Aero Glass | 两层分别应用高斯模糊和饱和度矩阵，叠加渐变反光 |
| 实色 | 使用不透明主题色，关闭背景滤镜 |

模糊强度 σ 可设为 0–32，默认为 12。着色强度和指示器弹性分别默认为 35% 和 70%。底部胶囊与安全区的额外间距可设为 0–96 dp，默认为 12 dp。短屏会限制上移距离，列表末尾留白和悬浮按钮位置随导航栏高度调整。竖屏平板使用底部导航。宽屏桌面和横屏平板默认显示侧边导航，可开启「宽屏使用底部导航栏」。桌面侧栏图标圆角为 12 dp。系统高对比度模式下使用实色导航和静态花瓣。

拖动时指示器跟随指针，依次照亮经过的项目。松手后吸附到最近项并执行与点按相同的导航操作。取消手势时指示器回到当前页面。系统启用减少动态效果时，指示器直接定位，花瓣停止变形与旋转。二级页面共享路由过渡时间线，选择菜单随所属页面关闭。[Android 拖动、松手与点按对照](docs/images/README.md#drag-and-release--拖动与松手)

Android 和 iOS 的按压、选项切换及主动滚动反馈交由系统触感接口处理。应用失去焦点但仍可见时，包括视频小窗覆盖场景，当前页面的流量统计持续刷新。窗口不可见时暂停界面采样和动画，重新可见时立即恢复流量采样。原生代理继续处理流量，Android 通知栏在屏幕亮起时独立刷新。

移动端图片缓存上限为 6 MiB、32 项，桌面为 12 MiB、64 项。RSS 达到 135 MiB 时缓存减半，达到 240,000,000 字节时缩至 1 MiB、8 项，并清除可回收的图像。导航胶囊保留所选材质，指示器复用胶囊的滤镜结果。RSS 低于 215,000,000 字节时解除第二级限制。大规则集构建前会主动缩减缓存。

系统报告内存压力时，导航栏暂用实色，花瓣和地球动效暂停。双栈地址查询继续执行，跳过额外的风险和 ASN 详情请求。前台连续两次采样未收到新警告后，材质和动效自动恢复。窗口隐藏时释放壁纸图层和缓存图片，暂停采样。

Android 的界面复用一个 Flutter 引擎。日志、连接、DNS 查询和规则页被其他页面覆盖后停止轮询。Rust 负责连接排序、日志级别和 DNS 查询筛选、规则搜索。界面每次最多读取 20 条记录。规则页随滚动位置替换缓存，可浏览第 5,000 条以后的规则。DNS 面板在最近 80 条记录中搜索。节点元数据由后台 isolate 从磁盘读取，离开代理页时释放元数据和仅用于探测的内核实例。依赖规则索引的 DNS 配置仍需加载完整配置后测速。

对于可索引的配置，Android 先分块校验完整文件，再将省略规则的预览交给代理列表和无需分流规则的离线探测。VPN 启动和实际分流始终读取完整配置。PLK110 上的十万条合成规则测试中，完整解析耗时 258–314 ms，预览耗时 4.6–9.5 ms。两种方式各测两次，进程峰值 RSS 增量分别为 42.0–43.6 MB 和 0.39–0.79 MB。[测量范围与逐轮读数](docs/benchmarks/2027-01-01-probes-and-previews.json)

</details>

### 首页组件与帧预算

首页按导航栏、安全区和系统字号计算可用宽度，内容最宽 1,480 dp。宽屏分三行并排显示内核与流量、快捷操作与服务状态、出口评估与测速。窄屏或放大文字时自动切换到单栏，隐藏的卡片不占位。内核按钮用弹簧动画过渡圆角，下载与上传分别使用主色和第三色，底部列出直连与代理的会话累计量。

<details>
<summary>32 项服务检测、测速路径与公共节点</summary>

**服务状态**收录 32 项，分为常用、影音与游戏、社交与通信、搜索与开发。常用组包含 Disney+、Google、GitHub、Gemini、Claude、Muse AI、YouTube 和 ChatGPT。点按图标检测单项，标题右侧测当前组，分组菜单可检测全部。每格仅显示图标与首个 HTTPS 响应头的延迟。工具提示提供服务名、HTTP 状态或连接错误，屏幕阅读器在同一个按钮上读取这些信息并可触发检测。[服务端点](lib/src/services/dashboard_services.dart) · [图标来源](assets/service_marks/SOURCES.md)

服务检测计入 DNS、连接与 TLS 握手时间，HTTP 4xx 和 5xx 也会记录延迟。结果仅反映检测地址在当前路径上的可达性。每项限时六秒，最多同时检测三项。内存紧张时，已发出的请求继续执行，剩余项目逐项检测。系统弹窗暂时取得焦点时，只要首页可见，检测就会继续。离开首页或隐藏应用会取消检测，切换路径还会清除旧结果。

**网络测速**位于首页末尾。点「直连测速」可直接测速。代理运行时点「代理测速」，有多个可用 TCP 出站时可搜索并选择线路。两路分别保留结果，各用同一条 HTTPS 连接查询出口、下载 8 MiB、上传 2 MiB。页面分别显示 Cloudflare 节点城市、机房代码和实际出口的 IP、运营商与城市。接口未返回的字段留空。同一台设备的两条路径有可能共用出口。[真实内核联调](test/core_speed_live_test.dart)

如果代理节点仅能通过 IPv6 访问，可在配置的 `dns.proxy-server-hosts` 中将其域名映射到单个 IPv6 地址。此设置只影响节点拨号。启用「覆盖 DNS」后，应用会忽略配置文件中的映射。使用域名查询 AAAA 时还需允许 IPv6 解析。[DNS 导入测试](test/dns_startup_policy_test.dart)

「当前路由」在内核停机时直连，启动后经本地 HTTP 或混合监听器按规则转发。自动模式先测 HTTPS 首响应延迟，再从响应最快的节点中选取最多三个，逐个下载至多 1 MiB，优先使用样本下载速率最高的节点。下载失败时依次尝试其他节点。手选后仅在指定服务器上测试带宽。采样、重试和正式测速合计最多下载 12 MiB、上传 4 MiB。公共节点缺少出口信息时，应用会单独查询并标注来源。

捷克、日本和美国的 LibreSpeed 节点支持双向测速。俄罗斯 Intercon、阿里云和清华镜像提供下载测试。可在「设置 → 高级配置」添加自托管的 HTTPS LibreSpeed 节点。上传不可用时保留下载读数。离开首页、失焦、收到系统内存告警或切换路径会停止带宽测试。

| 元件属性 | 规范 |
| --- | --- |
| 色彩 | 使用 Material `ColorScheme` 容器与前景色。内核与应用内存分别使用主色和第三色 |
| 字阶 | 首页标题 29 sp、字重 800，内核标题 22 sp、字重 700，分区标题 18 sp、字重 600。读数使用等宽数字 |
| 形状与间距 | 卡片圆角 28 dp，标准间距 12 dp，紧凑间距 8 dp。窄屏卡片内边距为水平 14 dp、垂直 12 dp，宽屏为 16 dp |
| 层级 | 卡片采用色调层级和零额外投影。交互状态由 Material 按钮处理，布局随字号和可用宽度换行 |

</details>

内存读数在窗口可见时立即刷新，之后每 3 秒同步采样。左侧为本进程 Rust 分配器记录的存活分配量，右侧为进程 RSS 减去该值的估算。两项均按 **300,000,000 字节**的整进程目标绘制。分配量与驻留页口径不同，读数缺失或差值为负时显示 `—`。HarmonyOS VPN 扩展运行在独立进程中，需单独测量。

内存目标用于调节缓存和视觉效果。服务启动不受固定 RSS 阈值限制。窗口隐藏后停止采样并释放闲置图像缓存。若恢复导入字体前系统已发出内存告警，本次启动使用系统字体，保留导入文件和偏好。

系统刷新率决定界面构建和栅格化的单帧预算。持续超预算时，花瓣和出口标记降至每秒更新 10 次，旋转与脉冲周期保持不变。入场和面板动画最长为 160 ms，导航只保留一层不超过 σ 8 的模糊。Liquid Glass 暂停折射并保留高光。帧耗时恢复稳定后，材质和动效恢复正常。内核启停期间暂停花瓣，系统的减少动态效果设置始终有效。

Flutter 平台嵌入层决定当前设备可用的 Vulkan、OpenGL ES 或 Metal 后端。Android `VpnService.Builder.establish()` 提供虚拟网卡的文件描述符，Corduit 在用户空间读取报文并通过原生套接字转发。Android 的网络共享硬件卸载面向调制解调器与 Wi‑Fi 或 USB 之间的流量，当前 VPN 路径没有可验证的 NPU 卸载接口。[Impeller](https://docs.flutter.dev/perf/impeller) · [Android VpnService](https://developer.android.com/reference/android/net/VpnService) · [Android 网络共享卸载](https://source.android.com/docs/core/data/tethering-offload)

<details>
<summary>历史构建与早期导航测试</summary>

### Corduit 0.5.2 相邻源码联调记录

[Windows x64](docs/routing-and-android-validation.md#windows-x64-的实际代理路径) 上，Flutter 全套通过 768 项，跳过 14 项。默认和全特性 DLL 各通过 57 项原生联调。测试从实时连接中核对 Shadowsocks、Snell 和直连路径，并在四种窗口宽度下检查内核版本切换后的协议目录。

[HarmonyOS ARM64](docs/routing-and-android-validation.md#harmonyos-arm64) 未签名 Release HAP 通过 VPN 扩展、桥接库和资源检查。Windows 宿主上的 Flutter-OHOS 专项测试通过 189 项，跳过 1 项。真机授权和 VPN 流量仍待验证。

### 玻璃导航早期构建记录

Windows 静态分析通过，110 项 Python 测试全部通过。全量 Flutter 回归 746 项通过、5 项跳过。跳过项依赖外部规则快照、Quantumult X 语料或在线索引。原生回环测试覆盖窗口失焦但可见、隐藏和恢复可见时的流量采样。界面测试覆盖 320 dp 宽度、2 倍字号、减少动态效果、高对比度、内存压力、手势取消与偏好写入失败后的回滚。

[导航对比度测试](test/navigation_appearance_test.dart)在最低着色强度下，使用默认主题和三种自定义基色，分别在纯黑和纯白背景上采样亮色和暗色主题。四种材质的标签配色与对应背景的最低采样对比度为 **4.65∶1**。结果限于所测主题、位置和渲染环境。

Ubuntu 24.04.5 LTS x64 虚拟机完成 Linux Release 构建，149 项界面与服务测试、15 项路由测试通过。其中 13 项内存策略测试在调整测试计时器的清理逻辑后再次通过。独立执行器和 Xvfb 窗口启动检查通过。窗口测试使用软件 GL，无障碍总线不可用，尚未验证 Linux 硬件加速和屏幕阅读器。

该历史版本的 HarmonyOS 兼容工程通过静态分析和 341 项定向回归，跳过 1 项依赖宿主原生库的测试。未签名 ARM64 HAP 通过文档通道、VPN 扩展、Rust 桥接和资源检查。当时的 Apple 平台验证仅覆盖 Swift 语法检查和 `Info.plist` 解析。

Android ARM64 和 x64 Release 隔离测试包均通过签名、JNI 导出与 16 KiB 对齐检查。41 项 JVM 测试全部通过，Release Lint 报告 0 个错误、18 个警告。警告涉及资源、平台兼容性、动态库加载和 API 使用等。

此前在 PLK110（Android 17，API 37）上验证过一版 ARM64 隔离测试包。在 1272 × 2772、560 dpi 下，底部五个导航按钮的无障碍边界相邻，最短边为 65.43 dp。Android 振动服务的一次历史快照记录了该包已完成的 27 次 `SEGMENT_FREQUENT_TICK`、14 次 `SEGMENT_TICK` 和 1 次 `CONFIRM`。这些记录仅能确认系统执行了触感请求。

#### Android 15 模拟器

两次 x86_64 测试均启用宿主机图形加速。第一次关闭模拟器的 Vulkan 功能，Release 包使用 Impeller OpenGL ES。第二次启用模拟器的 Vulkan 功能，仅在独立的 Profile 包中指定 `ImpellerBackend=vulkan`。应用启动日志确认使用 Impeller Vulkan，模拟器识别到 NVIDIA RTX A4000 Laptop GPU。构建模式与模拟器设置均有差异，内存读数不能用于比较后端开销。

| 采样项 | Release · OpenGL ES | Profile · Vulkan |
| --- | ---: | ---: |
| Liquid Glass σ 从 0 调至 16，预览区变化像素 | 115,049 | 116,265 |
| 同次调整，底部导航变化像素 | 143,420 | 143,531 |
| 首次滑动期间，导航区域相对初始画面的变化像素 | 96,320 | 96,711 |
| 动态花瓣预览，间隔 2 秒的变化像素 | 20,734 | 22,625 |
| 告警前 PSS / RSS，单次采样 | 112,703 KiB / 223,504 KiB | 202,381 KiB / 306,824 KiB |

两版均通过系统文件选择器导入 960 × 540 的 PNG，并完成四种材质切换。上调底部间距后，「设置」按钮下缘从屏幕第 2,165 行移至第 2,046 行，冷启动后位置与 Aero Glass 选择均保留。在 950 × 430 像素的壁纸预览区内，静态四叶草间隔 1 秒的两帧完全一致。切换至空白背景后再选回原图，预览区与首次导入时逐像素一致。

两版在三轮滚动返回顶部后，928 × 174 像素的导航区域均与初始画面一致。注入 `RUNNING_LOW` 告警后，导航栏暂时切换为实色，11 秒后恢复到初始画面。文件选择器返回后间隔 11 秒取样，两个 Release 版本修复前后的帧间差异从 153,829 个像素降至 0。Vulkan Profile 的帧间差异也为 0。[滚动、内存告警与选择器返回对照](docs/images/README.md#scrolling-and-recovery--滚动与恢复)

另用独立的[着色器测试](docs/images/README.md#android-shader-test--android-着色器测试)测量折射。两次测试均启用模拟器的 Vulkan 功能。启动日志显示，Release 自动选择 OpenGL ES，指定后端的 Profile 使用 Vulkan。逐层开关折射滤镜并交换背景色块后，胶囊下缘的红蓝通道差变化量分别在 **3,866** 和 **3,862** 个像素处反向，指示器下缘均为 **553** 个像素。关闭模糊后，两层的第 16、44、72 行色块边界均移至第 15、44、73 行。中心保持不变，上下边界各向外移动 1 像素。

Release 包另行验证了取色器的交互。开启动态配色后，预置主题与自定义色均不可选。关闭动态配色后，拖动色相滑杆使 `#19A873` 变为 `#19A8A8`。输入 256 时保存按钮禁用。输入 RGB `(25, 168, 115)` 后，色值恢复为 `#19A873`，保存并重启后仍保留该颜色。切换到首页时，主题模式菜单随设置页关闭。

Release 包通过混合代理端口传输本地 HTTP CONNECT 流量。视频画中画覆盖期间，首页下载总量从 1.6 MB 增至 3.2 MB。按下系统主屏幕键后，VPN 保持连接，通知栏的隧道下载总量从 861 B 增至 1.1 kB。返回应用时，首页显示 9.3 MB。首页和通知栏分别统计代理流量与隧道流量，两个计数器的统计范围不同。[构建校验值与验证范围](docs/benchmarks/2026-12-29-navigation-effects.json)

</details>

### 规则与地理位置数据缓存

Android 原生工作线程负责暂存应用私有目录内的规则文件、计算缓存摘要，并流式处理大型简单域名列表。其他本地文件由 Dart 后台隔离区读取。两条路径均复用不超过 64 KiB 的读取缓冲区，校验初始大小和累计字节数。复杂 YAML 交由完整解析器处理。简单域名列表达到 32,768 条后分块编译为 SRS v1。Windows 与 HarmonyOS 在一次 UTF-8 编码过程中计算回滚快照的摘要并压缩内容。

MRS 和 SRS 暂存文件按 SHA-256 摘要查找缓存。缓存未命中时，桥接层交付文件路径，由原生工作线程读取最多 32 MiB 并校验格式、行为类型和条目数。规则服务按摘要、格式和行为类型缓存最多 64 个已经验证的条目数。发布前校验目标文件，损坏的副本由已验证的内容替换。

Windows 和 Linux 可直接打开安装目录中的 GeoIP 文件。Android 7.0（API 24）及以上版本在后台用 64 KiB 缓冲区核对本地数据库与 APK 条目的长度和 CRC32。内容一致时复用已有文件。检测到等长更新或文件损坏时，应用先校验并同步同一目录下的临时文件，再通过 `rename(2)` 原子替换数据库。替换失败时保留原文件。标准 APK 路径无需将整份数据库载入 Dart。基础 APK 缺少该条目时，应用改用 Flutter 资源加载器。Corduit 负责校验数据库格式。

## 性能实测

### 配置写入

配置原文、提供器快照和 WebDAV 上传按块编码 UTF-8，每块最多 16,384 个 UTF-16 代码单元。在 Windows x64 上用独立的 Dart AOT 进程写入并同步 16 MiB 文件，每组运行六次。下表为中位数，峰值增量指写入前后 `ProcessInfo.maxRss` 的差值。每次写入后均逐段核对全文。测试不含配置解析和网络传输。[复测程序](scripts/benchmark_profile_write.dart) · [24 次原始读数](docs/benchmarks/2027-01-01-profile-write.json)

| 输入 | 整份写入峰值增量 | 分块写入峰值增量 | 整份耗时 | 分块耗时 |
| --- | ---: | ---: | ---: | ---: |
| ASCII | 16.86 MB | 0.41 MB | 95.7 ms | 166.3 ms |
| 中文和表情符号 | 37.04 MB | 3.79 MB | 86.9 ms | 117.7 ms |

### Windows x64 Release 规则加载与内存告警

`1.1.5+4` 使用[独立测试程序](scripts/verify_memory_budget.dart)加载 150,001 条合成域名规则。每次启动一个新进程，六轮均命中全部 16 个并发回环请求。其中三轮在启动代理后注入内存告警，图片缓存上限降至 1 MiB，代理继续运行。主机未限制可用内存。另三轮回环测速均识别 HTTP 503，250 ms 的超时测试分别在 251、249、261 ms 返回，退出测速和规则页面后均释放了内核。[逐轮测量与构建摘要](docs/benchmarks/2027-01-01-dev-release.json)

| 场景 | 进程峰值 RSS（MB，逐轮） | 峰值中位数（MB） |
| --- | --- | ---: |
| 规则加载与转发 | 205.60 / 184.34 / 184.76 | 184.76 |
| 规则加载、告警与转发 | 189.07 / 184.71 / 186.40 | 186.40 |

### Android 15 开发版验证

`1.1.5+4` 的 ARM64 和 x86_64 分包采用 Release 编译、Android Debug 测试签名。两包各有 10 个原生库通过 16 KiB 对齐检查，VPN JNI 接口和 121 个 Calivene 导出均已核对。测试通过 ADB 安装并校验设备端 APK 的 SHA-256。[构建摘要与逐轮数据](docs/benchmarks/2027-01-01-dev-release.json)

Windows 上的 Flutter 回归使用本地原生库和独立的 sing-box 1.14.11 测试端，90 个文件共 1,405 项通过，零跳过。Rust 通过 78 项，Courierust 证书测试通过 20 项，Android JVM 通过 56 项。Android Release Lint 报告 11 个警告、零错误。

#### 安装与配置导入

独立测试包 `ArcadiaPlus Dev` 使用应用 ID `com.blueokanna.arcadiaplus.dev1154`。它与原包名的 ARM64 版本在同一模拟器上同时安装，两个应用的 UID 不同，339 个 Flutter 资源和 10 个原生库逐字节一致。仅在测试包内导入配置、完成两种协议的 HTTPS 测速后将其卸载，原包的 APK 摘要保持不变，原包目录下未生成配置。两个应用的数据独立，启动任一应用的系统 VPN 都可能替换当前 VPN。

在 x86_64 模拟器上通过 ARM 转译运行原样 ARM64 分包，三轮冷启动均进入首页，逐项检查了五个导航入口的选中状态。切页前的进程峰值 RSS 分别为 211.45、250.81、268.12 MB。另一次全新安装创建了两份本地配置和三个 SOCKS5 节点。移动节点、按名称排序并手动调整配置顺序后，冷启动保留了配置 ID、当前配置、策略组成员顺序和代理列表顺序。转译数据仅反映该模拟器环境。

两个分包均通过系统相册识别了普通码和反色码，并对双码图片提示只选择一个配置。取消或确认前，回环订阅服务器收到 0 次请求，确认导入后收到 1 次。两个分包均清除了用于识别的暂存文件。测试使用[合成订阅](test/subscription_roundtrip_test.dart)，含 48 个 VLESS 节点、33 个 Hysteria2 节点、3 个策略组和 514 条规则。首次保存的 41,430 字节和冷启动刷新后的 41,431 字节均与对应响应的 SHA-256 一致。更新仅切换一个节点的证书校验选项，跳过校验的节点由 33 个降至 32 个。此项测试未连接合成节点。

ARM64 转译环境另做三次全新安装，分别导入含 HTTP 节点提供器和名称前缀的 Mihomo YAML、指定默认节点的 sing-box JSONC，以及设置 `proxy-test-url` 的 Surge 配置。三个源文件的中文注释和 CRLF 换行均保留，保存后的 SHA-256 与响应一致。每种格式的两条代理均完成了 `www.gstatic.com` 的 HTTPS 测速。Windows [回环转发测试](test/profile_compatibility_test.dart)另行验证了同名策略组的配置隔离、默认出口、手动切换及固定域名规则。

#### HTTPS 测速与证书校验

另一次安装通过 URL 导入两条独立的 HTTP 代理。在 VPN 停止时，代理页分别按策略组请求下列 HTTPS 目标。每个读数均对应一次 CONNECT 和一次上游连接。测试端透传 TLS，耗时包含模拟器和 ADB 转发开销。

| 目标 | ARM64 转译，两条代理（ms） | x86_64 原生，两条代理（ms） |
| --- | ---: | ---: |
| `www.gstatic.com` | 546 / 554 | 113 / 126 |
| `cp.cloudflare.com` | 621 / 904 | 727 / 554 |

两个分包还分别导入了一份含 VLESS REALITY Vision 和 Hysteria2 的合成订阅。宿主机上的 sing-box 1.14.11 使用临时凭据接收连接。两个协议各用独立的出口转发 HTTPS，八次测速均在对应出口观察到一次上游连接。下表为代理页读数，包含模拟器和宿主机转发耗时。

| 目标 | ARM64 转译，Vision / Hysteria2（ms） | x86_64 原生，Vision / Hysteria2（ms） |
| --- | ---: | ---: |
| `www.gstatic.com` | 563 / 587 | 201 / 282 |
| `cp.cloudflare.com` | 1,058 / 954 | 707 / 702 |

另用同一台自签名 Hysteria2 服务器验证节点级证书设置。开启校验的节点四次均提示证书无效，未建立上游连接。显式设置 `skip-cert-verify: true` 的节点四次均成功。第二个目标交换了两个节点在组内的顺序。

随后让本地 HTTPS 目标出示与 Hysteria2 节点相同的自签名证书，证书域名与目标一致。两个分包各经 Vision 和 Hysteria2 测速一次。四次均到达目标并发起 TLS 握手，代理页均提示证书无效，目标收到 0 次 HTTP 请求。代理节点的证书例外没有影响 HTTPS 目标校验。以上测试均未使用私人订阅。

#### 81 节点批量测速

合成订阅含 48 个 VLESS REALITY Vision 和 33 个 Hysteria2 节点、3 个手动组和 514 条规则。两个分包各全新安装一次，保存的 41,908 字节均与对应响应一致。每个身份分别映射到一个本地 HTTP 204 服务。各轮均收到 81 次请求，每个身份恰好一次。滚动读取全部 81 项结果后，推荐节点与最低延迟一致。下表的批次耗时从发出点击指令计至最后一次响应，不含滚动时间。进程峰值包括启动、导入和滚动。这组读数仅用于检查本地批处理。

| 运行环境 | 批次耗时（ms） | 单节点中位数（ms） | 单节点范围（ms） | 导入前 / 最终峰值 RSS（MB） |
| --- | ---: | ---: | ---: | ---: |
| x86_64 原生 | 1,146 | 28 | 6–114 | 222.61 / 242.88 |
| ARM64 转译 | 2,717 | 78 | 22–394 | 323.28 / 352.98 |

另在约 1,216 MiB 内存的模拟器上，每个分包各用同一进程重复四次「打开代理页 → 测速 → 返回配置页」。每轮 81 个身份各命中一次，再次进入时均未显示上轮推荐。下表列出进程持有的套接字描述符数，以及返回配置页 3.2 秒后的驻留内存。第二、四轮退出代理页后通过 ADB 请求系统回收内存，未确认系统是否送达。两包的描述符数均回到测前水平，ARM64 转译的退出后 RSS 逐轮上升。

| 运行环境 | 套接字数（测前 / 完成 / 离页后） | 四轮离页后 RSS（MB） | 进程峰值 RSS（MB） |
| --- | ---: | ---: | ---: |
| x86_64 原生 | 10 / 76 / 10 | 169.94 / 161.14 / 158.83 / 164.04 | 191.85 |
| ARM64 转译 | 11 / 77 / 11 | 158.02 / 188.90 / 203.38 / 222.09 | 260.75 |

重新安装后停留在代理页连续测八轮，两个分包各收到 648 次响应。x86_64 每轮完成后均为 76 个套接字，ARM64 转译均为 77 个，离页后分别回到 10 和 11 个。进入后台 7 秒再恢复，两个进程均保留，峰值 RSS 分别为 199.47 和 274.87 MB。这组测试与上表四轮测试的进程峰值均出现在导入之前。

#### VPN 与进程内存

在双核、可用总内存约 1,216 MiB 的 x86_64 模拟器上，两种分包各完成四轮冷启动、导入、VPN 连接、画中画传输、后台传输、前台恢复和停机。`am start -W` 的 `TotalTime` 计量 Activity 启动耗时。RSS 峰值取进程的 `VmHWM`，PSS 在 VPN 连接后单独采样。各项数据按运行顺序列出，单位 MB 为十进制。

| 分包与导入方式 | 冷启动（ms） | 进程峰值 RSS（MB） | 连接时 PSS（MB） |
| --- | ---: | ---: | ---: |
| x86_64，URL | 3,596 / 2,030 | 189.08 / 190.75 | 55.64 / 65.91 |
| x86_64，规则文件 | 2,693 / 3,145 | 192.02 / 195.04 | 88.54 / 91.83 |
| ARM64 转译，URL | 10,680 / 7,640 | 214.59 / 220.02 | 77.98 / 59.11 |
| ARM64 转译，规则文件 | 5,558 / 3,232 | 273.97 / 319.68 | 119.36 / 191.11 |

四轮文件导入都将 4,838,932 字节的 150,001 条规则编译成相同的 15,196 字节 SRS v1 文件，16 个并发请求均命中末条域名。两种分包在首次 URL 测试中均完成 8 项服务检测，各有 6 项收到 HTTP 响应，其余返回超时或连接失败。ARM64 的一次尝试在画中画阶段丢失 ADB 连接，表中使用重测至停机的完整记录。

八轮均在导入前达到本轮峰值。ARM64 第二轮文件测试在首次使用提示页已超过 300 MB。保留配置另测内存告警与后台恢复，x86_64 和 ARM64 的峰值分别为 203.36 和 397.75 MB，恢复后进程和 VPN 均未更换。单独采集内存映射的两轮峰值分别为 206.13 和 347.00 MB。转译环境存在超预算样本，短时后台测试无法判断厂商的长期进程回收行为。

另在断网状态下各冷启动三次，停留在首次使用提示页。每轮采集 125 次进程状态及两份内存映射。ARM64 转译的 RSS 峰值为 282.03–307.20 MB，原生 x86_64 为 183.15–189.57 MB。Activity 启动返回后的首份映射中，扣除带有 Dalvik、JIT 或 `ndk_translation` 标记的条目后，ARM64 的其他 `memfd` 映射 RSS 为 91.28–100.23 MB，x86_64 为 0。此时两种分包均未映射 Rust 桥接库。映射 RSS 可能重复计入同一物理页，不能直接折算为应用可释放的内存。

#### Android 域名规则解析对照

[独立基准](scripts/verify_memory_budget.dart)每组交替运行 Android 原生解析与 Dart 解析，各四轮。x86_64 的第二组使用相同的两个 APK，交换两条路径的执行顺序。两条路径使用同一架构的 Rust 库和 150,001 条合成规则。Dart 对照包提高了原生解析的文件大小门槛，保留原生暂存和摘要校验。每轮重新安装、断网冷启动，按进程日志确认解析路径，16 个并发回环请求均命中。准备耗时从生成测试文件后开始，峰值 RSS 覆盖启动至停机。下表列出各组中位数。

| 运行环境 | 解析器 | 准备耗时（ms） | 进程峰值 RSS（MB） | 超出 300 MB 的轮次 |
| --- | --- | ---: | ---: | ---: |
| x86_64 原生，Dart 先运行 | Android | 1,110 | 209.80 | 0 / 4 |
| x86_64 原生，Dart 先运行 | Dart | 884 | 206.65 | 0 / 4 |
| x86_64 原生，Android 先运行 | Android | 1,085 | 223.13 | 0 / 4 |
| x86_64 原生，Android 先运行 | Dart | 1,017 | 204.89 | 0 / 4 |
| ARM64 转译 | Android | 452 | 409.34 | 3 / 4 |
| ARM64 转译 | Dart | 1,088 | 423.68 | 3 / 4 |

Android 解析器在 ARM64 转译下较快，在原生 x86_64 两组测试中均较慢。x86_64 第二组首次采集时 ADB 在第七轮包校验阶段超时，表中采用重新执行的完整八轮。ARM64 六轮超预算均发生在准备规则之前，无法把整进程峰值差异归因于解析器。

另在约 1,972 MiB 内存的模拟器上验证[采集程序](scripts/benchmark_android_rules.py)。最终两轮冷启动峰值分别为 x86_64 原生 244.04、241.49 MB，ARM64 转译 456.82、464.90 MB。ARM64 此前四轮的峰值为 423.67、464.53、418.68、466.48 MB。六轮 ARM64 均在首次使用提示页超出 300 MB。[逐轮记录](docs/benchmarks/2027-01-01-dev-release.json)保留各版采集程序的摘要。瞬时 RSS 和进程峰值分开采样，预算按 `ProcessInfo.maxRss` 判断。

### PLK110 Release 内存实测

`1.1.5+4` ARM64 并装版已通过 ADB 安装到 PLK110，设备端 APK 与交付文件摘要一致。首次 Activity 冷启动耗时 210 ms，五个导航入口和回环订阅导入通过。代理页经 HTTP CONNECT 向 Google 和 Cloudflare 发起 HTTPS 请求，界面读数为 153 和 581 ms。该轮冷启动首页峰值 RSS 为 261.17 MB，完成两次探测后为 317.85 MB。

独立规则基准包与并装版使用同一 Rust 桥接库。三轮均确认实际运行 Android 原生解析器，分别用 75.800、84.658、82.204 ms 准备 150,001 条域名规则，每轮 16 个并发请求全部命中。进程峰值 RSS 为 310.71、302.58、312.17 MB，均超过 300 MB 目标。测试后保留并装版，移除了基准包。[本轮真机实测](docs/benchmarks/2027-01-01-plk110-dev1154.json)

2027 年 1 月 1 日，在 PLK110（Android API 37）上使用独立的 ARM64 Release 测试包完成三轮冷启动。该基线采用 Impeller Vulkan，采集于悬浮 Material 底栏和原生域名索引上线前。每轮加载 150,001 条合成域名条目，16 个并发回环请求均命中。测试只启动 ArcadiaPlus 的回环监听，设备原有 VPN 继续运行。[原始读数与 APK 摘要](docs/benchmarks/2027-01-01-plk110-release.json)

| 指标 | 中位数 | 范围 |
| --- | ---: | ---: |
| 准备规则提供器前的首页 RSS | 296.1 MB | 295.9–298.7 MB |
| 同阶段首页 PSS | 136.6 MB | 134.2–136.8 MB |
| 回环监听运行时的 RSS | 330.0 MB | 322.5–335.5 MB |
| 回环监听运行时的 PSS | 169.9 MB | 162.3–174.5 MB |
| 停止回环监听后的即时 PSS | 170.0 MB | 162.4–174.5 MB |
| `ProcessInfo.maxRss` 报告的峰值 RSS | 329.4 MB | 322.1–334.8 MB |

早期三轮在开始准备规则提供器之前均已超过 300 MB 的峰值 RSS 目标，报告中的 332 MB 落在实测范围内。1 MB 等于 1,000,000 字节。RSS 计入进程的共享驻留页，PSS 按进程分摊共享页。运行时 Rust 分配器记录的存活分配量约为 2.6 MB。瞬时读数与峰值计数分别采样。

另一份[真机诊断记录](docs/benchmarks/2027-01-01-probes-and-previews.json)覆盖首页、切页、配置预览和 HTTPS 探测。两轮首页 RSS 分别为 278.63、262.58 MB，其中文件映射占 62.95% 和 64.82%。两轮最终峰值为 307.68、296.11 MB。此包的原生库早于套接字超时分类修正，测试未启动 VPN，也未加载上述 150,001 条规则。

### 移动导航与大规则集复测

新版在 PLK110 私有显示上完成两轮[五项导航验证](docs/routing-and-android-validation.md#五项导航)。每轮从首页依次切换至设置，再返回首页，页面标题与无障碍选中状态均符合预期。

调整导航顺序前，PLK110 真机使用独立的 ARM64 Release 包在私有显示上启动并滚动首页，两次进程峰值为 269.70 和 261.47 MB。测试保留设备原有 VPN，未接管系统流量。

Android 15 模拟器可用总内存约 1,216 MiB。普通配置和 150,001 条规则配置各完成两轮冷启动、VPN 转发、画中画、后台传输与停机，进程峰值为 187.04 至 192.65 MB。收到[内存告警](docs/images/android-15-service-checks-trim.png)后，8 项服务检测均返回结果。保留配置另测一次，峰值为 213.92 MB，回到前台时进程和 VPN 网络编号均未变化。测试未触发系统杀进程。

Windows x64 同时加载 8 份 Loyalsoldier 快照，共 368,312 条规则。逐份核对条目数后，通过本地代理验证了 8 次命中和 8 次回退。另两次单独准备 100 万条合成域名规则，分别耗时 3.287 和 2.765 秒。热重载后，首条、中间条、末条和三项反例均按预期分流。合成数据的耗时和压缩率不代表真实订阅。[测试条件与结果](docs/routing-and-android-validation.md#2026-12-31-移动导航与大规则集复测) · [原始读数](docs/benchmarks/2026-12-31-navigation-and-rules.json)

<details>
<summary>1.1.5+3 首批开发构建 · 应用内存、帧耗时与网络测试</summary>

2026-12-31 使用本地构建测量。Windows 读取峰值工作集，Android 取各阶段 `VmHWM` 的最大值。1 MB 为 1,000,000 字节。**300 MB 目标仍未全面达成。**

| Android 环境 | 负载 | `7b19ae4` (MB) | `b6ffe66` (MB) |
| --- | --- | ---: | ---: |
| PLK110 · ARM64 Release · Vulkan | 独立包、私有显示、首页启动与滚动 | 277.00 / 264.19 | 275.18 / 268.43 |
| Android 15 模拟器 · x86_64 Release | URL 导入、VPN、画中画、后台转发及停机 | 244.06 / 246.76 | 243.99 / 244.52 |
| 同一模拟器 · x86_64 Release | 本地文件导入、150,001 条规则、16 路并发回环及上述 VPN 流程 | 227.93 / 254.41 | 230.06 / 251.38 |
| 同一模拟器 · x86_64 Debug | URL 导入及相同 VPN 流程 | 658.62 / 661.07 | 657.42 / 656.54 |
| 同一模拟器 · x86_64 Debug | 本地文件导入、150,001 条规则、16 路并发回环及相同 VPN 流程 | 507.65 / 621.60 | 444.43 / 642.18 |

每组数据来自两次独立测量。`b6ffe66` 包含[动效修复](docs/routing-and-android-validation.md#android-测速节点与动态背景)。首次使用提示页的 Debug 峰值在修复前已达 484.22–498.74 MB，修复后为 444.43–497.94 MB。模拟器使用本地测试签名的 x86_64 分包。

Android 11 和 15 模拟器在亮暗主题下长按磁贴均打开主界面。Android 15 首轮曾显示磁贴不可用。另一次已授权的测试中，轻触磁贴从冷启动连接 VPN，四次切换前后台均保持同一进程和隧道，最后轻触断开。首轮峰值为 242.86 MB，复测为 243.65 MB。[磁贴与内存回收测试](docs/routing-and-android-validation.md#快捷设置磁贴)

Android 15 使用同一测试证书的通用 Release 包从 `1.1.5+2` 覆盖升级，保留了应用 UID、当前配置 ID 和文件摘要。升级前后 VPN 均完成回环传输及停机。[升级及架构验证](docs/routing-and-android-validation.md#android-覆盖升级与架构对照)

首批安装测试中，Android 15 模拟器的 ARM64 转译 Release 首页峰值为 407.63 MB，原生 x86_64 通用包为 224.00 MB。Android 11 转译 ARMv7 Debug 时发生 `SIGSEGV`。Android 7.0 整系统模拟中，ARMv7 Release 首页峰值为 87.98 MB，Debug 在确认首页前已达 339.02 MB。在同一 ARMv7 系统镜像上分别冷启动 `b6ffe66` 的两个分包，均进入首页。Release 峰值为 89.04 MB，Debug 为 357.38 MB。这些启动测试未启用 VPN。

PLK110 上的隔离包与 ARM64 Release 分包使用同一份 Rust 动态库，Dart AOT 和测试宿主有差异。测试包使用独立存储，验证后已卸载。原有应用和活动 VPN 保持不变。真机测试未接管 VPN 或导入用户订阅。

另一次模拟器 Release 测试中，阿里云当前路由测速在连接前后均显示出口地址、运营商和地区。Cloudflare 香港节点的直连下行和上行为 55.8 和 12.4 Mbps，经指定的回环 HTTP CONNECT 代理为 177.4 和 24.0 Mbps。单次公网采样用于核对路径和界面读数，无法据此比较线路性能。

Windows x64 使用隔离的 Release 诊断程序。两版共用窗口程序与 Flutter 引擎，各自加载对应版本的 Dart AOT 和 Rust 动态库。下表的 `1.1.5+3` 采用首批代码 `7b19ae4`。每项负载按版本交替测量，每版六次。表中峰值和逐轮栅格化 P95 均取中位数。

| 负载 | 1.1.5+2 峰值 (MB) | 1.1.5+3 峰值 (MB) | 栅格化 P95 (ms)，旧版 → 新版 |
| --- | ---: | ---: | ---: |
| 150,001 条规则、16 次请求全部命中 | 179.24 | 178.77 | — |
| 动态花瓣、10 次页面切换 | 190.29 | 194.19 | 6.94 → 6.99 |
| 图片壁纸、10 次页面切换 | 195.95 | 191.96 | 7.50 → 8.42 |

另用 `7b19ae4` 和 `b6ffe66` 交替复测，每项负载每版测量三次。修复后的规则、动态花瓣和图片壁纸峰值中位数分别为 179.38、195.72 和 196.21 MB。

首批对照中，图片壁纸的峰值中位数下降约 4 MB，构建或栅格化超过 60 Hz 帧预算的帧数从 45/1,634 增至 61/1,548。测试期间主机有其他任务。壁纸预览与背景共享解码帧，三个测试尺寸在释放后对应的缓存占用均为零。

Windows 公网检测覆盖 32 项服务。直连收到 15 个 HTTP 响应，经过 Corduit 本地监听器并按 `MATCH,DIRECT` 转发时收到 12 个。响应数包含非成功状态码。阿里云下载在两条路径均完成，俄罗斯 Intercon 仅直连完成，布拉格节点两条路径均未完成。独立的 Calivene 联调通过直连和指定代理获得下行、上行、出口地址、运营商及城市信息。

动效修复后的 Flutter 完整联调覆盖 84 个测试文件，1,286 项通过，零跳过。Android 15 的[订阅导入测试](docs/routing-and-android-validation.md#android-订阅导入与错误恢复)核对了签名参数、五种 HTTP 错误和登录页提示。连续六次失败均未留下配置，随后导入有效链接并完成 VPN 回环传输。

固定的 17 份 Quantumult X 过滤列表共转换 100,052 条规则。三个在线索引和三份规则文件经测试进程专用的 IPv4 代理验证通过。独立的公共 IPv6 DNS over TLS 测试连接超时。

[逐轮数据、构建摘要与测试范围](docs/benchmarks/2026-12-31-corduit-0.5.3-application.json) · [Windows 测试入口](scripts/verify_memory_budget.dart)

</details>

### 1.1.5+3 开发版 · Windows x64 独立内核

2026-12-31 在同一台 Windows 11 主机上对五个独立内核进行 SOCKS5 回环测试。新版取自本地 Windows 压缩包，上一版取自 `1.1.5+2` 正式发行包。表中各项为五轮中位数。新连接分别命中第 1 条和第 10,001 条规则。复用连接命中最后一条规则，延迟使用 256 字节载荷，吞吐使用 64 KiB 载荷。峰值为复用测试的进程工作集。

| 内核 | 首条新连接 P95 (ms) | 末条新连接 P95 (ms) | 复用 P95 (μs) | 吞吐 (MiB/s) | 峰值 (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| ArcadiaPlus 1.1.5+3 · Corduit 0.5.3 | 2.013 | 1.956 | 120.3 | 360.82 | 15.42 |
| ArcadiaPlus 1.1.5+2 · Corduit 0.5.2 | 22.833 | 25.712 | 115.9 | 335.44 | 14.64 |
| Concord 0.1.1 | 1.741 | 1.809 | 118.9 | 298.91 | 18.37 |
| mihomo 1.19.36 | 1.729 | 3.775 | 121.3 | 294.35 | 30.69 |
| sing-box 1.14.11 | 1.726 | 4.208 | 126.8 | 306.67 | 130.20 |

两次构建的新连接耗时均低于上一版。表中构建的复用延迟增加 4.4 μs，吞吐提高 7.6%，峰值工作集增加 0.78 MiB。较早的开发构建吞吐下降 1.8%。测试期间主机同时运行其他任务，复用吞吐的变化方向不稳定。数据仅适用于本机回环，无法推断整机 VPN 或公网表现。

[打包内核样本与摘要](docs/benchmarks/2026-12-31-corduit-0.5.3-packaged-windows.json) · [早期构建样本](docs/benchmarks/2026-12-31-corduit-0.5.3-windows.json) · [测试脚本](scripts/benchmark_standalone_windows.py)

<details>
<summary>1.1.5+2 正式发行与历史性能记录</summary>

### 1.1.5+2 · Corduit 0.5.2

**整进程峰值未全面满足 300 MB 预算。** Android 模拟器上，正式通用包的原生 x86_64 Release 在 14 次测量中最高为 248.40 MB。原生 x86_64 Debug 和转译运行的 ARM64 包在所有取得读数的测试中均超限。

**与 1.1.5+1 相比，Windows 有两项性能回退。** 五内核回环测试中，新连接命中首条规则的 P95 为 0.96 → 24.78 ms。另用默认设置测试动态花瓣导航，栅格化 P95 为 2.837 → 7.201 ms。两项均取多轮中位数，界面测试期间宿主机负载有波动。

[`v1.1.5+2`](https://github.com/blueokanna/ArcadiaPlus/releases/tag/v1.1.5%2B2) 对应提交 `f92dc9c`。[发布工作流](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52782094648)与[标签依赖审计](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52782094602)通过。下载的 14 个文件均与 GitHub 摘要一致，`SHA256SUMS` 中 12 项全部匹配。更新清单包含 8 个目标，其中 Android 仅列出 3 个 Release 包。[逐轮样本、文件摘要和测试范围](docs/benchmarks/2026-12-30-corduit-0.5.2-release.json)

Android 的 6 个 APK 均通过 v2 签名和 16 KiB ZIP 对齐检查。三个 Release 包沿用上一版证书，SHA-256 指纹为 `3983a19e4b3c963b03cb5708774e0b08b3503f5a0fc92037f13d8789c3ef3e51`。Debug 包使用独立证书。ARMv7 和 ARM64 分包内的 Flutter 资源、对应架构的原生库均与同模式通用包一致。

| Android 1.1.5+2 下载 | Release | Debug |
| --- | ---: | ---: |
| ARMv7（32 位） | [99.93 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-armeabi-v7a-release.apk) | [180.01 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-armeabi-v7a-debug.apk) |
| ARM64（64 位） | [108.78 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-arm64-v8a-release.apk) | [224.16 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-arm64-v8a-debug.apk) |
| 通用包（含 x86_64） | [204.84 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-release.apk) | [391.25 MB](https://github.com/blueokanna/ArcadiaPlus/releases/download/v1.1.5%2B2/ArcadiaPlus-v1.1.5%2B2-android-debug.apk) |

表中为 APK 文件大小。上一版通用包的 Release 和 Debug 分别为 202.51 MB 和 385.50 MB。

Windows 便携包和 Linux 压缩包中的独立内核通过配置、WASM 限制、任务取消、SOCKS5 路由和停机测试。Linux DEB 与压缩包中的 353 份文件一致。未签名的 HarmonyOS HAP 版本码为 `101050002`，与 Android 一致。HarmonyOS 真机 VPN 仍需验证。Apple 平台通过了 [CI 构建](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52773191163)，本次未发布 Apple 安装包。

#### 正式通用 APK 的整进程峰值

Android 15 x86_64 模拟器先后运行 GitHub 两版通用 Release 包，每版每项清空应用数据后冷启动两次。测试覆盖画中画流量、后台 VPN、前台恢复和停止服务。规则负载还验证了 16 路并发回显。下表按 `VmHWM` 计算，1 MB = 1,000,000 字节。样本量有限，两版按版本分批测量。

| 负载 | 1.1.5+1 峰值中位数 | 1.1.5+2 峰值中位数 | 1.1.5+2 两次峰值 |
| --- | ---: | ---: | ---: |
| 普通 VPN | 242.69 MB | 243.20 MB | 242.57、243.84 MB |
| VPN 与 150,001 条规则 | 238.40 MB | 237.26 MB | 226.12、248.40 MB |

另一次升级测试中，上一版主动提示更新。关闭提示后用 ADB 覆盖安装已核验的通用包，版本码从 `101050001` 升到 `101050002`，保留 UID 和私有测试文件。新版首页的直连、代理和当前路径测速入口均可用。

#### 正式 APK 的 300 MB 内存预算

在 x86 和 x86_64 模拟器上，`1.1.5+2` 正式 APK 共取得 31 个进程峰值，其中 12 个超过 300 MB。每个进程只取一次最高读数。各组覆盖的启动、升级、VPN 和测速负载不同。未取得读数的启动失败、ARM 整系统模拟、真机隔离测试及本地构建单独记录。

| 执行方式 | 进程最高峰值 | 超预算进程 / 已测进程 |
| --- | ---: | ---: |
| 原生 x86_64 Release | 248.40 MB | 0 / 14 |
| 原生 x86_64 Debug | 589.73 MB | 3 / 3 |
| ARMv7 转译 Release | 280.56 MB | 0 / 5 |
| ARM64 转译 Release | 417.38 MB | 6 / 6 |
| ARM64 转译 Debug | 1,122.61 MB | 3 / 3 |

读数包括共享驻留页和进程内的转译开销。ARMv7 Debug 在 Android 11 转译时崩溃，未取得首页峰值。

#### 两版正式 APK 冷启动对照

在同一 Android 15 x86_64 系统镜像上分版本测试。每个包全新安装两次，第二轮倒序。下表是同一进程在首次使用提示页和首页的累计 `VmHWM` 中位数。上一版通用包指定 ABI，新版使用原生 x86_64 通用包和转译 ARM64 分包。

| 执行方式 | 提示页，+1 → +2 | 首页，+1 → +2 |
| --- | ---: | ---: |
| 原生 x86_64 Release | 204.70 → 205.91 MB | 222.01 → 223.69 MB |
| 原生 x86_64 Debug | 499.72 → 504.22 MB | 537.57 → 548.47 MB |
| ARM64 转译 Release | 352.48 → 353.43 MB | 400.04 → 403.62 MB |
| ARM64 转译 Debug | 773.43 → 792.80 MB | 955.58 → 1,060.70 MB |

新版原生 Debug 的单次最高峰值为 589.73 MB。两轮中，两个 Debug 包和转译 ARM64 Release 在提示页就已超过 300 MB，此时尚未记录内核初始化成功。累计峰值之差无法单独衡量内核开销。

两版转译 ARM64 Debug 的四次启动均超过 Android Activity Manager 的等待期限，随后仍能确认提示页、首页和内核初始化。

#### ARM 整系统模拟

在 360 × 720、160 dpi 下使用宿主机 OpenGL，分别安装未经修改的正式分包。每项读回已安装的 APK 核对摘要，确认首页可见、内核初始化成功，记录当时的进程 `VmHWM`。每项仅一次离线冷启动，未运行 VPN，不能据此推算 ARM 真机占用。

| 系统 | 分包 | 进程峰值 |
| --- | --- | ---: |
| Android 7.0 | ARMv7 Release | 87.68 MB |
| Android 7.0 | ARMv7 Debug | 355.00 MB |

模拟器请求了两个 CPU，系统实际只报告一个在线 CPU。

此前在 Android 7.0 ARMv7 模拟器上，首次安装成功后无法读回 APK。另一次测试中，Android 看门狗在窗口服务阻塞时终止了系统进程。关闭 GPU 模拟后，正式 ARMv7 Release 安装并通过摘要核验，但 Flutter 无法选择 EGL 配置，创建渲染表面时触发 `SIGABRT`。

在 Release 之后接着安装 ARMv7 Debug 时，系统界面无响应，窗口服务阻塞。新建模拟器实例单独安装 Debug 后，`am start -W` 等待超时，随后确认首页可见，同一应用进程记录了 Dart VM 服务启动和内核首次初始化成功。进程峰值超过预算 55,004,416 字节。

**合计**　加上这两次 ARMv7 冷启动，正式 APK 在各类模拟器上有读数的 33 个进程中有 13 个超限。各组负载和样本量不同，不能据此推算用户设备上的超限比例。

Android 7.1 ARM64 模拟器缩小屏幕后未再记录帧缓冲区分配错误，系统仍未完成启动。测试在 `zygote` 第九次启动时结束，尚未安装 APK。

#### x86 系统上的 ARM 转译与升级

Android 11 x86_64 模拟器上的正式 ARMv7 Release 可以打开首页，峰值为 269.62 MB。ARMv7 Debug 在转译时触发 `SIGSEGV`，ARM64 Debug 和 Release 均触发 `SIGILL`。上一版通用包强制使用相同 ABI 后复现了这三项异常。另一个 32 位 x86 镜像上，ARMv7 Release 启动峰值为 280.56 MB，Debug 同样在转译时触发 `SIGSEGV`。

正式签名的升级测试分别在 Android 11 和 15 上进行。将上一版通用包按 ARMv7 或 ARM64 安装，再用对应分包升级，均可进入首页并初始化内核。另用同版本的通用 Release 包覆盖 ARM 分包，系统自动改用原生 x86_64。两台模拟器的进程峰值分别从 263.65 降至 211.63 MB、从 415.94 降至 234.49 MB。四次覆盖安装都保留了应用 UID 和私有测试文件。

#### ARM64 真机隔离验证

Android 17 真机上使用单独签名和包名的测试程序。10 个原生库均与正式 ARM64 Release 包逐字节一致，包括 Dart AOT、Flutter 和 Rust。341 项 Flutter 资源中 332 项一致，其余差异涉及许可文本、来源说明及原生资源清单。系统拒绝在私有显示上启动 Activity，测试改用 `Presentation` 承载 `FlutterView`，分辨率为 1272 × 2772，密度为 560 dpi。

四轮均使用 Impeller Vulkan，内核初始化成功，滚动后读到了直连、代理和当前路由三个测速入口。前两轮峰值为 271.79 和 261.32 MB。补充英文标题匹配和滚动中途采样后，两轮复测均读到首页全部六个模块，峰值为 286.40 和 262.48 MB。进程读数包含测试驱动，不含独立的显示服务。测试未覆盖正式 Activity 启动、真机升级或 VPN 转发。

#### 正式通用 APK 的公网测速

Android 15 模拟器使用 AliDNS IPv4 测试配置，系统 DNS 保持不变。VPN 运行时，直连和指定代理均显示测速端观察到的出口 IP、运营商和地区。只有指定 `ViaRule` 的 Cloudflare 请求经过本地 CONNECT 监听器。两轮连接到不同站点，速率仅代表当次路径。

| Cloudflare 站点 | 直连下载 / 上传 | 直连 HTTPS 延迟 | 指定代理下载 / 上传 | 代理 HTTPS 延迟 | 整轮进程峰值 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 香港 | 43.7 / 11.0 Mbps | 32 ms | 138.7 / 27.6 Mbps | 96 ms | 228.87 MB |
| 伦敦 | 23.9 / 6.03 Mbps | 270 ms | 24.8 / 1.92 Mbps | 653 ms | 230.15 MB |

当前路由选择阿里云下载镜像。VPN 停止和运行时，首轮分别为 190.1 和 191.1 kbps，复测为 259.3 和 240.9 kbps。首轮只在停机时读到独立查询标记。复测向下滚动后，两种状态均读到独立查询的 IP、运营商和地区。查询与镜像可能命中不同的路由规则。两轮共四次 bilibili 检测均返回 HTTP 200。

#### Windows 正式便携包与其他独立内核

两版 GitHub 便携包中的 `arcadia-core.exe` 与另外三个独立内核轮换顺序，共测五轮。每轮加载相同的 10,001 条 IP-CIDR 规则，使用阻塞套接字在本机回环测试。新连接每个位置预热 20 次，再测 200 次 SOCKS5 建连及 256 字节回显。复用连接命中末条规则，预热后分别测 400 次 256 字节和 512 次 64 KiB 回显。表中为逐轮结果的中位数，速率按每次往返一份已校验的载荷计算。测试不含 Flutter、VPN 接管和公网传输。

| 独立内核 | 新连接 P95，首条 / 末条 | 复用 256 字节 P95 | 复用 64 KiB 回显速率 | 复用测试峰值工作集 |
| --- | ---: | ---: | ---: | ---: |
| ArcadiaPlus 1.1.5+1 | 0.96 / 0.99 ms | 73.3 μs | 509.63 MiB/s | 14.22 MiB |
| ArcadiaPlus 1.1.5+2 | 24.78 / 25.18 ms | 77.2 μs | 522.52 MiB/s | 14.65 MiB |
| Concord 0.1.1+3 | 1.49 / 1.39 ms | 82.3 μs | 423.52 MiB/s | 18.40 MiB |
| mihomo 1.19.36 | 1.40 / 2.10 ms | 86.7 μs | 408.51 MiB/s | 30.93 MiB |
| sing-box 1.14.11 | 1.26 / 2.06 ms | 90.8 μs | 416.49 MiB/s | 130.02 MiB |

**新版的 Windows 新连接尾延迟明显升高。** 另将两版正式内核单独交替测试四轮，首条 / 末条命中 P95 从 1.04 / 1.08 升至 16.05 / 16.20 ms。两版正式 DLL 在阻塞模式下的两轮首条 P95 中位数从 1.15 升至 25.09 ms，Python 超时模式下从 16.66 升至 31.33 ms。

两版单独配对时，复用连接的小包 P95 从 92.45 升至 105.50 μs，64 KiB 速率从 443.59 降至 387.48 MiB/s。两组测试的吞吐变化方向相反，尚不能确认复用吞吐有稳定提升。

<details>
<summary>发行后修复、布局回归与本地诊断数据</summary>

#### 发行后的源码验证

[PR #5](https://github.com/blueokanna/ArcadiaPlus/pull/5) 的改动未包含在 `v1.1.5+2` 中。Android 更新器在首选 x86_64 的系统上优先选择通用包。窄屏先为地址和复制按钮留出宽度，大字号时允许 IPv4 在八位组之间换行。当前路由测速仅为相同 IP 补充缺失的运营商和地区信息。查询失败时保留速率，单独提示出口信息不可用。

`fb1e48f` 的[合并检查](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52791152742)通过 10 个作业，8 个 APK 均用测试证书验证。后续 `9f132ef` 与 `dd3e7a8` 的本地合并测试通过 Flutter 833 项、Rust 69 项，分别跳过 15 和 5 项。HarmonyOS 通过 179 项专项测试，未签名 ARM64 HAP 通过版本、资源和原生库检查。

`c9ecee4` 修复了同一 IPv6 地址因压缩写法不同而无法补全运营商的问题。首个地址保留原样，不合并不同地址或不同地址族。与 `ed6ba5e` 的合并测试通过 Flutter 839 项、首页 352 个组合和 Windows 正式原生库联调 49 项，分别跳过 16、0、1 项。[10 个 CI 作业](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52807465869)均检出合并提交 `1af28a2` 并通过，8 个 APK 使用测试证书。

同一合并版本的 HarmonyOS 专项测试通过 223 项、跳过 2 项，未签名 HAP 通过版本码、资源和原生库检查。Ubuntu 24.04 虚拟机以相同 Rust 源码通过 69 项、忽略 5 项。

Rust 的 DNS 地址筛选、规则窗口、搜索、配置指纹格式化及 HarmonyOS 分页仅依赖 `core` 和 `alloc`。独立 `no_std` 模块通过 4 项测试，并在 `thumbv7em-none-eabi` 和 `aarch64-unknown-none` 上编译通过。文件、平台桥接和网络运行时仍依赖 `std`。

依赖锁文件与发行版一致。RustSec 离线快照覆盖 1,712 条公告，审计 213 个依赖时无匹配或警告。发行时的 OSV 检查对 130 个托管 Pub 包未发现匹配公告。

重新渲染了 24 张中英文首页预览，覆盖手机、平板、桌面和明暗主题。PNG 均与发行标签中的文件逐字节一致。预览使用离线样例数据。

本地为 `accc656d` 和 `6163664e` 两棵合并树各构建了 8 个测试签名 APK，涵盖 ARMv7、ARM64、x86_64 和通用包的 Debug 与 Release。两轮各通过 41 项 JVM 测试，Release Lint 各有 18 条警告、0 个错误。分包内的原生库和 Flutter 资源与同轮同模式通用包一致。两棵树的原生源码相同，第二轮复用了经摘要核验的 Rust JNI 库。

在 Android 15 模拟器上，`6163664e` 的本地 x86_64 Release 通过香港 Cloudflare 测得直连下载 / 上传 32.5 / 7.69 Mbps，指定 `ViaRule` 为 104.1 / 30.2 Mbps。当前路由使用阿里云镜像，VPN 停止和运行时分别为 181.1 和 184.2 kbps。以上测试均显示出口 IP、运营商和地区。另一次测试中，本地代理为两个独立出口查询返回 HTTP 502，界面保留了 266.3 kbps 的下载结果并提示出口信息不可用。

两轮普通 VPN 和 150,001 条规则负载的峰值中位数分别为 243.27 和 231.94 MB，测速与 VPN 测试的最高峰值为 252.16 MB。两轮规则测试均命中最后一条规则，完成 16 路并发回显。另验证了按钮取消按压后恢复、内存读数刷新和出口 IP 行内显示。

#### Android Debug 内存对照

在 Android 15 x86_64 模拟器上，用同一本地 Android 宿主和 Flutter 3.50.4 对照四组 Debug 包。前三组运行 `6163664e` 的 Dart 代码。各组全新安装两次，第二轮倒序。表中为进程 `VmHWM` 中位数。

| 测试配置 | Dart 内核文件 | 首次使用提示页 | 首页或单控件 |
| --- | ---: | ---: | ---: |
| 默认打包 | 127.81 MB | 516.64 MB | 560.93 MB |
| 不压缩内核和 isolate 快照 | 127.81 MB | 505.90 MB | 586.28 MB |
| 移除内嵌源码 | 65.87 MB | 367.60 MB | 414.16 MB |
| 只显示一个文本控件 | 53.27 MB | — | 329.26 MB |

八次测量均超过 300 MB，单次最高为 593.22 MB。单控件组保留 Android 宿主和插件，跳过首页和 Dart 侧的 Corduit 初始化。移除内嵌源码会影响调试，正式包未采用这些实验设置。首轮中途重启过模拟器，另有一次启动等待超时且没有内存读数。

#### Windows 服务检测与当前路由测速

Windows 合并版诊断程序直连和经过本地 `MATCH,DIRECT` 监听器各检测了 32 项服务，分别收到 15 和 13 个 HTTP 响应，其中 2xx 响应分别为 12 和 10 个。监听器直接转发。收到响应只能说明该次请求有回包。

| Windows 当前路由测速 | 直连下载 / 上传，Mbps | 本地监听器下载 / 上传，Mbps |
| --- | ---: | ---: |
| 阿里云 | 0.18 / — | 0.18 / — |
| 清华镜像 | 99.44 / — | 103.26 / — |
| 俄罗斯 Intercon | 2.72 / — | 16.66 / — |
| 东京 | 43.17 / 0.87 | 41.98 / 0.86 |
| 纽约 | 18.51 / — | — / — |
| 布拉格，两轮 | — / — | — / — |
| 自动选择东京 | 48.61 / 13.67 | 88.93 / 8.46 |

横线表示没有读数。前三个节点只测下载，两条路径均取得出口 IP、运营商和地区。布拉格两轮均未取得速率。手选东京时，监听器路径只返回了出口 IP。自动选择东京时，两条路径均取得完整出口信息。

#### Windows 两个发行标签的界面对照

用 Flutter 3.50.4 编译两个标签各自的 Release 诊断入口，加载对应正式包的 Rust DLL 和执行器。两版共用隔离运行器和渲染器，窗口为 1184 × 761，刷新率 60 Hz。每次启动重置测试偏好，本地代理拒绝测试进程的在线更新请求。每项交替运行四对，导航每轮切换十次。表中为逐轮中位数。

| 负载 | 进程峰值，+1 → +2 | 进程 CPU 时间，+1 → +2 | 帧构建 P95，+1 → +2 | 栅格化 P95，+1 → +2 |
| --- | ---: | ---: | ---: | ---: |
| 150,001 条规则 | 164.71 → 172.25 MB | 3.305 → 3.031 s | — | — |
| 动态花瓣 | 170.12 → 187.97 MB | 5.883 → 8.539 s | 2.678 → 9.327 ms | 2.837 → 7.201 ms |
| 图片壁纸 | 180.72 → 192.79 MB | 5.016 → 5.984 s | 3.277 → 2.320 ms | 5.925 → 6.210 ms |

两版均按相同的帧号范围统计构建和栅格化耗时。只有新版诊断入口会在运行时检查花瓣动画是否推进、壁纸路径是否匹配。

花瓣测试时宿主机 CPU 使用率中位数分别为 78.3% 和 91.8%，并行任务可能影响结果。一次导航中断和两次超时涉及的测试组均已重测。JSON 保留了中断记录及沿用旧偏好的对照。

按 60 Hz 计算，构建或栅格化耗时超过 16.67 ms 的帧，在动态花瓣下从 10/1,482 增至 52/1,385，在图片壁纸下从 27/1,091 降至 10/1,122。

另在新版花瓣下仅切换导航效果，液态玻璃与纯色的栅格化 P95 中位数分别为 21.580 和 4.447 ms。两组宿主机 CPU 使用率中位数均超过 93%。液态玻璃四轮分别为 6.23、6.56、42.69、36.60 ms。

补测分两批，每批四轮，每轮轮换四种导航设置。A 批开始前宿主机 CPU 使用率为 75.0% 和 89.9%。降至 31.1% 和 29.5% 后，B 批倒序重测全部 16 次。表中每格按 A / B 排列，内存、耗时和 CPU 使用率为各批中位数，帧数为各批合计。

| 动态花瓣与导航设置 | 进程峰值，MB | 栅格化 P95，ms | 宿主机 CPU | A 批超预算帧 / 总帧数 | B 批超预算帧 / 总帧数 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 上一版默认 | 175.04 / 169.59 | 2.940 / 2.234 | 89.7% / 34.5% | 26 / 1,487 | 13 / 1,493 |

按 A / B 两批分别统计，上一版默认导航的帧构建 P95 为 3.087 / 1.778 ms，新版液态玻璃为 2.938 / 1.927 ms。
| 新版液态玻璃 | 188.28 / 188.47 | 6.545 / 5.214 | 83.6% / 39.1% | 10 / 1,506 | 17 / 1,441 |

按 A / B 两批分别统计，上一版默认导航的帧构建 P95 为 3.087 / 1.778 ms，新版液态玻璃为 2.938 / 1.927 ms。
| 新版高斯模糊 | 185.99 / 184.76 | 6.123 / 4.318 | 85.2% / 27.2% | 26 / 1,459 | 1 / 1,510 |

按 A / B 两批分别统计，上一版默认导航的帧构建 P95 为 3.087 / 1.778 ms，新版液态玻璃为 2.938 / 1.927 ms。
| 新版纯色 | 175.55 / 175.76 | 4.147 / 3.170 | 79.4% / 29.9% | 30 / 1,446 | 8 / 1,475 |

按 A / B 两批分别统计，上一版默认导航的帧构建 P95 为 3.087 / 1.778 ms，新版液态玻璃为 2.938 / 1.927 ms。

两批中，新版默认液态玻璃的栅格化 P95 均高于上一版默认值，超预算帧占比的变化方向不一致。A 批第三轮纯色的栅格化 P95 达 21.43 ms。B 批第四轮宿主机 CPU 使用率最高达 96.9%。两批均保留了全部样本。

#### 发行候选版本

候选提交 `f92dc9c` 通过[全部 10 个 CI 作业](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52773191163)和 [Rust 依赖审计](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52773191388)。该提交沿用横屏修复版 `71dab6b` 的应用源码，修正了 HarmonyOS 打包版本。下载的 CI HAP 中，`module.json` 和 `pack.info` 均记录版本码 `101050002`。

Windows 上通过 791 项 Flutter 测试，跳过 14 项。另测 11 种语言、10 种窗口尺寸和明暗主题，共 220 种首页布局。1440 × 960 下六张卡片均进入首屏，俄语测速卡底边还需滚动 3 dp。分栏测试覆盖 963 / 964、1099 / 1100 dp 和字号放大 1.5 倍时的 1537 / 1538 dp。

扩展回归覆盖 16 种尺寸、11 种语言和两种主题，352 个组合均通过。用 `flutter test --dart-define=DASHBOARD_ALL_LOCALES=true test/dashboard_ui_test.dart --plain-name "expressive shell"` 复测滚动、分栏、横屏安全区和配置入口。

在 Windows x64 上交替冷启动 12 月 29 日的首页基线与 `9e8e55e`。两版使用相同的 Flutter 渲染器和[诊断入口](scripts/verify_memory_budget.dart)，分别加载 Corduit 0.5.1 和 0.5.2。表中为整个进程的工作集峰值。

| Windows Release 负载 | 配对数 | 峰值中位数，基线 → 新版 | 新版最高峰值 |
| --- | ---: | ---: | ---: |
| 150,001 条规则 | 4 | 174.82 → 190.46 MB | 193.91 MB |
| 1,000,001 条规则 | 3 | 202.13 → 208.88 MB | 209.76 MB |
| 花瓣导航 | 3 | 197.67 → 189.51 MB | 190.79 MB |
| 壁纸导航 | 3 | 195.33 → 197.73 MB | 199.43 MB |

每轮规则测试均命中 16 次并发回显。每轮导航切换 10 次，花瓣的栅格化 P95 中位数从 7.156 降至 6.134 ms，壁纸从 7.079 升至 7.137 ms。宿主机同时运行其他构建，少量样本只能说明本次负载的表现。

32 个 HTTPS 服务在直连和本地监听器路径上分别收到 17 和 13 个 HTTP 响应。布拉格节点完成双向传输，阿里云和俄罗斯 Intercon 节点完成下载，三者均在两条路径上取得出口地址、运营商和地区。本地监听器按 `DIRECT` 规则转发。

另用 Windows 便携包内的原生桥测试 Cloudflare。系统 DNS 环境下曾超时，改用 AliDNS DoH IPv4 测试配置后，香港节点直连下载 / 上传为 72.07 / 149.21 Mbps，经 IPv6 CONNECT 代理为 47.71 / 5.32 Mbps。此配置仅用于联调，公网速率随时间和路径变化。

#### Android 整进程内存

在 Android 15 x86_64 模拟器上交替冷启动 12 月 29 日的首页基线与 `9e8e55e`，每版各两次。每次清空应用数据，启动 VPN，验证画中画流量和后台隧道，返回前台后停止 VPN。规则负载额外验证 16 个并发回显均命中最后一条规则。峰值取进程的 `VmHWM`，按每 KiB 1,024 字节换算。

| Android Release 负载 | 基线峰值中位数 | 新版峰值中位数 | 新版两次峰值 |
| --- | ---: | ---: | ---: |
| 普通 VPN | 243.75 MB | 221.46 MB | 227.58、215.33 MB |
| VPN 与 150,001 条规则 | 239.52 MB | 249.67 MB | 246.99、252.35 MB |

模拟器使用 2 个虚拟 CPU 和 Impeller OpenGL ES。启动参数请求 1,792 MiB，模拟器将内存调至 2,560 MiB。普通 VPN 测试遇到 ADB 清理失败，保留首个完整基线样本，重启模拟器后完成其余三次。表中样本均低于 300 MB，真机、其他渲染后端和更大输入的峰值仍需实测。

另在 160 dpi 下验证首页测速。首轮 Cloudflare 直连和指定代理均未完成。复测时开启 VPN，测试配置和本地 CONNECT 代理均使用 AliDNS 的 IPv4 解析。直连香港下载 / 上传为 22.0 / 8.91 Mbps，指定 `ViaRule` 经伦敦为 25.6 / 1.93 Mbps。两条路径都显示了测速服务器报告的出口 IP、运营商和地区。当前路由选择阿里云镜像时，启用 VPN 前后分别测得 181.9 和 183.7 kbps，出口由独立查询提供。

横屏修复后的本地 APK 又完成了两轮配对。普通 VPN 的峰值中位数为基线 244.61 MB、修复版 245.91 MB，规则负载分别为 238.81 和 250.76 MB。使用同一测试配置复测时，两路均连接香港，直连下载 / 上传为 48.3 / 9.15 Mbps，指定代理为 253.3 / 34.7 Mbps。只有指定代理通过本地 CONNECT 监听器。公网读数仅代表当次测试。

Android 11 x86_64 模拟器通过 `libndk_translation` 运行 ARM 程序。本地四份 ARM 分包均通过安装、ABI 和摘要检查。ARMv7 Release 可进入首页，ARMv7 Debug 触发 `SIGSEGV`，ARM64 两包触发 `SIGILL`。上一版 GitHub 通用包指定相同 ABI 后复现了这三项异常。转译测试不能确认 ARM 真机兼容性。

**包含 ARM 转译在内的整进程测试未达到 300 MB 目标。** 在 Android 15 x86_64 模拟器上，本地 ARM64 分包均能打开首页并初始化内核。Release 首次显示峰值 381.6 MB，另一次启动的 `VmHWM` 为 433.18 MB，Debug 为 863.82 MB。上一版正式包指定 ARM64 后为 395.09 MB。同一镜像使用 x86_64 原生库时，上一版和本地新版 Release 分别为 222.04 和 225.67 MB。Android 11 上的 ARMv7 Release 转译样本分别为 277.11 和 258.85 MB。各次冷启动独立测量，未扣除转译器映射。

在相同版本和签名下，另用本地通用包覆盖安装 ARM 分包。Android 15 上进程峰值从 397.63 降至 212.62 MB，Android 11 上从 266.73 降至 216.76 MB。两次都自动选中 x86_64，应用 UID 和私有测试文件均保留。以上数据来自独立的覆盖安装测试，无法推算 ARM 真机的内存占用。

#### Windows 独立内核

新建连接使用[回环测试](scripts/benchmark_standalone_windows.py)，10,001 条 IP-CIDR 规则，阻塞 I/O，每轮预热 20 次、测量 200 次，列出第二批四轮的 P95 中位数。复用连接在末条命中后测量 400 次 256 字节回显和 512 次 64 KiB 回显，列出五轮中位数。速率按每次往返一份载荷计算，包含本地收发程序开销。测试范围限于独立内核和本地回环，不含 VPN 接管、应用界面和公网链路。

| 内核 | 新连接 P95，首条 / 末条 | 复用连接 P95 | 复用连接回显速率 | 复用测试峰值工作集 |
| --- | ---: | ---: | ---: | ---: |
| Arcadia · Corduit 0.5.2 | 25.486 / 24.452 ms | 0.157 ms | 240.75 MiB/s | 14.59 MiB |
| Concord 0.1.1+3 | 1.471 / 1.542 ms | 0.155 ms | 243.93 MiB/s | 18.29 MiB |
| mihomo 1.19.36 | 1.508 / 2.293 ms | 0.187 ms | 148.67 MiB/s | 30.54 MiB |
| sing-box 1.14.11 | 1.287 / 2.518 ms | 0.186 ms | 119.21 MiB/s | 128.81 MiB |

与 12 月 29 日基线单独配对时，首条命中的新连接 P95 从 1.421 ms 升至 16.341 ms。分段测量显示等待主要集中在 SOCKS5 CONNECT 应答前。独立的 `socket2` 实验中，建连后立即调用 `peer_addr()` 有 130/400 次耗时超过 10 ms。该实验只能说明这一步可能增加延迟。

使用[原生桥测试](scripts/benchmark_proxy_latency.py)加载两个版本的 DLL，每个规则位置各测两轮。首条命中的 P95 中位数在阻塞模式下从 2.05 升至 24.71 ms，Python 超时模式下从 25.85 降至 25.56 ms。客户端的 I/O 模式会影响比较结果。

用同一组二进制文件复测，首条新连接 P95 为旧版 2.58 ms、新版 23.63 ms。复用连接的 256 字节回显 P95 分别为 0.143 和 0.135 ms，64 KiB 回显速率分别为 267.02 和 253.34 MiB/s。

再将 GitHub `v1.1.5+1` 便携包与本地横屏修复版配对四轮。独立内核首条 / 末条新连接 P95 从 1.381 / 1.422 升至 16.105 / 15.817 ms，复用小包 P95 从 91.9 降至 89.6 μs，64 KiB 回显速率从 442.75 升至 519.81 MiB/s。复测时，将各版可执行文件放在 Windows 仓库根目录。

复测上方的正式包对照时，使用两个 Windows 便携包中的执行器和 DLL。将 `1.1.5+1` 的文件分别命名为 `previous.exe` 和 `previous.dll`，`1.1.5+2` 保持原文件名。前两条命令各运行四轮，接下来的两条各运行五轮。

```powershell
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe --baseline ./previous.exe --blocking-io --samples fresh-pair.json
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe --baseline ./previous.exe --established --samples established-pair.json
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe ./concord.exe ./mihomo.exe --baseline ./previous.exe --sing-box ./sing-box.exe --blocking-io --samples fresh-five.json
python scripts/benchmark_standalone_windows.py ./arcadia-core.exe ./concord.exe ./mihomo.exe --baseline ./previous.exe --sing-box ./sing-box.exe --established --samples established-five.json
python scripts/benchmark_proxy_latency.py ./rust_lib_arcadiaplus.dll ./mihomo.exe --baseline-dll ./previous.dll --blocking-io --samples bridge.json
```

</details>

<details>
<summary>历史首页 Release 记录</summary>

### 2026-12-29 服务状态与 Release 内存基线

Windows x64 Release 与上一版使用相同的 Flutter 渲染后端、Corduit 桥接库和测试运行器，按两种顺序交替启动。每轮规则负载完成 16 个并发回显，每轮渲染负载执行 10 次页面切换。数据为进程生命周期工作集峰值，每 MB 为 1,000,000 字节。[逐轮样本与构建摘要](docs/benchmarks/2026-12-29-dashboard-v4.json)

| Windows 负载 | 配对数 | 最高峰值，上一版 → 本版 | 峰值中位数，上一版 → 本版 |
| --- | ---: | ---: | ---: |
| 150,001 条规则 | 4 | 189.01 → 182.60 MB | 174.88 → 180.02 MB |
| 1,000,001 条规则 | 3 | 205.86 → 202.06 MB | 199.00 → 191.40 MB |
| 花瓣导航 | 3 | 185.06 → 187.99 MB | 184.18 → 186.74 MB |
| 壁纸导航 | 3 | 190.34 → 192.21 MB | 187.68 → 192.08 MB |

花瓣的栅格化 P95 中位数为 6.208 → 4.761 ms，壁纸为 5.168 → 5.324 ms。150,001 条规则场景的进程 CPU 时间中位数为 3.023 → 3.141 秒。宿主机在采样期间还执行了其他平台的构建和测试。

服务全量检测在直连和 Corduit 监听路径上各完成 32 项尝试，分别收到 17 和 16 个 HTTP 响应。完成轮峰值为 195.18 MB，较早中止的一轮为 215.30 MB。布拉格完成两条路径的下载和上传，阿里云与 Intercon 完成下载。三个节点在两条路径上均取得出口 IP、运营商和地区，测速峰值最高为 179.00 MB。监听器按 `DIRECT` 规则转发。[服务状态码与实测速率](docs/benchmarks/2026-12-29-dashboard-v4.json)

Android 模拟器的无障碍树在同一个可操作节点上报告 bilibili 的名称和延迟。停机直连为 256 ms，VPN 运行时经测试 HTTP CONNECT 上游为 238 ms，两次均返回 HTTP 200。阿里云下载分别测得 407.4 kbps 和 629.5 kbps，检测进程峰值为 238.29 MB。停机样本显示独立出口查询来源，运行态样本记录了查询请求和代理路径。[Android 界面和上游记录](docs/benchmarks/2026-12-29-dashboard-v4.json)

Android VPN 对照使用专用 API 35 x86_64 模拟器，配置 Impeller OpenGL ES、2 vCPU 和 1,792 MiB 内存。每轮检查画中画期间流量、后台连通、前台恢复和 VPN 释放。加规则负载的每轮额外完成 16 个并发回显。[逐轮 `VmHWM` 与 APK 摘要](docs/benchmarks/2026-12-29-dashboard-v4.json)

| Android 负载 | 配对数 | 最高 `VmHWM`，上一版 → 本版 | 中位数，上一版 → 本版 |
| --- | ---: | ---: | ---: |
| 标准 VPN | 1 | 251.06 → 249.79 MB | — |
| VPN 加 150,001 条规则 | 2 | 258.24 → 254.88 MB | 243.45 → 252.73 MB |

本轮新版 Release 进程最高实测峰值为 **254.88 MB**，距 300 MB 预算尚有 **45.12 MB**。该结果覆盖上述 Windows 与 Android 模拟器负载。

Windows 静态分析通过，Flutter 回归通过 758 项、跳过 5 项，Python 回归通过 110 项。320 dp、双倍字号和高对比度下，11 种语言的分组菜单均通过验证。Ubuntu x64 通过 100 项界面与服务测试、15 项路由测试和 Xvfb 窗口检查。HarmonyOS 通过 100 项界面与服务测试和 17 项网络与 VPN 生命周期测试。RustSec 和 OSV Pub 对锁定依赖均无匹配公告。[验证与构建摘要](docs/benchmarks/2026-12-29-dashboard-v4.json)

### 初版首页网络诊断记录

Windows x64 使用同一 Flutter 渲染器、Corduit 桥接与诊断启动器，交替冷启动本版和上一版。峰值为单进程最高工作集，1 MB 等于 1,000,000 字节。规则负载每轮完成 16 次并发回显，渲染负载每轮执行 10 次导航切换。

| Windows Release 负载 | 上一版最高实测峰值 | 本版最高实测峰值 |
| --- | ---: | ---: |
| 150,001 条规则，4 组 | 182.68 MB | 176.89 MB |
| 1,000,001 条规则，3 组 | 203.78 MB | 205.39 MB |
| 花瓣导航，3 组 | 181.44 MB | 185.65 MB |
| 壁纸导航，3 组 | 188.48 MB | 192.65 MB |

花瓣场景栅格化 P95 的中位数为 4.678 → 4.520 ms，壁纸场景为 5.789 → 5.360 ms。进程 CPU 时间中位数分别为 6.156 → 6.625 秒和 4.594 → 4.859 秒。[逐轮样本与构建摘要](docs/benchmarks/2026-12-29-dashboard-v3.json)

Windows Release 在布拉格、东京和纽约节点完成直连与经 Corduit 监听器的双向 HTTPS 传输。阿里云和 Intercon 均完成两条路径的下载。测速场景最高进程峰值为 **181.69 MB**。监听器测试使用 `DIRECT` 出站规则，公网速率仅代表对应节点在测试时段的单流样本。[节点结果与规则命中数](docs/benchmarks/2026-12-29-dashboard-v3.json)

Android 隔离 Release 在停机与 VPN 运行时均完成阿里云下载，速率及出口查询来源可通过无障碍树读取。运行态由测试配置选中的 HTTP CONNECT 上游转发，测速进程峰值为 **249.21 MB**。[界面结果与上游请求](docs/benchmarks/2026-12-29-dashboard-v3.json)

Android API 35 x86_64 使用同一隔离模拟器、Impeller OpenGL ES、2 vCPU 和 1,792 MiB 内存。配对测试检查画中画、后台流量和 VPN 释放。加规则场景每轮另完成 16 次并发回显，第二组在相同配置的模拟器冷启动后倒序执行。最终包与初版候选包的样本分别记录。[逐轮样本与 APK 摘要](docs/benchmarks/2026-12-29-dashboard-v3.json)

| Android Release 负载 | 上一版最高 `VmHWM` | 本版最高 `VmHWM` | 中位数，上一版 → 本版 |
| --- | ---: | ---: | ---: |
| 标准 VPN，1 组 | 252.45 MB | 244.71 MB | — |
| VPN 加 150,001 条规则，2 组 | 251.86 MB | 255.61 MB | 240.35 → 242.48 MB |

Windows 静态分析通过，Flutter 回归通过 756 项、跳过 5 项，Python 回归通过 110 项。Ubuntu x64 Release 通过 98 项界面与服务测试、15 项路由测试及 Xvfb 窗口检查。HarmonyOS 兼容工程通过 98 项 Flutter 测试和 17 项网络与 VPN 生命周期测试。Android 隔离 APK 与 HarmonyOS 无签名 ARM64 包通过静态包检查。RustSec 和 OSV Pub 均无匹配公告。[验证记录与构建摘要](docs/benchmarks/2026-12-29-dashboard-v3.json)

### 上一版首页 Release 验证

峰值 RSS 以单次进程生命周期为单位，Windows 读取峰值工作集，Android 读取 `VmHWM`。表中 1 MB 等于 1,000,000 字节，预算为 300 MB。共享库映射计入 RSS，系统 GPU 分配、PSS 和其他进程分别计量。

Windows x64 对照使用同一启动程序、Flutter 引擎、Corduit 原生桥接库和 NVIDIA RTX A4000 Laptop GPU。以相反顺序交替启动两版。规则负载分别执行四组和三组，每轮加载 GeoIP 并命中全部 16 次并发回环请求。花瓣和壁纸负载各执行三组，每轮进行 10 次页面过渡，显示刷新率为 144 Hz。

| Windows 场景 | 峰值 RSS 中位数，上一版 → 本版 | 最高峰值，上一版 → 本版 | 栅格化 P95 中位数，上一版 → 本版 |
| --- | ---: | ---: | ---: |
| 150,001 条规则 | 188.20 → 185.15 MB | 189.03 → 186.55 MB | — |
| 1,000,001 条规则 | 203.45 → 198.35 MB | 205.11 → 199.62 MB | — |
| 动态花瓣 | 184.45 → 182.25 MB | 184.49 → 184.04 MB | 4.362 → 3.982 ms |
| 壁纸 | 189.03 → 189.95 MB | 189.07 → 190.21 MB | 4.275 → 4.276 ms |

壁纸场景的进程 CPU 时间中位数由 3.375 秒升至 5.125 秒，三组结果存在明显波动。[逐轮数据与构建摘要](docs/benchmarks/2026-12-29-dashboard-v2.json)

Android 对照采用专用 API 35 x86_64 模拟器，配置 2 vCPU 和 1,792 MiB 内存。每轮清空隔离测试包的数据、导入合成配置并启动标准 VPN。组合场景额外加载 150,001 条本地规则，对规则文件末项域名执行 16 次并发回显。测试检查画中画期间的首页计数、后台的 VPN 流量与通知计数、返回后的采样及停止后的 VPN 释放。

| Android Release 场景 | 峰值 RSS 中位数，上一版 → 本版 | 最高峰值，上一版 → 本版 |
| --- | ---: | ---: |
| 标准 VPN | 247.09 → 242.36 MB | 248.16 → 243.13 MB |
| 标准 VPN 与 150,001 条规则 | 242.47 → 258.99 MB | 256.82 → 265.62 MB |

两版均使用 Impeller OpenGL ES。每个场景执行两组交替冷启动，标准 VPN 的第二组在同配置的模拟器重启后完成。组合场景每轮完成全部回显。新版最高峰值出现在 VPN 建立阶段，距 300 MB 预算还有 34.38 MB。[逐轮采样与 APK 摘要](docs/benchmarks/2026-12-29-dashboard-v2.json)

独立的 Release 界面检查确认首页地址直接显示、RSS 读数刷新，以及启动按钮的按压与取消行为。在 359 × 143 像素的按钮区域中，按压时有 2,557 个轮廓像素改变，取消后恢复至初始轮廓。[界面检查记录](docs/benchmarks/2026-12-29-dashboard-v2.json)

上一批独立测量记录的最高峰值为 Windows 百万规则场景 204.46 MB、Android 标准 VPN 245.27 MB、Android 离线规则负载 275.12 MB。强制 Vulkan 的 Android Profile 包另有单轮 285.39 MB 记录。[上一版各轮样本与构建摘要](docs/benchmarks/2026-12-29-dashboard.json)

Windows Flutter 回归通过 750 项，跳过 5 项，Python 回归通过 110 项。Ubuntu x64 Release 通过 92 项界面与服务测试、15 项路由测试和独立内核检查。Xvfb 软件渲染记录两次启动帧等待超时，随后在 1200 × 800 窗口中采样到应用内容。HarmonyOS 兼容工程通过 92 项 Flutter 测试和 17 项网络与 VPN 生命周期测试，ARM64 无签名包通过静态检查。Apple 检查覆盖 Swift 语法、plist 和 entitlements。RustSec 和 OSV Pub 审计均检出 0 条匹配公告。[构建、测试与审计记录](docs/benchmarks/2026-12-29-dashboard-v2.json)

</details>

### 独立内核同负载对照

2026 年 12 月 29 日在 Windows x64 上对比 Arcadia `arcadia-core`、Concord、mihomo 和 sing-box。Arcadia 的被测内核与当日 Windows 包内可执行文件的 SHA-256 一致。每个进程加载 10,001 条 IP-CIDR 规则，通过混合监听器执行 20 次预热和 200 次 SOCKS5 回环连接，每次回显 256 字节。每种 I/O 模式和匹配位置各执行四轮。延迟为各轮 P95 的中位数，工作集范围来自四种组合的峰值中位数。[逐轮采样与二进制摘要](docs/benchmarks/2026-12-29-dashboard.json) · [测试脚本](scripts/benchmark_standalone_windows.py)

| 独立内核 | 阻塞 Winsock P95，首条 / 末条 | Python 超时套接字 P95，首条 / 末条 | 峰值工作集 |
| --- | ---: | ---: | ---: |
| Arcadia 1.2.0 / Corduit 0.5.1 | 0.770 / 0.885 ms | 15.949 / 16.028 ms | 14.12–14.19 MiB |
| Concord 0.1.1 | 0.846 / 0.888 ms | 16.298 / 16.566 ms | 18.40–18.47 MiB |
| mihomo 1.19.36 | 0.978 / 1.569 ms | 16.364 / 17.002 ms | 30.92–31.57 MiB |
| sing-box 1.14.11 | 0.951 / 1.760 ms | 16.324 / 16.814 ms | 129.17–129.89 MiB |

阻塞 I/O 命中末条规则时，Arcadia 与 Concord 的 P95 中位数相差 0.003 ms，逐轮结果范围重叠。这组负载仅覆盖独立内核的本地 TCP 转发。首页、VPN、远程代理吞吐和移动设备耗电需要相应的测试场景。

### Corduit 源码规则加载

2026-12-20 在 Windows x64、Rust 1.97.0 上对比两份逐条读取文本的 Corduit 0.4.8 构建。改为按层构建域名索引后，独立内核进程的峰值工作集中位数，30 万条后缀从 **129.43 降至 43.42 MiB**，100 万条从 **291.18 降至 119.59 MiB**。16 轮各查询 100,000 次，均命中 50,000 次。两组加载与匹配耗时范围重叠。原始记录见 Corduit 的 `benches/rule-index-windows-x64-2026-12-20.txt`，整应用内存另见 Android 实测。

上述数据来自历史 Corduit 0.4.8 源码构建。0.4.8 移除了 HTTP CONNECT 和 SOCKS5 为展示目标 IP 发起的额外 DNS 查询。

自 Corduit 0.4.8 起，应用根据转换后的规则树和 DNS 策略准备 `Country.mmdb`。仅含 `MATCH,DIRECT`、`GEOIP,LAN` 或 `GEOIP,PRIVATE` 的非空规则表可跳过数据库加载。嵌套国家规则、子表中的国家规则、空规则表的 CN 自动直连和启用国家过滤的备用 DNS 仍需数据库。热重载首次引入这些条件时，应用会先准备数据库。

Android 严格模式下，停机和 Root 模式的首页查询与维护请求也会检查备用 DNS 的国家过滤。启用过滤时，若数据库未能注册，应用会终止这次解析。配置转换在同一后台任务中生成内核 JSON、指纹及回滚信息，避免为生成快照再次解析整份 JSON。

在同一 Windows x64 主机上，两个 Corduit 0.4.8 读者同时打开本项目的 `Country.mmdb`。核对完整内容后共享原始字节，进程峰值工作集中位数从 **20.08 MiB 降至 12.58 MiB**。两组加载耗时范围重叠。该测试只覆盖两个数据库读者。八轮记录见 Corduit 仓库的 `benches/geo-database-windows-x64-2026-12-20.txt`。

### CheckIP 详情解析

首页现在按块提取 CheckIP 的 Nuxt 数据，解压后的整页仍限制为 1.5 MiB。Windows x64、Dart 3.14.2 AOT 使用同一份 533,850 字节的公开页面，按 16 KiB 分块。整页解码和分块提取各运行四个独立进程，每进程预热 5 次、测量 50 次。各轮 P50 的中位数从 **6.52 ms** 降至 **4.09 ms**，进程峰值 RSS 中位数从 **56.16 MiB** 降至 **23.54 MiB**。宿主机同时运行构建任务。测量不含网络请求、Flutter 或 VPN。[复测程序](scripts/benchmark_checkip.dart) · [400 次测量与文件摘要](docs/benchmarks/2026-12-20-checkip-windows.json)

### Android 冷启动与峰值 RSS

2026-12-20 在联网的 API 35 x86_64 模拟器上，按 A/B、B/A、A/B 顺序安装并冷启动 ArcadiaPlus 1.1.3+2 的两套历史 Release 包。A 使用 Corduit 0.4.7 发行依赖，B 使用 Corduit 0.4.8 相邻源码。每轮保留应用数据，使用严格 Native DNS、小型分域配置和 `MATCH,DIRECT`。Android `am start -W` 的 `TotalTime` 衡量 Activity 启动，随后单独连接普通 VPN。正式复测使用最新 APK 摘要，并记录显示来源、VPN 网络编号和三阶段 RSS。[六轮原始数据和 APK 校验值](docs/benchmarks/2026-12-20-android-vpn.json)

| 历史三轮中位数 | 历史 Corduit 0.4.7 发行依赖 | 历史 Corduit 0.4.8 相邻源码 |
| --- | ---: | ---: |
| Activity 冷启动 | 1789 ms | 1707 ms |
| 停机首页探测后 RSS | 208.4 MiB | 208.0 MiB |
| 普通 VPN 连接后 RSS | 226.7 MiB | 218.0 MiB |
| 断开 VPN 两秒后 RSS | 226.3 MiB | 216.4 MiB |
| 启动至断开后采样的峰值 RSS | 231.2 MiB | 221.2 MiB |

六轮均完成 VPN 启停，**停机首页的整应用 RSS 已超过 150 MiB 预算**。停机阶段有 5 次显示 CheckIP，连接阶段六次均显示 CheckIP。两组冷启动范围重叠，样本量和网络波动限制了结论，无法确认更换内核能加快启动。[内存构成与复测步骤](docs/routing-and-android-validation.md#普通-vpn-冷启动与内存复测)另列出共享页和私有页。下方离线测试使用不同的设备参数和工作负载。

### Android 离线规则加载

使用 Corduit 0.5.1 在 API 35 x86_64 离线模拟器交替完成三组 Release 测试。每轮加载 150,001 条域名规则并命中 16 个并发回环请求。调整前后的进程峰值 RSS 中位数分别为 **268.70 MiB** 和 **269.28 MiB**，六轮均低于 300,000,000 字节。第四组因 ADB 超时终止。[测试记录与 APK 摘要](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

[六次冷启动的原始记录与 APK 校验值](docs/benchmarks/2026-12-20-android-rss.json)来自同一台 Android API 35 模拟器，使用 x86_64 Release、2 核、2560 MiB 内存、1080 × 2340、440 dpi 和宿主 GLES。测试关闭 Vulkan 和外部网络，按 A/B、B/A、A/B 顺序安装并启动两个历史版本。每次启动前清空基准包数据并授予通知权限。A 使用原有 Dart 资源加载和域名校验路径，B 使用原生 GeoIP 安装与逐字符域名校验。两版均使用当时的 Corduit 0.4.7。

| 截至各阶段的进程峰值 RSS 中位数 | A | B |
| --- | ---: | ---: |
| 首页与 GeoIP 准备完成 | 227.4 MiB | 220.9 MiB |
| 规则集准备完成 | 233.5 MiB | 232.3 MiB |
| 进程全程 | 243.7 MiB | 245.9 MiB |

六次均加载 150,001 条规则，16 个并发回环请求全部命中。B 的全程峰值依次为 246.4、245.9、238.8 MiB，**均超过 150 MiB 预算**。启动阶段的下降未延续至全程。基准未启用系统 VPN 或 root 接管。模拟器进程 RSS 包含共享映射，不能用 PSS 或内核堆计数替代，也不能据此推断 ARM64 真机占用。

### Windows 玻璃导航与内存复测

2026 年 12 月 29 日，在 NVIDIA RTX A4000 Laptop GPU 上使用 Flutter 3.50.4、Impeller OpenGL ES 和 Corduit 0.5.1 运行隔离的 Windows x64 Release [基准程序](scripts/verify_memory_budget.dart)。三个独立进程各加载 150,001 条规则，每轮 16 次并发回环请求全部命中。进程峰值 RSS 中位数为 **170.15 MiB**。三轮均低于 300,000,000 字节的进程预算，均高于历史对照线 150 MiB。

另用同一 Windows 启动程序、Flutter 引擎和原生桥接库，对上一版玻璃导航与本版 Dart AOT 各执行八次相同的规则加载测试。每组交换启动顺序，第四组期间宿主机启动了另一个虚拟机。规则准备完成时，进程峰值 RSS 的中位数由 170.83 MiB 降至 169.50 MiB。计入并发请求和清理阶段后，整进程峰值中位数由 **174.40 MiB** 升至 **177.71 MiB**。该负载使用默认花瓣背景，未加载壁纸图片，未观察到整进程峰值下降。

以下两组测试的窗口均为 1184 × 761，显示刷新率为 144 Hz。每组执行 10 次页面切换。若构建或栅格化任一阶段超过单帧预算（约 6.94 ms），该帧计为超预算帧。

| 场景 | 帧数 | 构建 P95 | 栅格化 P95 | 超预算帧 |
| --- | ---: | ---: | ---: | ---: |
| 1080 × 720 壁纸，设置页与五个二级页面往返 | 336 | 1.720 ms | 5.659 ms | 11 |
| 动态花瓣，首页与设置页往返 | 487 | 1.910 ms | 4.397 ms | 7 |

表中数据采集于平台构建和模拟器退出后。此前宿主机并发构建并运行 Linux 虚拟机时，同一程序的壁纸场景栅格化 P95 为 23.149 ms，307 帧中有 34 帧超预算。两次采样无法分离各项负载和滤镜的影响。[历史 60 Hz 测量](docs/benchmarks/2026-12-29-wallpaper-navigation.json)采用不同的帧预算。

[像素测试](scripts/verify_glass.dart)以 `C = R − B` 表示红、蓝通道之差。向缓存策略传入模拟 RSS 值 370,000,000 字节，分 20 步滚动背景 160 像素，胶囊内固定位置的 `C` 由 `-51` 变为 `40`。模拟内存告警后，两次无新告警采样使滤镜恢复，回到顶部时 `C` 再次为 `-51`。

固定着色和渐变层，分别开关两处折射着色器并交换背景色块，指示器下缘有 **530** 个像素、胶囊下缘有 **3,859** 个像素的 `C` 变化量随之反向。在 300 × 88 的测试区域中关闭模糊后，横向色块边界由第 16、44、72 行分别移至第 15、44、73 行，中心位置保持不变。

在色块边界左右各取一个距离边界 4 像素的采样点，计算两点 `C` 值的绝对差。将 σ 从 0 调至 16，胶囊的 Liquid Glass 测量值从 `62` 降至 `14`，高斯模糊从 `63` 降至 `15`。Aero Glass 在 σ 为 16 时测得 `14`，实色为 `0`。单独测量指示器时，高斯模糊的局部 σ 从 0 增至 8，测量值从 `100` 降至 `43`。Liquid Glass 指示器只折射下层内容，两次均为 `94`。[原始样本、测量方法与构建校验值](docs/benchmarks/2026-12-29-navigation-effects.json)

#### 壁纸解码内存

同一 Windows Release 程序分别调用基础提交 `3cc1285` 与本次的壁纸解码实现。两处视图共享同一张 1,536 × 1,536 的 PNG（7,080,032 字节）。每种模糊强度交替启动四组新旧进程，下表为各组中位数。峰值增量以空白首帧时的峰值为基准，测量截至两处视图均已显示图片。

| 模糊强度 | 解码进程峰值 RSS，调整前 → 调整后 | 峰值增量，调整前 → 调整后 | 释放两处视图后的图片缓存，调整前 → 调整后 |
| --- | ---: | ---: | ---: |
| σ = 0 | 97.91 MiB → 91.21 MiB | 33.00 MiB → 25.54 MiB | 9 MiB → 0 |
| σ = 18 | 98.73 MiB → 92.06 MiB | 33.22 MiB → 26.76 MiB | 4 MiB → 0 |

两组解码进程的峰值 RSS 均下降约 6.8%，相对空白首帧的峰值增量分别下降 22.6% 和 19.4%。测试期间宿主机还有其他构建任务。此场景未加载首页、规则集或 VPN。独立的 `--wallpaper-cache` 检查确认，清晰、模糊和最低缓存预算下的模糊壁纸分别占用 9、2.25 和 1 MiB 的解码帧空间。图片缓存归零仅表示 Flutter 不再保留该帧。

<details>
<summary>在 Windows x64 上复测</summary>

安装锁定依赖后，在仓库根目录运行以下 PowerShell 命令。基准入口使用独立的数据目录。测量期间保持窗口可见，启用系统动画并记录显示刷新率。最后一条命令将 Release 目录恢复为应用入口。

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

前三次启动测量进程峰值 RSS。后续四次分别测量壁纸页面过渡、玻璃像素、动态花瓣下的主导航和壁纸解码缓存。渲染器不支持着色器滤镜时，`shaderSupported` 为 `false`，记录中省略折射位移。

在恢复正式应用入口前，使用 `--memory-pressure` 可在同一进程中验证内存告警后的缓存收缩和回环转发。检查通过时，`ARCADIA_MEMORY` 会包含 `memoryPressureVerified`。

诊断构建支持 `--service-status` 和 `--network-speed --server=aliyun`。保持窗口聚焦，分别采集 `ARCADIA_SERVICES` 与 `ARCADIA_SPEED`。每次先走直连，再通过临时 Corduit 监听器和 `DIRECT` 规则复测。

如需单独复测壁纸解码，使用包含提交 `3cc1285` 的 Git 仓库运行 `python scripts/benchmark_wallpaper.py`。[脚本](scripts/benchmark_wallpaper.py)生成固定输入，将 16 次测量写入 `build/wallpaper-memory.json`，并重新构建正式应用入口。

</details>

#### 历史对照

2026 年 12 月 28 日的 Windows x64 Release 采用 crates.io 的 Corduit 0.5.1、Fastun 0.2.0 与 Rust 1.97.0，调整前后各运行八轮并交替启动。每轮均加载首页、GeoIP 和 150,001 条域名规则，16 个并发回环请求全部命中。进程峰值 RSS 中位数从 **151.58 MiB**（147.45–161.48 MiB）降至 **147.85 MiB**（145.85–162.41 MiB）。调整后八轮中有五轮达到历史对照线 150 MiB。[测试记录与构建摘要](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

Windows 使用同一原生库分别通过字节接口和暂存文件接口校验 480,000 条域名，每种格式各完成四组配对测试。校验阶段的峰值 RSS 增量中位数，SRS 从 **68.03 MiB** 降至 **50.72 MiB**，MRS 从 **79.29 MiB** 降至 **54.17 MiB**。另四组测试对 11,415,783 字节的配置执行流式摘要和回滚压缩，峰值 RSS 增量中位数从 **78.64 MiB** 降至 **59.71 MiB**，还原后的文档与原始字节一致。[样本](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json) · [复测步骤](docs/routing-and-android-validation.md#binary-rule-validation)

较早的一组联调数据来自同一份相邻 Corduit 源码原生库。三组交替测试的峰值 RSS 中位数从 **157.33 MiB** 降至 **148.66 MiB**，调整后的三轮峰值分别为 **162.72、146.97、148.66 MiB**。[历史样本](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

该联调构建在 1184 × 761、60 Hz 下完成 10 次首页与设置页切换，共采集 365 帧。构建和光栅化 P95 分别为 **1.953 ms** 和 **1.792 ms**，两个阶段均未记录超预算帧。[帧统计](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

[原始采样、基准源码与公开规则样本校验值](docs/benchmarks/2026-12-19-windows-glass.json)

早期 Windows x64 Release 使用隔离的测试目录和 Impeller OpenGL ES 后端。[帧时间基准](scripts/verify_memory_budget.dart)在 1184 × 761、60 Hz 下切换首页与设置 10 次。该组第二轮采集 359 帧，构建和光栅化 P95 分别为 **1.525 ms** 和 **1.547 ms**。第一轮采集 361 帧，对应数值为 5.378 ms 和 1.933 ms。两轮均未发现任一阶段超过 16.67 ms 的样本。

同一历史构建的[玻璃像素测试](scripts/verify_glass.dart)在 390 × 600 窗口内将背景滚动 160 像素。胶囊内固定位置的红减蓝通道差从 `-59` 变为 `46`。保持渐变和高光不变，仅切换折射滤镜，再反转背景色块的排列，镜片下缘有 **544 个像素**的差值随之反向。

2026 年 12 月 25 日，Corduit 0.4.9 和 Tokio 1.55.0 的 Windows x64 Release 三次加载首页、GeoIP 和 150,001 条域名规则。每轮 16 个并发回环请求全部命中。整进程峰值 RSS 为 **159.90、157.88、158.14 MiB**，三轮均超出 **150 MiB** 预算。规则读取优化前的三轮中位数为 165.96 MiB，本轮为 158.14 MiB。[原始样本和构建校验值](docs/benchmarks/2026-12-25-windows-corduit-0.4.9.json)

同日四对交替复测中，现有分块读取的峰值 RSS 为 **158.16–162.28 MiB**，中位数 **159.84 MiB**。减少 YAML 扫描临时子串的版本波动更大，两个版本的中位数相差不到 1 MiB。保留现有分块实现，八次测量均超出 150 MiB 预算。[交替复测样本](docs/benchmarks/2026-12-25-windows-app-memory-ab.json)

12 月 19 日的三轮同负载测试峰值为 183.0、187.4、195.3 MiB。[历史样本](docs/benchmarks/2026-12-19-windows-glass.json)

### 历史基准

2026 年 12 月 12 日至 13 日，使用 Windows 11 x64（10.0.26300）、Intel Core i7-11850H、Flutter 3.50.2 和 Rust 1.100.1 进行测试。ArcadiaPlus 1.1.2+3 Release 使用 crates.io 发行的 Corduit 0.4.5 和 NextJson 0.1.6。[本轮原始样本与构建校验值](docs/benchmarks/2026-12-12-corduit-0.4.5.json)和[此前的相邻源码测试](docs/benchmarks/2026-12-12.json)分别记录。

**Windows 路由与内存。** 两个独立进程分别写入和恢复全局模式、监听端口及 `GLOBAL` 成员。恢复后的首个 HTTP 请求经混合端口到达本地测试服务。另一次测试加载首页、GeoIP 数据库及 150,001 条域名记录，16 次并发 HTTP 请求全部命中指定规则集。当时测得进程峰值 RSS 为 **191.9 MiB**（201,199,616 字节）。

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

使用仓库锁定的引擎依赖和 Python 3.11 或更高版本，在 PowerShell 中执行以下命令。基准程序使用独立的应用数据目录。写入与验证命令必须依次执行，且两次启动应具有不同的进程号。`$mihomo` 指向 Clash Verge 随附的 Mihomo 可执行文件，`$baseline` 指向使用 Corduit 0.4.4 的归档桥接库。缺少历史构建时可省略 `--baseline-dll $baseline`。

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

主机 CPU 占用按每条测试命令执行前后的 Windows `GetSystemTimes` 计数差计算，包含启动和清理时间。计算方式为 `100 × (1 − ΔIdle / (ΔKernel + ΔUser))`。

使用 `flutter build apk --release --target-platform android-arm64 --target scripts/verify_memory_budget.dart` 构建 Android RSS 基准。x86_64 模拟器可将目标平台改为 `android-x64`。在测试设备上安装生成的独立测试包，并为 `com.blueokanna.arcadiaplus.memorybench` 授予通知权限。

```sh
python scripts/benchmark_android_rules.py --serial <序列号> --apk <已安装的测试包路径> --rounds 3 --output rules.json
```

[采集程序](scripts/benchmark_android_rules.py)在测试前后校验安装包摘要，仅重启独立测试包。每轮按 Android 进程启动记录配对 `ARCADIA_MEMORY_STAGES` 和 `ARCADIA_MEMORY`，核对冷启动、150,001 条规则和 16 次并发命中。`providerMicros` 仅计入规则准备时间，`peakRssBytes` 覆盖整个进程。系统提供 PSS 时一并记录。报告不含设备序列号、进程号或原始日志。若构建时指定了 `DOMAIN_COUNT`，将 `--entries` 设为该值加一，计入末尾的回环规则。

测试 VPN 停止时的节点延迟，在同一构建命令中加入 `--dart-define=VERIFY_PROFILE_LATENCY=true`。从 `ARCADIA_LATENCY` 记录核对单节点和批量读数、失败分类及内核释放结果。[测试源码](scripts/verify_memory_budget.dart)

历史首页 PSS 对比使用独立模拟器，安装 `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64` 生成的 x86_64 包和 MetaClash 的 x86_64 发行包。本地 ArcadiaPlus 包使用 Android 调试证书签名。关闭网络，清空两款测试应用的数据并授予相同的通知权限后运行 `python scripts/benchmark_android_dashboard.py <设备序列号>`。脚本会交替启动并强制停止两款测试应用。

</details>

</details>

## 开发

主线使用 Flutter **3.50.2** 和 Dart **3.14.2**。Rust CI 固定 **1.97.0**，Android CI 使用 JDK **17** 与 NDK **28.2.13676358**。两端依赖版本记录在锁文件中。

Dart 与 Rust 使用 [Calivene 1.1.0](https://pub.dev/packages/calivene)。绑定已纳入版本管理。变更 Rust 公共接口后，在仓库根目录用同版本的 `calivene_codegen generate` 按 [calivene.yaml](calivene.yaml) 重新生成绑定。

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
| Android | `flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64,android-x64` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| iOS（未签名构建） | `flutter build ios --release --no-codesign` |
| Linux | `flutter build linux --release` |

Windows 构建需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载、MSVC 可再发行文件，以及创建 Flutter 插件符号链接的权限。Android 分类器与 CargoKit 引擎均使用 Rust 1.97.0，需安装 `armv7-linux-androideabi`、`aarch64-linux-android` 和 `x86_64-linux-android` 目标。

Windows Release 构建完成后，可在仓库根目录运行与 CI 相同的原生导入测试。测试使用合成节点和本地回环服务，覆盖多格式转换、订阅刷新、策略组顺序、路由和 WASM。无需填写真实订阅地址。

```powershell
python scripts/check_profile_assets.py build/windows/x64/runner/Release
python scripts/stage_profile_worker.py build/windows/x64/runner/Release
flutter test --no-pub --concurrency=1 `
  --dart-define=RULESET_NATIVE_LIBRARY=build/windows/x64/runner/Release/rust_lib_arcadiaplus.dll `
  --dart-define=PROFILE_WORKER_TEST=build/windows/x64/runner/Release/arcadia-core.exe `
  test/ordered_routes_test.dart test/profile_resources_test.dart test/subscription_panels_test.dart `
  test/profile_compatibility_test.dart test/subscription_roundtrip_test.dart test/mihomo_overrides_test.dart
```

本机已安装 sing-box 时，可运行[协议互操作测试](test/proxy_protocol_probe_test.dart)（已验证 1.14.11）。证书测试核对 Hysteria2 默认校验、显式开启和显式跳过校验的行为，并让 HTTPS 目标出示与代理相同的自签名证书，检查两层校验相互独立。批量测试验证 48 个 VLESS REALITY Vision 和 33 个 Hysteria2 身份各命中自己的回环服务一次，最低延迟推荐保留原策略组选择。凭据仅在测试进程间传递，无需外网或 VPN。

```powershell
$peer = (Get-Command sing-box.exe -CommandType Application).Source
flutter test --no-pub `
  --dart-define=RULESET_NATIVE_LIBRARY=build/windows/x64/runner/Release/rust_lib_arcadiaplus.dll `
  "--dart-define=ARCADIA_SING_BOX=$peer" test/proxy_protocol_probe_test.dart
```

Android 分类器采用 `no_std`。[规则分页、搜索和物理 DNS 筛选](rust/src/portable.rs)仅依赖 `core` 与 `alloc`，已为 `thumbv7em-none-eabi` 和 `aarch64-unknown-none` 两个裸机目标编译为 Rust 库。发行后的验证还覆盖了配置指纹格式化和 HarmonyOS 跨进程分页。平台桥接、文件和网络运行时依赖 `std`。

从仓库根目录运行以下命令，可复现 CI 的 Android JVM 测试和 Release Lint。Windows 将 `./gradlew` 替换为 `.\gradlew.bat`。

```sh
flutter build apk --debug --no-pub --split-per-abi --target-platform android-arm,android-arm64,android-x64
flutter build apk --release --no-pub --split-per-abi --target-platform android-arm,android-arm64,android-x64
dart --packages=build/rust_lib_arcadiaplus/build/build_tool/.dart_tool/package_config.json rust_builder/cargokit/build_tool/tool/verify_courierust.dart
cd android
./gradlew :app:testDebugUnitTest :app:lintRelease
```

`verify_courierust.dart` 在宿主机验证 Android 构建使用的[交叉签名修复](rust/patches/courierust_cross_sign.rs)，并核对 Corduit 与 RecurseX 共用同一份 Courierust。测试使用独立源码副本和锁文件。Release Lint 检查应用模块的最低 API 兼容性。检查失败时，GitHub Actions 会上传可用的 `android-release-lint` 报告。[CI 工作流](.github/workflows/ci.yml)

### 引擎来源与本地联调

[rust/Cargo.toml](rust/Cargo.toml) 将桌面、独立内核和移动端的 Corduit 精确锁定为 crates.io 的 `0.5.3`。[依赖锁文件](rust/Cargo.lock)同时锁定 Fastun `0.2.0`、Tokio `1.55.1`、RecurseX `0.2.7`、Courierust `1.1.4` 和 NextJson `0.1.6`。在 ArcadiaPlus 根目录执行以下检查。

```powershell
python scripts/check_engine_dependencies.py
cargo test --manifest-path rust/Cargo.toml --all-features --locked
```

若需联调相邻的 Corduit 源码，可使用[独立锁文件配置](.cargo/sibling-corduit.toml)。首次运行 `cargo --config .cargo/sibling-corduit.toml generate-lockfile --manifest-path rust/Cargo.toml`，随后用 `python scripts/check_engine_dependencies.py --sibling-corduit` 核对来源。[验证记录](docs/routing-and-android-validation.md)

同时联调 NextJson 时，将 `ArcadiaPlus`、`Corduit` 和 `NextJson` 放在同一父目录，改用以下配置。首次解析会生成独立的 `.build/local-engines/Cargo.lock`。

```powershell
Set-Content .cargo/local-engines.toml 'include = ["sibling-engines.toml"]' -Encoding ascii
cargo +stable generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable test --manifest-path rust/Cargo.toml --all-features --locked
```

本地覆盖由 [Cargo 配置](.cargo/sibling-engines.toml)定义。发行构建前应移走 `.cargo/local-engines.toml`，并执行 `python scripts/check_engine_dependencies.py`。两个构建的版本号可能相同，实际来源以 Cargo 解析结果为准。

在仓库根目录设置 `ANDROID_HOME`，将 `ANDROID_NDK_NM` 指向固定版本 NDK 中的 `llvm-nm` 可执行文件，运行以下检查。

```sh
python scripts/verify_android_apks.py --llvm-nm "$ANDROID_NDK_NM"
```

脚本检查 Debug 与 Release 各四包的签名、版本、ABI、Flutter 运行时、JNI、测速入口、分类器和资源。ARMv7 要求 4 KiB 对齐，ARM64 和 x86_64 要求 16 KiB 对齐。[发行工作流](.github/workflows/release.yml)在验证后暂存两种 ARM 分包及通用包，共六包。更新清单仅列出三种 Release 包。官方仓库要求 Release 包沿用 `v1.1.5+1` 的签名证书，并禁止 Debug 包使用该证书。本地可用 `--release-certificate-sha256` 指定预期的证书指纹。

更新 `pubspec.yaml` 的版本时，在 `CHANGELOG.md` 中为同一版本补齐发布说明，标题包含构建号，例如 `## 1.1.3+3`。提交前运行 `python scripts/check_release_notes.py`，核对版本、标题唯一性和条目内容。[变更记录](CHANGELOG.md)

手动发布会在构建前为本次提交创建远端版本标签，发布时再次核对标签与提交。若构建失败，重跑该次工作流可继续使用同一标签。若要发布不同提交，请更新版本和发布说明。[发行工作流](.github/workflows/release.yml)

版本标签触发的发布跳过 Apple 安装包。从默认分支手动运行 **Stable App Release** 时，`build_macos` 与 `build_ios` 可分别开启，默认均关闭。开启 macOS 构建会生成 PKG、DMG 和 ZIP。

开启 `build_ios` 会编译并验证 arm64 iOS 设备版。签名材料齐全时，工作流导出、校验并发布供登记设备安装的 Ad Hoc IPA。缺少签名材料时，工作流验证未签名的 `.app`，其他平台可继续发布。发行必须包含 IPA 时，开启 `require_signed_ios`，它也会自动启用 iOS 构建。

在仓库 Actions Secrets 设置 `IOS_DISTRIBUTION_CERTIFICATE_BASE64`（含私钥的 Apple Distribution PKCS#12）、`IOS_DISTRIBUTION_CERTIFICATE_PASSWORD` 和 `IOS_AD_HOC_PROFILE_BASE64`（`com.blueokanna.arcadiaplus` 对应的 Ad Hoc 描述文件）。描述文件须包含该证书与目标设备。材料齐全后的签名、导出和校验错误会阻止发布。[发行工作流](.github/workflows/release.yml)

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

通过 GitHub Issues 报告问题或提出功能请求。错误报告请附应用版本、系统版本、复现步骤和相关日志。[提交 Issue](https://github.com/blueokanna/ArcadiaPlus/issues)

界面改动应附更新后的预览。网络改动应说明命中规则、实际出口和验证环境。请勿在 Issue、日志或截图中提交订阅地址、密码、令牌与私有节点信息。

<a href="https://star-history.com/#blueokanna/ArcadiaPlus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=blueokanna/ArcadiaPlus&type=Date&theme=dark">
    <img alt="收藏历史" src="https://api.star-history.com/svg?repos=blueokanna/ArcadiaPlus&type=Date" width="640">
  </picture>
</a>

## 许可证与依赖

项目源码按 **PolyForm Noncommercial License 1.0.0** 提供。许可范围、修改与分发条件见 [LICENSE](LICENSE)。第三方字体、GeoIP 数据与 Wintun 等资源适用各自的许可。

核心依赖包括 Flutter、Rust、Calivene、Corduit 与 RecurseX。具体版本与功能开关见 [pubspec.yaml](pubspec.yaml) 和 [rust/Cargo.toml](rust/Cargo.toml)。

### 许可方附加条款

首次启动时，应用以系统字体显示以下免责条款。提示页使用设备的首选语言，中文根据系统指定的文字或地区显示简体或繁体。系统首选语言超出支持范围时，提示页使用英文。选择「已知风险，继续」后，应用在本机保存确认记录，以后启动时直接进入主界面。选择「退出」会关闭应用，下次启动时再次显示条款。清除应用数据后需重新确认。

本节由 [LICENSE](LICENSE) 中 Required Notice 所列的许可方制定，独立于 PolyForm Noncommercial License 1.0.0 的官方文本。其效力不扩张或取代该许可证授予的任何权利。

#### 违法使用免责

在适用法律允许的范围内，许可方对任何违法使用本软件的行为，或任何其他自然人或实体使用本软件、其修改版本或基于本软件创作的新作品实施违法行为所引起的任何损失、损害、费用、罚款、制裁或其他后果，均不承担任何性质的责任。无论适用何地的管辖规则、请求基于何种法律依据，也无论许可方是否知悉或有能力阻止该等使用，均适用本条款。利用本软件实施违法行为不属于许可用途，且构成对本条款的违反。
