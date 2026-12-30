import 'package:arcadiaplus/src/l10n/app_localizations.dart';
import 'package:arcadiaplus/src/services/update_service.dart';

String describeUpdateInstallError(
  AppLocalizations? l10n,
  UpdateInstallException error,
) {
  switch (error.block) {
    case UpdateInstallBlock.versionNotNewer:
      final apk = error.apkVersionCode;
      final installed = error.installedVersionCode;
      if (l10n != null && apk != null && installed != null) {
        return l10n.updateSameVersion(apk, installed);
      }
      return 'This build carries version code ${apk ?? '?'}, which is not '
          'newer than the installed ${installed ?? '?'}.';
    case UpdateInstallBlock.signatureMismatch:
      return l10n?.updateSignatureMismatch ??
          'The download is signed with a different key than the installed '
              'app.';
    case UpdateInstallBlock.permissionRequired:
      return l10n?.updatePermissionRequired ??
          'Allow installs from this app in the system settings, then try '
              'again.';
    case UpdateInstallBlock.apkUnreadable:
      return l10n?.updateFailed('the downloaded file could not be read') ??
          'Update failed: the downloaded file could not be read';
    case UpdateInstallBlock.invalidDownload:
      return _updateText(
        l10n,
        'The downloaded file failed verification. Download it again.',
        '下载文件校验失败，请重新下载。',
        '下載檔案驗證失敗，請重新下載。',
      );
    case UpdateInstallBlock.unsupported:
      return _updateText(
        l10n,
        'This package cannot be installed from ArcadiaPlus on this device.',
        '此设备无法通过 ArcadiaPlus 安装这个软件包。',
        '此裝置無法透過 ArcadiaPlus 安裝這個套件。',
      );
    case UpdateInstallBlock.notLaunched:
      return l10n?.updateFailed('the installer did not start') ??
          'Update failed: the installer did not start';
  }
}

String? describeUpdateAvailability(
  AppLocalizations? l10n,
  AvailableUpdate update,
) {
  final asset = update.asset;
  if (update.platform == 'ohos') {
    if (asset?.verifiedHarmonySignature == true) {
      return _updateText(
        l10n,
        'HarmonyOS requires DevEco Studio or hdc for this HAP. The package signature and provisioning profile must allow the update on your device.',
        '请使用 DevEco Studio 或 hdc 安装 HAP。签名和授权配置必须允许在此设备上更新。',
        '請使用 DevEco Studio 或 hdc 安裝 HAP。簽章和授權設定必須允許在此裝置上更新。',
      );
    }
    if (asset?.package == UpdatePackage.harmonyUnsigned) {
      return _updateText(
        l10n,
        'This HarmonyOS release is unsigned. Sign the HAP with a compatible profile and install it through DevEco Studio or hdc.',
        '此 HarmonyOS 版本尚未签名。请使用兼容的授权配置签名 HAP，再通过 DevEco Studio 或 hdc 安装。',
        '此 HarmonyOS 版本尚未簽署。請使用相容的授權設定簽署 HAP，再透過 DevEco Studio 或 hdc 安裝。',
      );
    }
    return _updateText(
      l10n,
      'ArcadiaPlus cannot install HarmonyOS updates. Check the release for a HAP, verify or sign it for your device, then use DevEco Studio or hdc.',
      '请在发布页下载 HAP，验证或补充签名后，通过 DevEco Studio 或 hdc 安装。',
      '請在發佈頁下載 HAP，驗證或補上簽章後，透過 DevEco Studio 或 hdc 安裝。',
    );
  }
  if (asset == null) {
    return _updateText(
      l10n,
      'This release has no update package for your installation.',
      '此版本没有适用于当前设备的更新包。',
      '此版本沒有適用於目前裝置的更新套件。',
    );
  }
  if (asset.package == UpdatePackage.macosPkg) {
    return _updateText(
      l10n,
      'Open the package in Installer. Quit ArcadiaPlus before installing. If macOS blocks the package, use the disk image.',
      '请使用安装器打开软件包，退出 ArcadiaPlus 后安装。如果 macOS 拦截了软件包，可使用磁盘映像。',
      '請使用安裝程式開啟套件，結束 ArcadiaPlus 後安裝。如果 macOS 封鎖套件，可使用磁碟映像檔。',
    );
  }
  if (asset.package == UpdatePackage.windowsSetup) {
    return _updateText(
      l10n,
      'ArcadiaPlus will close when Windows Setup opens.',
      'Windows 安装程序打开后，ArcadiaPlus 将关闭。',
      'Windows 安裝程式開啟後，ArcadiaPlus 將關閉。',
    );
  }
  if (asset.package == UpdatePackage.windowsZip ||
      asset.package == UpdatePackage.linuxArchive) {
    return _updateText(
      l10n,
      'Download the portable archive for manual installation.',
      '请下载便携版压缩包并手动安装。',
      '請下載可攜版壓縮檔並手動安裝。',
    );
  }
  return null;
}

