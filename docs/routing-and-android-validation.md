# 分流与 Android 验证记录

## 已修正

- 逻辑规则中的 `no-resolve` 单独传给内核，不再混入 CIDR 或规则集名称。
- 嵌套 `NOT` 必须只有一个条件；空条件不再被悄悄删除。
- 未声明 DNS 模式时使用 Fake-IP。订阅声明的 `normal`、`redir-host` 和用户已经保存的模式不被覆盖。
- Android 通知请求标准 Live Updates 提升，使用独立单色图标；启动期间与连接成功后的文字分开显示。
- Flutter 启动画面与关于页面使用系统亮暗模式选择 Logo。Android 使用日夜矢量资源和自适应图标；桌面启动器是否立即刷新由系统决定。其他平台重新生成静态亮色图标。

## 视频为什么可能直连

HLS 的播放列表与分片可以使用不同域名，规则需要覆盖实际分片目标。`corduit 0.3.8` 的真实 DNS 域名恢复只接受尚未过期、没有歧义的 IP 映射。多个 CDN 域名共用一个地址时，内核不会猜测域名；域名规则可能因此不命中，随后按 IP 规则或 MATCH 处理。

Fake-IP 为经过内置 DNS 的请求保留域名，避免上述歧义。它不能恢复应用自行使用 DoH、已有真实 IP 缓存或直接连接 IP 时隐藏的域名，也不能替代 TLS/QUIC 嗅探。当前修改没有实现这些嗅探能力。切换模式后应重连 VPN，并重新启动下载任务。

代理组命中也不等于最终代理：组内成员仍可能是 DIRECT。排查时同时记录域名、命中规则、规则目标和最终组成员。

## 1.1.0+5 规则兼容性

