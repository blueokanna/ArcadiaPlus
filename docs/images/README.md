# Interface previews · 界面预览

`test/readme_showcase_test.dart` 使用应用首页组件和内置字体渲染 24 张预览。减少动态效果使花瓣固定在初始形状。离线夹具提供停止状态、零流量和文档保留地址 `203.0.113.42`、`2001:db8::42` 的合成报告。服务状态、网络测速和内存读数均处于未采样状态。手机使用单栏，桌面和 1024 dp 宽的竖屏平板以三行两列展示六个模块。平板底部保留胶囊导航，首页可见双栈出口和三种测速入口。

`test/readme_showcase_test.dart` renders 24 previews with production widgets and bundled fonts. Reduced motion holds the petals at their initial shape. The offline fixture supplies a stopped service, zero traffic and synthetic reports for the documentation addresses `203.0.113.42` and `2001:db8::42`. Service, throughput and memory readings appear in their initial states. Phones use a single column. Desktops and the 1024 dp portrait tablet show six cards in three rows of two. The tablet keeps the bottom navigation capsule and shows both exit addresses and all three speed test controls.

## Scope / 范围

The target label identifies Flutter’s `TargetPlatform` setting. The Flutter test runner on Windows produced the dashboard gallery. Host-dependent `dart:io` branches still run on Windows. The captures show layout and localization. Native window chrome, VPN operation, GPU refraction and frame timing require separate checks. The [pixel test](../../scripts/verify_glass.dart) measures refraction and blur against a controlled backdrop.

平台名称对应 Flutter 的 `TargetPlatform` 设置。首页图集使用 Windows 上的 Flutter 测试运行器生成，依赖 `dart:io` 的分支仍按 Windows 宿主执行。图片展示布局和本地化。原生窗口装饰、VPN、GPU 折射与帧耗时需独立验证。[像素测试](../../scripts/verify_glass.dart)使用预先定义的背景测量折射与模糊。

