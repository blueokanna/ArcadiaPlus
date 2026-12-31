# 分流与 Android 验证记录

## 2026-12-31 移动导航与大规则集复测

本轮使用 `dev` 上基于 `6aa9862` 的本地修改，版本 `1.1.5+3`，内核为 Corduit 0.5.3。安装包摘要、各阶段内存读数和测试条件见[复测数据](benchmarks/2026-12-31-navigation-and-rules.json)。下文的首批构建保留原始结果，不能与本轮合并计算峰值。

### 五项导航

底部导航、宽屏侧栏和设置预览共用「首页、代理、配置、请求、设置」五项顺序。「请求」沿用 `/connections` 路由，页面内可切换连接详情与 DNS 查询。日志从「设置 → 查看日志」进入，返回后仍停留在设置页。

PLK110 首次复测时，五个按钮均可读取，选中状态却出现在按钮的无障碍节点之外。将选中状态移入 `TextButton` 后，使用独立包名的 ARM64 Release 测试包在私有显示上连续验证两轮。每轮从首页开始，通过 Android 无障碍接口依次打开代理、配置、请求和设置，再返回首页。六个状态均核对了五个按钮的名称、排列、触控范围、当前选中项和页面标题。测试结束后卸载临时包，原有安装包摘要和 VPN 网络编号保持不变。

[导航交互测试](../test/adaptive_navigation_test.dart)在 320 dp 底栏和 1280 dp 侧栏上逐项核对简体中文标签、无障碍名称、选中状态、提示、点按目标和方向键顺序。320 dp 下，设置预览之前会在双倍字号时截断中文标签。缩小预览两侧的留白后，分别在 320、360、412 dp 下检查正常、1.5 倍和双倍字号，五项中文标签均完整显示。

[导航外观测试](../test/navigation_appearance_test.dart)覆盖五项预览、拖动和双倍字号。最低着色强度下，用默认主题和三种自定义基色检查四种材质，在与主题亮度相反的纯色背景上采样。五个位置共 40 组，最低对比度约为 4.74∶1，出现在浅色 Aero Glass 的「代理」。结果限于 Flutter 测试渲染器和指定采样点。

调整顺序并修复无障碍状态后，Windows x64 全量联调通过 1,309 项，无跳过。其中 43 项导航和移动控件测试另行复跑通过。Flutter 静态分析通过。新版 ARM64 安装包和独立测试包使用相同的 Dart 源码和 Rust 动态库，分别通过签名和 16 KiB 对齐检查。两份 APK 的摘要、真机结果和对比度数据见[复测数据](benchmarks/2026-12-31-navigation-and-rules.json)中的 `navigationFollowUp`。

### 调整导航顺序前的 ARM64 真机首页

通过 ADB 在 PLK110（API 37）上分别安装四个 ARM64 Release 测试包，均使用同一份 Rust 动态库。每版启动两次，在 1272 × 2772、560 dpi 的私有显示上加载 FlutterView 并滚动首页。八次均使用 Vulkan，内核初始化成功，内核和应用内存标签均可见。表中为应用进程各阶段 `VmHWM` 的最大值，1 MB 为 1,000,000 字节。

| 构建 | 第一次（MB） | 第二次（MB） |
| --- | ---: | ---: |
| 改动前 | 273.85 | 269.71 |
| 新导航与仪表盘，加入短下载采样前 | 275.44 | 261.94 |
| 加入短下载采样，调整玻璃指示器前 | 269.66 | 270.58 |
| 调整玻璃指示器后 | 269.70 | 261.47 |

每版只有两次读数，样本不足以判断内存下降。测试使用独立包名和存储，私有显示由单独进程托管。安装后回读 APK 并核对摘要，结束后卸载测试包，设备上原有的应用和 VPN 均保留。本项只测首页启动和滚动，未发起测速或使用正式 Activity 启动 VPN。

当时的导航设置预览只有三个位置，最低采样对比度约为 4.51∶1。下文的模拟器和 Windows 性能数据也采自调整顺序前的构建。

### Android 15 低内存与服务检测

使用只读 x86_64 模拟器、2 个虚拟 CPU 和测试签名的 Release 分包。内核启动参数为 `mem=1280M`。普通配置首轮读到的 `MemTotal` 为 1,245,416 KiB，约 1,216 MiB，Dalvik 堆增长上限为 192 MiB。该上限只约束托管堆，进程峰值还包括原生分配和共享映射。

使用正式包名的 `MainActivity`，每轮清除隔离模拟器上的应用数据后冷启动。两种配置均在第一轮注入两级内存告警，第二轮不注入。四轮均使用 Impeller OpenGL ES，长按磁贴对应的设置操作复用原进程，VPN 在画中画和返回桌面期间持续转发，回到应用后正常停机。

| 配置与负载 | 第一轮峰值（MB） | 第二轮峰值（MB） |
| --- | ---: | ---: |
| 从本地 URL 导入普通配置 | 190.39 | 187.04 |
| 通过文件选择器导入配置，加载 150,001 条本地域名规则 | 192.65 | 189.02 |

两轮大规则测试均核对了源文件摘要和缓存条目数，末条域名 `node-150000.dashboard.test` 命中指定出口。每轮 16 个并发 CONNECT 连接各自发送 256 字节，收到的回显与各自的请求一致。四轮在首次使用提示页均已达到该轮记录的最高 `VmHWM`，无法用峰值差推算规则占用。

普通配置首轮在服务停止时通过 ADB 发送 `RUNNING_LOW`，随即启动常用组检测。[现场截图](images/android-15-service-checks-trim.png)显示逐项检测提示，稍后抓取的无障碍树未再读到该提示，因此原始记录保留 `observedSerialNotice: false`。8 项均返回结果，其中 6 项收到 HTTP 响应，ChatGPT 超时，YouTube 连接失败。并发数由[回归测试](../test/service_checks_card_test.dart)单独验证。内存告警期间无须等待带宽测试重新开放即可检测服务。

该轮启用 VPN 前另发送 `RUNNING_CRITICAL`。显示画中画小窗时，仪表盘累计下载从 3.3 MB 增至 4.8 MB。返回系统桌面后，回环服务收到经 TUN 转发的 TCP 连接，通知栏下载读数从 4.3 kB 增至 23 kB。回到前台后仪表盘累计下载为 11.1 MB，随后正常断开。首页与通知栏分别统计代理和隧道流量。

随后保留大规则配置，用[内存基准脚本](../scripts/benchmark_android_vpn.py)的 `--trim-memory` 选项再冷启动一次。首页、连接、后台、恢复和停机五个阶段的 RSS 分别为 171,812、125,484、124,040、123,164 和 128,712 KiB，进程峰值为 213.92 MB。返回桌面并停留 3 秒后，进程号和 VPN 网络编号均保持不变，恢复前台后再次核对通过。该轮未取得同时包含地址和唯一来源的出口读数。

ADB 告警用于验证应用响应，无法复现所有厂商的后台清理策略。上述五轮均未出现启动失败或系统杀进程，仍需在出现问题的设备配置下验证长期存活。较早构建中因文件预览、系统拒绝追加告警、短信应用无响应弹窗或 ADB 读取失败而中断的轮次未计入结果。

### 启动与资源回收

| 检查路径 | 处理方式与验证范围 |
| --- | --- |
| [启动](../lib/main.dart)与[字体恢复](../lib/src/providers/font_settings_provider.dart) | 字体、导航、壁纸等非必需步骤分别限时等待 3 秒。超时后仍可完成加载。恢复已有字体时只向隔离区传递路径。首次导入仍需读取文件，已注册字体随引擎释放。 |
| [Android 引擎](../android/app/src/main/kotlin/com/blueokanna/arcadiaplus/AndroidRuntime.kt) | Activity、磁贴和计划任务共用引擎。无 Activity 且任务数为零时注销网络回调、清理通道并销毁引擎。VPN 转发由原生服务负责。 |
| [内存采样](../test/app_memory_policy_test.dart)与[壁纸解码](../lib/src/services/wallpaper_image.dart) | 计时器测试覆盖立即采样、3 秒同步更新、隐藏 30 秒暂停与恢复。壁纸按路径和解码尺寸复用图像，最后一个监听移除后清理闲置副本，解码结束释放缓冲区、描述符和编解码器。 |
| [首页](../lib/src/screens/home_screen.dart)与[服务检测](../test/service_checks_card_test.dart) | 卡片按可见范围构建，预取距离为 96 dp。单项检测返回时只更新对应图标。页面退出时取消请求、监听和订阅。等待代理列表时通过弱引用访问页面，弹出选择器前检查挂载状态。 |
| [请求](../lib/src/screens/connections_screen.dart)与[代理](../lib/src/screens/proxies_screen.dart) | 两页均按需构建列表行。连接页在不可见时停掉定时器，销毁时移除可见性监听。连接快照变更后仍需重建 ID 索引。代理页按节点订阅延迟变化，换组后旧探测结果失效。 |
| [规则文件](../lib/src/services/rule_provider_service.dart)与[配置摘要](../lib/src/utils/applied_configuration.dart) | MRS 和 SRS 校验通过文件路径交给原生线程。域名、CIDR 和常规条件列表按行处理，复杂 YAML 仍使用完整解析器。配置摘要分块计算，减少临时 UTF-8 数组。 |
| [文件导入](../lib/src/services/local_import_file.dart)与[平台通道](../lib/src/services/native_core_service.dart) | 有绝对路径和已知长度时，照片直接交给图像缓冲区读取。流式文件导入有累计大小上限，最终仍需合并字节块。HarmonyOS 文档通道会返回 `Uint8List`。Android 通常由原生端安装 GeoIP，缺少资源时回退到 Flutter 读取。 |
| [WASM 转换](../lib/src/services/profile_policy.dart)与[原生接口](../rust/src/api.rs) | 常规转换向 Calivene 传入完整模块和配置字符串，默认模块上限 4 MiB。Rust 端限制同时只运行一个转换，编译后释放输入模块。另经确认的[桌面执行器](../lib/src/services/profile_worker.dart)通过匿名管道接收模块和 UTF-8 配置，两项各限 16 MiB。 |

上述检查覆盖源码生命周期、定向回归和短时进程峰值。它们无法测出长期使用后的对象滞留量，也无法单独核算驱动或 GPU 纹理的驻留页。

### Windows 图形与内存复测

在 NVIDIA RTX A4000 Laptop GPU 上使用 Impeller OpenGL ES 和[隔离的 Release 诊断程序](../scripts/verify_memory_budget.dart)。初次[玻璃像素测试](../scripts/verify_glass.dart)中，指示器边界与远端色差分别为 26 和 21，均低于要求的 30。降低指示器的不透明度后，两项分别为 45 和 39。胶囊与指示器的边缘发生折射，中线位置不变。模拟 370 MB RSS 时两层滤镜均移除，回落至 210 MB 后恢复。另行模拟系统告警时，连续两次平稳采样后恢复。

壁纸背景与预览共享同一解码帧。1,536、768 和 512 像素的正方形图片分别占用 9、2.25 和 1 MiB。移除最后一个监听后，三次测得的 Flutter 图像缓存均为 0 字节。

| 负载 | 峰值工作集（MB） | 构建 P95（ms） | 栅格化 P95（ms） | 超预算帧 / 总帧数 |
| --- | ---: | ---: | ---: | ---: |
| 动态花瓣，首页与设置间切换 10 次 | 193.81 | 1.921 | 5.039 | 0 / 373 |
| 图片壁纸，设置与子页面间切换 10 次 | 197.58 | 3.106 | 6.070 | 7 / 261 |
| 首页、GeoIP、150,001 条规则和 16 个并发回环请求，全部命中 | 178.46 | — | — | — |

窗口为 1,184 × 761 像素，刷新率为 60 Hz。构建或栅格化任一阶段超过 16.67 ms 计为超预算。每项负载单独启动一次，页面路径和负载各异，数据仅用于核对本轮行为。

### 百万条域名的实际分流

Windows x64 加载 Release 动态库，启用 `LARGE_RULESET_TEST=true` 运行[原生路由测试](../test/ordered_routes_test.dart)。测试生成 `host-0.example` 至 `host-999999.example`，将 21,888,899 字节的 YAML 文件编译为 53,658 字节的 SRS。两次单独运行的准备耗时分别为 3,287 和 2,765 ms，四轮全量联调分别为 3,110、3,911、3,768 和 3,529 ms。计时仅覆盖 `RuleProviderService.prepare`，随后独立校验条目数、热重载并向两个回环代理发出 CONNECT 请求。

