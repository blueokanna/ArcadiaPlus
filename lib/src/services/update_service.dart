import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:arcadiaplus/src/utils/device_info_utils.dart';
import 'package:arcadiaplus/src/utils/release_version.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'maintenance_http.dart';

enum UpdatePackage {
  apk('android', 'android-release.apk'),
  apkArmv7('android', 'android-armeabi-v7a-release.apk'),
  apkArm64('android', 'android-arm64-v8a-release.apk'),
  windowsSetup('windows', 'windows-x64-setup.exe'),
  windowsZip('windows', 'windows-x64-portable.zip'),
  macosPkg('macos', 'macos-universal.pkg'),
  macosDmg('macos', 'macos-universal.dmg'),
  linuxDeb('linux', 'linux-x64.deb'),
  linuxArchive('linux', 'linux-x64.tar.gz'),
  harmonySigned('ohos', 'ohos-arm64-signed.hap'),
  harmonyUnsigned('ohos', 'ohos-arm64-unsigned.hap');

  const UpdatePackage(this.platform, this.suffix);

  final String platform;
  final String suffix;

  bool get isHarmony => platform == 'ohos';
  bool get isApk => platform == 'android';
  String filename(String tag) => 'ArcadiaPlus-$tag-$suffix';
}

enum UpdateInstallResult {
  installerOpened,
  packageInstalled,
  diskImageOpened,
  manualInstallation,
}

class UpdateAsset {
  const UpdateAsset({
    required this.name,
    required this.url,
    required this.sha256,
    required this.package,
    this.verifiedHarmonySignature = false,
  });

  final String name;
  final Uri url;
  final String sha256;
  final UpdatePackage package;
  final bool verifiedHarmonySignature;
}

class AvailableUpdate {
  const AvailableUpdate({
    required this.tag,
    required this.version,
    required this.publishedAt,
    required this.releasePage,
    required this.asset,
    required this.platform,
    this.fallbackAsset,
  });

  final String tag;
  final String version;
  final DateTime publishedAt;
  final Uri releasePage;
  final UpdateAsset? asset;
  final String platform;
  final UpdateAsset? fallbackAsset;

  bool get canDownload => asset != null && !asset!.package.isHarmony;

  AvailableUpdate? get fallback {
    final fallback = fallbackAsset;
    if (fallback == null) return null;
    return AvailableUpdate(
      tag: tag,
      version: version,
      publishedAt: publishedAt,
      releasePage: releasePage,
      asset: fallback,
      platform: platform,
    );
  }
}

/// Why a downloaded update could not be handed to the local installer.
enum UpdateInstallBlock {
  /// The APK's version code is not greater than the installed one. A release
  /// that carries a newer version name but the same code would install as a
  /// downgrade, which Android refuses.
  versionNotNewer,

  /// The APK is signed with a different key than the installed app. No
  /// installer can bridge that; the installed app has to go first, or the
  /// release has to be installed by hand from its GitHub page.
  signatureMismatch,

  /// The package manager could not read the downloaded file.
  apkUnreadable,

  /// Android requires the user to allow installing from this source before
  /// the installer can open; the settings screen for that was opened.
  permissionRequired,

  /// The installer activity did not start.
  notLaunched,

  invalidDownload,
  unsupported,
}

class UpdateInstallException implements Exception {
  const UpdateInstallException(
    this.block, {
    this.apkVersionCode,
    this.installedVersionCode,
    this.apkVersionName,
  });

  final UpdateInstallBlock block;

  /// Version codes from the native preflight, when the failing case was
  /// [UpdateInstallBlock.versionNotNewer].
  final int? apkVersionCode;
  final int? installedVersionCode;
  final String? apkVersionName;

  @override
  String toString() => 'UpdateInstallException(${block.name})';
}

class UpdateService {
  UpdateService({
    http.Client? client,
    Dio? dio,
    String? operatingSystem,
    String? executable,
    Abi? abi,
    String? preferredAndroidAbi,
  }) : _client = client ?? MaintenanceHttp.client(),
       _abi = abi ?? Abi.current(),
       _preferredAndroidAbi =
           preferredAndroidAbi ?? DeviceInfoUtils.preferredAndroidAbi,
       _dio = dio ?? MaintenanceHttp.dio(),
       _executable = executable ?? Platform.resolvedExecutable,
       _platform = switch (operatingSystem ?? Platform.operatingSystem) {
         'harmonyos' => 'ohos',
         final platform => platform,
       };

