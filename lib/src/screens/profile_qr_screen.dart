import 'dart:async';
import 'dart:math' as math;

import 'package:arcadia_expressive/material.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb, setEquals;
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../services/local_import_file.dart';
import '../services/profile_qr.dart';
import '../theme/app_shapes.dart';
import '../utils/platform_utils.dart';
import '../utils/serial_task_queue.dart';
import '../widgets/expressive_shape.dart';

class ProfileQrScreen extends StatefulWidget {
  const ProfileQrScreen({super.key});

  @override
  State<ProfileQrScreen> createState() => _ProfileQrScreenState();
}

enum _Issue { unsupported, multiple, noCode, photoLimit, unreadable }

enum _CameraIssue { unavailable, permission }

class _ProfileQrScreenState extends State<ProfileQrScreen>
    with WidgetsBindingObserver {
  static const _harmony = MethodChannel('com.arcadiaplus/profile_qr');
  final _cameraTasks = SerialTaskQueue();
  late final MobileScannerController? _mobile;
  final _usesHarmony = PlatformUtils.isOHOS;
  ({int id, double width, double height})? _texture;
  bool _foreground = true;
  bool _pickingPhoto = false;
  bool _checkingCode = false;
  bool _finished = false;
  Set<String>? _lastCandidates;
  _CameraIssue? _cameraIssue;
  _Issue? _issue;

  bool get _zh => Localizations.localeOf(context).languageCode == 'zh';
  bool get _hasLiveCamera => _mobile != null || _usesHarmony;

  @override
  void initState() {
    super.initState();
    _mobile =
        kIsWeb ||
            PlatformUtils.isAndroid ||
            PlatformUtils.isIOS ||
            PlatformUtils.isMacOS
        ? MobileScannerController(
            autoStart: false,
            cameraResolution: const Size(640, 480),
            facing: PlatformUtils.isMacOS
                ? CameraFacing.front
                : CameraFacing.back,
            detectionSpeed: DetectionSpeed.noDuplicates,
            formats: const [BarcodeFormat.qrCode],
          )
        : null;
    _foreground =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    if (_usesHarmony) _harmony.setMethodCallHandler(_onHarmonyEvent);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => unawaited(_syncCamera()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    unawaited(_syncCamera());
  }

  Future<void> _syncCamera() => _cameraTasks.run(() async {
    if (!_hasLiveCamera) return;
    final active = mounted && !_finished && _foreground && !_pickingPhoto;
    final mobile = _mobile;
    try {
      if (!active || _cameraIssue != null) {
        _lastCandidates = null;
        await mobile?.stop();
        if (_texture != null) {
          _texture = null;
          await _harmony.invokeMethod<void>('stop');
        }
        return;
      }
      if (mobile != null) {
        await mobile.start();
        if (mobile.value.error case final error?) {
          _cameraIssue =
              error.errorCode == MobileScannerErrorCode.permissionDenied
              ? _CameraIssue.permission
              : _CameraIssue.unavailable;
        }
      } else if (_texture == null) {
        final info = await _harmony.invokeMapMethod<String, Object?>('start');
        if (info
            case {
              'textureId': final int id,
              'width': final num width,
              'height': final num height,
            }
            when width > 0 && height > 0) {
          _texture = (
            id: id,
            width: width.toDouble(),
            height: height.toDouble(),
          );
        } else {
          _cameraIssue = _CameraIssue.unavailable;
        }
      }
    } on PlatformException catch (error) {
      if (error.code != 'cancelled') {
        _cameraIssue = error.code == 'permission_denied'
            ? _CameraIssue.permission
            : _CameraIssue.unavailable;
      }
    } catch (_) {
      _cameraIssue = _CameraIssue.unavailable;
    } finally {
      if (mounted && !_finished) setState(() {});
    }
  });

  Future<void> _onHarmonyEvent(MethodCall event) async {
    if (!mounted || _finished) return;
    if (event.method == 'codes' && event.arguments is List) {
      await _readCodes((event.arguments as List).whereType<String>());
    } else if (event.method == 'error') {
      setState(() => _cameraIssue = _CameraIssue.unavailable);
      await _syncCamera();
    }
  }

  @override
  void dispose() {
    _finished = true;
    WidgetsBinding.instance.removeObserver(this);
    if (_usesHarmony) _harmony.setMethodCallHandler(null);
    unawaited(_syncCamera().whenComplete(() => _mobile?.dispose()));
    super.dispose();
  }

  Future<void> _readCodes(Iterable<String> codes) async {
    if (!mounted ||
        _finished ||
        _checkingCode ||
        _pickingPhoto ||
        !_foreground ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final candidates = codes
        .where((value) => value.length <= ProfileQrPayload.maxLength)
        .take(8)
        .toSet();
    if (candidates.isEmpty || setEquals(candidates, _lastCandidates)) return;
    _lastCandidates = candidates;
    _checkingCode = true;
    try {
      final valid = await compute(_validPayloads, candidates);
      if (!mounted ||
          _finished ||
          _pickingPhoto ||
          !_foreground ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      if (valid.length == 1) {
        await _complete(valid.single);
      } else {
        setState(
          () => _issue = valid.isEmpty ? _Issue.unsupported : _Issue.multiple,
        );
      }
    } finally {
      _checkingCode = false;
    }
  }

  static List<ProfileQrPayload> _validPayloads(Set<String> values) => [
    for (final value in values) ?ProfileQrPayload.parse(value),
  ];

  Future<void> _pickPhoto() async {
    if (_pickingPhoto || _finished) return;
    setState(() {
      _pickingPhoto = true;
      _issue = null;
    });
    try {
      await _syncCamera();
      if (!mounted || _finished) return;
      final Set<String> codes;
      if (PlatformUtils.isAndroid) {
        final result = await ProfileQrPhoto.pickAndroid();
        if (result == null) return;
        codes = result;
      } else {
        final photo = await LocalImportFile.pickPhoto();
        if (photo == null) return;
        if (!mounted || _finished) {
          photo.dispose();
          return;
        }
        codes = {?await ProfileQrPhoto.readBuffer(photo)};
      }
      if (!mounted || _finished) return;
      if (codes.isEmpty || codes.length > 8) {
        setState(
          () => _issue = codes.isEmpty ? _Issue.noCode : _Issue.multiple,
        );
        return;
      }
      final valid = await compute(_validPayloads, codes);
      if (!mounted || _finished) return;
      if (valid.length == 1) {
        await _complete(valid.single);
      } else {
        setState(
          () => _issue = valid.isEmpty ? _Issue.unsupported : _Issue.multiple,
        );
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _issue = error.code == 'limit'
              ? _Issue.photoLimit
              : _Issue.unreadable,
        );
      }
    } catch (_) {
      if (mounted) setState(() => _issue = _Issue.unreadable);
    } finally {
      if (mounted && !_finished) {
        setState(() => _pickingPhoto = false);
        await _syncCamera();
      }
    }
  }

  Future<void> _complete(ProfileQrPayload payload) async {
    if (!mounted || _finished || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    _finished = true;
    await _syncCamera();
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, payload);
    }
  }

  String _message(_Issue issue) => switch (issue) {
    _Issue.unsupported => _zh ? '该二维码不含受支持的订阅地址、节点或配置。' : 'This QR code does not contain a supported subscription, node or profile.',
    _Issue.multiple =>
      _zh
          ? '检测到多个配置，请一次扫描一个。'
          : 'Multiple profiles detected. Scan one QR code at a time.',
    _Issue.noCode =>
      _zh
          ? '照片中未识别到二维码。请选用清晰、完整的图片。'
          : 'No QR code found. Choose a clear image of the entire code.',
    _Issue.photoLimit =>
      _zh ? '请选择不超过 16 MiB 的照片。' : 'Choose a photo up to 16 MiB.',
    _Issue.unreadable =>
      _zh
          ? '无法读取照片。请选择受支持的图片格式和尺寸。'
          : 'Could not read the photo. Check its format and dimensions.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final mobile = _mobile;
    final guidance = switch (_issue) {
      final issue? => _message(issue),
      null when _hasLiveCamera && _cameraIssue == null =>
        _zh
            ? '将订阅或配置二维码对准取景框。'
            : 'Align a subscription or profile QR code in the frame.',
      null =>
        _zh
            ? '选择含二维码的照片或截图。'
            : 'Choose a photo or screenshot containing a QR code.',
    };
    return Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(title: Text(_zh ? '扫描配置二维码' : 'Scan profile QR code')),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: (constraints.maxHeight * .62).clamp(220.0, 470.0),
                      child: ClipRRect(
                        borderRadius: AppShapes.extraLarge,
                        child: LayoutBuilder(
                          builder: (context, limits) {
                            final size = limits.biggest;
                            final window = Rect.fromCenter(
                              center: size.center(Offset.zero),
                              width: math.min(size.shortestSide * .72, 318),
                              height: math.min(size.shortestSide * .72, 318),
                            );
                            return Stack(
                              fit: StackFit.expand,
                              children: [
                                ColoredBox(
                                  color: colors.surfaceContainerHighest,
                                ),
                                if (mobile != null)
                                  MobileScanner(
                                    controller: mobile,
                                    useAppLifecycleState: false,
                                    tapToFocus:
                                        PlatformUtils.isAndroid ||
                                        PlatformUtils.isIOS,
                                    scanWindow: window,
                                    scanWindowUpdateThreshold: 2,
                                    onDetect: (capture) => unawaited(
                                      _readCodes(
                                        capture.barcodes
                                            .where(
                                              (value) =>
                                                  value.format ==
                                                  BarcodeFormat.qrCode,
                                            )
                                            .map((value) => value.rawValue)
                                            .nonNulls,
                                      ),
                                    ),
                                    onDetectError: (_, _) {},
                                    errorBuilder: (_, _) =>
                                        const SizedBox.shrink(),
                                    placeholderBuilder: (_) =>
                                        const SizedBox.shrink(),
                                  ),
                                if (_texture case final texture?)
                                  FittedBox(
                                    fit: BoxFit.cover,
                                    child: SizedBox(
                                      width: texture.width,
                                      height: texture.height,
                                      child: Texture(textureId: texture.id),
                                    ),
                                  ),
                                if (_hasLiveCamera &&
                                    _cameraIssue == null &&
                                    !_pickingPhoto)
                                  IgnorePointer(
                                    child: CustomPaint(
                                      painter: _QrFrame(window, colors),
                                    ),
                                  ),
                                if (!_hasLiveCamera ||
                                    _cameraIssue != null ||
                                    _pickingPhoto)
                                  _scannerState(theme),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Material(
                      color: colors.surfaceContainerHigh,
                      shape: AppShapes.card,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                guidance,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: _issue == null
                                      ? colors.onSurfaceVariant
                                      : colors.error,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                FilledButton.icon(
                                  onPressed: _pickingPhoto || _finished
                                      ? null
                                      : _pickPhoto,
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(100, 52),
                                  ),
                                  icon: const Icon(
                                    Icons.photo_library_outlined,
                                  ),
                                  label: Text(_zh ? '选择照片' : 'Choose photo'),
                                ),
                                if (mobile != null)
                                  ValueListenableBuilder<MobileScannerState>(
                                    valueListenable: mobile,
                                    builder: (context, state, _) {
                                      if (!state.isRunning ||
                                          state.torchState ==
                                              TorchState.unavailable) {
                                        return const SizedBox.shrink();
                                      }
                                      final on =
                                          state.torchState == TorchState.on;
                                      return IconButton.filledTonal(
                                        tooltip: _zh
                                            ? (on ? '关闭补光灯' : '打开补光灯')
                                            : (on
                                                  ? 'Turn off flashlight'
                                                  : 'Turn on flashlight'),
                                        onPressed: _pickingPhoto
                                            ? null
                                            : () => _toggleTorch(mobile),
                                        icon: Icon(
                                          on ? Icons.flash_off : Icons.flash_on,
                                        ),
                                      );
                                    },
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _toggleTorch(MobileScannerController mobile) async {
    try {
      await mobile.toggleTorch();
    } on MobileScannerException {
      // The preview can stop while the request is in flight.
    } on PlatformException {
      // Camera ownership can change independently of the button state.
    }
  }

  Widget _scannerState(ThemeData theme) {
    final colors = theme.colorScheme;
    final label = switch (_cameraIssue) {
      _CameraIssue.permission =>
        _zh ? '请在系统设置中允许相机访问。' : 'Allow camera access in system settings.',
      _CameraIssue.unavailable => _zh ? '相机不可用。' : 'Camera unavailable.',
      null => _zh ? '从照片识别二维码' : 'Scan a QR code from a photo',
    };
    return ColoredBox(
      color: colors.surfaceContainer,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_pickingPhoto)
                CircularProgressIndicator(
                  semanticsLabel: _zh ? '正在识别照片' : 'Reading photo',
                )
              else ...[
                AnimatedExpressiveShape(
                  progress: 1,
                  child: ColoredBox(
                    color: colors.tertiaryContainer,
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Icon(
                        Icons.qr_code_scanner_rounded,
                        size: 36,
                        color: colors.onTertiaryContainer,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                if (_cameraIssue != null)
                  TextButton(
                    onPressed: () {
                      setState(() => _cameraIssue = null);
                      unawaited(_syncCamera());
                    },
                    child: Text(_zh ? '重试相机' : 'Retry camera'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _QrFrame extends CustomPainter {
  const _QrFrame(this.window, this.colors);
  final Rect window;
  final ColorScheme colors;

  @override
  void paint(Canvas canvas, Size size) {
    final target = RRect.fromRectAndRadius(window, const Radius.circular(23));
    final mask = Path()..fillType = PathFillType.evenOdd;
    mask
      ..addRect(Offset.zero & size)
      ..addRRect(target);
    canvas.drawPath(mask, Paint()..color = colors.scrim.withValues(alpha: .57));

    final w = window.width;
    final h = window.height;
    final corner = Path()
      ..moveTo(0, 42)
      ..lineTo(0, 23)
      ..quadraticBezierTo(0, 0, 23, 0)
      ..lineTo(42, 0);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final (dx, dy, sx, sy) in [
      (0.0, 0.0, 1.0, 1.0),
      (w, 0.0, -1.0, 1.0),
      (0.0, h, 1.0, -1.0),
      (w, h, -1.0, -1.0),
    ]) {
      canvas.save();
      canvas.translate(window.left + dx, window.top + dy);
      canvas.scale(sx, sy);
      canvas.drawPath(
        corner,
        stroke
          ..color = colors.scrim.withValues(alpha: .78)
          ..strokeWidth = 8,
      );
      canvas.drawPath(
        corner,
        stroke
          ..color = colors.primaryFixed
          ..strokeWidth = 4,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_QrFrame oldDelegate) =>
      window != oldDelegate.window || colors != oldDelegate.colors;
}