| 目标 | 端口 | 观察到的出口 |
| --- | ---: | --- |
| `host-0.example`、`host-500000.example`、`host-999999.example` | 443 | `first` |
| `host-1000000.example`、`sub.host-999999.example` | 443 | `second` |
| `host-999999.example` | 80 | `second` |

六次请求验证了精确域名与端口的组合。规律性合成域名共享大量字符，压缩率和准备时间不能直接用于估算真实订阅。三份在线索引另解析出 1,870、822 和 829 项，抽取的三个规则文件分别解析出 12、2 和 43 条。

[真实规则快照测试](../test/loyalsoldier_rules_test.dart)在同一份配置中离线加载 Loyalsoldier 的 `direct`、`proxy`、`reject`、`private`、`cncidr`、`lancidr`、`gfw` 和 `telegramcidr`。8 份 YAML 共 9,513,434 字节、368,312 条记录。各文件规范化前后的条目数相同，无跳过，声明顺序不变。转换后的整份配置通过 Corduit 校验。

随后复用这 8 份缓存，为每份规则集分配独立的目标端口（8100 至 8107），避免多份列表收录同一域名时短路匹配。每份取一个子域名或 IPv4 地址和一个未收录的对照目标。[两个回环代理](../test/support/route_probe.dart)分别收到了 8 个命中请求和 8 个回退请求，逐一核对 CONNECT 目标与响应正文。最初使用 `10.0.0.0` 检查 `lancidr` 时请求超时。Corduit 在规则模式下默认直连私网 IP，因此改用该表内的文档保留地址 `192.0.2.7` 验证代理出口。抽样结果仅覆盖所选目标。

### 测速与公网 DNS

