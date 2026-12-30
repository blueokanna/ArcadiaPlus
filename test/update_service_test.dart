import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:arcadiaplus/src/providers/update_provider.dart';
import 'package:arcadiaplus/src/services/update_service.dart';
import 'package:arcadiaplus/src/utils/update_error_messages.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _tag = 'v1.0.8+3';
const _releaseDate = '2026-12-01T00:00:00Z';
const _androidChannel = MethodChannel('com.arcadiaplus/proxy');
const _windowsChannel = MethodChannel('com.arcadiaplus/update');
const _harmonyChannel = MethodChannel('com.arcadiaplus/ohos_proxy');
const _pathProvider = MethodChannel('plugins.flutter.io/path_provider');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    PackageInfo.setMockInitialValues(
      appName: 'ArcadiaPlus',
      packageName: 'test',
      version: '1.0.8',
      buildNumber: '2',
      buildSignature: '',
    );
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    for (final channel in [
      _androidChannel,
      _windowsChannel,
      _harmonyChannel,
      _pathProvider,
    ]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  for (final (abi, expected) in [
    (Abi.androidArm, UpdatePackage.apkArmv7),
    (Abi.androidArm64, UpdatePackage.apkArm64),
    (Abi.androidX64, UpdatePackage.apk),
  ]) {
    test(
      'Android selects the release for $abi and accepts legacy releases',
      () async {
        Future<UpdatePackage?> select(List<UpdatePackage> packages) async {
          final client = _releaseClient(
            packages.map((package) => _asset(package)).toList(),
          );
          addTearDown(client.close);
          final service = UpdateService(
            client: client,
            operatingSystem: 'android',
            abi: abi,
          );
          return (await service.checkForUpdate())!.asset?.package;
        }

        expect(
          await select([
            UpdatePackage.apk,
            UpdatePackage.apkArm64,
            UpdatePackage.apkArmv7,
          ]),
          expected,
        );
        expect(await select([UpdatePackage.apk]), UpdatePackage.apk);
        expect(
          await select([
            if (abi != Abi.androidArm64)
              UpdatePackage.apkArm64
            else
              UpdatePackage.apkArmv7,
          ]),
          isNull,
        );
      },
    );
  }

  for (final abi in [Abi.androidArm64, Abi.androidArm]) {
    test('a translated $abi process selects native x86_64 on update', () async {
      final split = _asset(
        abi == Abi.androidArm64
            ? UpdatePackage.apkArm64
            : UpdatePackage.apkArmv7,
      );
      final client = _releaseClient([split, _asset(UpdatePackage.apk)]);
      addTearDown(client.close);
      final service = UpdateService(
        client: client,
        operatingSystem: 'android',
        abi: abi,
        preferredAndroidAbi: 'x86_64',
      );
      expect(
        (await service.checkForUpdate())!.asset?.package,
        UpdatePackage.apk,
      );
      await expectLater(
        service.download(_update(split)),
        throwsA(
          isA<UpdateInstallException>().having(
            (e) => e.block,
            'reason',
            UpdateInstallBlock.unsupported,
          ),
        ),
      );
    });
  }

  test(
    'a mismatched ABI is rejected before download or installation',
    () async {
      final service = UpdateService(
        operatingSystem: 'android',
        abi: Abi.androidArm64,
      );
      final asset = _asset(UpdatePackage.apkArmv7);
      final blocked = throwsA(
        isA<UpdateInstallException>().having(
          (e) => e.block,
          'reason',
          UpdateInstallBlock.unsupported,
        ),
      );
      await expectLater(service.download(_update(asset)), blocked);
      await expectLater(
        service.install(File(asset.name), _update(asset)),
        blocked,
      );
    },
  );

  test(
    'a changed split digest cannot fall back to the universal APK',
    () async {
      SharedPreferences.setMockInitialValues({
        'update.acceptedRelease.apkArm64': '$_tag:${'0' * 64}',
      });
      final client = _releaseClient([
        _asset(UpdatePackage.apk),
        _asset(UpdatePackage.apkArm64),
      ]);
      addTearDown(client.close);
      final service = UpdateService(
        client: client,
        operatingSystem: 'android',
        abi: Abi.androidArm64,
      );
      await expectLater(service.checkForUpdate(), throwsFormatException);
    },
  );

  test(
    'Windows selects its registered setup or the portable archive',
    () async {
      var installed = true;
      messenger.setMockMethodCallHandler(_windowsChannel, (call) async {
        expect(call.method, 'isInstallerManaged');
        return installed;
      });
      final client = _releaseClient([
        _asset(UpdatePackage.windowsSetup),
        _asset(UpdatePackage.windowsZip),
      ]);
      addTearDown(client.close);
      final service = UpdateService(client: client);
      expect(
        (await service.checkForUpdate())!.asset?.package,
        UpdatePackage.windowsSetup,
      );
      installed = false;
      expect(
        (await service.checkForUpdate())!.asset?.package,
        UpdatePackage.windowsZip,
      );
    },
    skip: !Platform.isWindows,
  );

  test('macOS prefers a package only for the Applications install and keeps the DMG', () async {
    final client = _releaseClient([
      _asset(UpdatePackage.macosDmg),
      _asset(UpdatePackage.macosPkg),
    ]);
    addTearDown(client.close);
    final installed = (await UpdateService(
      client: client,
      operatingSystem: 'macos',
      executable: '/Applications/ArcadiaPlus.app/Contents/MacOS/ArcadiaPlus',
    ).checkForUpdate())!;
    expect(installed.asset?.package, UpdatePackage.macosPkg);
    expect(installed.fallback?.asset?.package, UpdatePackage.macosDmg);
    final portable = (await UpdateService(
      client: client,
      operatingSystem: 'macos',
      executable:
          '/Volumes/ArcadiaPlus/ArcadiaPlus.app/Contents/MacOS/ArcadiaPlus',
    ).checkForUpdate())!;
    expect(portable.asset?.package, UpdatePackage.macosDmg);
    expect(portable.fallback, isNull);
  });

  test(
    'Windows hands off the verified setup file and reports failed launches',
    () async {
      final root = await Directory('.dart_tool').create(recursive: true);
      final staging = await root.createTemp('update-test-');
      addTearDown(() => staging.delete(recursive: true));
      final asset = _asset(UpdatePackage.windowsSetup);
      final file = await File.fromUri(staging.uri.resolve(asset.name))
          .writeAsString('verified package');
      final service = UpdateService(operatingSystem: 'windows');
      var launched = false;
      messenger.setMockMethodCallHandler(_windowsChannel, (call) async {
        expect(call.method, 'launchInstaller');
        expect(call.arguments, file.absolute.path);
        return launched;
      });
      expect(
        await service.install(file, _update(asset)),
        UpdateInstallResult.manualInstallation,
      );
      launched = true;
      expect(
        await service.install(file, _update(asset)),
        UpdateInstallResult.installerOpened,
      );
    },
  );

  test(
    'a release without a macOS build remains visible as unavailable',
    () async {
      final client = _releaseClient([_asset(UpdatePackage.apk)]);
      addTearDown(client.close);
      final update = (await UpdateService(
        client: client,
        operatingSystem: 'macos',
      ).checkForUpdate())!;
      expect(update.asset, isNull);
      expect(update.canDownload, isFalse);
      expect(
        describeUpdateAvailability(null, update),
        contains('no update package'),
      );
    },
  );

  test(
    'Harmony uses the installed bundle code and describes unsigned HAPs',
    () async {
      messenger.setMockMethodCallHandler(_harmonyChannel, (call) async {
        expect(call.method, 'getUpdateVersion');
        return ['1.0.8', '100080002'];
      });
      final client = _releaseClient([_asset(UpdatePackage.harmonyUnsigned)]);
      addTearDown(client.close);
      final update = (await UpdateService(
        client: client,
        operatingSystem: 'ohos',
      ).checkForUpdate())!;
      expect(update.version, '1.0.8+3');
      expect(update.canDownload, isFalse);
      expect(
        describeUpdateAvailability(null, update),
        allOf(contains('unsigned'), contains('hdc')),
      );
    },
  );

  test(
    'manifest SHA256 must agree with the GitHub release asset digest',
    () async {
      final client = _releaseClient([
        _asset(UpdatePackage.apk),
      ], digest: 'sha256:${'0' * 64}');
      addTearDown(client.close);
      await expectLater(
        UpdateService(
          client: client,
          operatingSystem: 'android',
        ).checkForUpdate(),
        throwsFormatException,
      );
    },
  );

  test(
    'the download stages verified bytes and removes a failed partial file',
    () async {
      final root = await Directory('.dart_tool').create(recursive: true);
      final staging = await root.createTemp('update-test-');
      addTearDown(() => staging.delete(recursive: true));
      messenger.setMockMethodCallHandler(_pathProvider, (call) async {
        expect(call.method, 'getTemporaryDirectory');
        return staging.absolute.path;
      });
      final asset = _asset(UpdatePackage.apk);
      var contents = 'truncated package';
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              expect(options.uri, asset.url);
              final bytes = utf8.encode(contents);
              handler.resolve(
                Response<ResponseBody>(
                  requestOptions: options,
                  statusCode: 200,
                  data: ResponseBody.fromBytes(bytes, 200),
                  headers: Headers.fromMap({
                    'content-length': [bytes.length.toString()],
                  }),
                ),
              );
            },
          ),
        );
      addTearDown(dio.close);
      final service = UpdateService(dio: dio, operatingSystem: 'android');
      await expectLater(
        service.download(_update(asset)),
        throwsA(
          isA<UpdateInstallException>().having(
            (error) => error.block,
            'block',
            UpdateInstallBlock.invalidDownload,
          ),
        ),
      );
      expect(await staging.list().toList(), isEmpty);
      contents = 'verified package';
      final file = await service.download(_update(asset));
      expect(file.uri.pathSegments.last, asset.name);
      expect(await file.readAsString(), contents);
    },
  );

  test(
    'only a verified local APK reaches the existing Android installer',
    () async {
      final root = await Directory('.dart_tool').create(recursive: true);
      final staging = await root.createTemp('update-test-');
      addTearDown(() => staging.delete(recursive: true));
      final asset = _asset(UpdatePackage.apk);
      final update = _update(asset);
      final file = File.fromUri(staging.uri.resolve(asset.name));
      final service = UpdateService(operatingSystem: 'android');
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(_androidChannel, (call) async {
        calls.add(call);
        return {'requiresPermission': true};
      });

      await file.writeAsString('changed');
      await expectLater(
        service.install(file, update),
        throwsA(
          isA<UpdateInstallException>().having(
            (error) => error.block,
            'block',
            UpdateInstallBlock.invalidDownload,
          ),
        ),
      );
      expect(calls, isEmpty);

      await file.writeAsString('verified package');
      await expectLater(
        service.install(file, update),
        throwsA(
          isA<UpdateInstallException>().having(
            (error) => error.block,
            'block',
            UpdateInstallBlock.permissionRequired,
          ),
        ),
      );
      expect(calls.single.method, 'installApk');
      expect(calls.single.arguments, {'path': file.path});
      messenger.setMockMethodCallHandler(
        _androidChannel,
        (_) async => {'launched': true},
      );
      expect(
        await service.install(file, update),
        UpdateInstallResult.installerOpened,
      );
    },
  );

  test('a new release cannot reuse the preceding release download', () async {
    final root = await Directory('.dart_tool').create(recursive: true);
    final staging = await root.createTemp('update-test-');
    addTearDown(() => staging.delete(recursive: true));
    final service = _TrackingService(staging);
    final provider = UpdateProvider(service: service);
    addTearDown(provider.dispose);
    await Future<void>.delayed(Duration.zero);

    final pending = provider.downloadAndInstall();
    await provider.downloadAndInstall();
    await pending;
    expect(service.downloaded, [_tag]);
    expect(provider.installResult, UpdateInstallResult.manualInstallation);

    service.tag = 'v1.0.8+4';
    await provider.check();
    expect(provider.downloadedPath, isNull);
    await provider.downloadAndInstall();
    expect(service.downloaded, [_tag, service.tag]);
    expect(service.installed, [_tag, service.tag]);
  });
}

