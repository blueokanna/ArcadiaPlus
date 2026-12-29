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

从对应版本获取安装包，并核对发行页提供的 SHA-256 摘要。[下载发行包](https://github.com/blueokanna/ArcadiaPlus/releases)

- **Windows x64**：运行 `*-windows-x64-setup.exe`，或解压 `*-windows-x64-portable.zip` 后运行 `arcadiaplus.exe`。两种包均随附 MSVC 运行库。覆盖安装时，Windows Restart Manager 负责关闭占用文件的旧实例，安装完成后通过 Windows Shell 启动应用。
- **Android**：使用 Release APK，系统最低要求为 Android 7.0（API 24）。覆盖安装需要匹配的签名和更高的 `versionCode`。

若旧版 Windows 安装器报错 `CreateProcess failed; code 740`，请打开 `arcadiaplus.exe` 的「属性 → 兼容性」。如果勾选了「以管理员身份运行此程序」，取消勾选后可按当前用户权限启动。[Windows 启动验证](docs/routing-and-android-validation.md#windows-安装与启动)

## Windows 代理设置

1. 进入「配置」，导入订阅或本地文件，选中需要启用的配置。尚未选择配置时，首页服务卡片可直接打开配置页。
2. 在首页选择路由模式。使用全局代理时，打开「代理 · GLOBAL」，核对当前成员。若该成员仍为策略组，继续核对其实际出口。
3. 点击首页启动按钮。服务启动后确认「系统代理」已开启。关闭自动接管时，可手动开启该开关，或在应用内显式指定本地代理地址与混合端口。
4. 建立新连接，在「连接」中核对目标和出口。切换模式不会迁移现有 TCP 连接。浏览器复用连接时，应先断开相应连接再进行验证。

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
| 界面 | 中英文、明暗主题、动态配色、自定义字体与背景，以及手机、平板和桌面的响应式布局 |
| 系统集成 | Android VPN 与快捷设置磁贴、Windows 系统代理与 Wintun、Linux 与 macOS 系统代理 |

### 配置导入与备份

HTTP(S) 订阅默认开启自动更新，间隔为 120 分钟，可在单项订阅的编辑页修改。文件、剪贴板和订阅正文支持 UTF-8 编码的 Clash YAML、JSON、逐行节点链接和 Base64 列表，大小上限为 16 MiB。鸿蒙通过系统文档选择器读取授权文件，保存本地副本。取消选择不会修改配置。

进入「配置 → 添加配置 → 扫码导入」。Android、iOS、macOS 与 HarmonyOS NEXT 支持摄像头取景，Windows 与 Linux 可选择照片或截图。各平台在本机识别图片中的二维码，接受 HTTP(S) 订阅地址、节点分享链接和受支持的配置正文。核对来源并确认后才会保存配置或连接订阅服务器。照片文件上限为 16 MiB，像素数上限为 2400 万。

从服务商后台复制完整的 Clash Meta 或 VLESS 订阅地址。若提示链接返回网页，请检查是否复制了官网或登录页，以及订阅令牌是否仍有效。订阅地址和节点链接都可能包含凭据，请勿公开分享。

地址栏接受 `ss`、`vmess`、`vless`、`trojan`、`socks5`、`hy2`、`hysteria2`、`sudoku`、`naive+https` 和 `naive+quic` 链接。客户端在本地解析链接，将节点加入手动选择组 `Proxy`，末条规则为 `MATCH,Proxy`。任一链接不受支持时，整份列表导入失败。订阅刷新失败时保留上一份有效配置。

「从 WebDAV 导入」接受 HTTPS 文件地址。用用户名和密码登录，使用 Bearer 令牌时留空用户名。凭据仅用于本次操作。「备份到 WebDAV」上传已保存的源配置，可能包含节点密码。覆盖已有文件需要服务器返回强 ETag，并由用户确认。远端版本变化时请先核对文件内容。

Android 默认通过系统解析订阅和规则下载所需的域名，HTTPS 连接按原始主机名校验证书。启用严格 DNS 后，订阅导入会单独报告加密解析失败。启动时，配置校验失败、规则集缺失和准备期间的配置变更会分别提示。

VLESS 分享链接支持 REALITY、`flow=xtls-rprx-vision`、`flow=xtls-rprx-vision-udp443` 和 `packetEncoding=xudp`。Vision 使用原始 TCP，接受 `type=tcp` 和 `type=raw`。REALITY 的 `pbk` 为公钥，`sid` 为最多 16 位的偶数长度十六进制短 ID，允许留空。Clash 配置可使用 `reality-opts`，建议给短 ID 加引号，例如 `short-id: '0012'`。导入完整配置会保留原策略组与规则。

`reality-opts.support-x25519mlkem768` 接受布尔值。ArcadiaPlus 在订阅原文中保留这个可选能力标记。当前 Corduit 使用 X25519 并验证 REALITY 服务端身份，尚不提供 X25519MLKEM768 混合密钥交换。

经代理查询的主 DoH 地址须使用同一已声明的 `#策略组名`，并通过 `proxy-server-nameserver` 解析节点域名。此模式拒绝 `fallback` 和本地 DNSSEC，所选代理失败时返回查询错误。DNS 分流支持 `rule-set:ads,trackers` 等规则集组合和 `rcode://success` 本地空应答。使用 `IP-ASN` 时，将 `GeoLite2-ASN.mmdb` 放在可执行文件旁，或在启动前设置 `CORDUIT_ASN_DB`。

Windows 首次下载 HTTPS 规则集时可使用系统中已启用的其他本机回环代理，并遵循绕过列表。该逻辑不更改 Windows 代理设置，订阅地址的下载方式保持不变。

客户端使用合成节点离线校验内核的传输能力。订阅中的隧道证书和私钥须使用内联 PEM。SSH 须配置固定的 `host-key`。[协议与监听](#协议与监听)

Tsubasa 和 Nowhere 可经官方客户端的回环 SOCKS5 端口接入。启用桌面 TUN 时，在 `tun.route-exclude-address` 以 IPv4 `/32` 或 IPv6 `/128` 添加客户端的远端传输地址，使上游连接保留物理路由。桌面客户端向 Corduit 传递接口、MTU、路由和 DNS 接管参数，接管由应用中的开关启用。Corduit 0.5.1 为无需发起 DNS 查询的内联目标 CIDR 建立前缀索引，保留首次命中顺序。[Corduit 传输说明](https://github.com/blueokanna/Corduit/blob/main/wiki/Transports.zh-CN.md)

### 用 WASM 生成副本

在配置菜单选择「用 WASM 生成副本」，打开经过审查的本地 `.wasm`（最多 4 MiB）或 UTF-8 `.js`（最多 1 MiB）。脚本能读取完整配置，包括凭据和已合并的自定义规则。应用一次执行一个转换，限制指令预算和线性内存。检查节点、策略组、规则数量和 DNS 变更后，可命名并保存独立副本。关闭预览会放弃结果。

Windows、macOS 和 Linux 发行包内置 `arcadia-core`，可选择「无预算模式」。每次运行均须确认已审查脚本。独立进程通过匿名管道接收配置、保留 Clash 格式，关闭预览即终止。该模式取消 Corduit 的指令与线性内存预算，失控脚本可能耗尽系统内存。WASM 文件上限为 16 MiB，JS 文件上限为 1 MiB，请求与结果上限各为 16 MiB。移动版使用有预算的运行时。本地桌面构建可在 `flutter build` 后执行 `python scripts/stage_profile_worker.py <应用包目录>`。[执行器打包脚本](scripts/stage_profile_worker.py)

JS 仅在打包的 QuickJS WASM 模块内运行。可声明同步或异步 `main(config)`，也可在单文件 ES 模块中导出 `main` 或默认函数。入口须返回配置对象。Rust guest 为每次调用使用独立的内存、时间快照和随机种子。`console.log` 等日志会被丢弃，避免输出凭据。脚本无法导入外部模块，也没有文件、网络、浏览器或 Surge/Loon 宿主接口。Python 构建脚本校验 QuickJS 与工具链归档的摘要，并拒绝含宿主导入的产物。[WASM 接口](https://github.com/blueokanna/Corduit/blob/main/wiki/Profile-Workflows.zh-CN.md) · [构建脚本](scripts/profile-js/build.py) · [QuickJS 许可](assets/QuickJS-LICENSE.txt)

```js
function main(config) {
  config.rules = ["DOMAIN,ads.example.org,REJECT", ...(config.rules ?? [])];
  return config;
}
```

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

### 加密 DNS

「禁止明文 DNS（严格）」默认关闭，可在启用「优先加密 DNS」后单独开启。更新应用时保留已保存的选择。普通 VPN 在严格模式下同时接管双栈、局域网和应用自身流量。UDP/TCP 53 交给 Corduit，规则与全局模式均拒绝绕过解析器的 53 和 853 端口连接。解析和引导只使用经过证书校验的加密端点，失败时返回解析错误。

严格模式会将已知公共解析器升级到同一运营方的加密端点，移除订阅中的 `114.114.114.114` 和 `114.114.115.115` 明文引导。分域组只保留兼容的上游。没有可用上游的分域查询在本机失败，避免私有域名进入公共解析器。若主解析器、备用解析器或自定义引导仍不兼容，请在 DNS 设置中指定加密端点。

未连接时，严格模式仍为首页探测、检查更新、下载安装包、刷新订阅和规则集提供加密解析。新建连接和重定向都按当前策略解析，失败时不会回退到系统 DNS。普通 VPN 连接后，更新与下载只通过已验证的本应用 VPN 网络解析。订阅内容的传输安全取决于 URL，请优先使用 HTTPS。

**保护范围** 停机时不接管系统及其他应用。Corduit 直连加密解析器，解析器看到的来源地址可能与代理出口不同。应用自带 DoH 遵循 HTTPS 路由。Android「私人 DNS」指定提供商时，系统可能拒绝在此 VPN 上解析，可改用「自动」。[双栈报文计数与故障测试](docs/routing-and-android-validation.md#修复后的全设备计数)

订阅未配置 DNS，或启用「覆盖 DNS」并使用默认列表时，客户端使用阿里云公网 DNS 的 IPv4 DoH 和 IPv6 DoT。快捷添加提供阿里云 IPv4／IPv6 DoQ（UDP 853）、Quad9 恶意域名拦截、Control D Malware 和 AdGuard 标准版（同时拦截广告与跟踪）。这些预设均未启用成人内容分类过滤。需要恶意域名拦截时，主用和备用列表应选用同一过滤策略。

DoH、DoH3、DoT 和 DoQ 均支持指定连接 IP 和证书域名，如 `https://223.5.5.5/dns-query#dns.alidns.com` 或 `tls://[2400:3200::1]:853#dns.alidns.com`。使用 IP 作为证书标识时，它必须与连接地址一致。严格模式下，若分域解析器只提供主机名，请显式配置带 IP 的加密引导，以免私有解析器名称交给自动选择的公共上游。

未指定模式时，ArcadiaPlus 优先使用 Fake-IP。启用「覆盖 DNS」时应用本机模式，否则沿用配置显式声明的模式。启动准备阶段检查 Fake-IP 的 IPv4 地址池是否在 `/16` 至 `/24` 范围内，以及是否与隧道排除路由重叠。地址池不可用时自动采用 Redir-Host，继续使用配置中的上游与加密策略。Corduit 将旧配置中的 `normal` 和 `redir-host` 解析为同一种真实地址模式，设置中统一显示为 Redir-Host。

Fake-IP 使用 IPv4 地址池。启用 IPv6 后，可用 Redir-Host 或通过 `fake-ip-filter` 为指定域名查询真实 AAAA 记录。在 VPN 运行期间更改 DNS 模式或过滤列表后，需重新连接以应用客户端 DNS 策略。当前 Corduit 版本在运行中耗尽 Fake-IP 租约时会返回 `SERVFAIL`。保存或迁移 DNS 设置失败时，应用沿用已保存的加密策略。

端点资料见 [Encrypted DNS 目录](https://encrypteddns.pages.dev/)、[阿里云公网 DNS](https://www.alidns.com/)、[Quad9](https://quad9.net/service/service-addresses-and-features/)、[Control D](https://docs.controld.com/docs/free-dns) 和 [AdGuard DNS](https://adguard-dns.io/kb/general/dns-providers/)。

## 界面预览

**2026-12-20** 在 Windows 上使用 Flutter 测试运行器渲染了 24 张首页预览，覆盖六种目标布局、中英文及明暗主题。预览处于离线停机状态，无活动配置，流量为零，未填入公网地址或风险评分。[完整图集与生成方法](docs/images/README.md)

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

<img src="docs/images/tablet-zh-light.png" width="640" alt="1024 × 1366 平板响应式布局预览">

平板图采用 Android 目标布局。HarmonyOS NEXT 使用专用 Flutter SDK 与原生扩展。[HarmonyOS NEXT 构建与验证](ohos/README.md)

</details>

## 桌面裸核

Windows、macOS 和 Linux 可在目标主机上构建 `arcadia-core`。它直接加载 Corduit 的本地 Clash 或原生配置，支持 YAML、JSON、TOML 和 RustBinary。`--check` 只校验配置。用 `--config` 启动后，可按 `Ctrl+C` 停止。macOS 和 Linux 也接受 `SIGTERM`。

```sh
cargo build --manifest-path rust/Cargo.toml --locked --release --features standalone --bin arcadia-core
./rust/target/release/arcadia-core --check /path/to/profile.yaml
./rust/target/release/arcadia-core --config /path/to/profile.yaml
```

Windows 的可执行文件为 `rust\target\release\arcadia-core.exe`，运行需要 MSVC 运行库。启用 TUN 时，将匹配架构的 `wintun.dll` 放在可执行文件旁。配置的相对资源路径以工作目录为基准，也可填写绝对路径。

裸核可以离线转换配置。`.wasm` 可读取 YAML 或 JSON，`.js` 通过内置 QuickJS WASM 读取 JSON。`--transform` 使用与应用相同的预算并保留输出格式。`--transform-trusted` 允许 16 MiB 模块、256 MiB 线性内存及 24 亿 fuel。`--transform-unbounded` 取消内核的指令和内存预算，仅适用于已审核的本地代码，建议在可终止的独立进程中运行。死循环或内存耗尽需要由外部处理。后两种模式输出 Corduit 原生 JSON 并在标准错误报告用量。配置输入输出仍受 16 MiB 上限和格式校验约束，JS 文件上限仍为 1 MiB。转换不会启动代理，输出可能包含凭据。

```sh
./rust/target/release/arcadia-core --transform-trusted policy.wasm profile.yaml > generated.json
./rust/target/release/arcadia-core --transform-unbounded policy.js profile.json > reviewed.json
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

Debug 和本地签名的 Release APK 均在 API 35 x86_64 模拟器上完成 VPN 启停。独立探针在关闭 Wi-Fi 前后均通过 IPv4、IPv6 和 UDP/TCP DNS 测试，并验证已有 Fake-IP 仍可访问。[模拟器实测记录](docs/benchmarks/2026-12-28-android-api35-corduit-0.5.1.json)

复测预选测速时，先启用一个订阅或本地配置，停止 VPN 并重新打开应用。在「代理」页运行一次组测速，再长按可探测的单个节点。可用 `adb shell dumpsys connectivity` 确认测速期间没有建立 ArcadiaPlus VPN。DNS 数据面可用独立回环配置和设备探针验证。[回环配置](scripts/android_vpn_fixture.py) · [设备探针](scripts/verify_android_device.py)

PLK110（Android API 37）的 ARM64 Release 测试包在 VPN 停止时完成了 Kitty 单节点和批量测速。本地文件配置的原生回环测速及无效 Fake-IP 池回退由 Windows 桥接库复核。[PLK110 测速记录](docs/benchmarks/2026-12-29-plk110-preselected-latency.json) · [原生回归](test/configured_proxy_engine_test.dart)

复测 Windows 原生路径时，将 `FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR` 指向 Windows Release 输出目录，再运行 `flutter test test/configured_proxy_engine_test.dart`。

「设置 → 网络设置 → 网络接管」显示当前内核提供的 SolidTCP 堆栈。更改 DNS 接管模式会重连运行中的 VPN。

| 模式 | DNS 处理 | 允许严格模式 |
| --- | --- | --- |
| Hijack（默认） | 接管 UDP/TCP 53，按配置返回真实地址或 Fake-IP | 是 |
| Native | 接管 UDP/TCP 53，返回真实地址并解析其他支持的记录 | 是 |
| Auto | 接管 UDP 53 地址查询，其他记录及 TCP 可发往原目标 | 否 |
| Disabled | 使用系统网络的 DNS | 否 |

重新打开界面时，应用核对 VPN 会话、配置指纹与路由模式。切换到全局模式时，严格 DNS 的拒绝规则仍优先于 `GLOBAL` 出口。

首次确认免责条款后，Android 快捷设置磁贴可直接连接当前配置或断开 VPN。首次确认前，磁贴会打开应用。VPN 通知折叠时显示实时上下行速率，展开后显示本次隧道的累计流量及底层网络的 IPv4、IPv6 地址。ColorOS 流体云的呈现取决于 ROM 与系统设置。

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
| Android | 由系统安装程序处理 APK，需要相同的签名和更高的 `versionCode` |
| iOS | 若发行页提供 Ad Hoc IPA，在 Mac 上用 Apple Configurator 安装到描述文件已登记的设备。按设备提示开启开发者模式。应用内不直接安装 IPA |
| HarmonyOS NEXT | 通过对应的分发渠道或 DevEco 安装已签名的 HAP。应用内显示发行信息与安装说明 |

实际可用的安装包取决于该版本的构建和签名配置。[发行页](https://github.com/blueokanna/ArcadiaPlus/releases)、[HarmonyOS 签名与安装](ohos/README.md)

## 配置更新与出口诊断

应用在启动和运行期间按各订阅的刷新间隔检查更新，运行期间每 15 分钟检查一次到期规则。首次确认免责条款后，Android 会登记周期为 24 小时的后台规则更新任务，由系统在网络可用时调度。规则内容变化后，运行中的服务热重载。离线启动、下载失败或服务器返回 `304` 时，应用会核对缓存文件的内容摘要。缺少有效的必需规则时显示错误。

首页停机时直连 [CheckIP](https://checkip.com/) 检测当前公网地址，Android 严格模式下也使用加密解析。运行时检测经过实际 HTTP 监听器，监听器不可用或接管状态不明时暂停。检测服务可看到请求的出口地址，补充地址查询可能使用 IPQuery、ipify 和 IP.SB。分流下各目标可能使用不同出口。

首页优先显示多源网络用途共识和综合风险。流量图下方保留单源 IP 类型、ASN、归属、位置和风险分。参考纯净度为 `100 − 风险分`，优先采用综合评分。Human/Bot 比例是整个 ASN 的流量统计。公开页面的快照和流量数据可能缺失或延迟，缺失值显示为 `—`。

活动连接与连接列表使用同一跟踪器。累计建连数、待回收的 UDP 映射与 TCP 半连接不计入活动数。Windows 回环测试中，2,016 条 SOCKS5 连接分批关闭后，活动数依次为 2,016、1 和 0。参见[设备验证与复测步骤](docs/routing-and-android-validation.md)。

Android VPN 断开后，系统恢复正常路由。Corduit 0.4.8 在发往 HTTP 代理的 `CONNECT` 请求和 `Host` 请求头中为 IPv6 字面地址保留方括号。Windows 在清理 TUN 时保留用户选择的代理模式。

导入时，应用检查规则引用的出口和规则集是否已声明。更新订阅或手动保存配置时，应用会将变更后的配置及其规则集交给内核校验。校验或保存失败时保留原配置、流量信息和规则缓存。编辑期间若订阅内容发生变化，应用会阻止旧草稿覆盖新版。

### 协议与监听

「关于 → 支持的协议」按当前内核版本列出可用的出站协议及其变体，按名称首字母分组，组内按字母顺序排列。

| Corduit 0.5.1 | 配置支持 |
| --- | --- |
| 代理出站 | AnyTLS、GOST Relay、Hysteria v1/v2、Mieru、ShadowQUIC、Shadowsocks 2017 与 2022、ShadowsocksR、ShadowTLS v1–v3、Snell v3–v6、SSH、Sudoku、TCP Relay、Trojan、TUIC v4/v5、VLESS（含 Vision 与 XUDP）、VMess |
| HTTP 与 SOCKS 出站 | HTTP/HTTPS CONNECT、MASQUE CONNECT-IP 与 CONNECT-UDP、NaiveProxy HTTP/2 与 HTTP/3、SOCKS4/4a/5 |
| VPN 与组网出站 | AmneziaWG、AnyConnect CSTP、EasyTier、GlobalProtect GPST、IKEv2、OpenVPN、SSTP、Tailscale、WireGuard |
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

HLS 下载应分别检查播放列表与媒体分片域名。Fake-IP 有助于保留共享 CDN 地址背后的域名，但不能恢复应用自带 DoH 或缓存真实 IP 中隐藏的域名。相关边界与测试方法见[分流验证记录](docs/routing-and-android-validation.md)。

## 桌面渲染

「设置 → 界面字体」提供系统字体、HarmonyOS Sans、HarmonyOS Sans 与 Google Sans Flex 混排，以及导入字体。混排用 HarmonyOS Sans 显示中文，Google Sans Flex 显示其覆盖的外文与数字。可导入 TTF、OTF 或含这些字体的 ZIP 包。源文件上限为 16 MiB，ZIP 解压后的字体总量上限为 48 MiB。字体选择和导入文件保存在本机。随附 HarmonyOS Sans 源自华为官方字体包。 [字体来源](https://developer.huawei.com/consumer/cn/design/resource-V1/) · [许可协议](assets/fonts/LICENSE-HarmonyOSSans.txt)

在「首页布局」中拖动卡片手柄可调整顺序。手机上先长按手柄，再移动卡片。可隐藏可选卡片或切换紧凑间距，连接控制始终可用。手机和大字体模式采用单列，宽窗口采用双列。顺序、可见性和间距保存在本机。编辑器和卡片过渡使用统一的 Material 3 Expressive 动效与系统的减少动态效果设置。

Windows 主导航切换时只挂载当前页面，滚动位置单独保存。启动时向 Flutter 引擎请求高性能 GPU，实际选用的适配器取决于 Windows 和显卡驱动。节点和策略组按需构建，旗帜由本地图形资源渲染。

「设置」中的「添加配置布局」和「节点布局」可分别选择自动、列表或网格。添加配置面板可导入 URL、文件、剪贴板、二维码及 WebDAV。嗅探表单与「生成Age密钥」页根据窗口尺寸和字号重排。菜单、选择状态及按钮按压采用 Material 3 Expressive 形状、状态色和弹簧动画，并遵循系统的减少动态效果设置。

订阅和本地自定义配置的节点在预选后即可测速。点按测速按钮可测试当前组，长按节点可单独测试，无需先连接 VPN。探测使用配置或设置指定的 HTTP/HTTPS 地址，同时最多测试四个节点。结果用毫秒值、图标和配色区分快速、一般、较慢及失败，代理链显示端到端延迟。

「设置 → 主题风格」集中提供预置主题、自定义十六进制基色与动态配色。动态配色支持系统色、桌面壁纸色和各占 50% 的混合色。开启动态配色后仍可进入主题风格面板，预置主题与自定义色的应用操作会停用。Android 读取系统提供的壁纸色，Windows、macOS 和 GNOME 从桌面图片取色，应用内壁纸可作为后备来源。图片取色使用长边不超过 32 像素的缩略图。

默认界面在纯色表面上绘制持续变形的 Material 3 花瓣。显示壁纸时，界面根据配色叠加对比度保护层，菜单和模态面板使用实色表面。导入与解码的源图上限为 16 MiB、约 1,678 万像素及 8,192 像素长边。已有壁纸超过上限时，界面使用纯色背景，可在壁纸设置中替换图片。应用保存长边不超过 1,536 像素的单帧图像，模糊显示和内存受限时分别使用 1,024 和 768 像素的解码尺寸。

导航指示器沿拖动路径移动，依次照亮经过的项目。松手后吸附到最近项并执行与点按相同的导航操作。取消手势时指示器回到当前页面。胶囊导航将模糊限制在圆角边界内，在设备支持着色器时为静止指示器渲染折射。壁纸与高对比度模式使用实色导航表面。二级页面共享路由过渡时间线，选择菜单随所属页面关闭。

Android 和 iOS 的按压、选项切换及主动滚动反馈交由系统触感接口处理。应用失去焦点但仍可见时，包括视频小窗覆盖场景，当前页面的流量统计持续刷新。窗口不可见时暂停界面采样和动画，重新可见时立即恢复流量采样。原生代理继续处理流量，Android 通知栏在屏幕亮起时独立刷新。

Flutter 解码图片缓存上限为移动端 6 MiB、32 项，桌面端 12 MiB、64 项。应用在前台每 5 秒采样进程 RSS，达到 135 MiB 时缩小缓存预算。进入后台后释放壁纸图层和缓存图片，并暂停内存采样。Release 基准以 300,000,000 字节检查进程生命周期内的 RSS 峰值。

本轮 Windows x64 Release 使用隔离基准入口，三轮分别加载 150,001 条规则并完成 16 次请求和 16 次规则命中。峰值 RSS 中位数为 158.71 MiB，较同负载的上一轮高 0.52 MiB，三轮均符合预算。启用壁纸后，五个二级页面的十次过渡共记录 289 帧，构建与栅格化 P95 分别为 2.614 ms 和 3.484 ms，4 帧至少有一项超过 16.67 ms。[构建命令与测量记录](docs/benchmarks/2026-12-29-wallpaper-navigation.json)

Windows 全量 Flutter 回归 718 项通过、5 项跳过。原生回环测试验证了失焦可见、隐藏和恢复可见时的流量采样行为。Android ARM64 和 x64 测试 APK 均通过签名、JNI 导出、16 KiB 页对齐和资源检查。HarmonyOS 定向回归 137 项通过、1 项跳过，未签名 ARM64 HAP 通过文档通道、VPN 扩展、Rust 桥接与资源检查。

Android 15 x64 模拟器通过了系统文件选择器导入壁纸、动态配色锁定、自定义色重启保留和切换页面后关闭菜单的验证。视频画中画覆盖期间，首页下载总量由 1.7 MB 增至 3.6 MB。按 Home 后，通知栏的隧道下载总量由 5.0 kB 增至 6.5 kB，返回应用时首页显示 8.0 MB。[构建校验值与验证范围](docs/benchmarks/2026-12-29-wallpaper-navigation.json)

文本规则集使用复用的 64 KiB 缓冲区规范化。大型域名表分块编译为 SRS，写入匹配器时复用键缓冲区。Windows 与 HarmonyOS 在一次 UTF-8 编码过程中计算回滚快照的摘要并压缩内容。

后台隔离区为 MRS 和 SRS 暂存文件计算摘要。缓存未命中时，桥接层交付文件路径，由原生工作线程读取最多 32 MiB 并校验格式、行为类型和条目数。规则服务按摘要、格式和行为类型缓存最多 64 个已经验证的条目数。发布前校验目标文件，损坏的副本由已验证的内容替换。

Windows 和 Linux 可直接打开安装目录中的 GeoIP 文件。Android 7.0（API 24）及以上版本在后台用 64 KiB 缓冲区核对本地数据库与 APK 条目的长度和 CRC32。内容一致时复用已有文件。检测到等长更新或文件损坏时，应用先校验并同步同一目录下的临时文件，再通过 `rename(2)` 原子替换数据库。替换失败时保留原文件。标准 APK 路径无需将整份数据库载入 Dart。基础 APK 缺少该条目时，应用改用 Flutter 资源加载器。Corduit 负责校验数据库格式。

## 性能实测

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

Windows x64 Release 采用 crates.io 的 Corduit 0.5.1、Fastun 0.2.0 与 Rust 1.97.0，调整前后各运行八轮并交替启动。每轮均加载首页、GeoIP 和 150,001 条域名规则，16 个并发回环请求全部命中。进程峰值 RSS 中位数从 **151.58 MiB**（147.45–161.48 MiB）降至 **147.85 MiB**（145.85–162.41 MiB）。调整后八轮中有五轮达到历史对照线 150 MiB。[测试记录与构建摘要](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

Windows 使用同一原生库分别通过字节接口和暂存文件接口校验 480,000 条域名，每种格式各完成四组配对测试。校验阶段的峰值 RSS 增量中位数，SRS 从 **68.03 MiB** 降至 **50.72 MiB**，MRS 从 **79.29 MiB** 降至 **54.17 MiB**。另四组测试对 11,415,783 字节的配置执行流式摘要和回滚压缩，峰值 RSS 增量中位数从 **78.64 MiB** 降至 **59.71 MiB**，还原后的文档与原始字节一致。[样本](docs/benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json) · [复测步骤](docs/routing-and-android-validation.md#binary-rule-validation)

较早的一组联调数据来自同一份相邻 Corduit 源码原生库。三组交替测试的峰值 RSS 中位数从 **157.33 MiB** 降至 **148.66 MiB**，调整后的三轮峰值分别为 **162.72、146.97、148.66 MiB**。[历史样本](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

该联调构建在 1184 × 761、60 Hz 下完成 10 次首页与设置页切换，共采集 365 帧。构建和光栅化 P95 分别为 **1.953 ms** 和 **1.792 ms**，两个阶段均未记录超预算帧。[帧统计](docs/benchmarks/2026-12-28-windows-corduit-0.5.1.json)

[原始采样、基准源码与公开规则样本校验值](docs/benchmarks/2026-12-19-windows-glass.json)

Windows x64 Release 使用隔离的测试目录和 Impeller OpenGL ES 后端。[帧时间基准](scripts/verify_memory_budget.dart)在 1184 × 761、60 Hz 下切换首页与设置 10 次。最近一轮采集 359 帧，构建和光栅化 P95 分别为 **1.525 ms** 和 **1.547 ms**。上一轮采集 361 帧，对应数值为 5.378 ms 和 1.933 ms。两轮均未发现任一阶段超过 16.67 ms 的样本。

[玻璃像素测试](scripts/verify_glass.dart)在 390 × 600 窗口内将背景滚动 160 像素。胶囊内固定位置的红减蓝通道差从 `-59` 变为 `46`。保持渐变和高光不变，仅切换折射滤镜，再反转背景色块的排列，镜片下缘有 **544 个像素**的差值随之反向。该机的模糊、折射和着色器能力检查均通过。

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

使用 `flutter build apk --release --target-platform android-x64 --split-per-abi --target scripts\verify_memory_budget.dart` 构建 Android RSS 基准。将生成的 x86_64 APK 安装到专用离线模拟器，包名为 `com.blueokanna.arcadiaplus.memorybench`。每轮清空该包数据，授予通知权限，再用 `adb -s <序列号> shell am start -S -W -n com.blueokanna.arcadiaplus.memorybench/com.blueokanna.arcadiaplus.MainActivity` 启动。确认 `LaunchState` 为 `COLD`，从该进程的 logcat 读取 `ARCADIA_MEMORY`。只计入规则数、请求数及命中数均完整的样本，用 `peakRssBytes` 与 `budgetBytes` 判定是否达标。

历史首页 PSS 对比使用独立模拟器，安装 `flutter build apk --release --split-per-abi --target-platform android-arm64,android-x64` 生成的 x86_64 包和 MetaClash 的 x86_64 发行包。本地 ArcadiaPlus 包使用 Android 调试证书签名。关闭网络，清空两款测试应用的数据并授予相同的通知权限后运行 `python scripts/benchmark_android_dashboard.py <设备序列号>`。脚本会交替启动并强制停止两款测试应用。

</details>

## 开发

主线使用 Flutter **3.50.2** 和 Dart **3.14.2**。Rust CI 固定 **1.97.0**，Android CI 使用 JDK **17** 与 NDK **28.2.13676358**。两端依赖版本记录在锁文件中。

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
| Android | `flutter build apk --release` |
| Windows | `flutter build windows --release` |
| macOS | `flutter build macos --release` |
| iOS（未签名构建） | `flutter build ios --release --no-codesign` |
| Linux | `flutter build linux --release` |

Windows 构建需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载、MSVC 可再发行文件，以及创建 Flutter 插件符号链接的权限。Android 打包时，Gradle 使用 Rust 1.97.0 和固定版本的 NDK 编译 `no_std` 分类器。CargoKit 使用 `stable` 工具链和 `--locked` 构建引擎。两套工具链均需安装 `armv7-linux-androideabi`、`aarch64-linux-android` 和 `x86_64-linux-android` 目标。

从仓库根目录运行以下命令，可复现 CI 的 Android JVM 测试和 Release Lint。Windows 将 `./gradlew` 替换为 `.\gradlew.bat`。

```sh
flutter build apk --debug --no-pub
cd android
./gradlew :app:testDebugUnitTest :app:lintRelease
```

Release Lint 检查应用模块的最低 API 兼容性。检查失败时，GitHub Actions 会上传可用的 `android-release-lint` 报告。[CI 工作流](.github/workflows/ci.yml)

### 引擎来源与本地联调

标准构建锁定 Corduit `0.5.1`、Fastun `0.2.0`、Tokio `1.55.1`、RecurseX `0.2.7`、Courierust `1.1.3` 和 NextJson `0.1.6`。Corduit 统一管理 Fastun。两者的发行包分别对应源码提交 `6a6464f` 和 `9dae468`。配置校验、初始化和热重载共用配置解析入口，桥接层与内核共用 JNI 和 DNS 依赖。[依赖锁文件](rust/Cargo.lock)

构建 Corduit `0.5.1` 源码版时，将两个仓库放在同一父目录，并在 ArcadiaPlus 根目录执行以下命令。Cargo 使用独立锁文件，继续解析发行锁中的 Fastun 版本。[本地联调配置](.cargo/sibling-corduit.toml)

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

如需用同一配置构建 Flutter 客户端，将 `include = ["sibling-corduit.toml"]` 写入本地 `.cargo/local-engines.toml` 后再运行平台构建命令。桌面应用与执行器应在同一 Cargo 配置下构建。发行构建使用 `rust/Cargo.lock`。联调检查会核对 Corduit 的实际路径及共享依赖的来源。[验证记录](docs/routing-and-android-validation.md)

同时联调 NextJson 时，将 `ArcadiaPlus`、`Corduit` 和 `NextJson` 放在同一父目录，改用以下配置。首次解析会生成独立的 `.build/local-engines/Cargo.lock`。

```powershell
Set-Content .cargo/local-engines.toml 'include = ["sibling-engines.toml"]' -Encoding ascii
cargo +stable generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable test --manifest-path rust/Cargo.toml --all-features --locked
```

本地覆盖由 [Cargo 配置](.cargo/sibling-engines.toml)定义。发行构建前应移走 `.cargo/local-engines.toml`，并执行 `python scripts/check_engine_dependencies.py`。两个构建的版本号可能相同，实际来源以 Cargo 解析结果为准。

Android 发布前，将固定版本 NDK 的 `toolchains/llvm/prebuilt/<宿主平台>/bin` 加到 `PATH`，运行以下命令。

```sh
python scripts/check_android_page_sizes.py --llvm-nm llvm-nm --classifier-dir build/app/generated/arcadia-classifier build/app/outputs/flutter-apk/app-release.apk
```

脚本检查 64 位原生库的 16 KiB 对齐、各架构的 JNI 导出和分类器加载类名，并确认未打包 Windows 驱动。它逐字节核对 APK 中的 `Country.mmdb`、随附字体及其许可证与当前源码目录中的文件。每个 ABI 的分类器必须与 Gradle 生成的 Rust 动态库或经同一 NDK `llvm-strip --strip-unneeded` 处理后的产物一致。依赖准备、签名和打包流程见[发行工作流](.github/workflows/release.yml)。公开分发前须核验签名。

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

核心依赖包括 Flutter、Rust、Flutter Rust Bridge、Corduit 与 RecurseX。具体版本与功能开关见 [pubspec.yaml](pubspec.yaml) 和 [rust/Cargo.toml](rust/Cargo.toml)。

### 许可方附加条款

首次启动时，应用以系统字体显示以下免责条款。提示页使用设备的首选语言，中文根据系统指定的文字或地区显示简体或繁体。系统首选语言超出支持范围时，提示页使用英文。选择「已知风险，继续」后，应用在本机保存确认记录，以后启动时直接进入主界面。选择「退出」会关闭应用，下次启动时再次显示条款。清除应用数据后需重新确认。

本节由 [LICENSE](LICENSE) 中 Required Notice 所列的许可方制定，独立于 PolyForm Noncommercial License 1.0.0 的官方文本。其效力不扩张或取代该许可证授予的任何权利。

#### 违法使用免责

在适用法律允许的范围内，许可方对任何违法使用本软件的行为，或任何其他自然人或实体使用本软件、其修改版本或基于本软件创作的新作品实施违法行为所引起的任何损失、损害、费用、罚款、制裁或其他后果，均不承担任何性质的责任。无论适用何地的管辖规则、请求基于何种法律依据，也无论许可方是否知悉或有能力阻止该等使用，均适用本条款。利用本软件实施违法行为不属于许可用途，且构成对本条款的违反。