「当前路由」参考 [SpeedTaier](https://github.com/transflo/speedtaier) 的短下载选路方法。自动模式先检查 HTTPS 首响应，再逐一比较最多三个低延迟节点的下载速率。每个样本最多 1 MiB、限时 2 秒，所有阶段共用 29 秒时限。手选节点或只有一个有效节点时跳过比较。短样本无法保证持续吞吐量最高。

[回环 HTTPS 测试](../test/network_speed_test.dart)让首响应最快的节点以最低速率传输。三个样本各下载 1 MiB，下载最快的节点在正式测试中返回 HTTP 503，下一节点成功传输剩余的 9 MiB。另一项公网测试选中清华镜像，首响应为 242 ms，下行为 90.25 Mbps。该镜像仅支持下载。公网样本来自单次请求序列，不能据此比较不同网络或时间段的性能。

[原生代理组测试](../test/configured_proxy_engine_test.dart)在监听器未启动时通过两个本地 HTTP 代理测量同一目标，一个使用 IPv4，另一个通过主机映射使用 IPv6。整组探测后核对推荐项和原选择，再调用切换操作并从 Corduit 读回当前选择。测试期间代理服务保持停止。

### 回归范围

调整导航顺序前，Windows x64 的 Flutter 全量联调通过 1,308 项，无跳过。运行时加载 Release 动态库和独立 WASM 执行器，启用 sing-box 对照、在线规则索引、真实规则快照、百万条路由与全部界面语言。单独复跑原生代理组测试，8 项全部通过。Flutter 静态分析和全特性 Rust Clippy 检查通过。Python 脚本测试 140 项通过，1 项依赖 macOS 系统钥匙串而跳过。

Android JVM 测试 41 项全部通过。Release Lint 未报告错误，保留 11 条警告，涉及 Kotlin 扩展、偏好写入、版本限定属性、分类器加载、备份设置和资源目录。ARM64 与 x86_64 测试包均通过 APK v2 验签、10 个原生库的 16 KiB 对齐检查、VPN JNI 与 118 个 Calivene 导出检查。

Rust 常规测试通过 68 项，另行执行默认忽略的 5 项。MRS 快照和三项公网 DoH 测试通过。IPv6 DoT 用例连接 `[2400:3200::1]:853` 时超时。独立 TLS 客户端使用 `dns.alidns.com` 验证证书，访问该地址及 `[2400:3200:baba::1]:853` 均超时，访问 `223.5.5.5:853` 协商到 TLS 1.3。本次未验证 IPv6 DoT 的 A 与 AAAA 响应。

## 2026-12-31 Corduit 0.5.3 与 Calivene 1.1.0

本次使用 `1.1.5+3` 本地测试包。Windows 测试从压缩包对应的 Release 目录加载 Rust 动态库。Android 使用测试签名的分包和通用包。首批测量以 `7b19ae4` 为应用源码，动效修复后的复测使用 `b6ffe66`。各项测试的二进制摘要、进程峰值和分阶段读数见[应用实测](benchmarks/2026-12-31-corduit-0.5.3-application.json)。

Flutter 完整联调使用打包的 Calivene 动态库、独立 WASM 执行器、回环测速对端和固定规则语料，同时启用全部语言和在线索引。两轮均覆盖 84 个测试文件，首轮 1,285 项通过，加入慢帧回归后 1,286 项通过，均无跳过。其中包括 9 项[订阅面板测试](../test/subscription_panels_test.dart)、15 项[下载测试](../test/profile_download_test.dart)和 19 项[导入测试](../test/profile_import_test.dart)。订阅测试使用合成参数和回环服务，未连接个人订阅。

`6aa9862` 通过了 [10 项 CI 检查](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52973466823)及 [Rust 依赖审计](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52973537078)。[CodeQL](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52973466848) 完成五类分析，`dev` 上原有三条告警均标为已修复。[iOS 构建](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52973466823/job/164014974110)在 macOS 上通过 7 项签名身份测试，包括系统根证书与 SHA-256 指纹比对。此项使用无签名构建，未签发 IPA。

### Windows 本地协议与路由恢复

[路由测试](../test/ordered_routes_test.dart)将域名静态映射到回环源站，实际转发 HTTP 请求。源站回复前按目标端口读取活动连接，同时检查响应状态和正文。首个请求经过 Shadowsocks 2022，热重载后第二个请求经过 Snell v6，数字回环地址走直连。另一次[进程重启测试](../scripts/verify_memory_budget.dart)核对全局模式、监听端口与代理组选择，恢复后经原端口收到预期的回环响应。

| 目标 | 观察到的入站和出站 | HTTP 响应 |
| --- | --- | --- |
| 域名 `/ss` | `front/ss-local`、`ss-in/DIRECT` | `200` · `via /ss` |
| 热重载后的域名 `/snell` | `front/snell-local`、`snell-in/DIRECT` | `200` · `via /snell` |
| 回环地址 `/local` | `front/DIRECT` | `200` · `via /local` |

在 Windows x64 上加载打包的 Calivene 动态库，确认版本为 `Corduit v0.5.3`，WASM 可用，Wintun 架构检查通过。该检查未安装驱动或创建网卡。预热 16 个 `SpeedProbe` 后，连续六轮各创建 1,024 个对象，调用 `cancel()` 和 `dispose()`，逐个核对 `isDisposed`。每轮 Rust 存活分配量均从 96,307 字节升至 235,571 字节，释放后回到 96,307 字节。测试未发起测速传输，读数仅覆盖 Rust 分配器。

### Android VPN 与首页

[Android 构建验证](https://github.com/blueokanna/ArcadiaPlus/actions/runs/52973466823/job/164014974085)覆盖 ARMv7、ARM64、x86_64 分包及通用包。Debug 与 Release 共八个 APK 均通过签名、版本、ABI、16 KiB 对齐、JNI 和资源检查。下述 ADB 测试使用本地构建，实测摘要单独记录。

首批测试在 Android 15 模拟器分别运行四次 Release 和四次 Debug。每个构建包含两次 URL 导入和两次系统文件选择器导入。文件组加载 150,001 条本地规则，16 路并发 CONNECT 回显均命中末条域名规则。每次均检查画中画、隐藏时的原生转发、回到前台和停止服务。Release 峰值最高 254,414,848 字节。Debug 峰值最高 661,065,728 字节，四次均在首次使用提示页超过 300,000,000 字节。

`b6ffe66` 重复上述八次 VPN 测试，Release 峰值最高为 251,383,808 字节，Debug 最高为 657,424,384 字节。另用通用 Release 复测覆盖升级、连续六次导入失败后的恢复和磁贴冷启动，三个进程的峰值分别为 227,934,208、223,350,784 和 243,654,656 字节。下文保留各专项的首批读数供对照。

[上一版正式包](benchmarks/2026-12-30-corduit-0.5.2-release.json)与本轮复测的本地规则文件摘要一致。两组均使用双核模拟器，每项运行两次。包型与采样时间不同，本轮还在使用提示页和磁贴返回首页时采样，不据此推断内存增减趋势。

| Android 15 x86_64 | `1.1.5+2` 正式通用包（MB） | `b6ffe66` 本地 Release 分包（MB） |
| --- | ---: | ---: |
| 常规 VPN | 242.57 / 243.84 | 243.99 / 244.52 |
| 本地规则与 VPN | 226.12 / 248.40 | 230.06 / 251.38 |

四次完整 Debug 测试中，首轮本地规则测试的 `am start -W` 在 11.947 秒后超时。系统记录主 Activity 在启动 23.028 秒后显示。该轮从首次使用提示到停机均核对同一应用进程，峰值 444.43 MB。模拟器同期启动了另一测试包的规则更新服务，其进程的内存未计入读数。尚无法确定启动超时的原因。

另有两次尝试未进入 VPN 流程，均未计入上述样本。首次 Release 自动化操作点击了系统文件选择器的预览按钮，改为精确匹配文件名后导入成功。首次 Debug 尝试没有通过冷启动状态检查，未保留系统返回值，原因未确定。

单独运行的 Release 公网测试在服务停止和连接时均收到 bilibili 的 HTTP 200 响应。当前路由使用阿里云镜像下载，出口信息由独立查询提供。直连和指定 HTTP CONNECT 代理测速使用 Cloudflare 返回的出口信息。实测记录仅保留字段是否可用和测速机房。PLK110 真机另用独立包和私有显示验证 ARM64 首页，保留原 VPN 和应用数据。

### Android 测速节点与动态背景

在 1080 × 2280 像素的 Android 15 模拟器中启用手势导航。打开测速节点列表前，首页导航按钮的纵向范围为 2,016–2,170 像素。列表末行「自定义 LibreSpeed 服务器」覆盖 2,005–2,181 像素，打开列表后底栏从当前无障碍树中消失。点击末行进入高级设置。返回后重新打开列表，选择最后一个公共节点，首页显示 `Tsinghua Open Source Mirror`。该项未发起下载。

壁纸测试在飞行模式下进行，比较预览区左上角坐标 `(65, 260)` 起的 950 × 540 像素。两次截图间隔约 2 秒。首批通用 Release 在启用动效时未检测到变化。将三项系统动画倍率都设为 1 后重复测试，切换形状和静置后预览仍未变化。

[帧耗时回归测试](../test/app_render_policy_test.dart)连续提供两组各 32 帧的慢帧记录，每帧栅格化耗时 45 ms。初版在此状态下停止花瓣和出口脉冲，页面空闲时难以获得恢复所需的 96 帧记录。修复后将更新间隔调至 100 ms，800 ms 后花瓣转过完整周期的 2.5%。用例还检查了系统内存警告下的暂停、两次平稳采样后的恢复、正常帧率下的出口脉冲和组件销毁后的计时器清理。

`b6ffe66` 的两次全新安装均通过菜单末行点击和节点选择。下表为每对预览截图中 RGB 值发生变化的像素数。系统倍率测试期间，应用内的动效开关保持开启。单独将 `animator_duration_scale` 设为 0 时，预览仍有变化。该版本 Flutter 的 Android 嵌入层监听 `transition_animation_scale`，表中最后两列使用这一设置。

| 通用 Release | 开启动效 | 关闭动效 | 重新开启 | 过渡动画倍率设为 0 | 恢复为 1 |
| --- | ---: | ---: | ---: | ---: | ---: |
| 系统默认 | 45,461 | 0 | 50,027 | 0 | 54,344 |
| 启动前将三项倍率设为 1 | 14,846 | 0 | 50,106 | 0 | 56,208 |

### Android 订阅导入与错误恢复

在 Android 15 x86_64 模拟器中，通过通用 Release 包的「从 URL 导入」对话框提交七个安装链接。回环服务器逐次核对请求，七次均保留了 `+`、`%2B` 和两个同名参数的顺序。下表列出前六次响应。每次失败后，界面未显示地址、签名值或响应正文，配置列表和配置目录均为空。

| 安装链接的协议 | 回环响应 | 界面提示 |
| --- | --- | --- |
| `clash`、`clash-meta`、`clash-verge` | 分别为 HTTP 401、403、410 | 访问被拒，显示对应状态码 |
| `mihomo` | HTTP 429 | 请求频率受限 |
| `sing-box` | HTTP 503 | 订阅服务器返回 503 |
| `clash` | HTTP 200，正文为 HTML 登录页 | 链接返回网页 |

第七次使用 `sing-box://import-remote-profile` 导入有效的 Clash YAML。选中配置后启动 VPN，经 `ViaRule` 回环节点读取 16,384 字节并停机。配置 ID 和文件摘要保持不变，进程峰值为 226,639,872 字节。此项验证安装链接解析与错误恢复，未使用个人订阅。

### Android 覆盖升级与架构对照

Android 15 x86_64 模拟器安装本地测试签名的通用 Release 包，仅在 `1.1.5+2` 通过 URL 导入并选中回环配置。停机后执行保留数据的覆盖安装，版本码从 `101050002` 升至 `101050003`。应用 UID、当前配置 ID 和 YAML 摘要均一致。两版均启动 VPN，经规则指定的 HTTP CONNECT 节点接收 16,384 字节并停机。停机时读取的 `VmHWM` 分别为 221,868,032 和 226,525,184 字节。

首批架构对照仅检查安装包回读摘要、启动、内核初始化与首页。架构按模拟系统内核和 Android 包管理器选择的 ABI 判定。转译过程的共享驻留页计入 `VmHWM`。

| 模拟系统 | 安装包与执行方式 | Release 峰值（MB） | Debug 峰值（MB） |
| --- | --- | ---: | ---: |
| Android 7.0 ARMv7 | ARMv7 分包，整系统模拟 | 87.98 | 首页确认前已达 339.02 |
| Android 11 x86_64 | 通用包，原生 x86_64 | 222.10 | 547.23 |
| Android 11 x86_64 | ARMv7 分包，系统转译 | 280.15 | `SIGSEGV`，无首页样本 |
| Android 15 x86_64 | 通用包，原生 x86_64 | 224.00 | 577.63 |
| Android 15 x86_64 | ARM64 分包，系统转译 | 407.63 | 1,090.69 |

Android 7.0 的系统镜像使用单核 ARMv7 和 360 × 720 显示，未启用应用转译。首次安装 Debug 前窗口服务阻塞，系统看门狗重启了 `system_server`。第二次安装和回读摘要通过。`am start -W` 等待超时后，系统记录主 Activity 在启动 184.119 秒后显示。使用提示可见，Dart VM 服务和内核首次初始化成功的日志来自同一进程。360 秒内未能确认首页，结束采样前 `VmHWM` 已达 339,017,728 字节。

第三次延长观察时，安装回读通过。Android 先报告系统进程无响应，随后显示首次使用提示。模拟器记录 Windows 内存分配错误 `1455`，读取日志超时。本轮未取得首页、内核启动或应用进程峰值数据。

Android 11 的 ARMv7 Debug 崩溃栈含 `libndk_translation.so`。Android 15 另用同版本通用 Release 包覆盖 ARM64 分包，系统自动改选 x86_64，应用 UID 和私有标记文件均保留。两个进程的首页峰值分别为 416,628,736 和 235,102,208 字节。

动效修复后，分别冷启动 Android 7.0 ARMv7 模拟系统并安装对应分包。两次通过 ADB 回读的 APK 均与本地文件的 SHA-256 一致。下表分别列出 `am start -W` 的返回值、内核初始化日志和首页无障碍树的核验结果。Debug 等待超时，系统随后记录主 Activity 在启动 58.357 秒后显示。

| `b6ffe66` 分包 | 启动等待 | 内核初始化 | 首页 | 使用提示页 VmHWM（字节） | 启动至首页峰值（字节） |
| --- | --- | --- | --- | ---: | ---: |
| Release | ok | 成功 | 可见 | 78,979,072 | 89,038,848 |
| Debug | timeout | 成功 | 可见 | 318,877,696 | 357,380,096 |

首页另行读取的 `smaps` 快照中，Debug 的匿名映射比 Release 多 154.27 MB，未归类映射多 104.21 MB。两个构建的 Dalvik 映射均为 11.00 MB。每个 Debug 包中 `kernel_blob.bin` 和 `isolate_snapshot_data` 的解压尺寸分别为 127.84 和 11.59 MB。文件尺寸不能直接换算为驻留内存，映射分类也无法区分各类原生分配。

### 快捷设置磁贴

检查 `b6ffe66` 的六个 APK，均包含入口图标的圆角兼容资源、自适应图标的单色图层及前景与磁贴的日夜资源。编译后的清单将 `QS_TILE_PREFERENCES` 指向 `.MainActivity`。启动器的最终图标轮廓由系统决定。

在 Android 11 和 15 模拟器的系统快捷设置中定位磁贴，分别以浅色和深色界面长按 1,050 毫秒。四次均由系统发出 `QS_TILE_PREFERENCES`，恢复的前台页面均为 `.MainActivity`，未观察到应用详情设置页。两台模拟器在切换主题后均复用原进程。该项覆盖系统长按手势，厂商定制系统仍需分别验证。

Android 15 首轮长按前，系统界面两次显示 `Unavailable`，此时无应用提供的状态描述，磁贴仅允许长按。在同一系统镜像和通用 Release 包的新实例中，系统绑定磁贴服务后显示 `Disconnected`。首次轻触打开使用提示。确认后及切换到深色主题后，磁贴均可轻触。首轮未记录绑定过程，无法确定显示不可用的原因。

另一次测试通过编码的 `clash://install-config` 链接导入回环配置，确认请求中的 `+`、`%2B` 和重复参数与输入一致。首次授权、连接、断开后结束应用进程，再轻触磁贴连接。打开页面前进程峰值为 173,846,528 字节。随后四次长按回到首页并切回后台，前三次依次向前台服务进程发送 `RUNNING_MODERATE`、`RUNNING_LOW` 和 `RUNNING_CRITICAL`，最后一次在后台等待 12 秒。每次前后台切换均核对进程和 VPN 网络标识并读取 16,384 字节回环数据。最后轻触磁贴断开，配置保持不变。全程峰值为 242,855,936 字节。该项模拟内存回收通知，未模拟系统杀死活动 VPN 进程。

## 2026-12-30 Corduit 0.5.2 本地联调

本节记录使用相邻工作区的 Corduit 0.5.2、Courierust 1.1.4 和 Fastun 0.2.0 的联调构建。`1.1.5+2` 的默认构建已锁定 crates.io 发行包，可单独检出 ArcadiaPlus。

### Windows x64 的实际代理路径

使用 Rust 1.97.0 构建的默认和全特性 DLL 各通过 65 项 Rust 测试，忽略 5 项。两版均通过 Clippy、57 项 Flutter 原生联调和 1 项独立的打包 Wasm 校验。[路由测试](../test/ordered_routes_test.dart)分别将合成的 Tsubasa 订阅探针和双栈多跳配置交给 `core.testConfig`，另验证超过 32 MiB 一字节的 SRS 被拒绝。实际隧道流量由 Corduit 的 Linux 对端测试覆盖。

修复 Windows TCP 半关闭前后均通过静态分析，Flutter 全套各通过 768 项，跳过 14 项。并发报告中出现重复的布局名称，随后以单个工作线程复测[协议目录](../test/sniffer_age_test.dart)。320、360、412 和 960 逻辑像素宽度与两个内核版本的八种组合全部通过。内核降级到 0.5.1 后，目录隐藏 Tsubasa，已有节点的测速状态失效。构建摘要及路由记录见相邻仓库 `Corduit/benches/relay/2026-12-30-recovery/` 中的 `windows-hot15-arcadia.txt` 和 `windows-hot24-arcadia.txt`。

三个 HTTP 源站同时保留不同端口。代理按静态映射将 `origin.fixture.invalid` 解析为回环地址。源站回复前以目标端口筛选实时连接，两版结果一致。

| 请求 | 实时入站和出站 | 源站响应 |
| --- | --- | --- |
| 域名 `/ss` | `front/ss-local`、`ss-in/DIRECT` | `via /ss` |
| 热重载后使用域名 `/snell` | `front/snell-local`、`snell-in/DIRECT` | `via /snell` |
| 数字地址 `127.0.0.1` 的 `/local` | `front/DIRECT` | `via /local` |

### 首页测速

[本地 HTTPS 测试](../test/network_speed_test.dart)只监听 `127.0.0.1`，在测试客户端的独立 `SecurityContext` 中信任 `test/fixtures/speed_test` 下的自签证书。配套密钥仅用于回环测试。证书和密钥均未列入 Flutter 发布资源。

[公网测试](../test/core_speed_live_test.dart)先取消一个停在 TLS 握手的请求，再分别测直连和指定代理。sing-box 1.14.11 只监听 `::1`。本机系统 DNS 将测速主机的 IPv4 地址解析到回环，两个公网 IPv6 地址的 TCP 连接均超时。早期两版 DLL 都在直连建连和代理 CONNECT 后的 TLS 阶段失败。Corduit RPC 两轮均在相同阶段失败，首次用时 10,038 / 10,057 ms，修复半关闭后用时 10,030 / 10,056 ms。

临时配置使用 AliDNS DoH 和 IPv4，Flutter 测试通过 `--dart-define=ARCADIA_SPEED_ALIDNS_IPV4=true` 启用。RPC 和两个 DLL 都取得出口 IPv4、ISP、用户城市及测速节点城市。每次下载 8 MiB、上传 2 MiB，表中省略出口身份。机房和时段不同，速率差不能代表代理开销。产品默认 DNS 未更改。两轮记录分别见相邻仓库 `Corduit/benches/relay/2026-12-30-recovery/` 中的 `windows-hot15-speed.txt` 和 `windows-hot24-speed.txt`。

| 测试入口 | 路径 | CONNECT 次数 | Cloudflare 机房 | 下载 Mbps | 上传 Mbps |
| --- | --- | ---: | --- | ---: | ---: |
| hot24 RPC | 直连 | 0 | 伦敦 LHR | 28.97 | 8.24 |
| hot24 RPC | 代理 | 1 | 香港 HKG | 106.89 | 98.50 |
| hot24 默认 | 直连 | 0 | 香港 HKG | 109.01 | 92.96 |
| hot24 默认 | 代理 | 1 | 伦敦 LHR | 29.47 | 8.41 |
| hot24 全特性 | 直连 | 0 | 伦敦 LHR | 25.67 | 8.67 |
| hot24 全特性 | 代理 | 1 | 伦敦 LHR | 34.59 | 10.09 |
| hot15 默认 | 直连 | 0 | 伦敦 LHR | 31.78 | 8.60 |
| hot15 默认 | 代理 | 1 | 香港 HKG | 106.44 | 83.70 |
| hot15 全特性 | 直连 | 0 | 伦敦 LHR | 29.93 | 8.57 |
| hot15 全特性 | 代理 | 1 | 伦敦 LHR | 27.40 | 8.56 |
| 早期默认 | 直连 | 0 | 伦敦 LHR | 27.17 | 8.03 |
| 早期默认 | 代理 | 1 | 香港 HKG | 91.30 | 95.10 |
| 早期全特性 | 直连 | 0 | 香港 HKG | 111.18 | 86.72 |
| 早期全特性 | 代理 | 1 | 伦敦 LHR | 20.90 | 8.67 |

### Android 构建

隔离构建使用 Rust 1.97.0、NDK 28.2.13676358 和锁定依赖。构建时逐字节核对了 ArcadiaPlus 的 316 份输入及 Corduit 的 641 份输入。此后仅 `src/common/socket.rs` 增加两段受 `#[cfg(windows)]` 限制的代码，分别用于确认对端和测试半关闭。两个新版 Debug APK 的三个桥接库均包含 Tsubasa、测速主机名、Conscrypt APEX 与旧版系统 CA 目录。[产物检查](../scripts/check_android_page_sizes.py)验证了 ARM64、ARMv7 和 x86_64 的分类器、VPN JNI、配置导入与测速导出，以及两种 64 位 ABI 共 19 个库的 16 KiB 对齐。

| Debug APK | 字节 | SHA-256 |
| --- | ---: | --- |
| 上一版 | 389,028,815 | `a10f4fe175c1d6e8e4f0848fd5152d12358f4c1784a681cae0bd101e3cdb0485` |
| 新版增量构建 | 487,424,813 | `b2df7d967fac7bd0b3e675425d5c9b3cbaa40b3b00e830980492f054c0cd5d9e` |
| 新版重新对齐 | 389,547,869 | `79cea5fcee11027fb1bb412198d7a43fdc6a61958706ab20f1e7492ea8d4beb4` |

增量打包在已替换的 ZIP 条目之间留下空隙。使用 SDK Build Tools 37.0.0 的 `zipalign -P 16 4` 重排后，以同一调试证书重新签名，文件缩小 97,876,944 字节。两个新版均通过 v2 验签，1,302 个条目的名称、压缩方式、解压长度及内容 SHA-256 完全一致。此差值衡量安装包占用。运行时内存需要单独测量。记录见相邻仓库 `Corduit/benches/relay/2026-12-30-recovery/android-hot19-packaging.txt`。

### Android API 35 的 VPN 与切网

新版增量包首次切网时，15 次 CONNECT 均收到回显，Fake-IP 租约保持不变。关闭 Wi-Fi 后，首个未绑定接口的 UDP 套接字连接 `224.0.0.167:53317` 时返回 `ENETUNREACH`，没有发出发现报文。当轮只保存了 VPN 表，无法判断底层 IPv4 默认路由是否就绪。失败记录见相邻仓库 `Corduit/benches/relay/2026-12-30-recovery/android-hot15-initial.txt`。

增量包复测与重新对齐的 APK 首次切网后，Android 均报告 `Active default network: none`，仅 `lo` 和 `tun0` 持有 IPv4 地址。等待 45 秒后，`eth0` 仍无默认路由，未执行第二组发现探测及停机检查。每轮 15 次 CONNECT 均通过 ADB 反向映射访问宿主上的回环服务，无法据此判断移动数据是否可用。路由快照摘要见 `Corduit/benches/relay/2026-12-30-recovery/` 中的 `android-hot15-no-underlay.txt` 和 `android-hot19-no-underlay.txt`。

增加安装前的移动网络预检后，一次模拟器冷启动在安装前就因缺少移动路由而中止。另一次使用重新对齐的 APK，切网后已确认移动网络 101、VPN 102 及 `eth0` 默认路由，但 ADB 在发现探测期间离线。两轮均未验证移动接口的组播发送和停机清理，记录见同目录 `android-radio-initial.txt`。

[增量包普通模式复测](benchmarks/2026-12-30-android-api35-corduit-0.5.2-hot15.json)在安装前重新注册了模拟器移动网络。底层默认网络从 Wi-Fi 102 切换到移动网络 101，VPN 保持 103。切网前已分配的 Fake-IP 在重新查询 DNS 前仍能访问原目标。15 次 CONNECT 全部回显，`wlan0` 与 `eth0` 各发出 10 个发现标记。停机后确认 VPN 释放、计数链移除和 ADB 反向映射清理。另一轮冷启动在安装前未找到电话服务，见 `android-radio-retry.txt`。

[重新对齐的 APK 普通模式复测](benchmarks/2026-12-30-android-api35-corduit-0.5.2-hot19.json)等待电话服务与 SIM 就绪，安装前已同时连接 Wi-Fi 和移动网络。本轮首次注册成功。默认网络从 Wi-Fi 102 切至移动网络 101，VPN 保持 103，Fake-IP `198.18.221.92` 在重新解析前仍可用。15 次 CONNECT 全部回显，两个接口各发出 10 个发现标记。两份新版普通模式报告均记录探测前后的 IPv4 默认路由接口。相邻仓库的 `android-hot19-routes.txt` 另列三轮默认网络快照，最早的增量包严格模式仅有探针记录。

上一版 Debug APK 在全新 x86_64 模拟器上冷启动，导入本地订阅，通过系统 VPN 授权。独立应用 UID 在开启和关闭 Wi-Fi 后各执行两轮探测。四轮里，IPv4 和 IPv6 目标各成功回显 4 次，未匹配的地址均收到复位。UDP 和 TCP 查询均返回同一 Fake-IP。切网后在第一次重新解析之前，已有地址仍可访问原目标。域名共收到 7 次回显。全部 15 次 CONNECT 都走 `ViaRule`，每次 Host 都与请求目标相符。

在同一 VPN 上，LocalSend、mDNS、LLMNR、SSDP 和受限广播每个目标各发两次，关闭 Wi-Fi 后重复。20 个标记均在 VPN 外计到，源接口从 `wlan0` 切换到模拟器的 `eth0`，`tun+` 命中为零。`ff02::fb` 的路由保持排除。VPN 网络编号保持为 102，停止服务后释放。[原始探针输出和两端事件](benchmarks/2026-12-30-android-api35-corduit-0.5.2.json) · [复测方法与限制](#android-vpn-的局域网发现)

### 严格 DNS 与发现路由

分别在全新的 API 35 x86_64 模拟器上安装[增量包](benchmarks/2026-12-30-android-api35-strict-0.5.2-hot15.json)和[重新对齐的 APK](benchmarks/2026-12-30-android-api35-strict-0.5.2-hot19.json)，导入[故意不可用的 DoT 配置](#android-vpn-的-dns-隔离)，从设置页开启严格模式。两轮均确认 `requireEncryptedDns=true` 已保存，VPN 会话中 `interceptDns=true`、`protectDns=true`、`allowLan=false`。[上一版探针输出、计数和路由表](benchmarks/2026-12-30-android-api35-strict-0.5.2.json)

独立应用用 TCP 和 UDP 分别查询 `10.0.2.2` 和 `fd00::53`。两轮中，静态记录 8 次均返回 `192.0.2.53`，未配置的名称 8 次均返回 `SERVFAIL`。完成双栈回环对照并清零后，探测期间 `tun+` 外发往 53 端口的 TCP、UDP 报文和 12 个名称计数均为零。宿主收到 IPv4 TCP 和 UDP 对照标记各 2 个，两种传输发往 853 的标记均未到达。853 未测 IPv6。

关闭 Wi-Fi 前后，VPN 均保留双栈默认路由，排除 `224.0.0.0/4`、`255.255.255.255` 和 `ff00::/8`。20 个 IPv4 发现标记均从 VPN 外发出，接口由 `wlan0` 切换为模拟器的 `eth0`。此次切网复测覆盖发现与路由，DNS 查询和 853 对照在关闭 Wi-Fi 前执行。停机后检查了 VPN 释放、计数链移除及 ADB 反向映射清理。

### HarmonyOS ARM64

Rust 1.97.0 与 Flutter `3.41.10-ohos-1.0.0` 构建的未签名 Release HAP 为 160,004,937 字节，SHA-256 为 `e1e8a1e01ec3091290eabf825d11433d83b0c98e53635e8ab9357152de34c6e9`。此次 Rust 编译采用 `opt-level=1`、16 个代码生成单元并关闭 LTO。两个原生库均包含 Tsubasa。[产物检查](../scripts/verify_ohos_hap.py)覆盖 VPN 扩展、桥接导出、文档通道、测速指令和 339 个 Flutter 资源，另核对了 QuickJS Wasm 及许可。

Windows 宿主上的 Flutter-OHOS 静态分析通过，专项测试通过 189 项、跳过 1 项。使用同一 SDK 剥离元数据后，桥接库打包前后的完整 ELF 摘要一致。验证程序识别出 `.rodata` 副本中的单字节改动。HDC 未发现设备，签名部署、系统证书读取、VPN 授权、套接字保护及切网仍需真机验收。记录见相邻仓库 `Corduit/benches/relay/2026-12-30-recovery/` 下的 `ohos-hot15-arm64.txt` 和 `ohos-hot15-bridge.txt`。

### Corduit 原生测试的范围

在全新 API 35 x86_64 模拟器上，`scripts/check_android_runtime.py` 通过首次切网、87 项主测试和 19 项官方 Tailscale `derper` 1.104.4 互通。主套件用时 25.34 秒，包含 TCP 竞争拨号、Tsubasa、系统 CA、两条本地 HTTPS 测速路径及取消。DERP 套件用时 95.83 秒，覆盖跨区回程和延迟注册。三设备发现另测五次，每次用时 0.91 至 1.40 秒。ADB 反向映射已恢复。

记录位于相邻仓库 `Corduit/benches/relay/2026-12-30-recovery/android-hot15-runtime.txt`。早期 Gossip 超时、跨区断言失败及 ADB 中断分别见 `2026-12-29-direct/android-052-runtime.txt` 和 `2026-12-30-recovery/android-runtime.txt`。原生测试使用 UID 2000，APK 授权、应用 UID 和切网另测。ARM 真机及运营商 NAT 仍待验收。

## 2026-12-28 协议适配与内存复测

发行锁使用 Corduit 0.5.1 和 Fastun 0.2.0。对照 crates.io 发行版的枚举，客户端覆盖 30 种代理出站，对应 53 个配置名称。11 种监听类型由本地配置声明，对应 18 个配置名称。TUN 由平台接管入口启动。[协议表](../README.md#协议与监听)

- Flutter 使用实际桥接库校验 CSTP、GPST、Shadowsocks 2022、SOCKS4a 的 UDP-over-TCP 与 `rematch`。旧回环测试在热重载前后均收到 HTTP 成功响应，但目标为 `127.0.0.1`，可能命中本地直连。该记录只能证明源站可达。新版[集成测试](../test/ordered_routes_test.dart)改用域名和实时连接记录核对两段路径。
- Corduit 的 14 项 SSL VPN 测试通过。独立 TLS 对端验证 CSTP 与 GPST 的双栈 TCP、UDP 多回复及会话终止。用例包括证书错误拒绝、隧道内 DNS 和网关路由限制。[上游用例](https://github.com/blueokanna/Corduit/blob/6a6464fc7d6f2bbe58316390e46103cf1616bf79/src/engine/outbound/ssl_vpn/tests.rs)
- Windows Release 桥接库与同一独立 Go 对端通过四组互通测试。CSTP 和 GPST 分别用 TLS 1.2 与 1.3 建立会话，SOCKS5 客户端用域名访问网关内的 IPv4 和 IPv6 服务。两种地址族均通过 TCP 回显、UDP 多回复与会话终止验证。私网 IP 字面量由 Corduit 走本地路由，域名由隧道内 DNS 解析。[参考对端](https://github.com/blueokanna/Corduit/tree/6a6464fc7d6f2bbe58316390e46103cf1616bf79/tests/fixtures/cstp)
- Windows x64 Release 的八组交替测试均加载 150,001 条域名规则，16 个并发回环请求全部命中。进程峰值 RSS 中位数从 151.58 MiB 降至 147.85 MiB。新构建的样本范围为 145.85–162.41 MiB。[原始数据](benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)
- Windows 对 SRS 和 MRS 各运行四组配对校验，两种格式均使用同一批 480,000 条域名。传递暂存路径后，峰值 RSS 增量中位数分别从 68.03 MiB 降至 50.72 MiB、从 79.29 MiB 降至 54.17 MiB。[原始数据](benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)
- Windows 回滚快照的四组配对测试均还原了相同的 11,415,783 字节配置。流式 UTF-8 摘要和压缩使峰值 RSS 增量中位数从 78.64 MiB 降至 59.71 MiB。[原始数据](benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)
- API 35 x86_64 离线 Release 模拟器完成三组交替测试。调整前后整进程峰值 RSS 中位数分别为 268.70 MiB 和 269.28 MiB。第四组的 ADB 日志读取超时。[原始数据](benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

| 平台 | 本轮结果 |
| --- | --- |
| Windows x64 | 正常 Release 包及其独立执行器通过验证。Flutter 使用包内 DLL 与执行器通过 685 项，跳过 6 项。全特性 Rust 测试通过 63 项，跳过 5 项。 |
| Ubuntu 24.04.5 x64 | Release 在 Xvfb 下创建应用窗口。原生桥接与分流测试通过 15 项。独立执行器通过配置校验、WASM 限额、脚本取消、回环分流和停机。全特性 Rust 测试通过 63 项，跳过 5 项。 |
| Android API 35 x86_64 | 三 ABI Debug APK 和本地调试证书签名的 x86_64 Release APK 均通过 JNI、64 位库 16 KiB 对齐与 APK v2 签名检查。两种 APK 在关闭 Wi-Fi 前后各完成两轮双栈分流与 DNS 检查，均保留旧 Fake-IP 并释放 VPN。Debug 首次探测的 UDP DNS 收到 `EPERM`，随后使用两秒探针延时复测通过。41 项 JVM 测试与 Release Lint 通过。 |
| HarmonyOS ARM64 | 未签名 Release HAP 通过桥接库、VPN 扩展、文档通道和资源检查。Flutter-OHOS 测试通过 679 项，跳过 12 项。17 项网络和 VPN 扩展测试通过。设备授权和系统数据面待真机验证。 |
| macOS 与 iOS | macOS ARM64 和 x86_64 均通过 Rust 1.95 锁定交叉检查。原生应用构建依赖 Xcode。iOS Rust 交叉检查缺少 Apple SDK 的 `TargetConditionals.h`。 |

### Binary rule validation

Build the Windows Release app and use its DLL with the matching Dart bindings. The generator creates 480,000 synthetic domains using a fixed seed. Use a fresh Flutter test process for every sample. The recorded increment is the process RSS high-water mark after validation minus its high-water mark immediately before validation.

使用 Windows Release 原生库与同一版本的 Dart 绑定。生成器以固定随机种子创建 480,000 条合成域名。每轮启动新的 Flutter 测试进程，记录校验前后峰值 RSS 的差值。

```powershell
flutter build windows --release --no-pub
$bench = 'scripts/benchmark_binary_rule_validation.dart'
$env:ARCADIA_RULE_BENCH_DLL = (Resolve-Path 'build/windows/x64/runner/Release/rust_lib_arcadiaplus.dll').Path
$env:ARCADIA_RULE_BENCH_FILE = Join-Path $env:TEMP 'arcadia-validation.srs'
$env:ARCADIA_RULE_BENCH_MODE = 'generate'
flutter test --no-pub --reporter expanded $bench
if ($LASTEXITCODE -ne 0) { throw 'Could not generate SRS fixture' }
foreach ($mode in @('bytes', 'file', 'file', 'bytes', 'bytes', 'file', 'file', 'bytes')) {
    $env:ARCADIA_RULE_BENCH_MODE = $mode
    flutter test --no-pub --reporter expanded $bench
    if ($LASTEXITCODE -ne 0) { throw "Benchmark failed in $mode mode" }
}
```

For MRS, generate the same fixture with a `.txt` suffix, then run `mihomo convert-ruleset domain text <input.txt> <output.mrs>`. Set `ARCADIA_RULE_BENCH_FILE` to the resulting MRS and repeat the same eight invocations. Each `ARCADIA_RULE_RSS` line reports the input size, entry count and both RSS readings.

复测 MRS 时，先将生成路径改为 `.txt`，运行 `mihomo convert-ruleset domain text <input.txt> <output.mrs>`，再把 `ARCADIA_RULE_BENCH_FILE` 指向生成的 MRS，按同样顺序运行八轮。`ARCADIA_RULE_RSS` 输出包含输入大小、条目数和两次峰值 RSS。

The rollback samples use the same generated rule map in both builds. The sample file records its construction and the baseline commit. Each process calls `AppliedConfiguration.encode` with rollback enabled, stages the result with `writeRollback`, then measures RSS before reading back the file for checksum verification. [Snapshot samples](benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

回滚快照使用同一份合成规则映射，样本文件记录了生成方式和基准提交。每个进程调用启用回滚的 `AppliedConfiguration.encode`，再通过 `writeRollback` 暂存配置，随后采集峰值 RSS 并独立核对文件摘要。[快照样本](benchmarks/2026-12-28-corduit-0.5.1-protocol-memory.json)

## 2026-12-28 Corduit 0.5.1 发行构建

发行锁解析到 crates.io 的 Corduit 0.5.1（`6a6464f`）。使用 Fastun 的目标解析到 0.2.0。Flutter 的 Debug、Profile 和 Release 原生构建均使用 Rust 1.97.0 与 `--locked`。[依赖锁文件](../rust/Cargo.lock) · [Cargokit 配置](../rust/cargokit.yaml)

- Windows x64 和 Ubuntu 24.04.5 的全特性 Rust 测试各通过 63 项。Windows 通过 Clippy 和 Rust 1.95 编译检查，macOS Intel 与 Apple Silicon 通过 Rust 1.95 交叉编译检查。Linux x64 Release 在 Ubuntu 上启动至主窗口，独立执行器通过配置校验、脚本取消和 SOCKS5 回环分流验证。
- Windows Release 重建后通过真实 Flutter 桥接版本检查、配置校验、WASM 限额、执行器取消和 SOCKS5 回环分流。带原生桥接库和执行器的 Flutter 全量测试通过 685 项，6 项跳过。[独立执行器测试](../scripts/check_standalone.py)
- Android Debug APK 包含 ARM64、ARMv7 和 x86_64 的 Corduit 0.5.1 桥接库。三个 ABI 的 JNI 导出、两种 64 位 ABI 的 16 KiB 对齐和 APK v2 签名均已验证。Android ARM64 通过 Rust 1.95 JNI 链接检查，41 项 Android JVM 测试及 `:app:lintRelease` 均通过。API 35 模拟器在关闭 Wi-Fi 前后各完成两轮探测，IPv4、IPv6、UDP/TCP DNS 与原 Fake-IP 租约均通过，停止后释放了 VPN。[APK 检查脚本](../scripts/check_android_page_sizes.py) · [设备探针](../scripts/verify_android_device.py)
- HarmonyOS ARM64 未签名 Release HAP 通过构建，Flutter 桥接库和 VPN 扩展都确认使用 Corduit 0.5.1。Flutter-OHOS 测试通过 679 项，VPN 生命周期和物理网络测试通过 17 项。[HAP 检查脚本](../scripts/verify_ohos_hap.py)

## 2026-12-28 Corduit 0.5.1 与 Fastun 0.2.0 联调

本节的 Windows x64 联调构建使用相邻 Corduit 提交 `195b015` 和 Fastun 0.2.0。当时用于对照的发行锁使用 Corduit 0.5.0，两种构建的 Rust 测试均通过。本地源码构建还通过了全特性 Clippy 和 Android arm64 编译检查。12 月 28 日的发行锁使用 Corduit 0.5.1（`6a6464f`）与 Fastun 0.2.0（`9dae468`）。[锁定依赖与复测命令](../README.md#引擎来源与本地联调)

Windows Release 独立执行器实际完成配置校验、带预算与无预算的 WASM/JS 转换、匿名管道取消、SOCKS5 回环分流和停机。桌面 TUN 参数的 Flutter 回归通过原生 DLL 验证配置。TUN 接管仍由应用在用户启用时启动。[独立执行器测试](../scripts/check_standalone.py)

Windows 1.1.5+1 正式包已核对启动窗口、QuickJS 资源及执行器版本。使用该包的 DLL 与执行器运行 Flutter 全量回归，681 项通过，7 项跳过，静态分析通过。隔离基准的两个独立进程保存并恢复了全局模式、监听端口和出口选择，重启后的回环请求成功。[复测入口](../scripts/verify_memory_budget.dart)

Windows x64 的三组配对内存测试共运行六轮，两版使用同一个原生 DLL。每轮均加载 150,001 条域名规则，命中全部 16 个并发回环请求。最新版整进程峰值 RSS 为 162.72、146.97 和 148.66 MiB，中位数为 148.66 MiB，对照版为 157.33 MiB。最新版有一轮超过 150 MiB 预算。[原始样本和构建校验值](benchmarks/2026-12-28-windows-corduit-0.5.1.json)

额外运行的三项公网 DoH 测试通过，覆盖 CNAME、默认 HTTPS 上游和指定证书名称。公网 IPv6 DoT 测试超时。同一宿主机直接连接该 IPv6 地址的 TCP 853 和 443 端口也超时。[公网 DNS 用例](../rust/tests/dns_app_contract.rs)

Android ARM64 和 x86_64 Debug APK 中的两套桥接库均确认为 Corduit 0.5.1。APK v2 签名、19 个原生库的 16 KiB 对齐、VPN 与脚本 JNI 导出、分类器及 QuickJS 资源均通过检查。使用 JDK 17 执行的 41 项 Android JVM 测试全部通过。[APK 检查脚本](../scripts/check_android_page_sizes.py)

API 35 x86_64 模拟器使用同一 APK 冷启动、导入回环订阅并建立普通 VPN。独立 UID 通过 IPv4 和 IPv6 命中指定出口，通过 UDP 和 TCP 取得 Fake-IP，并验证未匹配的目标被拒绝。关闭 Wi-Fi 后，VPN 网络编号保持一致，探针在发起新 DNS 查询前即可通过旧 Fake-IP 访问原出口。停止服务后释放了 VPN 网络。[两轮探测与 APK 摘要](benchmarks/2026-12-28-android-api35-corduit-0.5.1.json)

HarmonyOS arm64 未签名 Release HAP 已构建并检查 Flutter 资源、QuickJS WASM 与许可证、VPN 扩展导出和 Rust 桥接库。HarmonyOS 切网和扩展生命周期的 17 项 ArkTS 测试通过。设备授权、原生数据面和公网协议互通仍待目标设备验证。[HarmonyOS 验证步骤](../ohos/README.md)

## Corduit 0.4.8 发布版适配

Windows x64 使用 crates.io 锁定的 Corduit 0.4.8 重建原生库。Flutter 回归验证了混合配置中的 IKEv2、SSTP、Tailscale、EasyTier 和 ShadowTLS 类型、监听启动、SRS 与 WASM 分流、IKEv2 首跳校验及热重载失败回退。Rust 回归覆盖了带 SSTP 节点的 VPN 快照与选中成员恢复。

Android ARM64 和 x86_64 Debug APK 通过 JNI 导出和页面对齐检查。API 37 x86_64 离线模拟器加载含五种协议的测试配置，启动普通 VPN，显示对应节点名称，停止后释放 VPN 网络。对离线测试节点发起批量测速时，四种隧道显示失败，独立 ShadowTLS 显示协议名称且无 HTTP 测速结果。这轮设备测试覆盖应用集成，公网服务端互通未在此轮验证。

## Android VPN 的局域网发现

在独立的 `userdebug` 模拟器上连接普通 VPN。`--serial` 必须显式指定，脚本会检查模拟器身份。`--apk` 指向实际安装的单体 APK，探测前后均核对 SHA-256。

```sh
python scripts/verify_android_device.py --serial "$ANDROID_SERIAL" --apk "$APK" \
  --lan-discovery --discovery-interface wlan0 --delay 2 --rounds 2 \
  --output .build/android-validation/discovery-wifi.json
```

先确认模拟器的移动数据可用，再关闭 Wi-Fi。待移动数据接管后，将接口改为 `eth0`，另存一份报告。`ipv4_default_interfaces` 分别记录发包前后具备 IPv4 默认路由的接口名。指定 `--discovery-interface` 后，两次快照均须包含该接口，所有 IPv4 发送也必须使用该接口。脚本不会绑定网卡或改写路由。省略该选项可在未指定出口的情况下排查发现故障。

探针以独立的普通应用 UID 检查 VPN 所有者、网络编号及双栈路由。Android 13 及以上检查最长匹配路由的 `RTN_UNICAST` 和 `RTN_THROW` 类型，低版本检查补集路由。探针用未绑定网卡的 UDP 套接字向 LocalSend、mDNS、LLMNR、SSDP 和受限广播地址发送随机标记，记录源接口。脚本在 `iptables` 的 `OUTPUT` 链按本次标记计数，只添加无裁决规则并在退出时删除。每个目标的 VPN 外计数应等于轮数，`tun+` 计数应为零。

IPv6 链路本地组播需要指定作用域，`ff02::fb` 只核对路由。出站计数无法证明同一局域网里的另一台设备收到报文。无线接入点隔离、对端防火墙与应用发现仍需分开验证。

### Android 双端 LocalSend 文件校验

[API 35 双模拟器实测](benchmarks/2026-12-30-android-api35-localsend-0.5.2-hot19.json)使用官方 LocalSend 1.19.1 和重新对齐的三 ABI Debug APK。无 VPN、普通 VPN、严格 DNS 各传输两个方向，合计六份文件，均与发送端原件逐字节一致。仅第一台运行 ArcadiaPlus，使用 `MATCH,DIRECT`。普通 VPN 编号为 102，严格 DNS 为 103，各自保持至双向传输完成。两端在 `wlan0` 上对 `224.0.0.167:53317` 的 UDP 组播和对端 TCP 53317 分别计数，文件走 IPv4。停机后复核两端全部文件的 SHA-256，确认 VPN、计数规则及 ADB 反向映射均已清理。

模拟器使用界面探针操作官方应用，并通过 `userdebug` 权限添加无裁决计数规则。早期对照曾在文件选择和 ADB 回读时中断，首次严格 DNS 测试误点底部导航栏，在 VPN 启动前中止。原始记录保留在 Corduit 的 `benches/relay/2026-12-30-recovery/`。上述结果不覆盖实体无线接入点、客户端隔离或 IPv6 文件传输。

#### 真机复测

两台设备接入同一 Wi-Fi，各自安装 LocalSend，保存目录使用 `Download` 或 `Download/LocalSend`。第一台运行与 `--apk` 相符的 ArcadiaPlus 单体 APK 并连接 VPN，第二台关闭 VPN。两台均须通过 ADB 授权，`wlan0` 各持有一个不同的 IPv4 地址。运行前检查 `adb reverse --list`，有反向映射时校验程序会退出。

```sh
python scripts/verify_android_localsend.py --vpn-device "$ANDROID_SERIAL" --peer "$PEER_SERIAL" \
  --apk "$APK" --output .build/android-validation/localsend-normal.json
```

程序仅将本轮随机文件写入发送端的 `Download`。在 LocalSend 中按文件名选择该文件，点选附近设备列表中的对端别名，在对端核对文件名后接收。第一轮完成后交换方向，第二轮使用新的文件和内容。每个文件 1,048,579 字节。程序核对两端的 SHA-256，再从接收端分 65 块回读，每块最多 16 KiB，与宿主原件逐字节比较。每次传输前后均检查 VPN 网络编号、Wi-Fi 地址和反向映射。默认每个方向等待 180 秒，分块回读共用该期限。严格 DNS 模式复测使用不同的 `--output` 路径，已有报告不会覆盖。

此流程无需 root。报告省略序列号和 IP 地址，保留文件名、摘要及失败阶段已完成的校验。设备上的随机文件可按报告列出的名称删除。设备状态快照与文件校验无法识别发现协议或证明具体出口，组播及 TCP 端口计数需另行采集。

## Android VPN 的 DNS 隔离

在独立模拟器中导入以下 YAML，启用「禁止明文 DNS（严格）」并连接普通 VPN。确保宿主机的 `127.0.0.1:39553` 没有运行 DNS 服务。该端点故意不可用，用于验证解析失败后的行为。

```yaml
dns:
  enable: true
  enhanced-mode: redir-host
  nameserver: ['tls://10.0.2.2:39553#unavailable.test']
  hosts:
    vpn-dns-check.test: 192.0.2.53
rules: ['MATCH,DIRECT']
```

运行 `python scripts/verify_android_device.py --serial <模拟器序列号> --dns-boundary`。探针从独立应用 UID 向 IPv4 局域网地址和 IPv6 ULA 地址发送 UDP 和 TCP 查询。四条路径均应得到 `hosts` 中的测试答案，未配置的测试名称均应返回 `SERVFAIL`。在规则模式和全局模式分别运行。可通过模拟器 `-tcpdump` 留存外网侧报文，核对测试名称是否出现在明文请求中。

### 严格模式与分域兼容性

要复测订阅里的明文引导和私有分域，保留上述 `hosts` 和 `rules`，将 `dns` 其余配置改为以下内容。

```yaml
  enable: true
  enhanced-mode: fake-ip
  nameserver: ['https://223.5.5.5/dns-query']
  default-nameserver: [114.114.114.114]
  nameserver-policy:
    '+.failed-vpn-check.test': tcp://resolver.private.example:8080
```

依次选择 Native、Hijack，切换到全局路由，再终止应用进程并重新打开。每次确认 VPN 就绪后运行以下命令。仅在本机标准 Android 模拟器上使用 `--dns-guard`，宿主机回环地址的 TCP 和 UDP 853 端口需空闲。

```powershell
python scripts/verify_android_device.py --serial $serial --dns-boundary --dns-guard --delay 2 --rounds 2
```

使用独立 APK 时，可追加 `--apk build/app/outputs/flutter-apk/app-x86_64-release.apk`。脚本在探测前比对本地 APK 和设备安装文件的 SHA-256，探测结束后再次读取设备摘要，匹配后写入报告的 `apk_sha256`。测试其他构建时改用相应的 APK。分包安装无法通过单文件校验。DNS 探测逐轮核对两个地址族、两种传输和两种预期答案的全部八个组合。设备报告的 VPN 所有者、网络编号和独立探针所在网络必须一致，探针 UID 及接口在各轮之间也必须保持不变。

探针向 `10.0.2.2` 的随机对照端口及 853 发送相同的随机标记。宿主机仅在 `127.0.0.1` 监听。脚本逐轮核对两种传输与两个端口的四次发送。TCP 853 写入完成后若连接被关闭，仍算一次已发送。写入前失败、标记缺失或重复、VPN 网络变化均判为失败。宿主机收到的 TCP、UDP 对照标记各应等于轮数，853 应均为零。这个测试只验证 IPv4 853 的标记是否到达宿主机。IPv6 53 使用独立的 `fd00::53` 探测。

在具有 `su 0`、`iptables`、`ip6tables` 和 `xt_string` 的隔离 `userdebug` 模拟器上，可追加 `--dns-wire`。它在 `OUTPUT` 上分别统计 `tun+` 以外发往 53 端口的 TCP 和 UDP 报文总数，另外匹配两个测试名、分域上游名、六个首页探测域名及更新使用的 `api.github.com`、`github.com`、`release-assets.githubusercontent.com`。IPv4 和 IPv6 回环对照都必须观察到 TCP SYN 和 UDP 数据报，每个名称各命中一次。两组对照均通过后才清零双栈计数器并执行独立 UID 探测。报告的 `dns_wire_outside_tun` 包含 `tcp_53_packets`、`udp_53_packets` 和 12 个名称的计数，任一非零均判为失败。测试结束后移除计数链。计数器不记录报文内容，也不改变放行策略。

报文总数包含系统、其他应用和回环流量，也包含没有 DNS 载荷的 TCP 握手。计数非零时须进一步确认来源。名称匹配要求编码在单个报文内连续出现，且可同时匹配域名后缀，例如 `api.github.com` 也会命中 `github.com`，不可把各名称计数相加。报文总数没有此限制。该方法不检查非标准端口或第三方加密 DNS。`--dns-wire` 的统计区间是独立探针运行期间，停机首页需另行验证。

2026-12-20 的 API 35 x86_64 模拟器记录如下。每轮 53 检查覆盖两种地址族、两种传输和两种预期答案。

| 条件 | 53 检查通过 | 收到 TCP / UDP 对照标记 | 收到 TCP / UDP 853 标记 |
| --- | ---: | ---: | ---: |
| Native，规则模式 | 8 | 1 / 1 | 0 / 0 |
| 设置页切换到 Hijack 后自动重连 | 8 | 1 / 1 | 0 / 0 |
| Hijack，全局模式，两轮 | 16 | 2 / 2 | 0 / 0 |
| 进程终止并重新打开，恢复 VPN 后两轮 | 16 | 2 / 2 | 0 / 0 |
| 历史 Debug，Corduit 0.4.7 发行依赖，Native 规则模式，两轮 | 16 | 2 / 2 | 0 / 0 |
| 历史 Debug，相邻 Corduit 0.4.8，Hijack 规则模式，两轮 | 16 | 2 / 2 | 0 / 0 |
| 历史 Release，Corduit 0.4.7 发行依赖，Native 规则模式，两轮 | 16 | 2 / 2 | 0 / 0 |
| 历史 Release，相邻 Corduit 0.4.8，Native 规则模式，两轮 | 16 | 2 / 2 | 0 / 0 |

表中标注构建类型的各组均在双栈回环对照通过后检查了隧道外的 53 端口。IPv4 和 IPv6 对九个指定名称的计数均为零。

初测曾出现 UDP 对照包发送失败，恢复后的首次测试报告 `EPERM`。上表只列对照通过的复测。恢复测试将发送延迟设为 2 秒。API 37 x86_64 模拟器另用故障上游配置验证了规则、全局和进程恢复三轮共 24 项 53 检查。

`rust/tests/dns_privacy.rs` 将主解析器和强制回退解析器指向同一个受控监听器，检查 A、AAAA、TXT 查询。无可用加密上游的私有分域在本地失败，监听器未收到连接。独立公网 DoH 测试使用 Corduit 校验证书并解析 `example.com`，收到两条 A 记录。`jpushsc.m.jd.com` 在两个 IPv4 DoH 上游各查询三次，每次返回两个地址。

`rust/tests/dns_app_contract.rs` 验证了 DoH 和 DoH3 的 IPv4、IPv6 连接地址和独立证书域名。公网 DoH 对照测试使用 `223.5.5.5`，指定 `dns.alidns.com` 时成功解析，换成 `unrelated.invalid` 时查询失败。严格模式只在显式指定加密引导时解析分域服务器的主机名。可以直接使用 `https://192.0.2.53/dns-query#dns.private.test` 形式的内网配置，将示例 IP 和证书域名换成实际值。

公网 IPv6 DoT 复测仍在 TLS 建连时超时。宿主机直接连接 `[2400:3200::1]` 的 TCP 443、853 和 `[2400:3200:baba::1]` 的 TCP 853 也超时，IPv4 `223.5.5.5` 的两个端口均可连接。双栈拦截测试不能证明当前网络可达 IPv6 上游。

在 API 35 模拟器上停用 VPN，保留严格策略，将唯一上游改为 `tls://10.0.2.2:<测试端口>#probe.test`，再用 `https://10.0.2.2:<测试端口>/dns-query#probe.test` 复测。宿主机在回环地址接受连接并读取握手后关闭。早期两套 Debug APK 的 DoH 故障测试各收到 12 次带 `probe.test` 的 TLS 握手，九个指定名称均未命中明文 53。修复维护请求的解析路径后，Corduit 0.4.7 和 0.4.8 的 Debug APK 复测各收到 14 次带 `probe.test` 的 TLS 握手。故障期间首页均未获得公网地址。恢复 `https://223.5.5.5/dns-query#dns.alidns.com` 后，首页自动显示 CheckIP 结果。复测期间双栈 TCP 和 UDP 53 报文及 12 个名称的计数均为零。

两套 x86_64 Release APK 在普通 VPN 启动后均先显示 CheckIP。随后通过自定义规则拒绝 `checkip.com`、`api.ipquery.io`、`api.ipify.org`、`api6.ipify.org`、`api-ipv4.ip.sb`、`api-ipv6.ip.sb`。每套内核的 HTTP 入口均记录了六个域名的 `CONNECT` 拒绝。首页清除了旧地址并提示查询不可用。清空规则后，0.4.7 和 0.4.8 均通过 IPQuery 恢复显示地址。每轮 VPN 网络编号未变。早期的规则切换和停机冷启动测试中，九个指定名称在双栈隧道外 53 端口均未命中。

### 启动更新检查与明文 DNS 的归因

上述早期停机测试只统计九个指定名称。增加全设备报文计数后，0.4.7 Release 在应用完全停止的 10 秒对照中没有报文，冷启动后出现 IPv4 TCP 53 报文 6 个、UDP 53 报文 3 个，原九个名称和 IPv6 均为零。追加名称匹配后 `api.github.com` 命中 4 个报文。系统解析服务可以代应用发送请求，仅检查应用 UID 会漏报。首页载入 `UpdatePromptHost` 时触发的静默更新检查使用了默认 HTTP 客户端。

修复后，更新检查、安装包下载、订阅和规则集客户端在每次新建连接时读取已提交的 DNS 策略。严格模式下，停机与 Root 运行期间通过独立加密解析器取得地址，TLS 仍验证原始主机名。普通 VPN 运行时核对活动网络与 VPN 的 DNS 地址，使用该网络解析以保留 Fake-IP 分流。VPN 正在切换、网络不匹配或加密解析失败时，本次解析失败。Flutter 回归覆盖系统可解析的 `localhost`、跨域重定向时策略变化和代理地址为 IP 的情况。

0.4.8 Release 首次停机冷启动复测因两个 IPv4 UDP 53 报文失败，12 个名称均未命中。设备日志显示，16:47:46.040 已强制停止 ArcadiaPlus，16:47:53.561 系统解析器为 UID 10143 发起 A 和 AAAA 查询，随后两次使用 `send_dg`。该 UID 由 Google Play 服务和 Google 服务框架共用。ArcadiaPlus 的启动请求在 16:47:54.761 发出，进程 UID 为 10209。旧脚本在准备 IPv6 对照时已经开始统计 IPv4，记录了应用启动前的流量。调整计数起点前，另做应用完全停止、重新启动后显示 CheckIP 两组对照，各继续观察 10 秒，双栈 TCP 和 UDP 53 均为零。

0.4.7 Release 在严格 Native VPN 连接后手动检查更新。第一次 GitHub 返回 HTTP 403，宿主机查询公共 API 配额时剩余 0 次。配额恢复后，宿主机请求同一 `releases/latest` 接口得到 HTTP 200 和 `v1.1.3+1`，应用内再次检查后按钮恢复可用，未显示错误或新版本。两次测试的网络编号分别保持为 133、145。每次在 `tun+` 内观察到两个含 `api.github.com` 的 UDP 53 报文和一个含该域名的 TCP 443 报文，隧道外 IPv4、IPv6 的 TCP 和 UDP 53 均为零。应用内没有下载或安装更新。

### 修复后的全设备计数

下表使用[联网基准记录](benchmarks/2026-12-20-android-vpn.json)中同一批 x86_64 Release APK。每组独立计数，包含所有 `tun+` 以外的本机 TCP 和 UDP 53 报文。各组 12 个指定名称的双栈计数也均为零。

| 严格 Native 测试 | Corduit 0.4.7 | Corduit 0.4.8 | IPv4 / IPv6 隧道外 53 报文 |
| --- | --- | --- | ---: |
| VPN 停止，冷启动至首页显示地址和来源 | CheckIP | CheckIP | 0 / 0 |
| VPN 停止，拒绝唯一 DoH 上游 | 拦截 14 个报文 | 拦截 14 个报文 | 0 / 0 |
| 恢复同一上游，再次冷启动 | 103 个上游报文，CheckIP | 114 个上游报文，CheckIP | 0 / 0 |
| VPN 运行，独立 UID 两轮 53 探测 | 16 项通过 | 16 项通过 | 0 / 0 |
| VPN 运行，拒绝六个首页域名再清空规则 | 6 个拒绝，恢复 CheckIP | 6 个拒绝，恢复 CheckIP | 0 / 0 |

故障对照仅在模拟器上临时拒绝 ArcadiaPlus UID 到 `223.5.5.5:443` 的 TCP 流量。两套构建均显示查询不可用，更新检查失败，未观察到含 `api.github.com` 或 `checkip.com` 的 TLS 握手。撤销拒绝后，每个名称各命中一个 443 报文。表中上游报文数包含 TCP 握手、确认和数据，不能用于估计 DNS 查询次数。每套构建的两轮 VPN 探测中，宿主机合计收到 2 个 TCP 和 2 个 UDP 对照标记，IPv4 的 TCP 和 UDP 853 标记均为零。规则切换期间两套构建均清除了旧地址，VPN 网络编号保持不变。

**保护边界** 普通 VPN 的严格模式仅保护接管期间经过 VPN 的流量。内核直连加密上游，DNS 出口可能与代理出口不同。应用自行发起的 DoH 遵循普通 HTTPS 路由。停机时，严格模式保护上述应用请求和首页探测，无法接管系统或其他应用。历史 Corduit 0.4.7 构建仍可能为显示连接地址额外解析域名，Corduit 0.4.8 发布版已移除此查询。

### Root 与其他 VPN

在独立 API 35 模拟器上创建仅路由 `192.0.2.54/32` 的测试 VPN 后，启动 ArcadiaPlus 普通 VPN 返回 `VPN_BUSY`。三次测试中，对端 VPN 的网络编号分别为 108、103、107，每次尝试前后编号均保持不变。测试结束后已卸载临时应用。

Root 测试仅允许模拟器 shell UID 进入测试链。实际 Kotlin 防火墙事务和已安装 APK 中的 JNI 分类器完成了 eBPF 加载、IPv4 TCP 重定向、UDP/TCP DNS 回环源地址转换、规则复核与清理。该内核缺少 IPv6 NAT，严格模式依靠 IPv6 filter 拒绝外部 DNS。JVM 回归覆盖挂接失败后的 iptables 回退、授权撤销、Tailscale 豁免、清理失败和进程重建。尚未验证真机应用 UID 经 Root 管理器授权和真实 Tailscale 会话共存。

Root 接管在主界面销毁时撤销转发规则。应用进程突然结束时，持有 Root 授权的辅助进程在读到连接结束后清理同一 UID 的规则和 eBPF pin。重新打开应用会恢复此前运行的 Root 接管。手动断开保留 Root 选项，下次手动连接时使用。API 35 模拟器连续两轮将新 TCP 连接重定向至已关闭的端口。辅助进程在连接结束后撤销 TCP、DNS 和 eBPF 规则，新 TCP 连接随即恢复。两轮均验证了下一次连接可以取得控制权。真机 Root 管理器的强制停止行为仍需验证。

共存测试让独立 `VpnService` 接管 `192.0.2.54/32` 和 `100.100.100.100/32`。确认两个目标均经 `tun` 设备路由后，在上述 shell UID 范围内启用 eBPF 和严格 DNS。测试 VPN 从自身文件描述符读到发往 `192.0.2.54:40489` 的 TCP SYN 和发往 `100.100.100.100:53` 的固定 UDP 标记。两条路径均未进入本地接管监听器。与此同时，非隧道的 TCP 和 UDP/TCP 53 对照仍分别被本机监听器接收。更新维护请求的 DNS 路径后，两套 Release APK 复测时，对端网络编号分别保持为 135 和 140。另一次启动普通 VPN 时，ArcadiaPlus 提示冲突并保持停止，对端网络编号 141 未变。该测试验证了路由豁免，未运行 Tailscale 客户端或实际解析 MagicDNS 名称。

### 自定义规则与运行中重载

在 API 35 模拟器上，从「配置 → 更多 → 自定义规则」保存 `DOMAIN,probe-rule.test,REJECT`，终止进程并重新打开编辑器，原规则仍在。将 `DOMAIN` 误写成 `DOAIN` 后保存失败，已保存的规则保持不变。清空编辑器并保存后，配置中不再含有这条规则。整个过程未改变订阅 YAML 的 SHA-256。

运行普通 VPN 和 `MATCH,DIRECT` 时，用 `adb forward tcp:0 tcp:7891` 将宿主机的测试客户端接到模拟器内的 SOCKS5 监听端口。测试目标为 `10.0.2.2` 上的宿主机回环服务。每次修改规则后新建连接，依次得到以下结果。

| 自定义规则 | 宿主机观测 |
| --- | --- |
| 空 | 收到并验证 32 个随机字节 |
| `IP-CIDR,10.0.2.2/32,REJECT,no-resolve` | 代理关闭连接，目标监听器未收到连接 |
| 清空并保存 | 再次收到并验证 32 个随机字节 |

三次请求期间 VPN 网络编号保持为 106，原始 YAML 未变。SOCKS5 在转发前即可返回成功应答，判断规则是否生效以实际送达的数据为准。测试结束后移除临时端口转发。

### 活动连接计数

```powershell
$env:ARCADIA_TEST_CONNECTIONS = '2016'
cargo test --manifest-path rust/Cargo.toml --locked --test live_connections -- --nocapture
Remove-Item Env:ARCADIA_TEST_CONNECTIONS
```

Windows x64 回环测试让每个 SOCKS5 中继实际转发一个字节，再分批关闭。状态、流量摘要、跟踪器和连接列表的活动数均为 `2016 → 1 → 0`，累计建连数保持 2016。此测试验证计数和回收，无法据此推断手机的最大并发量。

### 普通 VPN 冷启动与内存复测

在联网的隔离 `userdebug` 模拟器上安装待测 Release APK，导入上文的分域兼容性配置，选用严格 Native、规则模式和普通 VPN。先在首页手动启停一次，完成授权后保持断开。保持屏幕解锁，界面语言使用英文、简体中文或繁体中文。使用 Python 3.11 以上版本，确保 `adb` 在 `PATH` 中。

```powershell
python scripts/benchmark_android_vpn.py --serial $serial --apk build/app/outputs/flutter-apk/app-x86_64-release.apk --rounds 3 --output .build/android-validation/vpn-rss.json
```

[复测脚本](../scripts/benchmark_android_vpn.py)核对模拟器类型和已安装 APK 的 SHA-256，保留应用数据，每轮强制停止应用并确认冷启动。在停机首页和连接状态下，等到地址与唯一来源同时出现或达到 28 秒观察期限后读取同一进程的 `VmRSS` 和 `VmHWM`。`stopped_source` 和 `vpn_source` 记录对应阶段的服务名称，观察超时记为 `null`。断开后两秒再次采样。`VmHWM` 是进程从启动到该采样点的累计峰值。结果不记录 IP、位置或配置内容。

内存告警复测可在同一准备条件下单独运行。保留默认启动器，关闭其他浮窗。脚本读取 `/proc/meminfo` 中的 `MemTotal` 和 Dalvik 堆增长上限，在启动后与启用 VPN 前分别发送 `RUNNING_LOW` 和 `RUNNING_CRITICAL`。返回桌面后，VPN 仍为前台服务，Android 可能拒绝后台级别或较弱的告警。脚本在桌面停留 3 秒后采样，返回应用时再次核对进程号与 VPN 网络编号。两次采样均计入进程峰值。此命令验证系统告警与恢复，后台实际流量需另用回环探针检查。

```powershell
python scripts/benchmark_android_vpn.py --serial $serial --apk build/app/outputs/flutter-apk/app-x86_64-release.apk --rounds 1 --trim-memory --output .build/android-validation/vpn-trim.json
```

可单独追加 `--dns-wire` 复核停机阶段。该选项从启动前计数至停机首页采样后，随后移除规则，再启动 VPN。若停机首页未同时显示地址和来源，脚本报错，避免将没有发起探测时的零计数判为通过。连接状态使用上文独立 UID 探针验证。一次 ADB 服务连接超时发生在独立探针开始前，没有取得 DNS 响应，确认测试链和 VPN 已清理后重新执行。

复现[六轮联网样本](benchmarks/2026-12-20-android-vpn.json)时，先结束编译任务。令 A 为 0.4.7，B 为 0.4.8，按 A/B、B/A、A/B 顺序逐次执行 `adb -s $serial install --no-incremental -r $apk`。每次将上面的 `--apk` 改为当前文件，使用 `--rounds 1` 和独立输出路径。每轮都保留应用数据，关闭报文计数，使用同一份小型分域配置。启动时间包括 Android 创建 Activity 的过程，VPN 在另一步单独启动。

另用 `--rounds 1 --smaps` 采集停机、连接和断开两秒后的 `dashboard_smaps`、`connected_smaps`、`disconnected_smaps`。脚本在读取前后核对进程号，根据设备上的 APK 路径与 ZIP 中未压缩的库文件偏移识别映射，核对每个映射的 RSS 与私有页、共享页之和。报告中的 `mapped_rss_kib` 和 `mapped_private_kib` 按应用库、系统文件、Dalvik、原生堆、线程栈及其余映射分别汇总。分类依据是内核标注的映射名称，无法识别的匿名页单独统计。报告不保留原始地址和映射路径。读取映射会延长采样过程，该轮独立于六轮启动测试。

正式六轮冷启动分别为 1764–1811 ms 和 1622–2238 ms，六轮均已完成 VPN 启停。0.4.7 的第 4 轮停机来源为 IPQuery，其他停机样本和全部连接样本均显示 CheckIP。六轮停机时 RSS 均已超过 150 MiB。每个样本还保存了显示来源和 VPN 网络编号，完整记录见基准 JSON。

六轮之外，分别对两个 x86_64 Release APK 做了一次独立 smaps 采样。使用 `adb -s $serial shell su 0 cat /proc/<进程号>/smaps` 读取各映射并按字段求和，私有页和共享页分别合并各自的 Clean、Dirty。下表单位为 KiB。

| 0.4.7 阶段 | RSS | 私有页 | 共享页 | PSS | Rust 动态库映射的 RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| 停机首页 | 211020 | 101748 | 109272 | 107974 | 9120 |
| 普通 VPN 已连接 | 233448 | 121088 | 112360 | 127685 | 10272 |
| 断开两秒后 | 230940 | 118524 | 112416 | 125149 | 10336 |

| 0.4.8 阶段 | RSS | 私有页 | 共享页 | PSS | Rust 动态库映射的 RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| 停机首页 | 209936 | 100672 | 109264 | 106874 | 9336 |
| 普通 VPN 已连接 | 221264 | 108872 | 112392 | 115437 | 10744 |
| 断开两秒后 | 221344 | 108824 | 112520 | 115454 | 10812 |

连接后 RSS 约为 227.7 MiB 和 216.1 MiB，其中共享页分别约占 109.7 MiB 和 109.8 MiB。PSS 按共享比例分摊，不能用它替代 RSS 验收。Rust 库按映射名称和已安装 APK 中 `librust_lib_arcadiaplus.so` 的文件偏移识别，该列已包含在 RSS 中。匿名堆分配无法靠文件偏移归属，不能把该列视为内核的全部内存开销。

### ArcadiaPlus 1.1.3+2 回归范围

2026-12-20 至 21 日在 Windows x64 上使用 Rust 桥接 1.1.8、新构建的原生库、CheckIP 公开页面和 Loyalsoldier、MetaCubeX 规则快照。两套 Flutter DLL 回归各通过 592 项，另有 1 项跳过。历史 Corduit 0.4.7 发行依赖和相邻源码 0.4.8 的桥接测试各通过 58 项，各有 5 项忽略。Corduit 全量 Rust 测试在 1.95 和 1.97 工具链下各通过 1,443 项，各有 15 项忽略。1.97 的独立互通专项通过 157 项，SRS 互通通过 1 项。Android JVM 测试通过 21 项，Python 脚本测试通过 89 项。公网 IPv6 DoT 超时见上文。

本机共检查 10 个历史 APK。两套内核均构建了 ARM64、x86_64 的 Debug 和 Release 分架构包。标准 0.4.7 另构建了包含 ARMv7、ARM64 和 x86_64 的通用 Debug 与 Release 包。均为 `com.blueokanna.arcadiaplus`、`versionName=1.1.3`、最低 API 24、目标 API 36，使用同一 Android Debug 证书完成 APK v2 签名。未在 ARM64 真机上安装。

| APK | `versionCode` | Release SHA-256 |
| --- | ---: | --- |
| 0.4.7 通用 | 101030002 | `3e2b1006ee05646964e29bd4670ae905b0dd446293bbf3aa1fb96ebcb27519c5` |
| 0.4.7 ARM64 | 101032002 | `ecbfa093e93211f35db4eabf0f62578ce64a228f75f6359130d2f51d099bfd01` |
| 0.4.8 ARM64 | 101032002 | `b97fd0d10521fe62911c047bbbf23df9d2041c9ab6cc71f9caec7fb54dd3f92d` |
| 0.4.7 x86_64 | 101034002 | `8dcbbd6c564b209f4687886ad86e9e8a24492dc008c3d3f1b3178eed25970a0f` |
| 0.4.8 x86_64 | 101034002 | `76c413cbe1479e17d2d4886eea121857b5cfd1603461066c484e49cde887aaff` |

分架构包供测试使用。Flutter 为分架构包增加了架构对应的版本偏移量，切回同一版本的通用包会触发 Android 降级限制。需要后续通用包覆盖升级时，优先安装通用包，并保持签名一致。

同一架构的两套 Release 分架构包解压后，仅 `librust_lib_arcadiaplus.so` 的内容不同。0.4.7 含 `corduit-display-ip`，0.4.8 已移除该路径。Debug 包的 `kernel_blob.bin` 也有差异。两套 x86_64 Release 的 Rust 库均记录 `rustc 1.100.1 (20ddd0171 2026-11-25)`。CargoKit 使用 `stable`，Windows 独立内核基准使用项目固定的 1.97.0。

10 个包均通过 `apksigner`、`zipalign -c -P 16 4` 和 [APK 检查脚本](../scripts/check_android_page_sizes.py) 的 64 位 ELF、ZIP 对齐验证。14 组架构均使用 NDK `llvm-nm` 核实了 14 个 VPN 服务 JNI 方法和 1 个分类器方法。所有包的 DEX 中均保留 `ClassifierLoader` 和 `resolveMaintenanceHost`。API 35 模拟器从两套 x86_64 Release APK 加载分类器并完成上述 shell UID 限定测试。`:app:lintRelease` 无错误，仍有 22 条警告，包括 `ClassifierLoader` 使用 `System.load` 直接映射已安装 APK 中的原生库。

## Windows 安装与启动

安装包和便携包随程序分发 x64 MSVC 运行库。覆盖安装交由 Restart Manager 关闭占用文件的旧进程，完成页通过 Windows Shell 以原用户启动程序。实测普通用户全新安装及覆盖正在运行的 1.1.3 后，新进程均从安装目录加载 MSVC DLL。

旧安装器直接启动程序时，如果当前用户为该路径设置了 `RUNASADMIN`，Windows 会返回错误 740。该兼容性标记会覆盖程序清单中的 `asInvoker`。备份后仅移除这个路径的 `RUNASADMIN` 标记，再用相同的非提升启动方式验证，主窗口和原生核心都已正常启动。安装器通过 Windows Shell 启动时，由 Windows 根据该路径的兼容性设置处理 UAC 请求。

## 已修正

- 逻辑规则中的 `no-resolve` 单独传给内核，不再混入 CIDR 或规则集名称。
- 嵌套 `NOT` 必须只有一个条件；空条件不再被悄悄删除。
- 未声明 DNS 模式时使用 Fake-IP。订阅声明的 `normal`、`redir-host` 和用户已经保存的模式不被覆盖。
- Android 通知请求标准 Live Updates 提升，使用独立单色图标；启动期间与连接成功后的文字分开显示。
- Flutter 启动画面与关于页面使用系统亮暗模式选择 Logo。Android 使用日夜矢量资源和自适应图标；桌面启动器是否立即刷新由系统决定。其他平台重新生成静态亮色图标。

## 视频为什么可能直连

HLS 的播放列表与分片可以使用不同域名，规则需要覆盖实际分片目标。多个 CDN 域名共用一个地址时，真实 DNS 的 IP 映射可能存在歧义。缺少可靠的名称时，连接可能落到后续 IP 规则或 `MATCH`。

Fake-IP 为通过内置 DNS 的请求保留域名。应用自带 DoH、已有真实 IP 缓存或直接连接 IP 时，可能没有对应映射。切换模式后应重连 VPN，并重新启动下载任务。

Corduit 0.4.7 和 0.4.8 的 HTTP CONNECT 及 SOCKS5 TCP 入口在规则模式下，对非本地 IP 目标且规则包含域名条件或 `RULE-SET` 时，最多检查前 16 KiB，等待预算为 150 ms。内核从明文 HTTP `Host` 或 TLS ClientHello 中可见的 SNI 提取名称，用于匹配域名规则。目标 IP、端口及转发内容保持不变。SolidTCP 也会尝试从 TCP 首段恢复过期的 Fake-IP 映射，失败时重置该连接。这条路径无法读取 ECH 隐藏的内部名称，也不解析 UDP 上的 QUIC 握手或解密 HTTPS 内容。

代理组内的最终成员仍可能是 `DIRECT`。排查时同时记录域名、命中规则、规则目标和最终组成员。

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

正式构建由 `rust/Cargo.lock` 锁定 crates.io 的 Corduit 0.5.2、Fastun 0.2.0 和 NextJson 0.1.6。相邻源码使用独立锁文件。[本地联调步骤](../README.md#引擎来源与本地联调)

```powershell
python scripts/check_engine_dependencies.py
cargo test --manifest-path rust/Cargo.toml --all-features --locked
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
$env:CALIVENE_DART_LOAD_EXTERNAL_LIBRARY_NATIVE_LIB_DIR = $dir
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

### Android 切网与 Fake-IP 租约

使用单独的测试模拟器、按发行锁构建的 APK、普通 VPN 和规则模式。保持 DNS 接管开启。第一个终端运行 `python scripts/android_vpn_fixture.py --serial $serial --fake-ip`，在应用中导入并选择 `http://127.0.0.1:39601/sub`，然后启动 VPN。测试服务只回显指定目标的随机字符串。

如需验证应用的默认 DNS 模式，在第一个终端将 `--fake-ip` 替换为 `--default-dns`，关闭应用的「覆盖 DNS」，重新导入测试订阅并选中该配置。此选项仅省略 `enhanced-mode`，保留同一地址池、域名规则和回环出口。第二个终端的探针仍使用 `--fake-ip`，以验证 UDP 与 TCP 查询得到相同的合成地址，并在下一轮查询前使用旧地址连接原出口。测试包有独立应用 ID 时，向探针传入 `--vpn-package` 和对应包名。

2026-12-29 的 API 35 默认模式复测使用以下命令。首次启动时「优先加密 DNS」和「本机递归解析」均开启，「禁止明文 DNS（严格）」关闭。探针延迟 2 秒启动，两轮 UDP 和 TCP DNS 查询均返回 `198.18.20.107`，共收到 7 次符合规则的回显。第二轮在再次查询前通过原租约访问指定出口。复测使用同一条物理链路，测试结束后释放了 VPN。应用的 DNS 状态卡显示 RecurseX 在回环地址监听。合成地址的探测仅验证 Fake-IP 租约和路由，无法证明递归查询已到达根服务器。

[验证记录](benchmarks/2026-12-29-navigation-effects.json)的 `validation.androidX64.emulator.defaultFakeIp` 保存本次探测结果。此前另一版 APK 在未设置延时时，首次发送 UDP 数据报曾收到 `EPERM`。该次失败及延迟复测的记录另存于 `validation.previousBuilds.androidX64.defaultFakeIp`，两版 APK 的 SHA-256 分别列出。

```powershell
python scripts/verify_android_device.py --serial $serial --apk $apk --vpn-package com.blueokanna.arcadiaplus.devtest --local-route rule --fake-ip --rounds 2 --delay 2 --output default-dns.json
```

切网测试在第二个终端指定同一模拟器和已安装的 APK。首轮报告保存租约，后续每次改变模拟器上的物理网络并确认新状态后，用首轮地址复测。

```powershell
python scripts/verify_android_device.py --serial $serial --apk $apk --local-route rule --fake-ip --rounds 2 --output first.json
if ($LASTEXITCODE -ne 0) { throw 'Initial probe failed' }
$first = Get-Content first.json -Raw | ConvertFrom-Json
python scripts/verify_android_device.py --serial $serial --apk $apk --local-route rule --fake-ip $first.fake_ip --rounds 2 --output after.json
```

在租约到期前依次测试 Wi-Fi、仅移动数据、无物理网络、恢复 Wi-Fi。用 `adb -s $serial shell dumpsys connectivity` 核对物理链路变化和 VPN 网络编号，切换期间应保持同一 VPN。探针先直接连接旧地址，收到 `ViaRule` 对 `handover.example.org:8443` 的随机回显后，才分别向 `198.18.0.2` 发起 UDP 和 TCP 查询。两次查询的地址必须与旧租约一致。随后复核域名转发、IPv4、IPv6 和拒绝规则。ADB 回环上游不会访问公网，这项检查无法证明远端节点在切网后可达。

Android 服务用会话编号和描述符确认数据包处理已经启动。通知断开操作只作用于创建该通知的服务。完整停止时先等待数据包线程退出，再释放描述符、停止代理和递归 DNS。切换接管方式时保留代理。原生清理失败时保留未完成的步骤，后续重试不会再次关闭已释放的描述符。`VpnBridgeTest` 和 `PhysicalRouteTest` 可通过 `:app:testDebugUnitTest` 运行。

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