首页预览中的地球包含 1,326 个陆地点。生成脚本读取 Natural Earth 5.1.2 的 1:110m 陆地数据，按纬线长度分配取样列，将网格压缩为 2,652 字节的行列坐标。可从固定版本的 GeoJSON 重新生成，脚本会先校验源文件 SHA-256。[自然地球数据](https://cdn.jsdelivr.net/gh/nvkelso/natural-earth-vector@v5.1.2/geojson/ne_110m_land.geojson) · [生成脚本](../../scripts/build_exit_globe_data.py)

The dashboard globe contains 1,326 land points from Natural Earth 5.1.2 at 1:110m scale. The generator distributes longitude samples according to parallel length and encodes the grid in 2,652 bytes of row and column indices. It verifies the source SHA-256 before regenerating from the pinned GeoJSON. [Natural Earth data](https://cdn.jsdelivr.net/gh/nvkelso/natural-earth-vector@v5.1.2/geojson/ne_110m_land.geojson) · [Generator](../../scripts/build_exit_globe_data.py)

HarmonyOS NEXT requires its own SDK and device capture. The Android tablet preview is not a substitute for that evidence. iOS previews do not imply that a Packet Tunnel Extension is implemented.

HarmonyOS NEXT 需要其专用 SDK 与设备采图，Android 平板预览不能代替这项验证。iOS 界面预览不表示 Packet Tunnel Extension 已实现。

## Gallery / 图集

底栏、侧栏和设置中的导航预览均按「首页、代理、配置、请求、设置」排列。下方 12 月 29 日的 Android 实测截图保留当时的标签和预览布局。

The bottom bar, sidebar and navigation preview use Home, Proxies, Profiles, Requests and Settings in that order. The Android captures from December 29 below retain the labels and preview layout of that build.

| Target / 目标 | Viewport | 中文 · 亮色 / 暗色 | English · Light / Dark |
| --- | --- | --- | --- |
| Android | 412 × 915 | [亮色](android-zh-light.png) · [暗色](android-zh-dark.png) | [Light](android-en-light.png) · [Dark](android-en-dark.png) |
| iOS | 390 × 844 | [亮色](ios-zh-light.png) · [暗色](ios-zh-dark.png) | [Light](ios-en-light.png) · [Dark](ios-en-dark.png) |
| Windows | 1440 × 960 | [亮色](windows-zh-light.png) · [暗色](windows-zh-dark.png) | [Light](windows-en-light.png) · [Dark](windows-en-dark.png) |
| macOS | 1440 × 960 | [亮色](macos-zh-light.png) · [暗色](macos-zh-dark.png) | [Light](macos-en-light.png) · [Dark](macos-en-dark.png) |
| Linux | 1440 × 960 | [亮色](linux-zh-light.png) · [暗色](linux-zh-dark.png) | [Light](linux-en-light.png) · [Dark](linux-en-dark.png) |
| Tablet / 平板（Android target） | 1024 × 1792 | [亮色](tablet-zh-light.png) · [暗色](tablet-zh-dark.png) | [Light](tablet-en-light.png) · [Dark](tablet-en-dark.png) |

另见 [Android 15 低内存检测截图](android-15-service-checks-trim.png)。在 x86_64 模拟器上用 ADB 发送 `RUNNING_LOW` 后启动检测，界面提示正在逐项检测。截图保留了当时的内存读数，未计入上述 24 张布局预览。

The [Android 15 memory warning capture](android-15-service-checks-trim.png) shows the live memory readings and sequential service checks on an x86_64 emulator after an ADB `RUNNING_LOW` warning. This capture is separate from the 24 layout previews.

## Regenerate dashboard previews / 重新生成首页预览

Run the following commands from the repository root on Windows to install locked dependencies and render the gallery.

在 Windows 仓库根目录执行以下命令，安装锁定依赖并生成图集。

```powershell
flutter pub get --enforce-lockfile
./scripts/generate_readme_images.ps1
```

To render each language separately, use the following commands. / 也可按语言分别生成预览，再更新清单。

```sh
flutter test --no-pub test/readme_showcase_test.dart --dart-define=CAPTURE_UI=true --dart-define=SHOWCASE_LOCALE=en
flutter test --no-pub test/readme_showcase_test.dart --dart-define=CAPTURE_UI=true --dart-define=SHOWCASE_LOCALE=zh
python scripts/update_readme_image_manifest.py
```

The test fails on widget exceptions and checks the responsive navigation breakpoint. Review the PNGs for font rendering, clipping and image quality before committing them. The capture flag is opt-in, so a normal `flutter test` does not rewrite documentation images.

测试会检查组件异常与响应式导航断点。提交前还需检查 PNG 的字体、裁切和图像质量。只有显式启用采图参数才会写入图片，普通 `flutter test` 不会重写文档资源。

[manifest.json](manifest.json) records dimensions, SHA-256 checksums, the base Git revision and a fingerprint of the rendering inputs at capture time. Text inputs use LF line endings for the fingerprint. Run `python scripts/update_readme_image_manifest.py --check` to verify the PNGs without changing the manifest.

[manifest.json](manifest.json) 记录图片尺寸、SHA-256、基础 Git 提交和采图时的渲染输入指纹。文本输入统一按 LF 换行计算指纹。执行 `python scripts/update_readme_image_manifest.py --check` 可只读核对全部预览图。

## Settings / 设置

| 自定义色彩 / Custom colour | 支持的协议 / Supported protocols |
| --- | --- |
| ![HSV sliders with matching HEX and RGB values / 渐变滑杆、HEX 和 RGB 输入](settings/custom-colour.png) | ![Corduit 0.5.1 protocol directory / Corduit 0.5.1 协议目录](settings/protocols-412.0-1.0.png) |

两张预览由 Windows 上的 Flutter 组件测试在 412 dp 宽度下生成。取色器保留原图中从 `(0, 152)` 开始的 412 × 522 像素区域。协议目录使用 Corduit 0.5.1 的协议列表和应用内置字体。下表列出目录本身的高度，视口左右各留 16 dp。每个宽度都使用相同字号对比调整前后的布局。

Flutter widget tests on Windows rendered both previews at a viewport width of 412 dp. The colour picker crop covers 412 × 522 pixels starting at `(0, 152)`. The protocol directory uses the Corduit 0.5.1 protocol list and the bundled fonts. The table measures the height of the directory with a 16 dp margin on each side of the viewport. Each comparison uses the same text scale before and after the layout change.

| 视口宽度 / Width | 字号比例 / Text scale | 原高度 / Previous height | 当前高度 / Current height |
| ---: | ---: | ---: | ---: |
| 320 dp | 2× | 2,797 dp | [1,770 dp](settings/protocols-320.0-2.0.png) |
| 360 dp | 1.5× | 1,656 dp | [1,002 dp](settings/protocols-360.0-1.5.png) |
| 412 dp | 1× | 956 dp | [522 dp](settings/protocols-412.0-1.0.png) |
| 960 dp | 1× | 752 dp | [198 dp](settings/protocols-960.0-1.0.png) |

下列命令将当前布局的完整预览写入 `.dart_tool/ui-previews/`。其中 age 密钥测试依赖 `ARCADIA_AGE_LIBRARY`，未配置时单独跳过。

The following command writes the full current previews to `.dart_tool/ui-previews/`. The separate age key test is skipped when `ARCADIA_AGE_LIBRARY` is unset.

```sh
flutter test --no-pub --dart-define=CAPTURE_UI=true test/custom_color_dialog_test.dart test/sniffer_age_test.dart
```

## Android 15

以下图片取自 Android 15 x64 模拟器中的「设置 → 导航栏特效」。两次测试均使用宿主机图形加速和同一张自定义壁纸。Release 测试关闭了模拟器的 Vulkan 功能，应用使用 Impeller OpenGL ES。另一次测试启用模拟器的 Vulkan 功能，仅在隔离的 Profile 包中指定 Vulkan 后端。两种后端均通过应用进程的启动日志确认。

These images show **Settings → Navigation effects** on an Android 15 x64 emulator. Both runs used host graphics and the same custom wallpaper. With the emulator’s Vulkan feature disabled, the Release build used Impeller OpenGL ES. The second run enabled the emulator’s Vulkan feature and explicitly requested Vulkan in the isolated Profile APK. Application startup logs confirmed each backend.

预览使用固定渐变，便于检查色块交界处的模糊和折射。前 3 行的模糊强度均为 σ 12，着色强度为 35%。最后两行仅改变 Liquid Glass 的模糊强度。

The gradient in the preview provides a fixed colour boundary for blur and refraction checks. The first three rows use σ 12 and 35% tint. The final two rows vary only the Liquid Glass blur setting.

| 材质 / Finish | Release · OpenGL ES | Profile · Vulkan |
| --- | --- | --- |
| Liquid Glass | ![Liquid Glass, OpenGL ES](navigation/liquid-glass.png) | ![Liquid Glass, Vulkan](navigation/vulkan-liquid-glass.png) |
| 高斯模糊 / Gaussian blur | ![Gaussian blur, OpenGL ES](navigation/gaussian-blur.png) | ![Gaussian blur, Vulkan](navigation/vulkan-gaussian-blur.png) |
| Aero Glass | ![Aero Glass, OpenGL ES](navigation/aero-glass.png) | ![Aero Glass, Vulkan](navigation/vulkan-aero-glass.png) |
| 实色 / Solid | ![Solid, OpenGL ES](navigation/solid.png) | ![Solid, Vulkan](navigation/vulkan-solid.png) |
| Liquid Glass · σ 0 | ![Liquid Glass σ 0, OpenGL ES](navigation/liquid-0.png) | ![Liquid Glass σ 0, Vulkan](navigation/vulkan-liquid-0.png) |
| Liquid Glass · σ 16 | ![Liquid Glass σ 16, OpenGL ES](navigation/liquid-16.png) | ![Liquid Glass σ 16, Vulkan](navigation/vulkan-liquid-16.png) |

每张预览取自 1080 × 2280 的 ADB 截图，保留从 `(0, 240)` 开始的 1080 × 408 个原始 RGB 像素。下方对照图按同一顺序从相应截图中裁取底部导航栏，区域为 `(76, 1985, 928, 174)`。坐标依次为左上角横坐标、纵坐标、宽度和高度。

Each preview preserves the RGB pixels of a 1080 × 408 rectangle starting at `(0, 240)` in a 1080 × 2280 ADB screenshot. The strips below show the corresponding bottom bars in the same order. Each bar crop uses `(76, 1985, 928, 174)` for left, top, width and height.

| Release · OpenGL ES | Profile · Vulkan |
| --- | --- |
| ![Bottom bar finishes, OpenGL ES / 底部导航材质](navigation/finishes.png) | ![Bottom bar finishes, Vulkan / 底部导航材质](navigation/vulkan-finishes.png) |

原始截图与裁切图校验值、采样坐标和像素差见[测试记录](../benchmarks/2026-12-29-navigation-effects.json)中的 `validation.androidX64.emulator.pixelChecks` 和 `validation.androidVulkanProfile.emulator.pixelChecks`。上方的首页渲染命令只更新首页图集。

The [measurement record](../benchmarks/2026-12-29-navigation-effects.json) lists checksums, sample coordinates and pixel differences under `validation.androidX64.emulator.pixelChecks` and `validation.androidVulkanProfile.emulator.pixelChecks`. The dashboard rendering commands above update only the dashboard gallery.

### Drag and release / 拖动与松手

下图每行左侧是页面标题，右侧是同一帧的底部导航栏。第一行是初始状态。第 2 至 5 行依次将触点移到「代理」「配置」「连接」和「设置」，指示器和高亮随之移动，标题始终为 ArcadiaPlus。第 6 行在「设置」上松手，第 7 行为返回首页后单独点按「设置」的对照。两种操作都打开了设置页。

Each row pairs the page title with the bottom bar from the same frame. The first row shows Home. In rows 2–5 a single pointer moves across Proxies, Profiles, Connections and Settings. The indicator and highlight move while the title remains ArcadiaPlus. Row 6 shows release over Settings. Row 7 shows a separate tap on Settings after returning Home. Both actions opened Settings.

![Android 15 · Navigation during a drag, after release and after a separate tap / 拖动、松手和独立点按的导航结果](navigation/drag.png)

采样时使用 Liquid Glass 和动态花瓣背景。每次移动后停留 0.55 秒再采图。标题和导航栏均保留原始 RGB 像素，图中另加留白与分隔线。各项选中色像素计数、标题掩码变化量、裁切坐标和校验值见[测试记录](../benchmarks/2026-12-29-navigation-effects.json)中的 `validation.androidX64.emulator.navigationDrag`。这些采样用于检查选中状态与切换时机，无法测量输入延迟。

The test used Liquid Glass and animated petals. Capture started 0.55 seconds after each move. The title and navigation crops preserve their original RGB pixels, with padding and dividers added between crops. See `validation.androidX64.emulator.navigationDrag` in the [measurement record](../benchmarks/2026-12-29-navigation-effects.json) for selected-colour counts, title mask differences, crop coordinates and checksums. The samples establish selection and route changes. Input latency requires separate measurement.

### Scrolling and recovery / 滚动与恢复

图中每行均为同一坐标 `(76, 1985)` 的 928 × 174 像素导航区域，分隔线宽 4 像素。第 1 至 4 行记录初始状态、首次滑动过程、滑动结束和三轮往返后的位置。第 5 至 7 行分别为系统发出 `RUNNING_LOW` 告警后、再过 11 秒以及手动选择实色材质的对照。第 8、9 行分别在文件选择器返回并确认壁纸导入后 0.7 秒、再过 11 秒采集。

Each row shows the same 928 × 174 navigation region at `(76, 1985)`, separated by four pixels. Rows 1–4 show the initial state, the first swipe in progress, the lower scroll position and the top after three round trips. Rows 5–7 show the response to an Android `RUNNING_LOW` warning, recovery 11 seconds later and a manually selected Solid reference. Rows 8 and 9 show the bar 0.7 seconds after the wallpaper import control changed and again 11 seconds later.

| Release · OpenGL ES | Profile · Vulkan |
| --- | --- |
| ![Scrolling and recovery, OpenGL ES / 滚动与恢复](navigation/scroll.png) | ![Scrolling and recovery, Vulkan / 滚动与恢复](navigation/scroll-vulkan.png) |

| 取样区域内 RGB 值不同的像素数 / Pixels with different RGB values | Release · OpenGL ES | Profile · Vulkan |
| --- | ---: | ---: |
| 滑动中与初始状态 / Swipe vs. initial | 96,320 | 96,711 |
| 滑动中与实色 / Swipe vs. Solid | 153,846 | 153,843 |
| 三轮往返后与初始状态 / After three round trips vs. initial | 0 | 0 |
| 告警后与实色 / Warning vs. Solid | 12 | 16 |
| 恢复后与初始状态 / Recovery vs. initial | 0 | 0 |
| 文件选择器返回后间隔 11 秒的两帧 / Picker return, 11 seconds apart | 0 | 0 |

以下为修复前的 Release 对照，使用相同的文件选择器流程、取样坐标与间隔。返回时导航栏暂时呈实色，两帧相差 153,829 个像素。修复后，上图最后两行的差异为 0。两版测试包的 SHA-256 与裁切图校验值分别记录在 `validation.previousBuilds.androidX64BeforeTrimFix` 和 `validation.androidX64`。

The earlier Release build below used the same picker flow, rectangle and interval. The bar was temporarily opaque after returning from the picker, with 153,829 pixels differing between captures. The final two rows above match after the fix. The APK and crop checksums are recorded under `validation.previousBuilds.androidX64BeforeTrimFix` and `validation.androidX64`.

![Earlier build · Returning from the wallpaper picker / 修复前的文件选择器返回对照](navigation/picker-before.png)

### Verify the Android crops / 复核 Android 裁切图

安装 Python 3.11 或更高版本，将 `ffmpeg` 加入 `PATH`，在仓库根目录运行[复核脚本](../../scripts/verify_navigation_images.py)。脚本校验 Android 裁切图的尺寸和 SHA-256，复算两种后端的预览和底栏像素差、Liquid Glass 的模糊指标、滚动与恢复结果，以及 Release 七个导航状态的选中色分布与标题掩码差异。裁切区之外的测量需使用原始截图复算。

With Python 3.11 or later and `ffmpeg` on `PATH`, run the [verification script](../../scripts/verify_navigation_images.py) from the repository root. It checks dimensions and SHA-256 digests, recomputes preview and bottom bar differences, the Liquid Glass blur metric and recovery results for both backends, and verifies highlight counts and title masks for all seven Release navigation states. Measurements outside the published crops require the original screenshots.

```sh
python scripts/verify_navigation_images.py
```

### Android shader test / Android 着色器测试

独立的[像素测试](../../scripts/verify_glass.dart)在同一台启用 Vulkan 的 Android 15 模拟器上运行。两个基准 APK 和交互测试包中的 `liquid_lens.frag` 编译结果具有相同的 SHA-256。应用进程日志确认了实际后端。完整数据见[测试记录](../benchmarks/2026-12-29-navigation-effects.json)中的 `validation.androidGlassProbe`。

The [pixel test](../../scripts/verify_glass.dart) used the same Vulkan-enabled Android 15 emulator for both runs. The compiled `liquid_lens.frag` shader had the same SHA-256 digest in both benchmark APKs and the interactive builds. Application logs identified each backend. The [measurement record](../benchmarks/2026-12-29-navigation-effects.json) contains the full samples under `validation.androidGlassProbe`.

| 测量项 / Measurement | Release · OpenGL ES | Profile · Vulkan |
| --- | ---: | ---: |
| 胶囊下缘变化量反向的像素 / Capsule rim pixels with a sign reversal | 3,866 | 3,862 |
| 指示器下缘变化量反向的像素 / Indicator rim pixels with a sign reversal | 553 | 553 |
| 胶囊 Liquid Glass 边界差值 / Capsule Liquid Glass edge difference, σ 0 → 16 | 61 → 14 | 61 → 14 |
| 胶囊高斯模糊边界差值 / Capsule Gaussian edge difference, σ 0 → 16 | 63 → 15 | 63 → 15 |
| 指示器高斯模糊边界差值 / Indicator Gaussian edge difference, local σ 0 → 8 | 100 → 43 | 100 → 43 |
| 胶囊内固定点，初始、滚动 20 步、告警后恢复 / Fixed capsule point, initial, after 20 scroll steps, after recovery | −51 → 40 → −51 | −51 → 40 → −51 |

以 `C = R − B` 表示红、蓝通道之差。在同一位置计算开启折射前后 `C` 的变化量，再交换背景色块并重复测量。仅统计两次变化量符号相反且相差至少 4 的像素。边界差值为色块交界左右各 4 像素处两个 `C` 值的差的绝对值。单独测量 Liquid Glass 指示器时，调节外层模糊强度不会再次模糊指示器。关闭模糊时，两层的水平边界均从第 16、44、72 行移至第 15、44、73 行。

Let `C = R − B`. Measure the change in `C` at each point when refraction is enabled, then swap the two background colours and repeat. Count only changes with opposite signs that differ by at least four units. The edge difference is the absolute difference in `C` between two points four pixels to either side of the boundary. The isolated Liquid Glass indicator applies no second blur when the outer blur setting changes. With blur disabled, horizontal boundaries moved from rows 16, 44 and 72 to rows 15, 44 and 73 on both surfaces.

#### Reproduction / 复测方法

依照[构建说明](../../README.md)在测试工程副本中安装依赖，使用以下命令生成 `com.blueokanna.arcadiaplus.memorybench`。基准入口检查独立存储路径，在 Flutter 场景内部读取像素，不启动 VPN。测试使用 390 × 600 逻辑像素的窗口区域，设备可用尺寸应至少达到该值。运行时保持应用在前台。

Follow the [build instructions](../../README_EN.md) to install dependencies in a separate project copy, then build `com.blueokanna.arcadiaplus.memorybench`. The benchmark checks its isolated storage path, reads pixels from the Flutter scene and leaves the VPN stopped. Keep the app in the foreground with at least 390 × 600 logical pixels available.

```sh
flutter build apk --release --no-pub --split-per-abi --target-platform android-x64 --target scripts/verify_memory_budget.dart --dart-define=VERIFY_ANDROID_GLASS=true
```

在支持 Vulkan 的 x86_64 模拟器上，先安装并启动 `build/app/outputs/flutter-apk/app-x86_64-release.apk`。为复测指定后端，仅在测试副本的 `android/app/src/profile/AndroidManifest.xml` 的 `<manifest>` 下添加以下配置，再将命令中的 `--release` 改为 `--profile`，安装并启动 `app-x86_64-profile.apk`。两个 APK 使用同一隔离包名，需要相同的签名才能覆盖安装。

On a Vulkan-capable x86_64 emulator, install and launch `build/app/outputs/flutter-apk/app-x86_64-release.apk` first. To request Vulkan for the separate Profile run, add the following element under `<manifest>` in `android/app/src/profile/AndroidManifest.xml` in the test copy only. Replace `--release` with `--profile` in the command, then install and launch `app-x86_64-profile.apk`. The two APKs use the same isolated application ID and require matching signatures for an in-place update.

```xml
<application>
    <meta-data android:name="io.flutter.embedding.android.ImpellerBackend" android:value="vulkan" />
</application>
```

以下 PowerShell 命令适用于已启动的专用测试模拟器。将 `$device` 设为 `adb devices` 列出的模拟器编号，按构建模式设置 `$mode`。应用在测试结束后自动退出，再执行最后一条命令读取结果。

Use these PowerShell commands with a dedicated test emulator. Set `$device` to its identifier from `adb devices` and `$mode` to the build mode. Run the last command after the benchmark exits automatically.

```powershell
$device = 'emulator-5560'
$mode = 'release'
$package = 'com.blueokanna.arcadiaplus.memorybench'
adb -s $device install -r -t "build/app/outputs/flutter-apk/app-x86_64-$mode.apk"
if ($LASTEXITCODE) { throw 'Benchmark installation failed' }
adb -s $device shell pm grant $package android.permission.POST_NOTIFICATIONS
adb -s $device shell am start -W -n "$package/com.blueokanna.arcadiaplus.MainActivity"
adb -s $device logcat -d -v threadtime -s flutter:I | Select-String 'Using the Impeller rendering backend|ARCADIA_GLASS|ARCADIA_BENCHMARK failed'
```

按进程编号核对本轮启动日志中的 `Using the Impeller rendering backend` 和三条 JSON 记录。`ARCADIA_GLASS_FINISHES` 与 `ARCADIA_GLASS_INDICATOR` 分别记录胶囊与指示器的采样值，`ARCADIA_GLASS` 最后输出汇总结果。缺少任一记录或 JSON 不完整时，该轮数据无效。测试逐层开关折射滤镜并交换背景色块，关闭模糊后检查九条水平色块边界的位置。RSS 和内存告警为模拟输入，实际进程占用需单独测量。

Match the latest `Using the Impeller rendering backend` line with three JSON records from the same process ID. `ARCADIA_GLASS_FINISHES` and `ARCADIA_GLASS_INDICATOR` contain the capsule and indicator samples. `ARCADIA_GLASS` is the final summary. Discard runs with missing or truncated records. The test toggles each refractive filter independently, reverses the backdrop colours and checks nine horizontal boundaries with blur disabled. It simulates RSS and memory warnings. Measure process memory separately.