UpdateAsset _asset(UpdatePackage package, [String tag = _tag]) {
  final name = package.filename(tag);
  return UpdateAsset(
    name: name,
    url: Uri.parse('${UpdateService.releasesUrl}/download/$tag/$name'),
    sha256: sha256.convert(utf8.encode('verified package')).toString(),
    package: package,
  );
}

AvailableUpdate _update(UpdateAsset asset, [String tag = _tag]) =>
    AvailableUpdate(
      tag: tag,
      version: tag.substring(1),
      publishedAt: DateTime.parse(_releaseDate),
      releasePage: Uri.parse('${UpdateService.releasesUrl}/tag/$tag'),
      platform: asset.package.platform,
      asset: asset,
    );

MockClient _releaseClient(
  List<UpdateAsset> assets, {
  String? digest,
}) => MockClient((request) async {
  final data = request.url.host == 'api.github.com'
      ? {
          'tag_name': _tag,
          'published_at': _releaseDate,
          'assets': [
            {
              'name': 'update-manifest.json',
              'browser_download_url':
                  '${UpdateService.releasesUrl}/download/$_tag/update-manifest.json',
            },
            for (final asset in assets)
              {
                'name': asset.name,
                'browser_download_url': asset.url.toString(),
                'digest': digest ?? 'sha256:${asset.sha256}',
              },
          ],
        }
      : {
          'schema': 1,
          'tag': _tag,
          'version': '1.0.8',
          'build_number': 3,
          'published_at': _releaseDate,
          'assets': [
            for (final asset in assets)
              {
                'platform': asset.package.platform,
                'name': asset.name,
                'url': asset.url.toString(),
                'sha256': asset.sha256,
              },
          ],
        };
  return http.Response(jsonEncode(data), 200);
});

class _TrackingService extends UpdateService {
  _TrackingService(this.staging);
  final Directory staging;
  String tag = _tag;
  final downloaded = <String>[];
  final installed = <String>[];

  @override
  Future<AvailableUpdate?> checkForUpdate() async =>
      _update(_asset(UpdatePackage.windowsZip, tag), tag);

  @override
  Future<File> download(
    AvailableUpdate update, {
    void Function(double)? onProgress,
  }) async {
    downloaded.add(update.tag);
    return File.fromUri(staging.uri.resolve(update.asset!.name))
        .writeAsString('package for ${update.tag}');
  }

  @override
  Future<UpdateInstallResult> install(File file, AvailableUpdate update) async {
    expect(await file.readAsString(), 'package for ${update.tag}');
    installed.add(update.tag);
    return UpdateInstallResult.manualInstallation;
  }
}
