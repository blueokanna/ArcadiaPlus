import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:zxing_lib/common.dart' show HybridBinarizer;
import 'package:zxing_lib/qrcode.dart' show QRCodeReader;
import 'package:zxing_lib/zxing.dart';

import 'local_import_file.dart';
import 'openvpn_import.dart';
import 'profile_download.dart';
import 'proxy_provider_service.dart';
import 'subscription_content.dart';

final class ProfileQrPayload {
  const ProfileQrPayload._(
    this.text,
    this.subscription, [
    this.providerOrigins = const [],
  ]);

  final String text;
  final Uri? subscription;
  final List<String> providerOrigins;
  static const maxLength = 8192;

  static ProfileQrPayload? parse(String raw) {
    if (raw.length > maxLength) return null;
    final text = raw.trim();
    if (text.isEmpty) return null;
    try {
      if (ProfileDownload.isSubscription(text)) {
        final uri = ProfileDownload.subscriptionAddress(text);
        return ProfileQrPayload._(uri.toString(), uri);
      }
      // Preserve the original payload. The import screen must confirm any
      // proposed omissions after the user has accepted the scan.
      final origins = ProxyProviderService.remoteOrigins(raw);
      if (origins.isEmpty) {
        SubscriptionContent.prepareCandidate((raw, false, true));
      }
      return ProfileQrPayload._(raw, null, origins);
    } on OpenVpnLoginRequired {
      // Prompt only after the user accepts the scan on the import screen.
      return ProfileQrPayload._(text, null);
    } catch (_) {
      return null;
    }
  }
}

abstract final class ProfileQrPhoto {
  static const _maxPixels = 24 * 1000 * 1000;
  static const _scanEdge = 1600;
  static const _android = MethodChannel('com.arcadiaplus/appearance');

  /// Cancellation and a completed scan with no codes are distinct UI states.
  static Future<Set<String>?> pickAndroid() async {
    final codes = await _android.invokeListMethod<String>('pickProfileQr');
    if (codes == null) return null;
    return codes
        .where(
          (code) =>
              code.isNotEmpty && code.length <= ProfileQrPayload.maxLength,
        )
        .toSet();
  }

  static Future<String?> read(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > LocalImportFile.maxBytes) {
      throw const FormatException('Invalid photo size');
    }
    return readBuffer(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  /// Takes ownership of the encoded photo, including on decoding errors.
  static Future<String?> readBuffer(ui.ImmutableBuffer buffer) async {
    late final ({int width, int height, TransferableTypedData pixels}) raster;
    try {
      if (buffer.length == 0 || buffer.length > LocalImportFile.maxBytes) {
        throw const FormatException('Invalid photo size');
      }
      final descriptor = await ui.ImageDescriptor.encoded(buffer);
      try {
        final width = descriptor.width;
        final height = descriptor.height;
        if (width <= 0 ||
            height <= 0 ||
            width * height > _maxPixels ||
            math.max(width, height) > 8192) {
          throw const FormatException('Invalid photo dimensions');
        }
        final scale = math.min(1.0, _scanEdge / math.max(width, height));
        final codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (width * scale).round()),
          targetHeight: math.max(1, (height * scale).round()),
        );
        try {
          final frame = await codec.getNextFrame();
          final image = frame.image;
          try {
            final pixels = await image.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            );
            if (pixels == null) {
              throw const FormatException('Cannot read photo');
            }
            raster = (
              width: image.width,
              height: image.height,
              pixels: TransferableTypedData.fromList([pixels]),
            );
          } finally {
            image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        descriptor.dispose();
      }
    } finally {
      buffer.dispose();
    }
    return compute(decodePixels, raster);
  }

  static String? decodePixels(
    ({int width, int height, TransferableTypedData pixels}) frame,
  ) {
    final area = frame.width * frame.height;
    final pixels = frame.pixels.materialize().asUint8List();
    if (frame.width <= 0 ||
        frame.height <= 0 ||
        frame.width > _scanEdge ||
        frame.height > _scanEdge ||
        pixels.length != area * 4) {
      throw const FormatException('Invalid QR image buffer');
    }
    // The worker owns the raster. A gray sample overwrites only consumed RGBA.
    final luminance = Uint8List.sublistView(pixels, 0, area);
    for (var i = 0, j = 0; i < area; i++, j += 4) {
      final gray = (pixels[j] + 2 * pixels[j + 1] + pixels[j + 2]) >> 2;
      luminance[i] = math.min(255, gray + 255 - pixels[j + 3]);
    }
    final source = RGBLuminanceSource.orig(
      frame.width,
      frame.height,
      luminance,
    );
    final reader = QRCodeReader();
    final hints = DecodeHint(tryHarder: true);
    for (final input in [source, source.invert()]) {
      try {
        final result = reader.decode(
          BinaryBitmap(HybridBinarizer(input)),
          hints,
        );
        return result.text;
      } on ReaderException {
        continue;
      }
    }
    return null;
  }
}