  static const String repositorySlug = 'blueokanna/ArcadiaPlus';
  static const String repositoryUrl = 'https://github.com/$repositorySlug';
  static const String releasesUrl = '$repositoryUrl/releases';
  static const String issuesUrl = '$repositoryUrl/issues';

  static const _latestReleaseApi =
      'https://api.github.com/repos/$repositorySlug/releases/latest';
  static const MethodChannel _installer = MethodChannel(
    'com.arcadiaplus/proxy',
  );

  static const _windowsUpdater = MethodChannel('com.arcadiaplus/update');
  static const _harmonyProxy = MethodChannel('com.arcadiaplus/ohos_proxy');

  final String _platform;
  final Abi _abi;
  final String? _preferredAndroidAbi;
  final String _executable;
  final http.Client _client;
  final Dio _dio;

  Future<AvailableUpdate?> checkForUpdate() async {
    final currentVersion = await _installedVersion();
    final releaseResponse = await _client
        .get(
          Uri.parse(_latestReleaseApi),
          headers: const {
            'Accept': 'application/vnd.github+json',
            'X-GitHub-Api-Version': '2022-11-28',
            'User-Agent': 'ArcadiaPlus-Updater',
          },
        )
        .timeout(const Duration(seconds: 15));

    if (releaseResponse.statusCode != 200) {
      throw HttpException(
        'GitHub release request failed (${releaseResponse.statusCode})',
      );
    }

    final release = jsonDecode(releaseResponse.body) as Map<String, dynamic>;
    if (release['draft'] == true || release['prerelease'] == true) return null;

    final tag = release['tag_name'] as String?;
    if (tag == null || !RegExp(r'^v\d+\.\d+\.\d+(?:\+\d+)?$').hasMatch(tag)) {
      return null;
    }
    final version = ReleaseVersion.parse(tag.substring(1));
    if (version.compareTo(currentVersion) <= 0) return null;

    final releaseDate = DateTime.parse(release['published_at'] as String)
        .toUtc();
    final releaseAssets = (release['assets'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final manifestReleaseAsset = releaseAssets
        .cast<Map<String, dynamic>?>()
        .firstWhere(
          (asset) => asset?['name'] == 'update-manifest.json',
          orElse: () => null,
        );
    if (manifestReleaseAsset == null) {
      throw const FormatException('Release has no update-manifest.json');
    }

    final manifestUri = Uri.parse(
      manifestReleaseAsset['browser_download_url'] as String,
    );
    if (!_isReleaseAsset(manifestUri, tag, 'update-manifest.json')) {
      throw const FormatException(
        'Update manifest is not part of this release',
      );
    }
    final manifestResponse = await _client
        .get(manifestUri, headers: const {'User-Agent': 'ArcadiaPlus-Updater'})
        .timeout(const Duration(seconds: 15));
    if (manifestResponse.statusCode != 200) {
      throw HttpException(
        'Update manifest request failed (${manifestResponse.statusCode})',
      );
    }

    final manifest = jsonDecode(manifestResponse.body) as Map<String, dynamic>;
    if (manifest['schema'] != 1 || manifest['tag'] != tag) {
      throw const FormatException('Update manifest tag or schema mismatch');
    }
    if (manifest['version'] != version.base ||
        (manifest['build_number'] ?? 0) != version.build) {
      throw const FormatException('Update manifest version mismatch');
    }

    final manifestDate = DateTime.parse(manifest['published_at'] as String)
        .toUtc();
    if (manifestDate.difference(releaseDate).abs() >
        const Duration(minutes: 10)) {
      throw const FormatException('Update publication date mismatch');
    }

    final assets = (manifest['assets'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    UpdateAsset? asset;
    UpdateAsset? fallbackAsset;
    for (final package in await _supportedPackages()) {
      final name = package.filename(tag);
      final metadata = assets.where(
        (entry) =>
            entry['platform'] == package.platform && entry['name'] == name,
      );
      if (metadata.isEmpty) continue;
      final entry = metadata.single;
      final url = Uri.parse(entry['url'] as String);
      final checksum = (entry['sha256'] as String).toLowerCase();
      if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(checksum)) {
        throw const FormatException('Invalid update SHA256');
      }
      final matchingReleaseAssets = releaseAssets.where(
        (candidate) =>
            candidate['name'] == name &&
            candidate['browser_download_url'] is String &&
            _sameAsset(
              Uri.parse(candidate['browser_download_url'] as String),
              url,
            ),
      );
      if (matchingReleaseAssets.length != 1 ||
          !_isReleaseAsset(url, tag, name)) {
        throw const FormatException('Update asset is not part of this release');
      }
      final digest = matchingReleaseAssets.single['digest'];
      if (digest != null && digest != 'sha256:$checksum') {
        throw const FormatException(
          'Update asset SHA256 disagrees with GitHub',
        );
      }
      final candidate = UpdateAsset(
        name: name,
        url: url,
        sha256: checksum,
        package: package,
        verifiedHarmonySignature:
            package.isHarmony && entry['signing'] == 'verified',
      );
      if (asset != null) {
        fallbackAsset = candidate;
        break;
      }
      asset = candidate;
      if (package != UpdatePackage.macosPkg) break;
    }

    if (asset != null && !asset.package.isHarmony) {
      await _rejectRollback(tag, manifestDate, [asset, ?fallbackAsset]);
    }
    return AvailableUpdate(
      tag: tag,
      version: version.toString(),
      publishedAt: manifestDate,
      releasePage: Uri.parse('$releasesUrl/tag/$tag'),
      asset: asset,
      platform: _platform,
      fallbackAsset: fallbackAsset,
    );
  }

  Future<ReleaseVersion> _installedVersion() async {
    if (_platform == 'ohos') {
      final version = await _harmonyProxy.invokeListMethod<String>(
        'getUpdateVersion',
      );
      if (version == null || version.length != 2) {
        throw const FormatException('Missing installed HarmonyOS version');
      }
      return ReleaseVersion.installed(version[0], version[1], android: true);
    }
    final package = await PackageInfo.fromPlatform();
    return ReleaseVersion.installed(
      package.version,
      package.buildNumber,
      android: _platform == 'android',
    );
  }

  // The OHOS Flutter host runner can return a non-canonical Abi object.
  // Compare its full OS and architecture name, keeping the x64 restriction.
  bool _isAbi(Abi expected) => _abi.toString() == expected.toString();

  UpdatePackage? get _androidSplit {
    // An ARM-only APK can run under translation on x86_64. The universal
    // update includes a native x86_64 library and avoids another translated run.
    if (_preferredAndroidAbi == 'x86_64') return null;
    // On ARM, preserve the process ABI, including 32-bit Android on ARM64.
    if (_isAbi(Abi.androidArm64)) return UpdatePackage.apkArm64;
    if (_isAbi(Abi.androidArm)) return UpdatePackage.apkArmv7;
    return null;
  }

  bool _compatible(UpdateAsset asset, String tag) =>
      asset.package.platform == _platform &&
      asset.name == asset.package.filename(tag) &&
      (!asset.package.isApk ||
          asset.package == UpdatePackage.apk ||
          asset.package == _androidSplit);

  Future<List<UpdatePackage>> _supportedPackages() async {
    switch (_platform) {
      case 'android':
        return [?_androidSplit, UpdatePackage.apk];
      case 'windows' when _isAbi(Abi.windowsX64):
        final installed = await _windowsUpdater.invokeMethod<bool>(
          'isInstallerManaged',
        );
        return installed == true
            ? [UpdatePackage.windowsSetup]
            : [UpdatePackage.windowsZip];
      case 'macos':
        return [
          if (_executable.startsWith(
            '/Applications/ArcadiaPlus.app/Contents/MacOS/',
          ))
            UpdatePackage.macosPkg,
          UpdatePackage.macosDmg,
        ];
      case 'linux' when _isAbi(Abi.linuxX64):
        return await _isDebianInstallation()
            ? [UpdatePackage.linuxDeb]
            : [UpdatePackage.linuxArchive];
      case 'ohos':
        return [UpdatePackage.harmonySigned, UpdatePackage.harmonyUnsigned];
      default:
        return [];
    }
  }

  Future<bool> _isDebianInstallation() async {
    if (!await File('/usr/bin/dpkg-query').exists()) return false;
    final executable = await File(_executable).resolveSymbolicLinks();
    final result = await Process.run('/usr/bin/dpkg-query', [
      '-S',
      '--',
      executable,
    ]);
    return result.exitCode == 0 &&
        (result.stdout as String).startsWith('arcadiaplus: $executable');
  }

  Future<File> download(
    AvailableUpdate update, {
    void Function(double progress)? onProgress,
  }) async {
    final asset = update.asset;
    if (asset == null ||
        !update.canDownload ||
        !_compatible(asset, update.tag)) {
      throw const UpdateInstallException(UpdateInstallBlock.unsupported);
    }
    final cache = _platform == 'android'
        ? await getTemporaryDirectory()
        : await getApplicationSupportDirectory();
    await cache.create(recursive: true);
    final staging = await cache.createTemp('arcadiaplus-update-');
    final destination = File.fromUri(staging.uri.resolve(asset.name)).path;
    final partial = File('$destination.part');
    try {
      await _dio.download(
        asset.url.toString(),
        partial.path,
        options: Options(
          followRedirects: true,
          receiveTimeout: const Duration(minutes: 5),
          headers: const {'User-Agent': 'ArcadiaPlus-Updater'},
        ),
        onReceiveProgress: (received, total) {
          if (total > 0) onProgress?.call(received / total);
        },
      );
      await _validateDownload(partial, asset);
      return await partial.rename(destination);
    } catch (_) {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // Preserve the download error when cleanup also fails.
      }
      rethrow;
    }
  }

  static Future<void> _validateDownload(File file, UpdateAsset asset) async {
    try {
      if (await FileSystemEntity.type(file.path, followLinks: false) ==
              FileSystemEntityType.file &&
          (await sha256.bind(file.openRead()).first).toString() ==
              asset.sha256) {
        return;
      }
    } on FileSystemException {
      // A missing or unreadable cached file needs to be downloaded again.
    }
    throw const UpdateInstallException(UpdateInstallBlock.invalidDownload);
  }

  static bool _isReleaseAsset(Uri uri, String tag, String name) =>
      uri.scheme == 'https' &&
      uri.host == 'github.com' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      !uri.hasQuery &&
      !uri.hasFragment &&
      uri.pathSegments.length == 6 &&
      uri.pathSegments.take(5).join('/') ==
          '$repositorySlug/releases/download/$tag' &&
      uri.pathSegments.last == name;

  static bool _sameAsset(Uri left, Uri right) =>
      left.scheme == right.scheme &&
      left.host == right.host &&
      left.port == right.port &&
      left.userInfo == right.userInfo &&
      left.pathSegments.join('\u0000') == right.pathSegments.join('\u0000') &&
      left.query == right.query &&
      left.fragment == right.fragment;

  Future<UpdateInstallResult> install(File file, AvailableUpdate update) async {
    final asset = update.asset;
    if (asset == null ||
        !_compatible(asset, update.tag) ||
        !update.canDownload ||
        file.uri.pathSegments.last != asset.name) {
      throw const UpdateInstallException(UpdateInstallBlock.unsupported);
    }
    await _validateDownload(file, asset);
    switch (asset.package) {
      case UpdatePackage.apk:
      case UpdatePackage.apkArm64:
      case UpdatePackage.apkArmv7:
        await _installApk(file);
        return UpdateInstallResult.installerOpened;
      case UpdatePackage.windowsSetup:
        try {
          if (await _windowsUpdater.invokeMethod<bool>(
                'launchInstaller',
                file.absolute.path,
              ) ==
              true) {
            return UpdateInstallResult.installerOpened;
          }
        } on PlatformException {
          return UpdateInstallResult.manualInstallation;
        }
        return UpdateInstallResult.manualInstallation;
      case UpdatePackage.macosPkg:
        if (await _runInstaller('/usr/bin/open', [
          '-a',
          '/System/Library/CoreServices/Installer.app',
          file.absolute.path,
        ])) {
          return UpdateInstallResult.installerOpened;
        }
        return UpdateInstallResult.manualInstallation;
      case UpdatePackage.macosDmg:
        if (await _runInstaller('/usr/bin/open', [
          '-a',
          '/System/Library/CoreServices/DiskImageMounter.app',
          file.absolute.path,
        ])) {
          return UpdateInstallResult.diskImageOpened;
        }
        return UpdateInstallResult.manualInstallation;
      case UpdatePackage.linuxDeb:
        if (await _runInstaller('/usr/bin/pkcon', [
          '-y',
          'install-local',
          file.absolute.path,
        ])) {
          return UpdateInstallResult.packageInstalled;
        }
        return UpdateInstallResult.manualInstallation;
      case UpdatePackage.windowsZip:
      case UpdatePackage.linuxArchive:
        return UpdateInstallResult.manualInstallation;
      case UpdatePackage.harmonySigned:
      case UpdatePackage.harmonyUnsigned:
        throw const UpdateInstallException(UpdateInstallBlock.unsupported);
    }
  }

  Future<bool> _runInstaller(String executable, List<String> arguments) async {
    try {
      final result = await Process.run(executable, arguments);
      return result.exitCode == 0;
    } on ProcessException {
      return false;
    }
  }

  Future<void> _installApk(File file) async {
    final result = await _installer.invokeMethod<dynamic>('installApk', {
      'path': file.path,
    });
    if (result is Map) {
      if (result['requiresPermission'] == true) {
        throw const UpdateInstallException(
          UpdateInstallBlock.permissionRequired,
        );
      }
      final error = result['error'];
      if (error is String) {
        throw switch (error) {
          'version_not_newer' => UpdateInstallException(
            UpdateInstallBlock.versionNotNewer,
            apkVersionCode: _asInt(result['apkVersionCode']),
            installedVersionCode: _asInt(result['installedVersionCode']),
            apkVersionName: result['apkVersionName'] as String?,
          ),
          'signature_mismatch' => const UpdateInstallException(
            UpdateInstallBlock.signatureMismatch,
          ),
          'apk_unreadable' => const UpdateInstallException(
            UpdateInstallBlock.apkUnreadable,
          ),
          // A code this build does not know yet is still a refusal; the
          // generic case is better than claiming the install started.
          _ => const UpdateInstallException(UpdateInstallBlock.notLaunched),
        };
      }
      if (result['launched'] == true) return;
    }
    if (result == true) return;
    throw const UpdateInstallException(UpdateInstallBlock.notLaunched);
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  Future<void> _rejectRollback(
    String tag,
    DateTime publishedAt,
    List<UpdateAsset> assets,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final acceptedDate = DateTime.tryParse(
      prefs.getString('update.acceptedPublishedAt') ?? '',
    );
    final acceptedTag = prefs.getString('update.acceptedTag');
    if (acceptedDate != null &&
        publishedAt.isBefore(acceptedDate) &&
        acceptedTag != tag) {
      throw const FormatException('Older release metadata was rejected');
    }

    final legacyChecksum = prefs.getString('update.acceptedSha256');
    final acceptedAssets = <String, String>{};
    for (final asset in assets) {
      final key = 'update.acceptedRelease.${asset.package.name}';
      final acceptance = '$tag:${asset.sha256}';
      final accepted = prefs.getString(key);
      final previouslyOffered = switch (asset.package) {
        UpdatePackage.apk ||
        UpdatePackage.windowsSetup ||
        UpdatePackage.macosDmg ||
        UpdatePackage.linuxDeb => true,
        _ => false,
      };
      if ((accepted?.startsWith('$tag:') == true && accepted != acceptance) ||
          (acceptedTag == tag &&
              accepted == null &&
              previouslyOffered &&
              legacyChecksum != null &&
              legacyChecksum != asset.sha256)) {
        throw const FormatException('Published update checksum changed');
      }
      acceptedAssets[key] = acceptance;
    }
    for (final asset in acceptedAssets.entries) {
      await prefs.setString(asset.key, asset.value);
    }
    await prefs.setString('update.acceptedTag', tag);
    await prefs.setString(
      'update.acceptedPublishedAt',
      publishedAt.toIso8601String(),
    );
    await prefs.remove('update.acceptedSha256');
  }
}