String describeUpdateResult(
  AppLocalizations? l10n,
  UpdatePackage package,
  UpdateInstallResult result,
) {
  if (result == UpdateInstallResult.installerOpened &&
      package == UpdatePackage.macosPkg) {
    return _updateText(
      l10n,
      'Installer opened. Quit ArcadiaPlus before clicking Install. If macOS blocks the package, use the disk image.',
      '安装器已打开。请退出 ArcadiaPlus 再点击安装。如果 macOS 拦截了软件包，可使用磁盘映像。',
      '安裝程式已開啟。請結束 ArcadiaPlus 再按下安裝。如果 macOS 封鎖套件，可使用磁碟映像檔。',
    );
  }
  if (result == UpdateInstallResult.installerOpened) {
    return _updateText(
      l10n,
      'Installer opened. Follow its prompts to finish updating.',
      '安装程序已打开，请按提示完成更新。',
      '安裝程式已開啟，請依照提示完成更新。',
    );
  }
  if (result == UpdateInstallResult.packageInstalled) {
    return _updateText(
      l10n,
      'The package manager installed the update. Quit and reopen ArcadiaPlus.',
      '软件包管理器已安装更新，请重新启动 ArcadiaPlus。',
      '套件管理員已安裝更新，請重新啟動 ArcadiaPlus。',
    );
  }
  if (result == UpdateInstallResult.diskImageOpened) {
    return _updateText(
      l10n,
      'Disk image opened. Quit ArcadiaPlus, then drag the app from the disk image into Applications and choose Replace.',
      '磁盘映像已打开。退出 ArcadiaPlus，将应用拖入“应用程序”文件夹并选取“替换”。',
      '磁碟映像檔已開啟。結束 ArcadiaPlus，將 App 拖入「應用程式」資料夾並選擇「取代」。',
    );
  }
  return switch (package) {
    UpdatePackage.windowsSetup => _updateText(
      l10n,
      'Windows Setup did not open. Quit ArcadiaPlus, then run the verified setup file below.',
      'Windows 安装程序未打开。请退出 ArcadiaPlus，再运行下方已验证的安装文件。',
      'Windows 安裝程式未開啟。請結束 ArcadiaPlus，再執行下方已驗證的安裝檔。',
    ),
    UpdatePackage.macosPkg => _updateText(
      l10n,
      'Installer did not open. Use the disk image or open the verified package below in Finder after quitting ArcadiaPlus.',
      '安装器未打开。请使用磁盘映像，或退出 ArcadiaPlus 后在访达中打开下方已验证的软件包。',
      '安裝程式未開啟。請使用磁碟映像檔，或結束 ArcadiaPlus 後在 Finder 開啟下方已驗證的套件。',
    ),
    UpdatePackage.macosDmg => _updateText(
      l10n,
      'Open the verified disk image below in Finder. Quit ArcadiaPlus, then drag the app into Applications and choose Replace.',
      '在访达中打开下方已验证的磁盘映像。退出 ArcadiaPlus，将应用拖入“应用程序”并选取“替换”。',
      '在 Finder 開啟下方已驗證的磁碟映像檔。結束 ArcadiaPlus，將 App 拖入「應用程式」並選擇「取代」。',
    ),
    UpdatePackage.linuxDeb => _updateText(
      l10n,
      'The package manager did not complete installation. Open the verified .deb below in your package manager or install it with apt, then restart ArcadiaPlus.',
      '安装未完成。请通过软件包管理器或 apt 安装下方已验证的 .deb 文件，再重新启动 ArcadiaPlus。',
      '安裝未完成。請透過套件管理員或 apt 安裝下方已驗證的 .deb 檔，再重新啟動 ArcadiaPlus。',
    ),
    _ => _updateText(
      l10n,
      'Verified archive saved below. Quit ArcadiaPlus, extract the archive, and run the new copy.',
      '已验证的压缩包已保存到下方路径。请退出 ArcadiaPlus，解压后运行新版本。',
      '已驗證的壓縮檔已儲存至下方路徑。請結束 ArcadiaPlus，解壓縮後執行新版本。',
    ),
  };
}

String updateActionLabel(AppLocalizations? l10n, UpdatePackage package) =>
    switch (package) {
      UpdatePackage.apk ||
      UpdatePackage.apkArmv7 ||
      UpdatePackage.apkArm64 ||
      UpdatePackage.windowsSetup ||
      UpdatePackage.linuxDeb ||
      UpdatePackage.macosPkg => _updateText(
        l10n,
        'Download and install',
        '下载并安装',
        '下載並安裝',
      ),
      UpdatePackage.macosDmg => _updateText(
        l10n,
        'Download and open disk image',
        '下载并打开磁盘映像',
        '下載並開啟磁碟映像檔',
      ),
      _ => l10n?.download ?? 'Download',
    };

String diskImageFallbackLabel(AppLocalizations? l10n) =>
    _updateText(l10n, 'Use disk image instead', '改用磁盘映像', '改用磁碟映像檔');

String _updateText(
  AppLocalizations? l10n,
  String en,
  String zhCn,
  String zhTw,
) => switch (l10n?.locale.languageCode) {
  'zh' when l10n?.locale.countryCode == 'TW' => zhTw,
  'zh' => zhCn,
  _ => en,
};