运行时配置转换不再忽略未知参数、缺失匹配值或多余的 MATCH 字段。`IP-CIDR` / `IP-CIDR6` 的 `src` 参数会转换为源 IP 匹配；当前无法保留语义的组合（例如 `GEOIP,...,src`）会阻止配置启动，并给出错误。此行为依据 [Mihomo 规则参数说明](https://wiki.metacubex.one/config/rules/)，不将源地址规则降级成目标地址规则。

Corduit 0.3.8 的 classical 规则集读取器不保留条目级附加参数。因此规则源中的 `IP-CIDR,192.0.2.0/24,no-resolve` 等条目现在会被拒绝；将 `no-resolve` 放在引用该规则集的 `RULE-SET,集合名,出口,no-resolve` 上。源地址匹配使用 `SRC-IP-CIDR,192.0.2.0/24`。如果一个集合内需要不同的解析行为，应拆成独立集合再按原顺序引用。

升级时，旧 classical 缓存不能绕过新校验，需要重新读取本地源或下载远端规则。域名/IP 集合缓存不受此次迁移影响。通过新校验的完整缓存仍可在刷新失败时使用；失败的新数据不会覆盖它。这里的测试证明转换与匹配行为，不证明某个实际 CDN 下载已走远端代理。

### Compatibility notes

Runtime conversion rejects unsupported modifiers and malformed fields. The `src` modifier on `IP-CIDR` / `IP-CIDR6` becomes a source-IP rule; unsupported source-GEOIP semantics are rejected. Classical providers must contain type/payload pairs only: use explicit `SRC-IP-CIDR` entries and apply `no-resolve` to the referencing `RULE-SET`. Previously cached classical sets must be refreshed under the new validation. A newly validated complete cache remains usable when a later refresh fails.

## Corduit 0.4.0：GEOSITE 与 RULE-SET 的分工

0.4.0 起 `GEOSITE` 只从 `geosite.dat` 读取类别，规则提供者由 `RULE-SET` 引用。旧版把 `GEOSITE,cn` 当作同名规则提供者的别名，所以订阅里写 `GEOSITE,cn`、数据却来自 Loyalsoldier 规则集时，命中会静默落空并顺延到下一条规则——广告拦截和国内直连都会变成一次代理往返，日志里没有任何线索。

当前版本通过 `RuleCatalog` 为有效的 `GEOSITE` 类别建立独立的 MetaCubeX 规则集，并将引用转换为 `RULE-SET`。原先的规则顺序、出口及 `AND`、`OR`、`NOT` 嵌套结构均保留。若配置已声明同名规则集，应用会为类别数据选择独立名称。预览时，转换器会提示缺少的数据并跳过对应规则。启动和更新时，缺少必需规则集会阻止配置生效。`routing_privacy_test.dart` 和 `config_converter_test.dart` 覆盖引用转换，`rust/tests/routing_domains.rs` 验证域名集的实际分流。

## Corduit 0.4.0：代理组与规则的新能力

- `url-test` 现在读取 `timeout` 与 `tolerance`（毫秒），`load-balance` 读取 `strategy`（`round-robin` / `consistent-hashing` / `sticky-sessions`），`interval` 仍按秒。转换器把这几个值原样传给内核（单位与订阅一致）；无法读取的值会告警，而不是被内核默认值悄悄替换。少了 `tolerance`，两个相差一毫秒的节点会在每轮探测后互换，而每次切换都要客户端重新握手。
- 0.4.0 新增 `PROXY-MODE` 规则：按当前路由模式匹配，模式名会被规范成引擎解析的写法（`rule` / `global` / `direct`）。引擎遇到不认识的模式会拒绝整份配置，所以转换器先判断——严格模式抛出，预览模式跳过并告警。

## GEOIP 数据库：0.4.0 读不到，0.4.1 已修

`assets/Country.mmdb` 是合法的 MaxMind 数据库，内核自带的读取器能解析它并正确为中国地址返回 `CN`（`rust/tests/bundled_geoip.rs` 的 `the_bundled_database_is_a_maxmind_database`）。

问题出在分类器，不在文件：Corduit 0.4.0 要求文件以 `\xab\xcd\xefMaxMind.com` 结尾，而真实数据库在该标记之后还有 metadata 映射，于是被判为未知格式，`GEOIP` 规则静默落空。修正随 **Corduit 0.4.1** 发布：`identify` 改为在最后 128 KiB 的 metadata 窗口内查找标记，与 `MmdbReader::open` 共用同一个 `METADATA_SEARCH_WINDOW`，并补了两个 `identify` 测试和一条「读取器能解析的样本必须被判为 mmdb」的断言，防止两者再次漂移。

桥接层不假装安装成功：`setGeoipDatabasePath` 会真正用内核的安装器过一遍再注册，失败时返回带原因的字符串（保留内核自己的原因，因此「截断的下载」与「根本不是数据库」读起来不同），并把同一句话写进应用内日志面板。HarmonyOS 扩展与 Android 重启恢复对同一个文件采取同样的失败策略——一次无法解析的 Geo 数据库不应该让隧道无法启动。

`bundled_geoip` 测试要求内核将随包数据库识别为 `Mmdb`，并验证样本中的国内地址命中 `DIRECT`、国外地址命中代理出口。

在 ArcadiaPlus 根目录运行以下命令可分别检验发行依赖和相邻源码。默认构建使用 `rust/Cargo.lock`，相邻源码使用 `.build/local-engines/Cargo.lock`。执行发行依赖检查前需移走本机的 `.cargo/local-engines.toml`。

```powershell
python scripts/check_engine_dependencies.py
cargo test --manifest-path rust/Cargo.toml --all-features --locked
cargo +stable --config .cargo/sibling-engines.toml generate-lockfile --manifest-path rust/Cargo.toml
cargo +stable --config .cargo/sibling-engines.toml test --manifest-path rust/Cargo.toml --all-features --locked
```

## Corduit 0.4.5 与 NextJson 0.1.6 验证

2026 年 12 月 12 日至 13 日，Windows x64 使用 crates.io 发行依赖完成了以下检查。

- `rust/tests/dual_stack_proxy.rs` 通过不同的上游响应区分 IPv4、IPv6 和全局出口。测试检查了 IPv6 字面地址在 `CONNECT` 和 `Host` 中的方括号、上游断开后禁止回退直连，以及规则集缺失或端口冲突时的重载回滚。
- `test/routing_mode_persistence_test.dart` 通过真实混合端口逐项验证 `IN-PORT`、`IN-TYPE`、`IN-NAME` 和 `IN-USER`。源站未收到入站的 `Proxy-Authorization` 请求头。保存模式失败后，下一次请求和服务重启均沿用原模式。
- DNS 设置测试在关闭强制加密的写入过程中发起并发读取，再模拟写入失败。界面、并发读取和重新加载后的设置均保留原加密策略。默认上游迁移失败时，应用保留已保存的上游和加密要求，后续读取会重试迁移。
- `test/windows_system_proxy_test.dart` 通过模拟平台通道验证 WinINET 写入、回读和恢复。其他客户端在快照保存或回读期间接管代理时，应用保留新设置。回读失败且代理仍指向本次写入的本地监听器时，应用尝试恢复原设置。
- `test/rule_provider_service_test.dart` 验证了离线读取、缓存损坏后重新下载、条件请求期间文件变更，以及多个规则集同时更新失败时的缓存回滚。实际规则快照覆盖 Loyalsoldier 列表与 MetaCubeX 域名和双栈 IP 的 MRS 文件。
- `test/profile_download_test.dart` 模拟订阅校验成功后偏好写入失败，确认磁盘上的 YAML、流量信息和离线规则均保留原值，再次更新后可离线加载新规则。测试还覆盖配置文件无法替换、选择和删除活动配置失败、内核拒绝手动编辑，以及保存旧草稿时订阅已经更新的情况。
- 公网 DoH 测试通过。Corduit 使用应用的四个默认加密上游解析 `example.com`，A 和 AAAA 查询分别返回 2 条记录，耗时 138 和 136 毫秒。单独使用 `223.5.5.5:853` 以及经 `[::1]` 回环转发 TCP 至该地址时，内核均通过 DoT 取得了 A 和 AAAA 记录。
- 内核直接连接 `[2400:3200::1]:853` 的两次 DoT 测试均超时。独立客户端连接同一 IPv6 地址的 TCP 443 和 853 端口也超时。使用 IPv4 地址 `223.5.5.5` 时，该客户端通过 DoH 和 DoT 均取得了 A 和 AAAA 记录。此次测试未确认公网 IPv6 DoT 可用。

本轮 Flutter 回归共通过 475 项，包含实际桥接库和外部规则快照。Rust 1.97.0 的默认测试通过 48 项，另有 4 项依赖外部数据或网络。单独执行这 4 项时，MRS 和两项公网 DoH 测试通过，公网 IPv6 DoT 超时。RustSec 检查覆盖发行锁文件中的 221 个依赖，在数据库提交 `9af89d8dc6de67777f9d58b78106c8add835ea2b` 中未发现已知漏洞或警告。

### 复测实际桥接库和规则快照

先完成 Windows x64 Release 构建。构建与 `flutter test` 会共用 Windows 原生资源清单，需依次运行。将 `RULESET_FIXTURE_DIR` 和 `METACUBEX_FIXTURE_DIR` 分别设为 Loyalsoldier 和 MetaCubeX 快照所在的目录。所需文件名和 SHA-256 见[本轮验证记录](benchmarks/2026-12-12-corduit-0.4.5.json)的 `checks.rule_snapshot_directory_sha256`。`flutter test` 只在提供对应路径时执行依赖这些文件的测试。

```powershell
$dir = (Resolve-Path 'build/windows/x64/runner/Release').Path
$env:FRB_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR = $dir
$dll = (Join-Path $dir 'rust_lib_arcadiaplus.dll').Replace('\', '/')
flutter test --concurrency=2 --dart-define="RULESET_NATIVE_LIBRARY=$dll" --dart-define="RULESET_FIXTURE_DIR=$env:RULESET_FIXTURE_DIR" --dart-define="METACUBEX_FIXTURE_DIR=$env:METACUBEX_FIXTURE_DIR"
cargo test --manifest-path rust/Cargo.toml --locked --test routing_domains -- --ignored
cargo test --manifest-path rust/Cargo.toml --locked --test dns_app_contract -- --ignored
```

### Android 离线 VPN 复测

在 Android 17（API 37、x86_64）模拟器上，最终 Release 构建通过下表 6 轮共 18 项检查。16 次转发均收到指定上游的随机字符串回显，6 次 IPv6 请求的 `CONNECT` 目标和 `Host` 均正确。两次规则拒绝分别返回 EOF 和 RST，两个上游均未收到该轮被拒绝目标的 `CONNECT`。两次冷启动后，应用分别恢复了全局模式和手动选择的组成员。三次断开后系统均未保留 `tun0`。验证结束时未发现相关崩溃日志。

同一构建的英文配置编辑器也经过手动保存流程验证。把 `MATCH,REJECT` 改为引用未声明出口的 `MATCH,REJECT_invalid` 后，应用提示保存失败并保留可编辑的草稿。取消后重新打开，原配置仍为 `MATCH,REJECT`。

在已安装 ArcadiaPlus 的独立测试模拟器中关闭 Wi-Fi 和移动网络。将 `$serial` 设为 `adb devices` 中该模拟器的序列号。在第一个终端运行 `python scripts/android_vpn_fixture.py --serial $serial`。脚本通过 `adb reverse` 提供本地订阅和两个 HTTP 代理测试服务，仅处理三个文档示例地址的回显请求，不转发到公网。

导入 `http://127.0.0.1:39601/sub` 并选中该配置，进入规则模式，启动 VPN。第二个终端使用相同的设备序列号。每次在应用中完成下表所列操作后，将 `$route` 设为该行的参数并运行以下命令。需要 Android SDK、ADB 和 JDK。

```powershell
python scripts/verify_android_device.py --serial $serial --local-route $route
```

| 应用操作 | `$route` | `192.0.2.7` 和 `2001:db8::7` | `198.51.100.77` |
| --- | --- | --- | --- |
| 启动规则模式 | `rule` | ViaRule | 连接关闭 |
| 运行中切换到全局模式 | `global` | ViaGlobal | ViaGlobal |
| 停止 VPN，冷启动应用并重新连接 | `global` | ViaGlobal | ViaGlobal |
| 在「代理 · GLOBAL」中选中 ViaRule | `global-via-rule` | ViaRule | ViaRule |
| 再次停止 VPN，冷启动应用并重新连接 | `global-via-rule` | ViaRule | ViaRule |
| 运行中切回规则模式 | `rule` | ViaRule | 连接关闭 |

探针使用独立应用 UID，先检查系统 VPN 和 DNS 地址 `198.18.0.2`，再向每个目标的 TCP 8443 端口发送随机字符串。测试上游在接到 `CONNECT` 时记录目标，仅在目标与 `Host` 完全一致时返回带有上游名称的回显。IPv6 目标应为 `[2001:db8::7]:8443`。

拒绝项必须先成功建连并写入，随后首次读取返回 EOF 或明确的 TCP 重置（`RST`）。建连失败、写入失败、超时或收到数据均判定为失败。还需核对第一个终端的上游日志。在表中三个目标内，每轮规则模式仅应出现前两个目标的 `connect` 和 `echo`，其余各轮应出现三个目标。完成后停止 VPN，在第一个终端按 Ctrl+C 关闭测试服务并移除端口映射。

首次核对上游日志时，脚本把其他目标的连接也计入预期总数，导致第三轮中断。复测时按指定目标和上游逐项核对，另外记录了 28 次指向其他目标的 `CONNECT`。测试服务将这些请求标记为 `unexpected` 并全部拒绝，未记录其具体目标或发起应用。完整记录及首次中断的摘要见 `checks.android_emulator_vpn`。

早期探针仅接受 EOF，曾因一次 `Connection reset` 判定失败。同一构建和探针随后连续十轮收到 EOF。原始失败和重复测量汇总保存在验证记录的 `before_dns_rollback_change` 中。

## HLS 验证流程

运行 ArcadiaPlus 后，将其 HTTP 或混合监听地址传入验证脚本。

```powershell
python scripts/verify_hls.py --proxy http://127.0.0.1:7890
```

脚本读取 Mux 的公开测试播放列表、一个变体及首个媒体分片，并输出长度与 SHA-256。验证出口时还需检查内核的规则命中和连接记录。

本轮通过 Windows Release 桥接库的独立混合端口访问 `test-streams.mux.dev`，两个播放列表分别为 752 和 3,606 字节，首个媒体分片为 1,915,156 字节。该域名的 `DIRECT` 规则命中 3 次，兜底 `REJECT` 命中 0 次。此项验证覆盖本地代理入口和直连出口。远端节点及 Android 真机的 HLS 下载仍需单独验证。

## 流体云边界

采用 [Android Live Updates](https://developer.android.com/develop/ui/views/notifications/live-update) 的权限及公开 `android.requestPromotedOngoing` extra，与 compileSdk 36 保持兼容。不使用未经证实的厂商私有字段，不伪装导航、通话或下载进度。系统、通知设置与 OEM 资格判定决定是否提升通知；尚未证明 ColorOS 17 会将 VPN 常驻通知展示为流体云胶囊。

## 1.1.0+5 历史检查记录

1.1.0+5 本次修复先用新增回归复现了 12 项失败，再完成实现修改。全量 Flutter 回归为 412 项通过、1 项因需要外部快照而跳过；随后下载六份 Loyalsoldier 官方规则快照，单独运行该项测试通过，没有丢弃规则条目。下载来源与 SHA-256 保存在本地 `.dart_tool/ruleset-fixtures/sources.json`。

完整 Dart 静态分析和格式检查通过；Python 构建／发布检查共 30 项通过；实际 Corduit 路由器的域名优先级与源 IP 匹配两项集成测试通过。Android Debug APK 构建完成，9 个 64 位原生库通过 16 KB 对齐检查。这些结果不等于真机端到端代理验证，也不代表远端 GitHub 发布任务已成功。

发布前可在仓库根目录执行 `python scripts/check_release_notes.py`。它与发布工作流使用同一份版本章节提取逻辑。修复应提交并推送到发布使用的代码分支；重新运行旧的失败任务不会自动切换到修复后的提交。如果发布标签已经指向其他提交，现有保护会明确拒绝覆盖。
