import 'dashboard_strings.dart';
import 'network_test_strings.dart';

import 'package:arcadia_expressive/material.dart';

class AppLocalizations {
  final Locale locale;

  AppLocalizations(this.locale);

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static const List<Locale> supportedLocales = [
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('it'),
    Locale('ja'),
    Locale('ko'),
    Locale('pt'),
    Locale('ru'),
    Locale('zh', 'CN'),
    Locale('zh', 'TW'),
  ];

  /// Match the primary device locale. Flutter's default fallback is the first
  /// item in supportedLocales, which is ordered by the language selector.
  static Locale resolveLocale(Locale? device, Iterable<Locale> supported) {
    if (device?.languageCode == 'zh') {
      final traditional = switch (device!.scriptCode) {
        'Hant' => true,
        'Hans' => false,
        _ => const {'TW', 'HK', 'MO'}.contains(device.countryCode),
      };
      return traditional ? const Locale('zh', 'TW') : const Locale('zh', 'CN');
    }
    return supported.firstWhere(
      (locale) => locale.languageCode == device?.languageCode,
      orElse: () => const Locale('en'),
    );
  }

  static final Map<String, Map<String, String>> _localizedValues = {
    'de': {
      ..._deStrings,
      ..._deAdvancedStrings,
      ..._updateStrings['de']!,
      ..._networkStrings['de']!,
      ..._aboutStrings['de']!,
      ..._dnsScreenStrings['de']!,
      ..._wallpaperStrings['de']!,
      ..._settingsActionStrings['de']!,
      ..._rulesScreenStrings['de']!,
      ...dashboardStrings['de']!,
      ...networkTestStrings['de']!,
    },
    'en': {
      ..._enStrings,
      ..._updateStrings['en']!,
      ..._networkStrings['en']!,
      ..._aboutStrings['en']!,
      ..._dnsScreenStrings['en']!,
      ..._wallpaperStrings['en']!,
      ..._settingsActionStrings['en']!,
      ..._rulesScreenStrings['en']!,
      ...dashboardStrings['en']!,
      ...networkTestStrings['en']!,
    },
    'es': {
      ..._esStrings,
      ..._esAdvancedStrings,
      ..._updateStrings['es']!,
      ..._networkStrings['es']!,
      ..._aboutStrings['es']!,
      ..._dnsScreenStrings['es']!,
      ..._wallpaperStrings['es']!,
      ..._settingsActionStrings['es']!,
      ..._rulesScreenStrings['es']!,
      ...dashboardStrings['es']!,
      ...networkTestStrings['es']!,
    },
    'fr': {
      ..._frStrings,
      ..._frAdvancedStrings,
      ..._updateStrings['fr']!,
      ..._networkStrings['fr']!,
      ..._aboutStrings['fr']!,
      ..._dnsScreenStrings['fr']!,
      ..._wallpaperStrings['fr']!,
      ..._settingsActionStrings['fr']!,
      ..._rulesScreenStrings['fr']!,
      ...dashboardStrings['fr']!,
      ...networkTestStrings['fr']!,
    },
    'it': {
      ..._itStrings,
      ..._itAdvancedStrings,
      ..._updateStrings['it']!,
      ..._networkStrings['it']!,
      ..._aboutStrings['it']!,
      ..._dnsScreenStrings['it']!,
      ..._wallpaperStrings['it']!,
      ..._settingsActionStrings['it']!,
      ..._rulesScreenStrings['it']!,
      ...dashboardStrings['it']!,
      ...networkTestStrings['it']!,
    },
    'ja': {
      ..._jaStrings,
      ..._jaAdvancedStrings,
      ..._updateStrings['ja']!,
      ..._networkStrings['ja']!,
      ..._aboutStrings['ja']!,
      ..._dnsScreenStrings['ja']!,
      ..._wallpaperStrings['ja']!,
      ..._settingsActionStrings['ja']!,
      ..._rulesScreenStrings['ja']!,
      ...dashboardStrings['ja']!,
      ...networkTestStrings['ja']!,
    },
    'ko': {
      ..._koStrings,
      ..._koAdvancedStrings,
      ..._updateStrings['ko']!,
      ..._networkStrings['ko']!,
      ..._aboutStrings['ko']!,
      ..._dnsScreenStrings['ko']!,
      ..._wallpaperStrings['ko']!,
      ..._settingsActionStrings['ko']!,
      ..._rulesScreenStrings['ko']!,
      ...dashboardStrings['ko']!,
      ...networkTestStrings['ko']!,
    },
    'pt': {
      ..._ptStrings,
      ..._ptAdvancedStrings,
      ..._updateStrings['pt']!,
      ..._networkStrings['pt']!,
      ..._aboutStrings['pt']!,
      ..._dnsScreenStrings['pt']!,
      ..._wallpaperStrings['pt']!,
      ..._settingsActionStrings['pt']!,
      ..._rulesScreenStrings['pt']!,
      ...dashboardStrings['pt']!,
      ...networkTestStrings['pt']!,
    },
    'ru': {
      ..._ruStrings,
      ..._ruAdvancedStrings,
      ..._updateStrings['ru']!,
      ..._networkStrings['ru']!,
      ..._aboutStrings['ru']!,
      ..._dnsScreenStrings['ru']!,
      ..._wallpaperStrings['ru']!,
      ..._settingsActionStrings['ru']!,
      ..._rulesScreenStrings['ru']!,
      ...dashboardStrings['ru']!,
      ...networkTestStrings['ru']!,
    },
    'zh_CN': {
      ..._zhCNStrings,
      ..._updateStrings['zh_CN']!,
      ..._networkStrings['zh_CN']!,
      ..._aboutStrings['zh_CN']!,
      ..._dnsScreenStrings['zh_CN']!,
      ..._wallpaperStrings['zh_CN']!,
      ..._settingsActionStrings['zh_CN']!,
      ..._rulesScreenStrings['zh_CN']!,
      ...dashboardStrings['zh_CN']!,
      ...networkTestStrings['zh_CN']!,
    },
    'zh_TW': {
      ..._zhTWStrings,
      ..._zhTWAdvancedStrings,
      ..._updateStrings['zh_TW']!,
      ..._networkStrings['zh_TW']!,
      ..._aboutStrings['zh_TW']!,
      ..._dnsScreenStrings['zh_TW']!,
      ..._wallpaperStrings['zh_TW']!,
      ..._settingsActionStrings['zh_TW']!,
      ..._rulesScreenStrings['zh_TW']!,
      ...dashboardStrings['zh_TW']!,
      ...networkTestStrings['zh_TW']!,
    },
  };

  static Set<String> missingTranslationKeys(Locale locale) {
    final localeKey = locale.countryCode == null
        ? locale.languageCode
        : '${locale.languageCode}_${locale.countryCode}';
    final translations = _localizedValues[localeKey];

    if (translations == null) {
      return _localizedValues['en']!.keys.toSet();
    }

    return _localizedValues['en']!.keys
        .where((key) => translations[key]?.trim().isEmpty ?? true)
        .toSet();
  }

  String _getLocalizedString(String key) {
    String localeKey = locale.countryCode != null
        ? '${locale.languageCode}_${locale.countryCode}'
        : locale.languageCode;

    if (!_localizedValues.containsKey(localeKey)) {
      localeKey = locale.languageCode;
    }

    if (!_localizedValues.containsKey(localeKey)) {
      localeKey = 'en';
    }

    return _localizedValues[localeKey]?[key] ??
        _localizedValues['en']?[key] ??
        key;
  }

  String get directTraffic => _getLocalizedString('directTraffic');
  String get proxyTraffic => _getLocalizedString('proxyTraffic');
  String get directSession => _getLocalizedString('directSession');
  String get proxySession => _getLocalizedString('proxySession');
  String get directTrafficHelp => _getLocalizedString('directTrafficHelp');
  String get exitResidential => _getLocalizedString('exitResidential');
  String get exitMobile => _getLocalizedString('exitMobile');
  String get exitHosting => _getLocalizedString('exitHosting');
  String get exitProxy => _getLocalizedString('exitProxy');
  String get exitUnknown => _getLocalizedString('exitUnknown');
  String get exitUnrated => _getLocalizedString('exitUnrated');
  String get exitLowRisk => _getLocalizedString('exitLowRisk');
  String get exitChecking => _getLocalizedString('exitChecking');
  String get exitUnavailable => _getLocalizedString('exitUnavailable');
  String get exitProvider => _getLocalizedString('exitProvider');
  String get exitRefresh => _getLocalizedString('exitRefresh');
  String get exitAssessment => _getLocalizedString('exitAssessment');
  String get paletteScreenNote => _getLocalizedString('paletteScreenNote');
  String exitRiskScore(int score) =>
      _getLocalizedString('exitRiskScore').replaceAll('{score}', '$score');
  String paletteName(String id) => _getLocalizedString('palette_$id');

  // Navigation
  String get appName => _getLocalizedString('appName');
  String get settings => _getLocalizedString('settings');
  String get home => _getLocalizedString('home');
  String get connections => _getLocalizedString('connections');
  String get connectionsShort => _getLocalizedString('connectionsShort');
  String get logs => _getLocalizedString('logs');
  String get profiles => _getLocalizedString('profiles');
  String get requests => _getLocalizedString('requests');
  String get tools => _getLocalizedString('tools');
  String get dashboard => _getLocalizedString('dashboard');
  String get proxies => _getLocalizedString('proxies');

  // Service Status
  String get serviceStatus => _getLocalizedString('serviceStatus');
  String get vpnStatusUnavailable =>
      _getLocalizedString('vpnStatusUnavailable');
  String get running => _getLocalizedString('running');
  String get stopped => _getLocalizedString('stopped');
  String get starting => _getLocalizedString('starting');
  String get stopping => _getLocalizedString('stopping');
  String get startService => _getLocalizedString('startService');
  String get stopService => _getLocalizedString('stopService');
  String get restartService => _getLocalizedString('restartService');
  String get serviceNotRunning => _getLocalizedString('serviceNotRunning');

  // Traffic
  String get trafficStatistics => _getLocalizedString('trafficStatistics');
  String get download => _getLocalizedString('download');
  String get upload => _getLocalizedString('upload');
  String get totalDownload => _getLocalizedString('totalDownload');
  String get totalUpload => _getLocalizedString('totalUpload');
  String get downloadSpeed => _getLocalizedString('downloadSpeed');
  String get uploadSpeed => _getLocalizedString('uploadSpeed');

  // Quick Actions
  String get quickActions => _getLocalizedString('quickActions');
  String get dashboardLayout => _getLocalizedString('dashboardLayout');
  String get dashboardConnection => _getLocalizedString('dashboardConnection');
  String get dashboardExit => _getLocalizedString('dashboardExit');
  String get dashboardEngine => _dashboardLabels[0];
  String get coreMemory => _dashboardLabels[1];
  String get appMemory => _dashboardLabels[2];
  String get memorySampleUnavailable => _dashboardLabels[3];
  String get exitDetails => _dashboardLabels[4];
  String get exitOverallRisk => _dashboardLabels[5];
  String get exitSingleRisk => _dashboardLabels[6];
  String get exitConfidence => _dashboardLabels[7];
  String get exitAgreement => _dashboardLabels[8];
  String get exitSources => _dashboardLabels[9];
  String get exitApproximateLocation => _dashboardLabels[10];
  String get exitNativeIp => _dashboardLabels[11];
  String get exitPartial => _dashboardLabels[12];
  String get exitAsnTraffic => _dashboardLabels[13];
  String get exitHuman => _dashboardLabels[14];
  String get exitBot => _dashboardLabels[15];
  String get serviceProbeUntested => _serviceProbeLabels.$1;
  String get serviceProbeChecking => _serviceProbeLabels.$2;
  String get serviceGroupEssentials => _serviceCatalog.essentials;
  String get serviceGroupMedia => _serviceCatalog.media;
  String get serviceGroupSocial => _serviceCatalog.social;
  String get serviceGroupWeb => _serviceCatalog.web;
  String get serviceProbeAll => _serviceCatalog.all;
  String get serviceProbeMemoryLimit => _serviceCatalog.memory;
  String get networkSpeedTest => _getLocalizedString('networkSpeedTest');
  String get speedDirect => _getLocalizedString('speedDirect');
  String get speedProxy => _getLocalizedString('speedProxy');
  String get speedCurrent => _getLocalizedString('speedCurrent');
  String get startNetworkSpeedTest =>
      _getLocalizedString('startNetworkSpeedTest');
  String get speedServer => _getLocalizedString('speedServer');
  String get speedCustomServer => _getLocalizedString('speedCustomServer');
  String get speedCustomHint => _getLocalizedString('speedCustomHint');
  String get speedInvalidServer => _getLocalizedString('speedInvalidServer');
  String get stopDiagnostics => _getLocalizedString('stopDiagnostics');
  String get probePathUnavailable =>
      _getLocalizedString('probePathUnavailable');
  String get probeThroughProxy => _getLocalizedString('probeThroughProxy');
  String get probeTimedOut => _getLocalizedString('probeTimedOut');
  String get probeUnreachable => _getLocalizedString('probeUnreachable');
  String get speedSelecting => _getLocalizedString('speedSelecting');
  String get speedDownloading => _getLocalizedString('speedDownloading');
  String get speedUploading => _getLocalizedString('speedUploading');
  String get speedIdentifying => _getLocalizedString('speedIdentifying');
  String get speedUnavailable => _getLocalizedString('speedUnavailable');
  String get speedMemoryLimit => _getLocalizedString('speedMemoryLimit');
  String get speedCancelled => _getLocalizedString('speedCancelled');
  String get speedDownloadOnly => _getLocalizedString('speedDownloadOnly');
  String get speedUploadUnavailable =>
      _getLocalizedString('speedUploadUnavailable');
  String get speedObservedExit => _getLocalizedString('speedObservedExit');
  String get speedLookupExit => _getLocalizedString('speedLookupExit');
  String get speedPayloadBudget => _getLocalizedString('speedPayloadBudget');
  String get speedLatency => _getLocalizedString('speedLatency');

  String get _dashboardLocale => locale.languageCode == 'zh'
      ? (locale.countryCode == 'TW' ? 'zh_TW' : 'zh_CN')
      : locale.languageCode;
  List<String> get _dashboardLabels =>
      dashboardLabels[_dashboardLocale] ?? dashboardLabels['en']!;
  (String, String) get _serviceProbeLabels =>
      serviceProbeLabels[_dashboardLocale] ?? serviceProbeLabels['en']!;
  ({
    String essentials,
    String media,
    String social,
    String web,
    String all,
    String memory,
  })
  get _serviceCatalog =>
      serviceCatalogLabels[_dashboardLocale] ?? serviceCatalogLabels['en']!;
  String get dashboardDensity => _getLocalizedString('dashboardDensity');
  String get dashboardComfortable =>
      _getLocalizedString('dashboardComfortable');
  String get dashboardCompact => _getLocalizedString('dashboardCompact');
  String get dashboardReorder => _getLocalizedString('dashboardReorder');
  String get dashboardSaveError => _getLocalizedString('dashboardSaveError');
  String get reloadConfig => _getLocalizedString('reloadConfig');
  String get clearStats => _getLocalizedString('clearStats');
  String get testConfig => _getLocalizedString('testConfig');
  String get viewLogs => _getLocalizedString('viewLogs');
  String get viewLogsDesc => _getLocalizedString('viewLogsDesc');
  String get ipCheck => _getLocalizedString('ipCheck');

  // System Info
  String get systemInformation => _getLocalizedString('systemInformation');
  String get platform => _getLocalizedString('platform');
  String get version => _getLocalizedString('version');
  String get memory => _getLocalizedString('memory');
  String get cpuCores => _getLocalizedString('cpuCores');

  // About
  String get about => _getLocalizedString('about');
  String get appVersion => _getLocalizedString('appVersion');
  String get buildInfo => _getLocalizedString('buildInfo');
  String get checkForUpdates => _getLocalizedString('checkForUpdates');
  String get stableReleaseCheckDescription =>
      _getLocalizedString('stableReleaseCheckDescription');
  String get openingInstaller => _getLocalizedString('openingInstaller');

  String updateAvailable(String version) =>
      _getLocalizedString('updateAvailable').replaceAll('{version}', version);

  String downloadingProgress(int progress) =>
      _getLocalizedString('downloadingProgress')
          .replaceAll('{progress}', '$progress');

  String updateFailed(String error) =>
      _getLocalizedString('updateFailed').replaceAll('{error}', error);

  String publishedOn(String date) =>
      _getLocalizedString('publishedOn').replaceAll('{date}', date);

  String get updateUpToDate => _getLocalizedString('updateUpToDate');

  String updateSameVersion(int apk, int installed) =>
      _getLocalizedString('updateSameVersion')
          .replaceAll('{apk}', '$apk')
          .replaceAll('{installed}', '$installed');

  String get updateSignatureMismatch =>
      _getLocalizedString('updateSignatureMismatch');

  String get updatePermissionRequired =>
      _getLocalizedString('updatePermissionRequired');

  String get openReleasesPage => _getLocalizedString('openReleasesPage');

  // Appearance
  String get appearance => _getLocalizedString('appearance');
  String get themeMode => _getLocalizedString('themeMode');
  String get themeStyle => _getLocalizedString('themeStyle');
  String get customThemeColor => switch (locale.languageCode) {
    'de' => 'Benutzerdefinierte Farbe',
    'es' => 'Color personalizado',
    'fr' => 'Couleur personnalisée',
    'it' => 'Colore personalizzato',
    'ja' => 'カスタムカラー',
    'ko' => '사용자 지정 색상',
    'pt' => 'Cor personalizada',
    'ru' => 'Свой цвет',
    'zh' => locale.countryCode == 'TW' ? '自訂色彩' : '自定义色彩',
    _ => 'Custom colour',
  };
  String get themeHexColor => switch (locale.languageCode) {
    'de' => 'Hex-Farbwert',
    'es' => 'Color hexadecimal',
    'fr' => 'Couleur hexadécimale',
    'it' => 'Colore esadecimale',
    'ja' => '16 進数のカラーコード',
    'ko' => '16진수 색상 코드',
    'pt' => 'Cor hexadecimal',
    'ru' => 'Цвет в формате HEX',
    'zh' => locale.countryCode == 'TW' ? '十六進位色碼' : '十六进制色值',
    _ => 'Hex colour',
  };
  ({String hue, String saturation, String value}) get colourSliders =>
      switch (locale.languageCode) {
        'de' => (hue: 'Farbton', saturation: 'Sättigung', value: 'Helligkeit'),
        'es' => (hue: 'Tono', saturation: 'Saturación', value: 'Brillo'),
        'fr' => (hue: 'Teinte', saturation: 'Saturation', value: 'Luminosité'),
        'it' => (
          hue: 'Tonalità',
          saturation: 'Saturazione',
          value: 'Luminosità',
        ),
        'ja' => (hue: '色相', saturation: '彩度', value: '明度'),
        'ko' => (hue: '색상', saturation: '채도', value: '명도'),
        'pt' => (hue: 'Matiz', saturation: 'Saturação', value: 'Brilho'),
        'ru' => (hue: 'Тон', saturation: 'Насыщенность', value: 'Яркость'),
        'zh' => (
          hue: '色相',
          saturation: locale.countryCode == 'TW' ? '飽和度' : '饱和度',
          value: '明度',
        ),
        _ => (hue: 'Hue', saturation: 'Saturation', value: 'Brightness'),
      };
  String get dynamicColors => _getLocalizedString('dynamicColors');
  String get useSystemAccentColors =>
      _getLocalizedString('useSystemAccentColors');
  String get auto => _getLocalizedString('auto');
  String get light => _getLocalizedString('light');
  String get dark => _getLocalizedString('dark');
  String get theme => _getLocalizedString('theme');
  String get themeColors => _getLocalizedString('themeColors');
  String get chooseTheme => _getLocalizedString('chooseTheme');

  // Service
  String get service => _getLocalizedString('service');
  String get logLevel => _getLocalizedString('logLevel');
  String get autoStart => _getLocalizedString('autoStart');
  String get startOnBoot => _getLocalizedString('startOnBoot');

  // Language
  String get language => _getLocalizedString('language');
  String get selectLanguage => _getLocalizedString('selectLanguage');
  String get systemDefault => _getLocalizedString('systemDefault');
  String get system => _getLocalizedString('system');

  // Haptic Feedback
  String get hapticFeedback => _getLocalizedString('hapticFeedback');
  String get hapticFeedbackDesc => _getLocalizedString('hapticFeedbackDesc');

  // Configuration
  String get configuration => _getLocalizedString('configuration');
  String get basicConfig => _getLocalizedString('basicConfig');
  String get basicConfigDesc => _getLocalizedString('basicConfigDesc');
  String get advancedConfig => _getLocalizedString('advancedConfig');
  String get rootCapture => _getLocalizedString('rootCapture');
  String get rootCaptureScope => _getLocalizedString('rootCaptureScope');
  String get rootCleanupPending => _getLocalizedString('rootCleanupPending');
  String get rootCleanupRetry => _getLocalizedString('rootCleanupRetry');
  String get advancedConfigDesc => _getLocalizedString('advancedConfigDesc');
  String get dnsSettings => _getLocalizedString('dnsSettings');
  String get dnsSettingsDesc => _getLocalizedString('dnsSettingsDesc');

  // Network
  String get network => _getLocalizedString('network');
  String get networkSettings => _getLocalizedString('networkSettings');
  String get localProxy => _getLocalizedString('localProxy');
  String get localProxyDescription =>
      _getLocalizedString('localProxyDescription');
  String networkSettingsSummary(String os) => switch (os) {
    'windows' => systemProxyTunUwp,
    'macos' || 'linux' => '$systemProxy · $tunMode',
    'android' || 'ohos' || 'harmonyos' => vpnProxy,
    'ios' => '$localProxy · $domainFilter',
    _ => domainFilter,
  };
  String get systemProxyTunUwp => _getLocalizedString('systemProxyTunUwp');
  String get systemProxy => _getLocalizedString('systemProxy');
  String get bypassDomains => _getLocalizedString('bypassDomains');
  String get bypassDomainsDesc => _getLocalizedString('bypassDomainsDesc');
  String get domainFilter => _getLocalizedString('domainFilter');
  String get domainFilterDescription =>
      _getLocalizedString('domainFilterDescription');
  String get domainFilterPatternHint =>
      _getLocalizedString('domainFilterPatternHint');
  String get domainFilterInvalid => _getLocalizedString('domainFilterInvalid');
  String get domainFilterSaveFailed =>
      _getLocalizedString('domainFilterSaveFailed');
  String get domainFilterLinuxTun =>
      _getLocalizedString('domainFilterLinuxTun');
  String get tunMode => _getLocalizedString('tunMode');
  String get tunModeDesc => _getLocalizedString('tunModeDesc');
  String get uwpLoopback => _getLocalizedString('uwpLoopback');
  String get uwpLoopbackTool => _getLocalizedString('uwpLoopbackTool');
  String get uwpLoopbackToolDesc => _getLocalizedString('uwpLoopbackToolDesc');
  String get aboutUwpLoopback => _getLocalizedString('aboutUwpLoopback');
  String get uwpLoopbackExplain => _getLocalizedString('uwpLoopbackExplain');
  String get requiresAdmin => _getLocalizedString('requiresAdmin');
  String get uwpToolUpdated => _getLocalizedString('uwpToolUpdated');
  String get uwpToolFailed => _getLocalizedString('uwpToolFailed');
  String get enabled => _getLocalizedString('enabled');
  String get disabled => _getLocalizedString('disabled');

  // Connections
  String get activeConnections => _getLocalizedString('activeConnections');
  String get closeAll => _getLocalizedString('closeAll');
  String get closeConnection => _getLocalizedString('closeConnection');
  String get noConnections => _getLocalizedString('noConnections');
  String get serviceNotRunningTitle =>
      _getLocalizedString('serviceNotRunningTitle');
  String get startServiceToViewConnections2 =>
      _getLocalizedString('startServiceToViewConnections2');
  String get noActiveConnectionsTitle =>
      _getLocalizedString('noActiveConnectionsTitle');
  String get connectionsWillAppear2 =>
      _getLocalizedString('connectionsWillAppear2');
  String get totalUploadShort => _getLocalizedString('totalUploadShort');
  String get totalDownloadShort => _getLocalizedString('totalDownloadShort');

  // Actions
  String get cancel => _getLocalizedString('cancel');
  String get confirm => _getLocalizedString('confirm');
  String get save => _getLocalizedString('save');
  String get delete => _getLocalizedString('delete');
  String get edit => _getLocalizedString('edit');
  String get add => _getLocalizedString('add');
  String get refresh => _getLocalizedString('refresh');
  String get copy => _getLocalizedString('copy');
  String get close => _getLocalizedString('close');
  String get back => _getLocalizedString('back');
  String get actions => _getLocalizedString('actions');
  String get restartServiceDesc => _getLocalizedString('restartServiceDesc');
  String get resetSettings => _getLocalizedString('resetSettings');
  String get resetSettingsDesc => _getLocalizedString('resetSettingsDesc');

  // About
  String get disclaimer => _getLocalizedString('disclaimer');
  String get disclaimerDesc => _getLocalizedString('disclaimerDesc');
  String get disclaimerTitle => _getLocalizedString('disclaimerTitle');
  String get disclaimerContent => _getLocalizedString('disclaimerContent');
  String get disclaimerWarning => _getLocalizedString('disclaimerWarning');
  String get understood => _getLocalizedString('understood');
  String get aboutArcadiaPlus => _getLocalizedString('aboutArcadiaPlus');
  String get aboutArcadiaPlusDesc =>
      _getLocalizedString('aboutArcadiaPlusDesc');
  String get aboutDescription => _getLocalizedString('aboutDescription');
  String get features => _getLocalizedString('features');
  String get featureSpeed => _getLocalizedString('featureSpeed');
  String get featureTheme => _getLocalizedString('featureTheme');
  String get featurePlatform => _getLocalizedString('featurePlatform');
  String get featureSecurity => _getLocalizedString('featureSecurity');
  String get featureRules => _getLocalizedString('featureRules');
  String get featureDns => _getLocalizedString('featureDns');
  String get supportedProtocols => _getLocalizedString('supportedProtocols');
  String get openSource => _getLocalizedString('openSource');
  String get openSourceDesc => _getLocalizedString('openSourceDesc');
  String get license => _getLocalizedString('license');
  String get licenseName => _getLocalizedString('licenseName');

  // About screen
  String get aboutTagline => _getLocalizedString('aboutTagline');
  String get aboutRuntimeInfo => _getLocalizedString('aboutRuntimeInfo');
  String get aboutPackageId => _getLocalizedString('aboutPackageId');
  String get aboutEngine => _getLocalizedString('aboutEngine');
  String get aboutBuildTarget => _getLocalizedString('aboutBuildTarget');
  String get aboutDartRuntime => _getLocalizedString('aboutDartRuntime');
  String get aboutOperatingSystem =>
      _getLocalizedString('aboutOperatingSystem');
  String get aboutFeatureTun => _getLocalizedString('aboutFeatureTun');
  String get aboutFeatureSubscription =>
      _getLocalizedString('aboutFeatureSubscription');
  String get aboutCopyrightHolder =>
      _getLocalizedString('aboutCopyrightHolder');
  String get aboutViewLicense => _getLocalizedString('aboutViewLicense');
  String get aboutLinks => _getLocalizedString('aboutLinks');
  String get aboutRepository => _getLocalizedString('aboutRepository');
  String get aboutReleases => _getLocalizedString('aboutReleases');
  String get aboutIssues => _getLocalizedString('aboutIssues');

  // Network settings screen
  String get bypassDomainsHint => _getLocalizedString('bypassDomainsHint');
  String get bypassDomainsRestoreDefaults =>
      _getLocalizedString('bypassDomainsRestoreDefaults');

  // Logs
  String get error => _getLocalizedString('error');
  String get warning => _getLocalizedString('warning');
  String get info => _getLocalizedString('info');
  String get debug => _getLocalizedString('debug');

  // IP Check
  String get ipCopied => _getLocalizedString('ipCopied');
  String get proxyConnection => _getLocalizedString('proxyConnection');
  String get directConnection => _getLocalizedString('directConnection');
  String get loading => _getLocalizedString('loading');
  String get networkRequestFailed =>
      _getLocalizedString('networkRequestFailed');
  String get ipAddress => _getLocalizedString('ipAddress');
  String get source => _getLocalizedString('source');
  String get proxy => _getLocalizedString('proxy');
  String get direct => _getLocalizedString('direct');

  // Status
  String get startingService => _getLocalizedString('startingService');
  String get arcadiaplusRunning => _getLocalizedString('arcadiaplusRunning');
  String get uptime => _getLocalizedString('uptime');

  // Traffic
  String get realTimeTraffic => _getLocalizedString('realTimeTraffic');
  String get noData => _getLocalizedString('noData');
  String get total => _getLocalizedString('total');

  // Home Screen
  String get changeTheme => _getLocalizedString('changeTheme');
  String get deviceModel => _getLocalizedString('deviceModel');
  String get cpuThreads => _getLocalizedString('cpuThreads');

  // Profiles
  String get addProfile => _getLocalizedString('addProfile');
  String get noProfiles => _getLocalizedString('noProfiles');
  String get addProfileHint => _getLocalizedString('addProfileHint');
  String get lastUpdated => _getLocalizedString('lastUpdated');
  String get inUse => _getLocalizedString('inUse');
  String get updateProfile => _getLocalizedString('updateProfile');
  String get editProfile => _getLocalizedString('editProfile');
  String get deleteProfile => _getLocalizedString('deleteProfile');
  String get expiresOn => _getLocalizedString('expiresOn');
  String get importUrl => _getLocalizedString('importUrl');
  String get importUrlDesc => _getLocalizedString('importUrlDesc');
  String get importFile => _getLocalizedString('importFile');
  String get importFileDesc => _getLocalizedString('importFileDesc');
  String get importClipboard => _getLocalizedString('importClipboard');
  String get importClipboardDesc => _getLocalizedString('importClipboardDesc');
  String get profileName => _getLocalizedString('profileName');
  String get profileNameHint => _getLocalizedString('profileNameHint');
  String get subscriptionUrl => _getLocalizedString('subscriptionUrl');
  String get import_ => _getLocalizedString('import');
  String get deleteProfileConfirm =>
      _getLocalizedString('deleteProfileConfirm');

  // Logs
  String get logEntries => _getLocalizedString('logEntries');
  String get clearLogs => _getLocalizedString('clearLogs');
  String get noLogs => _getLocalizedString('noLogs');

  // Basic Config Screen
  String get portSettings => _getLocalizedString('portSettings');
  String get httpPort => _getLocalizedString('httpPort');
  String get socksPort => _getLocalizedString('socksPort');
  String get mixedPort => _getLocalizedString('mixedPort');
  String get proxyMode => _getLocalizedString('proxyMode');
  String get mode => _getLocalizedString('mode');
  String get ruleMode => _getLocalizedString('ruleMode');
  String get globalProxy => _getLocalizedString('globalProxy');
  String get ipv6 => _getLocalizedString('ipv6');
  String get ipv6Support => _getLocalizedString('ipv6Support');
  String get allowLan => _getLocalizedString('allowLan');
  String get allowLanEnabled => _getLocalizedString('allowLanEnabled');
  String get allowLanDisabled => _getLocalizedString('allowLanDisabled');
  String get bindAddress => _getLocalizedString('bindAddress');
  String get externalControl => _getLocalizedString('externalControl');
  String get externalController => _getLocalizedString('externalController');
  String get controllerAddressHelp =>
      _getLocalizedString('controllerAddressHelp');
  String get controllerInvalidAddress =>
      _getLocalizedString('controllerInvalidAddress');
  String get controllerNeedsSecret =>
      _getLocalizedString('controllerNeedsSecret');
  String get controllerSecretFormat =>
      _getLocalizedString('controllerSecretFormat');
  String get notSet => _getLocalizedString('notSet');
  String get externalUi => _getLocalizedString('externalUi');
  String get secret => _getLocalizedString('secret');
  String get ruleModeName => _getLocalizedString('ruleModeName');
  String get globalModeName => _getLocalizedString('globalModeName');
  String get directModeName => _getLocalizedString('directModeName');
  String get allIpv4Interfaces => _getLocalizedString('allIpv4Interfaces');
  String get allIpv6Interfaces => _getLocalizedString('allIpv6Interfaces');
  String get localhostIpv4 => _getLocalizedString('localhostIpv4');
  String get localhostIpv6 => _getLocalizedString('localhostIpv6');
  String get bindAddressInfo => _getLocalizedString('bindAddressInfo');
  String get currentAddress => _getLocalizedString('currentAddress');
  String get bindAddressAutoDesc => _getLocalizedString('bindAddressAutoDesc');
  String get yes => _getLocalizedString('yes');
  String get no => _getLocalizedString('no');
  String get addressTable => _getLocalizedString('addressTable');
  String get understand => _getLocalizedString('understand');
  String get lan => _getLocalizedString('lan');
  String get validPortHint => _getLocalizedString('validPortHint');

  // Proxies Screen
  String get searchNodes => _getLocalizedString('searchNodes');
  String get noMatchingNodes => _getLocalizedString('noMatchingNodes');
  String get proxyPreviewNotice => _getLocalizedString('proxyPreviewNotice');
  String get noActiveProfile => _getLocalizedString('noActiveProfile');
  String get goToProfiles => _getLocalizedString('goToProfiles');
  String get noProxies => _getLocalizedString('noProxies');
  String get noProxyNodes => _getLocalizedString('noProxyNodes');
  String get proxyGroups => _getLocalizedString('proxyGroups');
  String get nodes => _getLocalizedString('nodes');
  String get latencyTest => _getLocalizedString('latencyTest');
  String get lowestLatency => _getLocalizedString('lowestLatency');
  String get notTested => _getLocalizedString('notTested');
  String get timeout => _getLocalizedString('timeout');
  String get failed => _getLocalizedString('failed');
  String get settingSaveFailed => _getLocalizedString('settingSaveFailed');

  // Quick Actions
  String get systemProxyEnabled => _getLocalizedString('systemProxyEnabled');
  String get systemProxyDisabled => _getLocalizedString('systemProxyDisabled');
  String get enableSystemProxyFailed =>
      _getLocalizedString('enableSystemProxyFailed');
  String get disableSystemProxyFailed =>
      _getLocalizedString('disableSystemProxyFailed');
  String get switchedTo => _getLocalizedString('switchedTo');
  String get setSystemHttpSocksProxy =>
      _getLocalizedString('setSystemHttpSocksProxy');
  String get proxyModeDesc => _getLocalizedString('proxyModeDesc');

  // Advanced Config Screen
  String get tcpSettings => _getLocalizedString('tcpSettings');
  String get tcpKeepAlive => _getLocalizedString('tcpKeepAlive');
  String get tcpKeepAliveInterval =>
      _getLocalizedString('tcpKeepAliveInterval');
  String get tcpConcurrent => _getLocalizedString('tcpConcurrent');
  String get tcpConcurrentDesc => _getLocalizedString('tcpConcurrentDesc');
  String get speedTestSettings => _getLocalizedString('speedTestSettings');
  String get speedTestUrl => _getLocalizedString('speedTestUrl');
  String get unifiedDelay => _getLocalizedString('unifiedDelay');
  String get unifiedDelayDesc => _getLocalizedString('unifiedDelayDesc');
  String get appendSystemDns => _getLocalizedString('appendSystemDns');
  String get appendSystemDnsDesc => _getLocalizedString('appendSystemDnsDesc');
  String get processRelated => _getLocalizedString('processRelated');
  String get findProcess => _getLocalizedString('findProcess');
  String get findProcessDesc => _getLocalizedString('findProcessDesc');
  String get seconds => _getLocalizedString('seconds');

  // Rules Screen
  String get rulesOpen => _getLocalizedString('rulesOpen');
  String get rulesOpenDesc => _getLocalizedString('rulesOpenDesc');
  String get rulesTitle => _getLocalizedString('rulesTitle');
  String get rulesSubtitle => _getLocalizedString('rulesSubtitle');
  String get rulesSummaryRules => _getLocalizedString('rulesSummaryRules');
  String get rulesSummaryHits => _getLocalizedString('rulesSummaryHits');
  String get rulesSummaryRuleSets =>
      _getLocalizedString('rulesSummaryRuleSets');
  String get rulesWarningsTitle => _getLocalizedString('rulesWarningsTitle');
  String get rulesWarningsEmpty => _getLocalizedString('rulesWarningsEmpty');
  String get rulesRulesEmpty => _getLocalizedString('rulesRulesEmpty');
  String get rulesEngineOff => _getLocalizedString('rulesEngineOff');
  String get rulesRuleSetsEmpty => _getLocalizedString('rulesRuleSetsEmpty');
  String get rulesEntries => _getLocalizedString('rulesEntries');
  String get rulesSkipped => _getLocalizedString('rulesSkipped');
  String get rulesUpdated => _getLocalizedString('rulesUpdated');
  String get rulesNever => _getLocalizedString('rulesNever');
  String get rulesReady => _getLocalizedString('rulesReady');
  String get rulesFailed => _getLocalizedString('rulesFailed');
  String get rulesBehavior => _getLocalizedString('rulesBehavior');
  String get rulesSearchHint => _getLocalizedString('rulesSearchHint');
  String get rulesSearchEmpty => _getLocalizedString('rulesSearchEmpty');

  String rulesSearchSummary(int matched, int shown) =>
      _getLocalizedString('rulesSearchSummary')
          .replaceAll('{matched}', '$matched')
          .replaceAll('{shown}', '$shown');

  String rulesSearchTruncated(int shown) =>
      _getLocalizedString('rulesSearchTruncated')
          .replaceAll('{shown}', '$shown');

  String rulesLoadLimitReached(int loaded, int total) =>
      _getLocalizedString('rulesLoadLimitReached')
          .replaceAll('{loaded}', '$loaded')
          .replaceAll('{total}', '$total');

  // DNS Settings Screen
  String get basicSettings => _getLocalizedString('basicSettings');
  String get overrideDns => _getLocalizedString('overrideDns');
  String get overrideDnsDesc => _getLocalizedString('overrideDnsDesc');
  String get dnsStatus => _getLocalizedString('dnsStatus');
  String get listenAddress => _getLocalizedString('listenAddress');
  String get listenAddressDesc => _getLocalizedString('listenAddressDesc');
  String get hostsSettings => _getLocalizedString('hostsSettings');
  String get advancedSettings => _getLocalizedString('advancedSettings');
  String get dnsMode => _getLocalizedString('dnsMode');
  String get normalMode => _getLocalizedString('normalMode');
  String get fakeIpMode => _getLocalizedString('fakeIpMode');
  String get dnsServers => _getLocalizedString('dnsServers');
  String get servers => _getLocalizedString('servers');
  String get fallbackServers => _getLocalizedString('fallbackServers');
  String get nameservers => _getLocalizedString('nameservers');
  String get addNewItem => _getLocalizedString('addNewItem');
  String get noDataYet => _getLocalizedString('noDataYet');
  String get dnsBehaviour => _getLocalizedString('dnsBehaviour');
  String get dnsOverrideOffNotice =>
      _getLocalizedString('dnsOverrideOffNotice');
  String get recursiveResolver => _getLocalizedString('recursiveResolver');
  String get recursiveResolverDesc =>
      _getLocalizedString('recursiveResolverDesc');
  String get appendSystemDnsUnsupported =>
      _getLocalizedString('appendSystemDnsUnsupported');
  String get dnsQuickAdd => _getLocalizedString('dnsQuickAdd');
  String get dnsPresetRecommended =>
      _getLocalizedString('dnsPresetRecommended');
  String get dnsPresetPrivacy => _getLocalizedString('dnsPresetPrivacy');
  String get dnsPresetProtection => _getLocalizedString('dnsPresetProtection');
  String get dnsPresetDomestic => _getLocalizedString('dnsPresetDomestic');
  String get dnsPresetAdded => _getLocalizedString('dnsPresetAdded');
  String get dnsUpstreamHint => _getLocalizedString('dnsUpstreamHint');
  String get dnsUpstreamUnknown => _getLocalizedString('dnsUpstreamUnknown');
  String get dnsBootstrap => _getLocalizedString('dnsBootstrap');
  String get dnsBootstrapDesc => _getLocalizedString('dnsBootstrapDesc');
  String get dnsBootstrapLiteralOnly =>
      _getLocalizedString('dnsBootstrapLiteralOnly');

  // Wallpaper and appearance
  String get wallpaper => _getLocalizedString('wallpaper');
  String get wallpaperDesc => _getLocalizedString('wallpaperDesc');
  String get wallpaperChoose => _getLocalizedString('wallpaperChoose');
  String get wallpaperChange => _getLocalizedString('wallpaperChange');
  String get wallpaperRemove => _getLocalizedString('wallpaperRemove');
  String get wallpaperPreview => _getLocalizedString('wallpaperPreview');
  String get wallpaperBlur => _getLocalizedString('wallpaperBlur');
  String get wallpaperBlurDesc => _getLocalizedString('wallpaperBlurDesc');
  String get wallpaperDim => _getLocalizedString('wallpaperDim');
  String get wallpaperDimDesc => _getLocalizedString('wallpaperDimDesc');
  String get wallpaperScreenTitle =>
      _getLocalizedString('wallpaperScreenTitle');
  String get wallpaperUnsupported =>
      _getLocalizedString('wallpaperUnsupported');
  String get wallpaperFailed => _getLocalizedString('wallpaperFailed');
  String get wallpaperRemoveConfirm =>
      _getLocalizedString('wallpaperRemoveConfirm');
  String get wallpaperZoom => _getLocalizedString('wallpaperZoom');
  String get wallpaperRepositionHint =>
      _getLocalizedString('wallpaperRepositionHint');
  String get wallpaperResetFraming =>
      _getLocalizedString('wallpaperResetFraming');

  // Settings actions
  String get autoSystemProxy => _getLocalizedString('autoSystemProxy');
  String get autoSystemProxyDesc => _getLocalizedString('autoSystemProxyDesc');
  String get restartServiceConfirm =>
      _getLocalizedString('restartServiceConfirm');
  String get resetSettingsConfirm =>
      _getLocalizedString('resetSettingsConfirm');
  String get resetSettingsDone => _getLocalizedString('resetSettingsDone');
  String get reset => _getLocalizedString('reset');
  String get appearancePreview => _getLocalizedString('appearancePreview');
  String get dynamicColorUnavailable =>
      _getLocalizedString('dynamicColorUnavailable');
  String get ruleModeDesc => _getLocalizedString('ruleModeDesc');
  String get globalModeDesc => _getLocalizedString('globalModeDesc');
  String get vpnProxy => _getLocalizedString('vpnProxy');
  String get globalModeRunning => _getLocalizedString('globalModeRunning');
  String get ruleModeRunning => _getLocalizedString('ruleModeRunning');
  String get smartRouting => _getLocalizedString('smartRouting');
  String get allProxy => _getLocalizedString('allProxy');
  String get recommended => _getLocalizedString('recommended');

  // Rust Init Error Dialog
  String get rustInitErrorTitle => _getLocalizedString('rustInitErrorTitle');
  String get rustInitErrorMessage =>
      _getLocalizedString('rustInitErrorMessage');
  String get rustInitErrorDetails =>
      _getLocalizedString('rustInitErrorDetails');
  String get rustInitErrorAffectedFeatures =>
      _getLocalizedString('rustInitErrorAffectedFeatures');
  String get rustInitErrorFeatureVpn =>
      _getLocalizedString('rustInitErrorFeatureVpn');
  String get rustInitErrorFeatureProxy =>
      _getLocalizedString('rustInitErrorFeatureProxy');
  String get rustInitErrorFeatureProfiles =>
      _getLocalizedString('rustInitErrorFeatureProfiles');
  String get rustInitErrorSuggestions =>
      _getLocalizedString('rustInitErrorSuggestions');
  String get rustInitErrorSuggestion1 =>
      _getLocalizedString('rustInitErrorSuggestion1');
  String get rustInitErrorSuggestion2 =>
      _getLocalizedString('rustInitErrorSuggestion2');
  String get rustInitErrorSuggestion3 =>
      _getLocalizedString('rustInitErrorSuggestion3');
  String get rustInitErrorRetry => _getLocalizedString('rustInitErrorRetry');
  String get rustInitErrorContinue =>
      _getLocalizedString('rustInitErrorContinue');
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) {
    return [
      'de',
      'en',
      'es',
      'fr',
      'it',
      'ja',
      'ko',
      'pt',
      'ru',
      'zh',
    ].contains(locale.languageCode);
  }

  @override
  Future<AppLocalizations> load(Locale locale) async {
    return AppLocalizations(locale);
  }

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

const Map<String, Map<String, String>> _updateStrings = {
  'de': {
    'checkForUpdates': 'Nach Updates suchen',
    'stableReleaseCheckDescription': 'Stabile GitHub-Releases prüfen',
    'updateAvailable': 'ArcadiaPlus {version} ist verfügbar',
    'downloadingProgress': 'Download läuft: {progress} %',
    'openingInstaller': 'Installationsprogramm wird geöffnet',
    'updateFailed': 'Update fehlgeschlagen: {error}',
    'publishedOn': 'Veröffentlicht am {date}',
    'updateUpToDate': 'ArcadiaPlus ist aktuell',
    'updateSameVersion': 'Dieses Paket hat den Versionscode {apk}, installiert ist {installed}; Android ersetzt es nicht. Die installierte App zuerst deinstallieren oder auf ein Release mit höherem Code warten.',
    'updateSignatureMismatch': 'Das Paket ist mit einem anderen Schlüssel signiert als die installierte App. Die installierte App zuerst deinstallieren oder das Release von der GitHub-Seite installieren.',
    'updatePermissionRequired': 'Erlaube ArcadiaPlus in den Systemeinstellungen das Installieren von Apps und versuche es erneut.',
    'openReleasesPage': 'Release-Seite öffnen',
  },
  'en': {
    'checkForUpdates': 'Check for updates',
    'stableReleaseCheckDescription': 'Check stable GitHub Releases',
    'updateAvailable': 'ArcadiaPlus {version} is available',
    'downloadingProgress': 'Downloading {progress}%',
    'openingInstaller': 'Opening installer',
    'updateFailed': 'Update failed: {error}',
    'publishedOn': 'Published {date}',
    'updateUpToDate': 'ArcadiaPlus is up to date',
    'updateSameVersion': 'This build carries version code {apk}, which is not newer than the installed {installed}; Android will not replace it. Uninstall the installed build first, or wait for a release with a higher version code.',
    'updateSignatureMismatch': 'The download is signed with a different key than the installed app. Uninstall the installed app first, or install the release from its GitHub page.',
    'updatePermissionRequired': 'Allow ArcadiaPlus to install apps in the system settings, then try again.',
    'openReleasesPage': 'Open the releases page',
  },
  'es': {
    'checkForUpdates': 'Buscar actualizaciones',
    'stableReleaseCheckDescription': 'Buscar versiones estables en GitHub',
    'updateAvailable': 'ArcadiaPlus {version} está disponible',
    'downloadingProgress': 'Descargando {progress} %',
    'openingInstaller': 'Abriendo el instalador',
    'updateFailed': 'Error de actualización: {error}',
    'publishedOn': 'Publicado el {date}',
    'updateUpToDate': 'ArcadiaPlus está actualizado',
    'updateSameVersion': 'Este paquete usa el código {apk} y la app instalada usa {installed}; Android no lo reemplazará. Desinstala primero la app instalada o espera una versión con un código mayor.',
    'updateSignatureMismatch': 'La descarga está firmada con una clave distinta a la de la app instalada. Desinstala primero la app instalada o instala la versión desde su página de GitHub.',
    'updatePermissionRequired': 'Permite que ArcadiaPlus instale apps en los ajustes del sistema y vuelve a intentarlo.',
    'openReleasesPage': 'Abrir la página de versiones',
  },
  'fr': {
    'checkForUpdates': 'Rechercher des mises à jour',
    'stableReleaseCheckDescription': 'Vérifier les versions stables GitHub',
    'updateAvailable': 'ArcadiaPlus {version} est disponible',
    'downloadingProgress': 'Téléchargement : {progress} %',
    'openingInstaller': 'Ouverture du programme d’installation',
    'updateFailed': 'Échec de la mise à jour : {error}',
    'publishedOn': 'Publié le {date}',
    'updateUpToDate': 'ArcadiaPlus est à jour',
    'updateSameVersion': 'Ce paquet porte le code {apk} alors que {installed} est installé ; Android ne le remplacera pas. Désinstallez d’abord l’application installée ou attendez une version avec un code plus élevé.',
    'updateSignatureMismatch': 'Le téléchargement est signé avec une clé différente de celle de l’application installée. Désinstallez d’abord l’application installée ou installez la version depuis sa page GitHub.',
    'updatePermissionRequired': 'Autorisez ArcadiaPlus à installer des applications dans les réglages système, puis réessayez.',
    'openReleasesPage': 'Ouvrir la page des versions',
  },
  'it': {
    'checkForUpdates': 'Controlla aggiornamenti',
    'stableReleaseCheckDescription': 'Controlla le versioni stabili GitHub',
    'updateAvailable': 'ArcadiaPlus {version} è disponibile',
    'downloadingProgress': 'Download {progress}%',
    'openingInstaller': 'Apertura del programma di installazione',
    'updateFailed': 'Aggiornamento non riuscito: {error}',
    'publishedOn': 'Pubblicato il {date}',
    'updateUpToDate': 'ArcadiaPlus è aggiornato',
    'updateSameVersion': 'Questo pacchetto ha codice {apk} mentre è installato {installed}; Android non lo sostituirà. Disinstalla prima l’app installata o attendi una versione con un codice più alto.',
    'updateSignatureMismatch': 'Il download è firmato con una chiave diversa dall’app installata. Disinstalla prima l’app installata oppure installa la versione dalla sua pagina GitHub.',
    'updatePermissionRequired': 'Consenti ad ArcadiaPlus di installare app nelle impostazioni di sistema, poi riprova.',
    'openReleasesPage': 'Apri la pagina delle versioni',
  },
  'ja': {
    'checkForUpdates': 'アップデートを確認',
    'stableReleaseCheckDescription': 'GitHub の安定版を確認します',
    'updateAvailable': 'ArcadiaPlus {version} を利用できます',
    'downloadingProgress': 'ダウンロード中 {progress}%',
    'openingInstaller': 'インストーラーを開いています',
    'updateFailed': 'アップデートに失敗しました: {error}',
    'publishedOn': '{date} に公開',
    'updateUpToDate': 'ArcadiaPlus は最新です',
    'updateSameVersion': 'このパッケージのバージョンコードは {apk} で、インストール済みは {installed} です。Android は置き換えません。先にインストール済みアプリを削除するか、より大きいコードのリリースをお待ちください。',
    'updateSignatureMismatch': 'ダウンロードはインストール済みアプリと異なる鍵で署名されています。先にインストール済みアプリを削除するか、GitHub のリリースページからインストールしてください。',
    'updatePermissionRequired':
        'システム設定で ArcadiaPlus にアプリのインストールを許可してから、もう一度お試しください。',
    'openReleasesPage': 'リリースページを開く',
  },
  'ko': {
    'checkForUpdates': '업데이트 확인',
    'stableReleaseCheckDescription': 'GitHub 안정 버전 확인',
    'updateAvailable': 'ArcadiaPlus {version} 사용 가능',
    'downloadingProgress': '다운로드 중 {progress}%',
    'openingInstaller': '설치 프로그램 여는 중',
    'updateFailed': '업데이트 실패: {error}',
    'publishedOn': '{date} 게시',
    'updateUpToDate': 'ArcadiaPlus가 최신입니다',
    'updateSameVersion': '이 패키지의 버전 코드는 {apk}이고 설치된 버전은 {installed}입니다. Android는 교체하지 않습니다. 설치된 앱을 먼저 삭제하거나 더 높은 코드의 릴리스를 기다리세요.',
    'updateSignatureMismatch':
        '다운로드가 설치된 앱과 다른 키로 서명되었습니다. 설치된 앱을 먼저 삭제하거나 GitHub 릴리스 페이지에서 설치하세요.',
    'updatePermissionRequired': '시스템 설정에서 ArcadiaPlus의 앱 설치를 허용한 뒤 다시 시도하세요.',
    'openReleasesPage': '릴리스 페이지 열기',
  },
  'pt': {
    'checkForUpdates': 'Procurar atualizações',
    'stableReleaseCheckDescription': 'Verificar versões estáveis no GitHub',
    'updateAvailable': 'ArcadiaPlus {version} está disponível',
    'downloadingProgress': 'Baixando {progress}%',
    'openingInstaller': 'Abrindo o instalador',
    'updateFailed': 'Falha na atualização: {error}',
    'publishedOn': 'Publicado em {date}',
    'updateUpToDate': 'O ArcadiaPlus está atualizado',
    'updateSameVersion': 'Este pacote tem código {apk} enquanto {installed} está instalado; o Android não o substituirá. Desinstale o aplicativo instalado primeiro ou aguarde uma versão com código maior.',
    'updateSignatureMismatch': 'O download está assinado com uma chave diferente da do aplicativo instalado. Desinstale o aplicativo instalado primeiro ou instale a versão pela página do GitHub.',
    'updatePermissionRequired': 'Permita que o ArcadiaPlus instale aplicativos nas configurações do sistema e tente de novo.',
    'openReleasesPage': 'Abrir a página de versões',
  },
  'ru': {
    'checkForUpdates': 'Проверить обновления',
    'stableReleaseCheckDescription': 'Проверить стабильные выпуски GitHub',
    'updateAvailable': 'Доступна ArcadiaPlus {version}',
    'downloadingProgress': 'Загрузка: {progress} %',
    'openingInstaller': 'Открытие установщика',
    'updateFailed': 'Ошибка обновления: {error}',
    'publishedOn': 'Опубликовано {date}',
    'updateUpToDate': 'ArcadiaPlus обновлён',
    'updateSameVersion': 'В этом пакете код версии {apk}, а установлен {installed}; Android не заменит его. Сначала удалите установленное приложение или дождитесь выпуска с более высоким кодом.',
    'updateSignatureMismatch': 'Загрузка подписана другим ключом, чем установленное приложение. Сначала удалите установленное приложение или установите выпуск со страницы GitHub.',
    'updatePermissionRequired': 'Разрешите ArcadiaPlus установку приложений в системных настройках и повторите попытку.',
    'openReleasesPage': 'Открыть страницу выпусков',
  },
  'zh_CN': {
    'checkForUpdates': '检查更新',
    'stableReleaseCheckDescription': '检查 GitHub 正式版本',
    'updateAvailable': 'ArcadiaPlus {version} 已发布',
    'downloadingProgress': '正在下载 {progress}%',
    'openingInstaller': '正在打开安装程序',
    'updateFailed': '更新失败：{error}',
    'publishedOn': '发布于 {date}',
    'updateUpToDate': 'ArcadiaPlus 已是最新版本',
    'updateSameVersion': '此安装包的版本代码是 {apk}，不低于已安装的 {installed}，系统不允许覆盖安装。请先卸载已安装版本，或等待版本代码更高的发行版。',
    'updateSignatureMismatch':
        '下载的安装包与已安装应用签名不一致。请先卸载已安装应用，或从 GitHub 发布页手动安装此版本。',
    'updatePermissionRequired': '请在系统设置中允许 ArcadiaPlus 安装应用，然后重试。',
    'openReleasesPage': '打开发布页',
  },
  'zh_TW': {
    'checkForUpdates': '檢查更新',
    'stableReleaseCheckDescription': '檢查 GitHub 正式版本',
    'updateAvailable': 'ArcadiaPlus {version} 已發佈',
    'downloadingProgress': '正在下載 {progress}%',
    'openingInstaller': '正在開啟安裝程式',
    'updateFailed': '更新失敗：{error}',
    'publishedOn': '發佈於 {date}',
    'updateUpToDate': 'ArcadiaPlus 已是最新版本',
    'updateSameVersion': '此安裝包的版本代碼是 {apk}，不低於已安裝的 {installed}，系統不允許覆蓋安裝。請先解除安裝已安裝版本，或等待版本代碼更高的發行版。',
    'updateSignatureMismatch':
        '下載的安裝包與已安裝應用簽章不一致。請先解除安裝已安裝應用，或從 GitHub 發佈頁手動安裝此版本。',
    'updatePermissionRequired': '請在系統設定中允許 ArcadiaPlus 安裝應用，然後重試。',
    'openReleasesPage': '開啟發佈頁',
  },
};

// =============================================================================
// Network settings screen and about screen strings
//
// Spread last into [_localizedValues], which has two consequences worth
// knowing: an entry here overrides the base maps (that is how the feature
// list and the licence wording were brought up to date), and every locale has
// to carry the same key set as `en`, because `missingTranslationKeys` compares
// against it.
// =============================================================================
const Map<String, Map<String, String>> _networkStrings = {
  'de': {
    'localProxy': 'Lokaler Proxy',
    'localProxyDescription':
        'Nur Apps, die diesen Proxy verwenden, werden weitergeleitet.',
    'domainFilter': 'Domainfilter',
    'domainFilterDescription': 'Blockiert neue Verbindungen mit bekannten Hostnamen über ArcadiaPlus. Funktioniert auch ohne Profil. IP-Verbindungen und der Systemproxy-Bypass können den Filter umgehen.',
    'domainFilterPatternHint': 'example.com erfasst diesen Host. *.example.com erfasst auch Subdomains.',
    'domainFilterInvalid': 'Hostnamen oder *.Suffix eingeben.',
    'domainFilterSaveFailed': 'Domainfilter konnte nicht angewendet werden.',
    'domainFilterLinuxTun': 'Linux-TUN und der Domainfilter können nicht gleichzeitig verwendet werden.',
    'bypassDomainsHint':
        'Hostnamen, Muster wie *.suffix, Adressen und CIDR-Blöcke sind alle '
        'erlaubt; kann eine Plattform einen Block nicht vergleichen, bekommt '
        'sie die passenden Wildcards.',
    'bypassDomainsRestoreDefaults': 'Standardwerte ergänzen',
  },
  'en': {
    'localProxy': 'Local proxy',
    'localProxyDescription':
        'Only apps configured to use this proxy send traffic through it.',
    'domainFilter': 'Domain filtering',
    'domainFilterDescription': 'Blocks new connections with matching hostnames through ArcadiaPlus, including without a profile. IP-only traffic and system proxy bypasses can pass.',
    'domainFilterPatternHint': 'example.com matches one hostname. *.example.com also matches its subdomains.',
    'domainFilterInvalid': 'Enter a hostname or *.suffix.',
    'domainFilterSaveFailed': 'Could not apply the domain filter.',
    'domainFilterLinuxTun':
        'Linux TUN and domain filtering cannot run together.',
    'bypassDomainsHint':
        'Host names, *.suffix patterns, addresses and CIDR blocks are all '
        'accepted; where a platform cannot match a block, it is given the '
        'equivalent wildcards.',
    'bypassDomainsRestoreDefaults': 'Add missing defaults',
  },
  'es': {
    'localProxy': 'Proxy local',
    'localProxyDescription': 'Solo las aplicaciones configuradas para usar este proxy envían tráfico a través de él.',
    'domainFilter': 'Filtrado de dominios',
    'domainFilterDescription': 'Bloquea las conexiones nuevas a nombres de host coincidentes a través de ArcadiaPlus, incluso sin perfil. El tráfico por IP y las excepciones del proxy del sistema pueden pasar.',
    'domainFilterPatternHint': 'example.com coincide con un nombre de host. *.example.com también incluye sus subdominios.',
    'domainFilterInvalid': 'Introduce un nombre de host o *.sufijo.',
    'domainFilterSaveFailed': 'No se pudo aplicar el filtro de dominios.',
    'domainFilterLinuxTun':
        'El filtro de dominios y TUN en Linux no se pueden usar a la vez.',
    'bypassDomainsHint':
        'Se aceptan nombres de host, patrones como *.sufijo, direcciones y '
        'bloques CIDR; si una plataforma no sabe comparar un bloque, recibe '
        'los comodines equivalentes.',
    'bypassDomainsRestoreDefaults': 'Añadir valores predeterminados',
  },
  'fr': {
    'localProxy': 'Proxy local',
    'localProxyDescription': 'Seules les applications configurées pour ce proxy lui envoient leur trafic.',
    'domainFilter': 'Filtrage de domaines',
    'domainFilterDescription': 'Bloque les nouvelles connexions aux noms correspondants qui passent par ArcadiaPlus, même sans profil. Le trafic par IP et les exceptions du proxy système peuvent passer.',
    'domainFilterPatternHint': 'example.com cible un seul hôte. *.example.com cible aussi ses sous-domaines.',
    'domainFilterInvalid': 'Saisissez un nom d’hôte ou *.suffixe.',
    'domainFilterSaveFailed': 'Impossible d’appliquer le filtre de domaines.',
    'domainFilterLinuxTun':
        'Le mode TUN sous Linux et le filtrage de domaines sont incompatibles.',
    'bypassDomainsHint':
        'Noms d\'hôte, motifs *.suffixe, adresses et blocs CIDR sont tous '
        'acceptés ; si une plateforme ne sait pas comparer un bloc, elle '
        'reçoit les jokers équivalents.',
    'bypassDomainsRestoreDefaults': 'Ajouter les entrées par défaut',
  },
  'it': {
    'localProxy': 'Proxy locale',
    'localProxyDescription': 'Solo le app configurate per questo proxy inviano traffico tramite il proxy.',
    'domainFilter': 'Filtro dei domini',
    'domainFilterDescription': 'Blocca le nuove connessioni ai nomi corrispondenti tramite ArcadiaPlus, anche senza profilo. Il traffico per IP e le eccezioni del proxy di sistema possono passare.',
    'domainFilterPatternHint': 'example.com corrisponde a un host. *.example.com include anche i sottodomini.',
    'domainFilterInvalid': 'Inserisci un nome host o *.suffisso.',
    'domainFilterSaveFailed': 'Impossibile applicare il filtro dei domini.',
    'domainFilterLinuxTun':
        'Il filtro dei domini e TUN su Linux non possono funzionare insieme.',
    'bypassDomainsHint':
        'Sono accettati nomi host, pattern *.suffisso, indirizzi e blocchi '
        'CIDR; se una piattaforma non sa confrontare un blocco, riceve i '
        'caratteri jolly equivalenti.',
    'bypassDomainsRestoreDefaults': 'Aggiungi le voci predefinite',
  },
  'ja': {
    'localProxy': 'ローカルプロキシ',
    'localProxyDescription': 'このプロキシを使用するように設定したアプリの通信のみが対象です。',
    'domainFilter': 'ドメインフィルター',
    'domainFilterDescription': 'ArcadiaPlus を通る新規接続をホスト名でブロックします。プロファイルなしでも使えます。IP のみの通信やシステムプロキシの除外対象は通過する場合があります。',
    'domainFilterPatternHint':
        'example.com はそのホスト名に、*.example.com はサブドメインにも一致します。',
    'domainFilterInvalid': 'ホスト名または *.サフィックスを入力してください。',
    'domainFilterSaveFailed': 'ドメインフィルターを適用できませんでした。',
    'domainFilterLinuxTun': 'Linux の TUN とドメインフィルターは併用できません。',
    'bypassDomainsHint':
        'ホスト名、*.サフィックス、IP アドレス、CIDR 表記に対応します。'
        'プラットフォームが CIDR を解釈できない場合は、同等のワイルドカードに'
        '変換して書き込みます。',
    'bypassDomainsRestoreDefaults': '既定の項目を補完',
  },
  'ko': {
    'localProxy': '로컬 프록시',
    'localProxyDescription': '이 프록시를 사용하도록 설정한 앱의 트래픽만 전달합니다.',
    'domainFilter': '도메인 필터',
    'domainFilterDescription': 'ArcadiaPlus를 통과하는 새 연결을 호스트 이름으로 차단합니다. 프로필 없이도 작동합니다. IP 전용 트래픽과 시스템 프록시 예외는 통과할 수 있습니다.',
    'domainFilterPatternHint':
        'example.com은 해당 호스트에, *.example.com은 하위 도메인에도 일치합니다.',
    'domainFilterInvalid': '호스트 이름 또는 *.접미사를 입력하세요.',
    'domainFilterSaveFailed': '도메인 필터를 적용하지 못했습니다.',
    'domainFilterLinuxTun': 'Linux TUN과 도메인 필터는 동시에 사용할 수 없습니다.',
    'bypassDomainsHint':
        '호스트 이름, *.접미사 패턴, IP 주소, CIDR 블록을 모두 사용할 수 '
        '있습니다. 플랫폼이 CIDR을 해석하지 못하면 같은 의미의 와일드카드로 '
        '변환해 기록합니다.',
    'bypassDomainsRestoreDefaults': '기본 항목 추가',
  },
  'pt': {
    'localProxy': 'Proxy local',
    'localProxyDescription': 'Apenas os aplicativos configurados para usar este proxy enviam tráfego por ele.',
    'domainFilter': 'Filtragem de domínios',
    'domainFilterDescription': 'Bloqueia novas conexões a nomes correspondentes via ArcadiaPlus, mesmo sem perfil. O tráfego por IP e as exceções do proxy do sistema podem passar.',
    'domainFilterPatternHint': 'example.com corresponde a um host. *.example.com inclui também seus subdomínios.',
    'domainFilterInvalid': 'Digite um nome de host ou *.sufixo.',
    'domainFilterSaveFailed': 'Não foi possível aplicar o filtro de domínios.',
    'domainFilterLinuxTun':
        'O filtro de domínios e o modo TUN no Linux são incompatíveis.',
    'bypassDomainsHint':
        'Aceita nomes de host, padrões como *.sufixo, endereços e blocos '
        'CIDR; quando a plataforma não entende um bloco, recebe os curingas '
        'equivalentes.',
    'bypassDomainsRestoreDefaults': 'Adicionar padrões',
  },
  'ru': {
    'localProxy': 'Локальный прокси',
    'localProxyDescription': 'Через прокси проходит трафик только тех приложений, которые настроены на его использование.',
    'domainFilter': 'Фильтрация доменов',
    'domainFilterDescription': 'Блокирует новые подключения к указанным именам через ArcadiaPlus, в том числе без профиля. Трафик по IP и исключения системного прокси могут проходить.',
    'domainFilterPatternHint': 'example.com соответствует одному хосту. *.example.com включает его поддомены.',
    'domainFilterInvalid': 'Введите имя хоста или *.суффикс.',
    'domainFilterSaveFailed': 'Не удалось применить фильтр доменов.',
    'domainFilterLinuxTun': 'Фильтр доменов несовместим с режимом TUN в Linux.',
    'bypassDomainsHint':
        'Принимаются имена хостов, шаблоны вида *.суффикс, адреса и блоки '
        'CIDR; если платформа не умеет сравнивать блок, ей передаются '
        'эквивалентные маски.',
    'bypassDomainsRestoreDefaults': 'Добавить стандартные записи',
  },
  'zh_CN': {
    'localProxy': '本地代理',
    'localProxyDescription': '仅转发已配置使用此代理的应用流量。',
    'domainFilter': '域名过滤',
    'domainFilterDescription':
        '拦截经 ArcadiaPlus 发起、域名匹配的新连接，无需配置文件。仅使用 IP 或绕过系统代理的连接仍可能通过。',
    'domainFilterPatternHint': 'example.com 仅匹配该主机。*.example.com 还匹配其子域名。',
    'domainFilterInvalid': '请输入域名或 *.后缀。',
    'domainFilterSaveFailed': '无法应用域名过滤。',
    'domainFilterLinuxTun': 'Linux TUN 与域名过滤无法同时启用。',
    'bypassDomainsHint':
        '支持域名、*.后缀、IP 与 CIDR 网段；平台自身无法匹配网段时，会自动'
        '转换为等价的通配写法。',
    'bypassDomainsRestoreDefaults': '补齐默认项',
  },
  'zh_TW': {
    'localProxy': '本機代理',
    'localProxyDescription': '僅轉送已設定使用此代理的應用程式流量。',
    'domainFilter': '網域過濾',
    'domainFilterDescription':
        '封鎖經 ArcadiaPlus 發起且網域相符的新連線，無需設定檔。僅使用 IP 或繞過系統代理的連線仍可能通過。',
    'domainFilterPatternHint': 'example.com 只比對該主機。*.example.com 也比對其子網域。',
    'domainFilterInvalid': '請輸入網域或 *.後綴。',
    'domainFilterSaveFailed': '無法套用網域過濾。',
    'domainFilterLinuxTun': 'Linux TUN 與網域過濾無法同時啟用。',
    'bypassDomainsHint':
        '支援網域、*.後綴、IP 與 CIDR 網段；平台本身無法比對網段時，會自動'
        '轉換為等價的萬用字元寫法。',
    'bypassDomainsRestoreDefaults': '補齊預設項目',
  },
};

const Map<String, Map<String, String>> _aboutStrings = {
  'de': {
    'aboutTagline': 'Flutter-Oberfläche über einem Rust-Kern',
    'aboutDescription':
        'ArcadiaPlus ist ein plattformübergreifender Proxy-Client: Unter der '
        'Flutter-Oberfläche arbeitet der Rust-Kern corduit, der Konfigurationen '
        'im Clash-Format liest. Läuft auf Windows, macOS, Linux, Android und '
        'HarmonyOS.',
    'aboutRuntimeInfo': 'Laufzeit',
    'aboutPackageId': 'Anwendungs-ID',
    'aboutEngine': 'Proxy-Kern',
    'aboutBuildTarget': 'Build-Ziel',
    'aboutDartRuntime': 'Dart-Laufzeit',
    'aboutOperatingSystem': 'Betriebssystem',
    'aboutFeatureTun':
        'Zwei Wege für den Datenverkehr: Systemproxy und TUN-Adapter, je nach '
        'Plattform',
    'aboutFeatureSubscription':
        'Clash-Abos: YAML wird in die Engine-Konfiguration übersetzt, '
        'Regelsätze liegen lokal und werden regelmäßig erneuert',
    'aboutCopyrightHolder': 'Urheberrecht',
    'aboutViewLicense': 'Vollständige Lizenz lesen',
    'aboutLinks': 'Links',
    'aboutRepository': 'Quellcode',
    'aboutReleases': 'Veröffentlichungen',
    'aboutIssues': 'Fehler melden',
    'featureSpeed':
        'Rust-Kern: Weiterleitung mehrerer Protokolle, Verbindungsverfolgung '
        'und laufende Verkehrszählung',
    'featureRules':
        'Regel-, Global- und Direktmodus; ein Wechsel startet den Tunnel nicht '
        'neu',
    'featureDns':
        'DNS: konfigurierbare Upstreams, fake-IP oder redir-host, optional '
        'lokale rekursive Auflösung',
    'featurePlatform':
        'Windows, macOS, Linux, Android und HarmonyOS aus einer Codebasis',
    'featureTheme':
        'Material 3 mit dynamischen Farben, hell und dunkel, in elf Sprachen',
    'featureSecurity':
        'Abos, Regelsätze und Updates werden per TLS direkt von der Quelle '
        'geladen, ohne Zwischenstation',
  },
  'en': {
    'aboutTagline': 'A Flutter interface over a Rust core',
    'aboutDescription':
        "ArcadiaPlus is a cross-platform proxy client: a Flutter interface "
        'over corduit, a Rust engine that reads Clash-format profiles. It runs '
        'on Windows, macOS, Linux, Android and HarmonyOS.',
    'aboutRuntimeInfo': 'Runtime',
    'aboutPackageId': 'Application ID',
    'aboutEngine': 'Proxy engine',
    'aboutBuildTarget': 'Build target',
    'aboutDartRuntime': 'Dart runtime',
    'aboutOperatingSystem': 'Operating system',
    'aboutFeatureTun':
        'Two ways to take over traffic: the platform proxy and a TUN adapter',
    'aboutFeatureSubscription':
        'Clash subscriptions: YAML converted into engine configuration, rule '
        'sets cached locally and refreshed on a schedule',
    'aboutCopyrightHolder': 'Copyright',
    'aboutViewLicense': 'Read the full licence',
    'aboutLinks': 'Links',
    'aboutRepository': 'Source code',
    'aboutReleases': 'Releases',
    'aboutIssues': 'Issue tracker',
    'featureSpeed':
        'Rust core: multi-protocol forwarding, connection tracking and live '
        'traffic accounting',
    'featureRules':
        'Rule, global and direct routing modes; switching never restarts the '
        'tunnel',
    'featureDns':
        'DNS: configurable upstreams, fake-IP or redir-host, and an optional '
        'local recursive resolver',
    'featurePlatform':
        'Windows, macOS, Linux, Android and HarmonyOS from one code base',
    'featureTheme':
        'Material 3 with dynamic colour, light and dark, in eleven languages',
    'featureSecurity':
        'Subscriptions, rule sets and updates are fetched straight from their '
        'source over TLS, with nothing in between',
  },
  'es': {
    'aboutTagline': 'Interfaz Flutter sobre un núcleo Rust',
    'aboutDescription':
        'ArcadiaPlus es un cliente proxy multiplataforma: una interfaz Flutter '
        'sobre corduit, un motor Rust que lee perfiles en formato Clash. '
        'Funciona en Windows, macOS, Linux, Android y HarmonyOS.',
    'aboutRuntimeInfo': 'Entorno de ejecución',
    'aboutPackageId': 'ID de la aplicación',
    'aboutEngine': 'Motor proxy',
    'aboutBuildTarget': 'Destino de compilación',
    'aboutDartRuntime': 'Entorno de Dart',
    'aboutOperatingSystem': 'Sistema operativo',
    'aboutFeatureTun':
        'Dos formas de capturar el tráfico: el proxy del sistema y un adaptador '
        'TUN',
    'aboutFeatureSubscription':
        'Suscripciones Clash: el YAML se convierte en configuración del motor y '
        'los conjuntos de reglas se guardan en caché y se actualizan solos',
    'aboutCopyrightHolder': 'Derechos de autor',
    'aboutViewLicense': 'Leer la licencia completa',
    'aboutLinks': 'Enlaces',
    'aboutRepository': 'Código fuente',
    'aboutReleases': 'Versiones',
    'aboutIssues': 'Seguimiento de errores',
    'featureSpeed':
        'Núcleo Rust: reenvío multiprotocolo, seguimiento de conexiones y '
        'estadísticas de tráfico en vivo',
    'featureRules':
        'Modos regla, global y directo; cambiar de modo no reinicia el túnel',
    'featureDns':
        'DNS: servidores configurables, fake-IP o redir-host y resolución '
        'recursiva local opcional',
    'featurePlatform':
        'Windows, macOS, Linux, Android y HarmonyOS desde un mismo código',
    'featureTheme':
        'Material 3 con color dinámico, claro y oscuro, en once idiomas',
    'featureSecurity':
        'Las suscripciones, los conjuntos de reglas y las actualizaciones se '
        'descargan directamente del origen por TLS',
  },
  'fr': {
    'aboutTagline': 'Une interface Flutter sur un noyau Rust',
    'aboutDescription':
        'ArcadiaPlus est un client proxy multiplateforme : une interface '
        'Flutter posée sur corduit, un moteur Rust qui lit les profils au '
        'format Clash. Il fonctionne sur Windows, macOS, Linux, Android et '
        'HarmonyOS.',
    'aboutRuntimeInfo': 'Environnement',
    'aboutPackageId': 'Identifiant de l\'application',
    'aboutEngine': 'Moteur proxy',
    'aboutBuildTarget': 'Cible de compilation',
    'aboutDartRuntime': 'Environnement Dart',
    'aboutOperatingSystem': 'Système d\'exploitation',
    'aboutFeatureTun':
        'Deux façons de capturer le trafic : le proxy système et un adaptateur '
        'TUN',
    'aboutFeatureSubscription':
        'Abonnements Clash : le YAML est converti en configuration du moteur, '
        'les jeux de règles sont mis en cache et rafraîchis automatiquement',
    'aboutCopyrightHolder': 'Droits d\'auteur',
    'aboutViewLicense': 'Lire la licence complète',
    'aboutLinks': 'Liens',
    'aboutRepository': 'Code source',
    'aboutReleases': 'Versions publiées',
    'aboutIssues': 'Suivi des problèmes',
    'featureSpeed':
        'Noyau Rust : relais multiprotocole, suivi des connexions et comptage '
        'du trafic en direct',
    'featureRules':
        'Modes règle, global et direct ; en changer ne redémarre pas le tunnel',
    'featureDns':
        'DNS : serveurs configurables, fake-IP ou redir-host, résolution '
        'récursive locale en option',
    'featurePlatform':
        'Windows, macOS, Linux, Android et HarmonyOS depuis une seule base de '
        'code',
    'featureTheme':
        'Material 3 avec couleur dynamique, clair et sombre, en onze langues',
    'featureSecurity':
        'Abonnements, jeux de règles et mises à jour sont récupérés directement '
        'à la source en TLS, sans intermédiaire',
  },
  'it': {
    'aboutTagline': 'Interfaccia Flutter su un nucleo Rust',
    'aboutDescription':
        'ArcadiaPlus è un client proxy multipiattaforma: un\'interfaccia '
        'Flutter sopra corduit, un motore Rust che legge i profili in formato '
        'Clash. Funziona su Windows, macOS, Linux, Android e HarmonyOS.',
    'aboutRuntimeInfo': 'Ambiente di esecuzione',
    'aboutPackageId': 'ID applicazione',
    'aboutEngine': 'Motore proxy',
    'aboutBuildTarget': 'Destinazione di build',
    'aboutDartRuntime': 'Runtime Dart',
    'aboutOperatingSystem': 'Sistema operativo',
    'aboutFeatureTun':
        'Due modi per intercettare il traffico: il proxy di sistema e un '
        'adattatore TUN',
    'aboutFeatureSubscription':
        'Abbonamenti Clash: lo YAML diventa configurazione del motore, i set di '
        'regole restano in cache e si aggiornano da soli',
    'aboutCopyrightHolder': 'Copyright',
    'aboutViewLicense': 'Leggi la licenza completa',
    'aboutLinks': 'Collegamenti',
    'aboutRepository': 'Codice sorgente',
    'aboutReleases': 'Versioni',
    'aboutIssues': 'Segnalazioni',
    'featureSpeed':
        'Nucleo Rust: inoltro multi-protocollo, tracciamento delle connessioni '
        'e conteggio del traffico in tempo reale',
    'featureRules':
        'Modalità regola, globale e diretta; cambiare modalità non riavvia il '
        'tunnel',
    'featureDns':
        'DNS: server configurabili, fake-IP o redir-host e risoluzione '
        'ricorsiva locale opzionale',
    'featurePlatform': 'Windows, macOS, Linux, Android e HarmonyOS da un\'unica base di codice',
    'featureTheme':
        'Material 3 con colore dinamico, chiaro e scuro, in undici lingue',
    'featureSecurity':
        'Abbonamenti, set di regole e aggiornamenti vengono scaricati '
        'direttamente dalla fonte in TLS, senza intermediari',
  },
  'ja': {
    'aboutTagline': 'Flutter のインターフェースと Rust コア',
    'aboutDescription':
        'ArcadiaPlus はクロスプラットフォームのプロキシクライアントです。'
        'Flutter の画面の下で Clash 形式の設定を読む Rust エンジン corduit が'
        '動作し、Windows、macOS、Linux、Android、HarmonyOS で利用できます。',
    'aboutRuntimeInfo': '実行環境',
    'aboutPackageId': 'アプリケーション ID',
    'aboutEngine': 'プロキシエンジン',
    'aboutBuildTarget': 'ビルド対象',
    'aboutDartRuntime': 'Dart ランタイム',
    'aboutOperatingSystem': 'オペレーティングシステム',
    'aboutFeatureTun': '通信を引き受ける経路は2つ: システムプロキシと TUN アダプター',
    'aboutFeatureSubscription':
        'Clash 購読: YAML をエンジン設定に変換し、ルールセットをローカルに'
        '保管して定期的に更新します',
    'aboutCopyrightHolder': '著作権',
    'aboutViewLicense': 'ライセンス全文を表示',
    'aboutLinks': 'リンク',
    'aboutRepository': 'ソースコード',
    'aboutReleases': 'リリース',
    'aboutIssues': '不具合報告',
    'featureSpeed': 'Rust コア: 複数プロトコルの中継、接続の追跡、通信量のリアルタイム集計',
    'featureRules':
        'ルール・グローバル・ダイレクトの3モード。切り替えてもトンネルは'
        '再起動しません',
    'featureDns': 'DNS: 上流の設定、fake-IP と redir-host、任意のローカル再帰解決',
    'featurePlatform': 'Windows、macOS、Linux、Android、HarmonyOS を1つのコードで',
    'featureTheme': 'Material 3 の動的カラー、ライトとダーク、11 言語',
    'featureSecurity': '購読・ルールセット・更新はすべて TLS で取得元から直接読み込みます',
  },
  'ko': {
    'aboutTagline': 'Flutter 인터페이스와 Rust 코어',
    'aboutDescription':
        'ArcadiaPlus는 크로스 플랫폼 프록시 클라이언트입니다. Flutter 화면 '
        '아래에서 Clash 형식 설정을 읽는 Rust 엔진 corduit이 동작하며, '
        'Windows, macOS, Linux, Android, HarmonyOS에서 사용할 수 있습니다.',
    'aboutRuntimeInfo': '실행 환경',
    'aboutPackageId': '애플리케이션 ID',
    'aboutEngine': '프록시 엔진',
    'aboutBuildTarget': '빌드 대상',
    'aboutDartRuntime': 'Dart 런타임',
    'aboutOperatingSystem': '운영체제',
    'aboutFeatureTun': '트래픽을 넘겨받는 두 가지 경로: 시스템 프록시와 TUN 어댑터',
    'aboutFeatureSubscription':
        'Clash 구독: YAML을 엔진 설정으로 변환하고 규칙 세트를 로컬에 캐시해 '
        '주기적으로 갱신합니다',
    'aboutCopyrightHolder': '저작권',
    'aboutViewLicense': '라이선스 전문 보기',
    'aboutLinks': '링크',
    'aboutRepository': '소스 코드',
    'aboutReleases': '릴리스',
    'aboutIssues': '이슈 트래커',
    'featureSpeed': 'Rust 코어: 다중 프로토콜 중계, 연결 추적, 실시간 트래픽 집계',
    'featureRules':
        '규칙, 글로벌, 직접 라우팅 모드. 모드를 바꿔도 터널을 다시 시작하지 '
        '않습니다',
    'featureDns': 'DNS: 업스트림 설정, fake-IP와 redir-host, 선택적 로컬 재귀 해석',
    'featurePlatform': 'Windows, macOS, Linux, Android, HarmonyOS를 하나의 코드로',
    'featureTheme': 'Material 3 동적 색상, 라이트와 다크, 11개 언어',
    'featureSecurity': '구독, 규칙 세트, 업데이트는 모두 TLS로 원본에서 직접 가져옵니다',
  },
  'pt': {
    'aboutTagline': 'Interface Flutter sobre um núcleo Rust',
    'aboutDescription':
        'O ArcadiaPlus é um cliente proxy multiplataforma: uma interface '
        'Flutter sobre o corduit, um motor Rust que lê perfis no formato Clash. '
        'Funciona em Windows, macOS, Linux, Android e HarmonyOS.',
    'aboutRuntimeInfo': 'Ambiente',
    'aboutPackageId': 'ID do aplicativo',
    'aboutEngine': 'Motor proxy',
    'aboutBuildTarget': 'Destino da compilação',
    'aboutDartRuntime': 'Ambiente Dart',
    'aboutOperatingSystem': 'Sistema operacional',
    'aboutFeatureTun':
        'Duas formas de capturar o tráfego: o proxy do sistema e um adaptador '
        'TUN',
    'aboutFeatureSubscription':
        'Assinaturas Clash: o YAML vira configuração do motor, os conjuntos de '
        'regras ficam em cache local e são atualizados periodicamente',
    'aboutCopyrightHolder': 'Direitos autorais',
    'aboutViewLicense': 'Ler a licença completa',
    'aboutLinks': 'Links',
    'aboutRepository': 'Código-fonte',
    'aboutReleases': 'Versões',
    'aboutIssues': 'Relatar problemas',
    'featureSpeed':
        'Núcleo Rust: encaminhamento multiprotocolo, rastreio de conexões e '
        'contagem de tráfego ao vivo',
    'featureRules':
        'Modos regra, global e direto; trocar de modo não reinicia o túnel',
    'featureDns':
        'DNS: servidores configuráveis, fake-IP ou redir-host e resolução '
        'recursiva local opcional',
    'featurePlatform':
        'Windows, macOS, Linux, Android e HarmonyOS a partir de um só código',
    'featureTheme':
        'Material 3 com cor dinâmica, claro e escuro, em onze idiomas',
    'featureSecurity':
        'Assinaturas, conjuntos de regras e atualizações vêm direto da origem '
        'por TLS, sem intermediários',
  },
  'ru': {
    'aboutTagline': 'Интерфейс на Flutter и ядро на Rust',
    'aboutDescription':
        'ArcadiaPlus — кроссплатформенный прокси-клиент: интерфейс на Flutter '
        'и ядро corduit на Rust, которое читает конфигурации формата Clash. '
        'Работает на Windows, macOS, Linux, Android и HarmonyOS.',
    'aboutRuntimeInfo': 'Среда выполнения',
    'aboutPackageId': 'Идентификатор приложения',
    'aboutEngine': 'Прокси-ядро',
    'aboutBuildTarget': 'Цель сборки',
    'aboutDartRuntime': 'Среда Dart',
    'aboutOperatingSystem': 'Операционная система',
    'aboutFeatureTun':
        'Два способа перехвата трафика: системный прокси и адаптер TUN',
    'aboutFeatureSubscription':
        'Подписки Clash: YAML преобразуется в конфигурацию ядра, наборы правил '
        'хранятся локально и обновляются по расписанию',
    'aboutCopyrightHolder': 'Авторские права',
    'aboutViewLicense': 'Читать полную лицензию',
    'aboutLinks': 'Ссылки',
    'aboutRepository': 'Исходный код',
    'aboutReleases': 'Выпуски',
    'aboutIssues': 'Сообщить о проблеме',
    'featureSpeed':
        'Ядро на Rust: пересылка по многим протоколам, отслеживание соединений '
        'и подсчёт трафика в реальном времени',
    'featureRules':
        'Режимы «правила», «глобальный» и «напрямую»; смена режима не '
        'перезапускает туннель',
    'featureDns':
        'DNS: настраиваемые серверы, fake-IP или redir-host, необязательный '
        'локальный рекурсивный резолвер',
    'featurePlatform':
        'Windows, macOS, Linux, Android и HarmonyOS на одной кодовой базе',
    'featureTheme':
        'Material 3 с динамическим цветом, светлая и тёмная темы, одиннадцать '
        'языков',
    'featureSecurity':
        'Подписки, наборы правил и обновления загружаются напрямую из '
        'источника по TLS',
  },
  'zh_CN': {
    'aboutTagline': 'Flutter 界面，Rust 内核',
    'aboutDescription':
        'ArcadiaPlus 是一款跨平台代理客户端：Flutter 界面之下是 Rust 内核 '
        'corduit，负责解析 Clash 格式配置并转发流量。支持 Windows、macOS、'
        'Linux、Android 与 HarmonyOS。',
    'aboutRuntimeInfo': '运行信息',
    'aboutPackageId': '应用标识',
    'aboutEngine': '代理内核',
    'aboutBuildTarget': '构建目标',
    'aboutDartRuntime': 'Dart 运行时',
    'aboutOperatingSystem': '操作系统',
    'aboutFeatureTun': '两条接管流量的路径：系统代理与 TUN 虚拟网卡，按平台选择',
    'aboutFeatureSubscription': 'Clash 订阅：YAML 转换为引擎配置，规则集本地缓存并按周期自动更新',
    'aboutCopyrightHolder': '版权',
    'aboutViewLicense': '查看完整许可证',
    'aboutLinks': '相关链接',
    'aboutRepository': '源码仓库',
    'aboutReleases': '版本发布',
    'aboutIssues': '问题反馈',
    'featureSpeed': 'Rust 内核：多协议转发、连接跟踪与实时流量统计',
    'featureRules': '规则、全局、直连三种分流模式，切换时不会重启隧道',
    'featureDns': 'DNS：可配置上游、fake-IP 与 redir-host、可选的本地递归解析',
    'featurePlatform': 'Windows、macOS、Linux、Android 与 HarmonyOS 共用一套代码',
    'featureTheme': 'Material 3 动态取色，深浅色主题，十一种界面语言',
    'featureSecurity': '订阅、规则集与更新均通过 TLS 直连来源，不经过任何中转',
    'openSource': '源码可见',
    'openSourceDesc': 'PolyForm Noncommercial 1.0.0，非 OSI 开源许可',
  },
  'zh_TW': {
    'aboutTagline': 'Flutter 介面，Rust 核心',
    'aboutDescription':
        'ArcadiaPlus 是一款跨平台代理用戶端：Flutter 介面之下是 Rust 核心 '
        'corduit，負責解析 Clash 格式設定並轉送流量。支援 Windows、macOS、'
        'Linux、Android 與 HarmonyOS。',
    'aboutRuntimeInfo': '執行資訊',
    'aboutPackageId': '應用程式識別碼',
    'aboutEngine': '代理核心',
    'aboutBuildTarget': '建置目標',
    'aboutDartRuntime': 'Dart 執行環境',
    'aboutOperatingSystem': '作業系統',
    'aboutFeatureTun': '兩種接管流量的方式：系統代理與 TUN 虛擬網卡，依平台選擇',
    'aboutFeatureSubscription': 'Clash 訂閱：YAML 轉換為引擎設定，規則集快取於本機並依週期自動更新',
    'aboutCopyrightHolder': '版權',
    'aboutViewLicense': '檢視完整授權條款',
    'aboutLinks': '相關連結',
    'aboutRepository': '原始碼倉庫',
    'aboutReleases': '版本發佈',
    'aboutIssues': '問題回報',
    'featureSpeed': 'Rust 核心：多協定轉送、連線追蹤與即時流量統計',
    'featureRules': '規則、全局、直連三種分流模式，切換時不會重啟隧道',
    'featureDns': 'DNS：可設定上游、fake-IP 與 redir-host、可選的本機遞迴解析',
    'featurePlatform': 'Windows、macOS、Linux、Android 與 HarmonyOS 共用一套程式碼',
    'featureTheme': 'Material 3 動態取色，深淺色主題，十一種介面語言',
    'featureSecurity': '訂閱、規則集與更新皆以 TLS 直連來源，不經過任何中轉',
    'openSource': '原始碼可見',
    'openSourceDesc': 'PolyForm Noncommercial 1.0.0，非 OSI 開源授權',
  },
};

// =============================================================================
// German (Deutsch) - de
// =============================================================================
const Map<String, String> _deStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Einstellungen',
  'home': 'Startseite',
  'connections': 'Verbindungen',
  'connectionsShort': 'Verb.',
  'logs': 'Protokolle',
  'profiles': 'Profile',
  'requests': 'Anfragen',
  'tools': 'Werkzeuge',
  'dashboard': 'Dashboard',
  'proxies': 'Proxys',
  'serviceStatus': 'Dienststatus',
  'running': 'Läuft',
  'stopped': 'Gestoppt',
  'starting': 'Wird gestartet...',
  'stopping': 'Wird gestoppt...',
  'startService': 'Dienst starten',
  'stopService': 'Dienst stoppen',
  'restartService': 'Dienst neu starten',
  'serviceNotRunning': 'ArcadiaPlus-Dienst läuft nicht',
  'trafficStatistics': 'Datenverkehr-Statistik',
  'download': 'Download',
  'upload': 'Upload',
  'totalDownload': 'Gesamt-Download',
  'totalUpload': 'Gesamt-Upload',
  'downloadSpeed': 'Download-Geschwindigkeit',
  'uploadSpeed': 'Upload-Geschwindigkeit',
  'quickActions': 'Schnellaktionen',
  'ipCheck': 'IP-Prüfung',
  'reloadConfig': 'Konfiguration neu laden',
  'clearStats': 'Statistiken löschen',
  'testConfig': 'Konfiguration testen',
  'viewLogs': 'Protokolle anzeigen',
  'viewLogsDesc': 'Laufzeitprotokolle und Debug-Informationen anzeigen',
  'systemInformation': 'Systeminformationen',
  'platform': 'Plattform',
  'version': 'Version',
  'memory': 'Speicher',
  'cpuCores': 'CPU-Kerne',
  'about': 'Über',
  'appVersion': 'App-Version',
  'buildInfo': 'Build-Informationen',
  'appearance': 'Erscheinungsbild',
  'themeMode': 'Themenmodus',
  'themeStyle': 'Themenstil',
  'dynamicColors': 'Dynamische Farben',
  'useSystemAccentColors': 'Systemakzentfarben verwenden',
  'auto': 'Automatisch',
  'light': 'Hell',
  'dark': 'Dunkel',
  'theme': 'Thema',
  'themeColors': 'Themenfarben',
  'chooseTheme': 'Thema wählen',
  'service': 'Dienst',
  'logLevel': 'Protokollebene',
  'autoStart': 'Automatisch starten',
  'startOnBoot': 'Beim Start ausführen',
  'language': 'Sprache',
  'selectLanguage': 'Sprache auswählen',
  'systemDefault': 'Systemstandard',
  'system': 'System',
  'hapticFeedback': 'Haptisches Feedback',
  'hapticFeedbackDesc': 'Vibration bei Bedienung auslösen',
  'configuration': 'Konfiguration',
  'basicConfig': 'Grundkonfiguration',
  'basicConfigDesc': 'Port, Modus, Protokoll und andere Grundeinstellungen',
  'advancedConfig': 'Erweiterte Konfiguration',
  'rootCapture': 'Transparenter TCP-Proxy',
  'rootCaptureScope': 'Ersetzt das Android-VPN und erfasst nur neue IPv4-TCP-Verbindungen. IPv6 und UDP umgehen ArcadiaPlus.',
  'rootCleanupPending': 'Root-Bereinigung unvollständig',
  'rootCleanupRetry': 'Bereinigung wiederholen',
  'advancedConfigDesc':
      'TCP, Geschwindigkeitstest, Prozess und andere erweiterte Einstellungen',
  'dnsSettings': 'DNS-Einstellungen',
  'dnsSettingsDesc': 'DNS-Server, Fake-IP, Fallback usw.',
  'network': 'Netzwerk',
  'networkSettings': 'Netzwerkeinstellungen',
  'systemProxyTunUwp': 'Systemproxy, TUN, UWP-Loopback',
  'systemProxy': 'Systemproxy',
  'bypassDomains': 'Bypass-Domains',
  'bypassDomainsDesc': 'Nur wirksam, wenn Systemproxy aktiviert ist',
  'tunMode': 'TUN-Modus',
  'tunModeDesc': 'Erfordert Administratorrechte',
  'uwpLoopback': 'UWP-Loopback',
  'uwpLoopbackTool': 'UWP-Loopback-Tool',
  'uwpLoopbackToolDesc':
      'AppContainer-Apps den Zugriff auf den lokalen Proxy erlauben',
  'aboutUwpLoopback': 'Über UWP-Loopback',
  'uwpLoopbackExplain': 'Windows UWP-Apps können standardmäßig nicht auf lokale Proxys zugreifen.',
  'requiresAdmin': 'Dieser Vorgang erfordert Administratorrechte',
  'uwpToolUpdated': 'UWP-Loopback aktualisiert',
  'uwpToolFailed': 'UWP-Loopback konnte nicht geändert werden; ArcadiaPlus als Administrator ausführen',
  'enabled': 'Aktiviert',
  'disabled': 'Deaktiviert',
  'activeConnections': 'Aktive Verbindungen',
  'closeAll': 'Alle schließen',
  'closeConnection': 'Verbindung schließen',
  'noConnections': 'Keine aktiven Verbindungen',
  'serviceNotRunningTitle': 'Dienst nicht aktiv',
  'startServiceToViewConnections2':
      'Starten Sie den ArcadiaPlus-Dienst, um aktive Verbindungen anzuzeigen',
  'noActiveConnectionsTitle': 'Keine aktiven Verbindungen',
  'connectionsWillAppear2': 'Aktive Verbindungen werden hier angezeigt, wenn Daten durch den Proxy fließen',
  'totalUploadShort': 'Gesamt-Upload',
  'totalDownloadShort': 'Gesamt-Download',
  'cancel': 'Abbrechen',
  'confirm': 'Bestätigen',
  'save': 'Speichern',
  'delete': 'Löschen',
  'edit': 'Bearbeiten',
  'add': 'Hinzufügen',
  'refresh': 'Aktualisieren',
  'copy': 'Kopieren',
  'close': 'Schließen',
  'back': 'Zurück',
  'actions': 'Aktionen',
  'restartServiceDesc': 'ArcadiaPlus-Dienst neu starten',
  'resetSettings': 'Einstellungen zurücksetzen',
  'resetSettingsDesc': 'Alle Einstellungen auf Standard zurücksetzen',
  'disclaimer': 'Haftungsausschluss',
  'disclaimerDesc': 'Nutzungsbedingungen und rechtliche Hinweise',
  'disclaimerTitle': 'Nutzungsbedingungen',
  'disclaimerContent':
      'ArcadiaPlus ist ein Netzwerk-Proxy-Client und darf nur im Rahmen '
      'des für Sie geltenden Rechts eingesetzt werden. Sie sind selbst '
      'dafür verantwortlich, dass Ihre Nutzung lokales Recht, die '
      'Bedingungen genutzter Netzwerke sowie Export- und '
      'Sanktionsvorschriften einhält. Eine rechtswidrige Nutzung ist '
      'kein zulässiger Zweck und verstößt gegen die Lizenz. Soweit '
      'gesetzlich zulässig, übernehmen Autoren und Mitwirkende keine '
      'Haftung für Folgen, die Dritte durch eine rechtswidrige Nutzung '
      'dieser Software oder darauf aufbauender Werke verursachen.',
  'disclaimerWarning':
      'Die rechtswidrige Nutzung dieser Software verstößt gegen die '
      'Lizenz und kann rechtliche Folgen haben.',
  'understood': 'Verstanden',
  'aboutArcadiaPlus': 'Über ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'Erfahren Sie mehr über diese App',
  'aboutDescription': 'ArcadiaPlus ist ein moderner plattformübergreifender Proxy-Client, der mit Flutter und Rust entwickelt wurde.',
  'features': 'Funktionen',
  'featureSpeed': 'Hochleistungs-Rust-Kern',
  'featureTheme': 'Material You dynamische Farben',
  'featurePlatform': 'Plattformübergreifende Unterstützung',
  'featureSecurity': 'Mehrere Proxy-Protokolle',
  'featureRules': 'Flexible Routing-Regeln',
  'featureDns': 'Integrierter DNS-Server',
  'supportedProtocols': 'Unterstützte Protokolle',
  'openSource': 'Source-Available',
  'openSourceDesc': 'Entwickelt mit Flutter & Rust',
  'license': 'Lizenz',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'FEHLER',
  'warning': 'WARNUNG',
  'info': 'INFO',
  'debug': 'DEBUG',
  // IP Check
  'ipCopied': 'IP-Adresse kopiert',
  'proxyConnection': 'Proxy-Verbindung',
  'directConnection': 'Direkte Verbindung',
  'loading': 'Laden...',
  'networkRequestFailed': 'Netzwerkanfrage fehlgeschlagen',
  'ipAddress': 'IP-Adresse',
  'source': 'Quelle',
  'proxy': 'Proxy',
  'direct': 'Direkt',
  // Status
  'startingService': 'Dienst wird gestartet...',
  'arcadiaplusRunning': 'ArcadiaPlus läuft',
  'uptime': 'Laufzeit',
  // Traffic
  'realTimeTraffic': 'Echtzeit-Datenverkehr',
  'noData': 'Keine Daten',
  'total': 'Gesamt',
  // Home Screen
  'changeTheme': 'Thema ändern',
  'deviceModel': 'Gerätemodell',
  'cpuThreads': 'CPU-Threads',
  // Profiles
  'addProfile': 'Profil hinzufügen',
  'noProfiles': 'Keine Profile',
  'addProfileHint': 'Fügen Sie ein Profil hinzu, um zu beginnen',
  'lastUpdated': 'Zuletzt aktualisiert',
  'inUse': 'In Verwendung',
  'updateProfile': 'Profil aktualisieren',
  'editProfile': 'Profil bearbeiten',
  'deleteProfile': 'Profil löschen',
  'expiresOn': 'Läuft ab am',
  'importUrl': 'Von URL importieren',
  'importUrlDesc': 'Konfiguration von Abonnement-URL importieren',
  'importFile': 'Aus Datei importieren',
  'importFileDesc': 'Konfiguration aus lokaler Datei importieren',
  'importClipboard': 'Aus Zwischenablage importieren',
  'importClipboardDesc': 'Konfiguration aus Zwischenablage importieren',
  'profileName': 'Profilname',
  'profileNameHint': 'Profilnamen eingeben',
  'subscriptionUrl': 'Abonnement-URL',
  'import': 'Importieren',
  'deleteProfileConfirm': 'Möchten Sie dieses Profil wirklich löschen?',
  // Logs
  'logEntries': 'Protokolleinträge',
  'clearLogs': 'Protokolle löschen',
  'noLogs': 'Keine Protokolle',
  // Basic Config Screen
  'portSettings': 'Port-Einstellungen',
  'httpPort': 'HTTP-Port',
  'socksPort': 'SOCKS-Port',
  'mixedPort': 'Gemischter Port',
  'proxyMode': 'Proxy-Modus',
  'mode': 'Modus',
  'ruleMode': 'Regel',
  'globalProxy': 'Global',
  'ipv6': 'IPv6',
  'ipv6Support': 'IPv6-Unterstützung aktivieren',
  'allowLan': 'LAN erlauben',
  'allowLanEnabled': 'Aktiviert - Andere Geräte können sich verbinden',
  'allowLanDisabled': 'Deaktiviert - Nur lokal',
  'bindAddress': 'Bind-Adresse',
  'externalControl': 'Externe Steuerung',
  'externalController': 'Externer Controller',
  'controllerAddressHelp':
      'Beispiel: 127.0.0.1:9090. Jede Adresse erfordert einen Schlüssel.',
  'controllerInvalidAddress': 'Gültige IP-Adresse und Port eingeben',
  'controllerNeedsSecret': 'Deaktiviert · Gültiger Schlüssel erforderlich',
  'controllerSecretFormat':
      'Sichtbare ASCII-Zeichen ohne Leerzeichen verwenden',
  'notSet': 'Nicht gesetzt',
  'externalUi': 'Externe UI',
  'secret': 'Geheimnis',
  'ruleModeName': 'Regelmodus',
  'globalModeName': 'Globaler Modus',
  'directModeName': 'Direktmodus',
  'allIpv4Interfaces': 'Alle IPv4-Schnittstellen',
  'allIpv6Interfaces': 'Alle IPv6-Schnittstellen',
  'localhostIpv4': 'Nur Localhost IPv4',
  'localhostIpv6': 'Nur Localhost IPv6',
  'bindAddressInfo': 'Bind-Adresse Info',
  'currentAddress': 'Aktuelle Adresse',
  'bindAddressAutoDesc': 'Bind-Adresse wird automatisch bestimmt durch:',
  'yes': 'Ja',
  'no': 'Nein',
  'addressTable': 'Adresstabelle:',
  'understand': 'Verstanden',
  'lan': 'LAN',
  'validPortHint': 'Bitte geben Sie einen gültigen Port ein (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Bitte wählen Sie zuerst ein Profil',
  'goToProfiles': 'Zu Profilen gehen',
  'noProxies': 'Keine Proxys verfügbar',
  'noProxyNodes': 'Keine Proxy-Knoten in der Konfiguration gefunden',
  'proxyGroups': 'Proxy-Gruppen',
  'searchNodes': 'Knoten suchen',
  'noMatchingNodes': 'Keine passenden Knoten',
  'proxyPreviewNotice': 'Die Auswahl wird für die nächste Verbindung gespeichert. Laden Sie das Profil in die Engine, um die Latenz zu testen.',
  'nodes': 'Knoten',
  'latencyTest': 'Latenztest',
  'lowestLatency': 'Niedrigste Latenz',
  'notTested': 'N/A',
  'timeout': 'Zeitüberschreitung',
  'failed': 'Fehlgeschlagen',
  // Quick Actions
  'systemProxyEnabled': 'Systemproxy aktiviert',
  'systemProxyDisabled': 'Systemproxy deaktiviert',
  'enableSystemProxyFailed': 'Systemproxy konnte nicht aktiviert werden',
  'disableSystemProxyFailed': 'Systemproxy konnte nicht deaktiviert werden',
  'switchedTo': 'Gewechselt zu',
  'setSystemHttpSocksProxy': 'System HTTP/SOCKS Proxy setzen',
  'proxyModeDesc': 'Proxy-Modus Beschreibung',
  'ruleModeDesc': 'Datenverkehr basierend auf Regeln routen',
  'globalModeDesc':
      'Neue Verbindungen verwenden die in GLOBAL ausgewählte Route.',
  'settingSaveFailed': 'Die Einstellung konnte nicht gespeichert werden.',
  'vpnProxy': 'VPN-Proxy',
  'globalModeRunning': 'Globaler Proxy läuft',
  'ruleModeRunning': 'Regelmodus läuft',
  'smartRouting': 'Intelligentes Routing',
  'allProxy': 'Alles Proxy',
  'recommended': 'Empfohlen',
  'rustInitErrorTitle': 'Initialisierungsfehler',
  'rustInitErrorMessage': 'Die native Kernbibliothek konnte nicht geladen werden. ArcadiaPlus kann ohne sie nicht gestartet werden.',
  'rustInitErrorDetails': 'Fehlerdetails',
  'rustInitErrorAffectedFeatures': 'Betroffene Funktionen',
  'rustInitErrorFeatureVpn': '• VPN-Verbindung',
  'rustInitErrorFeatureProxy': '• Proxy-Funktion',
  'rustInitErrorFeatureProfiles': '• Profilaktivierung',
  'rustInitErrorSuggestions': 'Vorschläge',
  'rustInitErrorSuggestion1': '• App neu starten',
  'rustInitErrorSuggestion2': '• Neueste Version neu installieren',
  'rustInitErrorSuggestion3': '• Gerätekompatibilität prüfen',
  'rustInitErrorRetry': 'Erneut versuchen',
  'rustInitErrorContinue': 'Trotzdem fortfahren',
};

// =============================================================================
// English - en
// =============================================================================
const Map<String, String> _enStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Settings',
  'home': 'Home',
  'connections': 'Connections',
  'connectionsShort': 'Conn.',
  'logs': 'Logs',
  'profiles': 'Profiles',
  'requests': 'Requests',
  'tools': 'Tools',
  'dashboard': 'Dashboard',
  'proxies': 'Proxies',
  'serviceStatus': 'Service Status',
  'running': 'Running',
  'stopped': 'Stopped',
  'starting': 'Starting...',
  'stopping': 'Stopping...',
  'startService': 'Start Service',
  'stopService': 'Stop Service',
  'restartService': 'Restart Service',
  'serviceNotRunning': 'ArcadiaPlus service is not running',
  'trafficStatistics': 'Traffic Statistics',
  'download': 'Download',
  'upload': 'Upload',
  'totalDownload': 'Total Download',
  'totalUpload': 'Total Upload',
  'downloadSpeed': 'Download Speed',
  'uploadSpeed': 'Upload Speed',
  'quickActions': 'Quick Actions',
  'ipCheck': 'IP Check',
  'reloadConfig': 'Reload Config',
  'clearStats': 'Clear Stats',
  'testConfig': 'Test Config',
  'viewLogs': 'View Logs',
  'viewLogsDesc': 'View runtime logs and debug information',
  'systemInformation': 'System Information',
  'platform': 'Platform',
  'version': 'Version',
  'memory': 'Memory',
  'cpuCores': 'CPU Cores',
  'about': 'About',
  'appVersion': 'App Version',
  'buildInfo': 'Build Info',
  'appearance': 'Appearance',
  'themeMode': 'Theme Mode',
  'themeStyle': 'Theme Style',
  'dynamicColors': 'Dynamic Colors',
  'useSystemAccentColors': 'Use system accent colors',
  'auto': 'Auto',
  'light': 'Light',
  'dark': 'Dark',
  'theme': 'Theme',
  'themeColors': 'Theme Colors',
  'chooseTheme': 'Choose Theme',
  'service': 'Service',
  'logLevel': 'Log Level',
  'autoStart': 'Auto Start',
  'startOnBoot': 'Start on Boot',
  'language': 'Language',
  'selectLanguage': 'Select Language',
  'systemDefault': 'System Default',
  'system': 'System',
  'hapticFeedback': 'Haptic Feedback',
  'hapticFeedbackDesc': 'Trigger vibration on operation',
  'configuration': 'Configuration',
  'basicConfig': 'Basic Config',
  'basicConfigDesc': 'Port, mode, log and other basic settings',
  'advancedConfig': 'Advanced Config',
  'rootCapture': 'Transparent TCP capture',
  'rootCaptureScope': 'Replaces Android VPN and captures only new IPv4 TCP connections. IPv6 and UDP bypass ArcadiaPlus.',
  'rootCleanupPending': 'Root cleanup incomplete',
  'rootCleanupRetry': 'Retry cleanup',
  'advancedConfigDesc': 'TCP, speed test, process and other advanced settings',
  'dnsSettings': 'DNS Settings',
  'dnsSettingsDesc': 'DNS server, Fake-IP, Fallback, etc.',
  'network': 'Network',
  'networkSettings': 'Network Settings',
  'systemProxyTunUwp': 'System Proxy, TUN, UWP Loopback',
  'systemProxy': 'System Proxy',
  'bypassDomains': 'Bypass Domains',
  'bypassDomainsDesc': 'Only effective when system proxy is enabled',
  'tunMode': 'TUN Mode',
  'tunModeDesc': 'Requires administrator privileges',
  'uwpLoopback': 'UWP Loopback',
  'uwpLoopbackTool': 'UWP Loopback Tool',
  'uwpLoopbackToolDesc': 'Allow AppContainer apps to reach the local proxy',
  'aboutUwpLoopback': 'About UWP Loopback',
  'uwpLoopbackExplain': 'Windows UWP apps cannot access local proxy by default. After enabling UWP loopback exemption, these apps can access network through local proxy.',
  'requiresAdmin': 'This operation requires administrator privileges',
  'uwpToolUpdated': 'UWP loopback updated',
  'uwpToolFailed': 'UWP loopback change failed; run ArcadiaPlus as administrator and try again',
  'enabled': 'Enabled',
  'disabled': 'Disabled',
  'activeConnections': 'Active Connections',
  'closeAll': 'Close All',
  'closeConnection': 'Close Connection',
  'noConnections': 'No active connections',
  'serviceNotRunningTitle': 'Service Not Running',
  'startServiceToViewConnections2':
      'Start ArcadiaPlus service to view active connections',
  'noActiveConnectionsTitle': 'No Active Connections',
  'connectionsWillAppear2':
      'Active connections will appear here when data flows through the proxy',
  'totalUploadShort': 'Total Upload',
  'totalDownloadShort': 'Total Download',
  'cancel': 'Cancel',
  'confirm': 'Confirm',
  'save': 'Save',
  'delete': 'Delete',
  'edit': 'Edit',
  'add': 'Add',
  'refresh': 'Refresh',
  'copy': 'Copy',
  'close': 'Close',
  'back': 'Back',
  'actions': 'Actions',
  'restartServiceDesc': 'Restart ArcadiaPlus service',
  'resetSettings': 'Reset Settings',
  'resetSettingsDesc': 'Reset all settings to default',
  'disclaimer': 'Disclaimer',
  'disclaimerDesc': 'Terms of use and legal notices',
  'disclaimerTitle': 'Terms of Use',
  'disclaimerContent':
      'ArcadiaPlus is a network proxy client that may be used only where '
      'the law allows. You are responsible for keeping your use '
      'compliant with local law, the terms of the networks you rely '
      'on, and applicable export-control and sanctions rules. Unlawful '
      'use is not a permitted purpose and violates the license. As far '
      'as the law allows, the authors and contributors accept no '
      'liability for consequences caused by anyone using this software, '
      'or a work based on it, to break the law.',
  'disclaimerWarning':
      'Using this software to break the law violates the license and '
      'can carry legal consequences.',
  'understood': 'Understood',
  'aboutArcadiaPlus': 'About ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'Learn more about this app',
  'aboutDescription': 'ArcadiaPlus is a modern cross-platform proxy client built with Flutter and Rust. It provides a beautiful Material You interface and powerful proxy features.',
  'features': 'Features',
  'featureSpeed': 'High-performance Rust core',
  'featureTheme': 'Material You dynamic colors',
  'featurePlatform': 'Cross-platform support',
  'featureSecurity': 'Multiple proxy protocols',
  'featureRules': 'Flexible routing rules',
  'featureDns': 'Built-in DNS server',
  'supportedProtocols': 'Supported Protocols',
  'openSource': 'Source Available',
  'openSourceDesc': 'Built with Flutter & Rust',
  'license': 'License',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'ERROR',
  'warning': 'WARNING',
  'info': 'INFO',
  'debug': 'DEBUG',
  // IP Check
  'ipCopied': 'IP address copied',
  'proxyConnection': 'Proxy Connection',
  'directConnection': 'Direct Connection',
  'loading': 'Loading...',
  'networkRequestFailed': 'Network request failed',
  'ipAddress': 'IP Address',
  'source': 'Source',
  'proxy': 'Proxy',
  'direct': 'Direct',
  // Status
  'startingService': 'Starting service...',
  'arcadiaplusRunning': 'ArcadiaPlus is running',
  'uptime': 'Uptime',
  // Traffic
  'realTimeTraffic': 'Real-time Traffic',
  'noData': 'No data',
  'total': 'Total',
  // Home Screen
  'changeTheme': 'Change Theme',
  'deviceModel': 'Device Model',
  'cpuThreads': 'CPU Threads',
  // Profiles
  'addProfile': 'Add Profile',
  'noProfiles': 'No Profiles',
  'addProfileHint': 'Add a profile to get started',
  'lastUpdated': 'Last Updated',
  'inUse': 'In Use',
  'updateProfile': 'Update Profile',
  'editProfile': 'Edit Profile',
  'deleteProfile': 'Delete Profile',
  'expiresOn': 'Expires On',
  'importUrl': 'Import from URL',
  'importUrlDesc': 'Import configuration from subscription URL',
  'importFile': 'Import from File',
  'importFileDesc': 'Import configuration from local file',
  'importClipboard': 'Import from Clipboard',
  'importClipboardDesc': 'Import configuration from clipboard',
  'profileName': 'Profile Name',
  'profileNameHint': 'Enter profile name',
  'subscriptionUrl': 'Subscription URL',
  'import': 'Import',
  'deleteProfileConfirm': 'Are you sure you want to delete this profile?',
  // Logs
  'logEntries': 'log entries',
  'clearLogs': 'Clear Logs',
  'noLogs': 'No logs',
  // Basic Config Screen
  'portSettings': 'Port Settings',
  'httpPort': 'HTTP Port',
  'socksPort': 'SOCKS Port',
  'mixedPort': 'Mixed Port',
  'proxyMode': 'Proxy Mode',
  'mode': 'Mode',
  'ruleMode': 'Rule',
  'globalProxy': 'Global',
  'ipv6': 'IPv6',
  'ipv6Support': 'Enable IPv6 support',
  'allowLan': 'Allow LAN',
  'allowLanEnabled': 'Enabled - Other devices can connect',
  'allowLanDisabled': 'Disabled - Local only',
  'bindAddress': 'Bind Address',
  'externalControl': 'External Control',
  'externalController': 'External Controller',
  'controllerAddressHelp':
      'Example: 127.0.0.1:9090. Every address requires a secret.',
  'controllerInvalidAddress': 'Enter an IP address and a valid port',
  'controllerNeedsSecret': 'Disabled · A valid secret is required',
  'controllerSecretFormat': 'Use visible ASCII characters without spaces',
  'notSet': 'Not set',
  'externalUi': 'External UI',
  'secret': 'Secret',
  'ruleModeName': 'Rule Mode',
  'globalModeName': 'Global Mode',
  'directModeName': 'Direct Mode',
  'allIpv4Interfaces': 'All IPv4 interfaces',
  'allIpv6Interfaces': 'All IPv6 interfaces',
  'localhostIpv4': 'Localhost IPv4 only',
  'localhostIpv6': 'Localhost IPv6 only',
  'bindAddressInfo': 'Bind Address Info',
  'currentAddress': 'Current Address',
  'bindAddressAutoDesc': 'Bind address is automatically determined by:',
  'yes': 'Yes',
  'no': 'No',
  'addressTable': 'Address Table:',
  'understand': 'Understand',
  'lan': 'LAN',
  'validPortHint': 'Please enter a valid port (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Please select a profile first',
  'goToProfiles': 'Go to Profiles',
  'noProxies': 'No proxies available',
  'noProxyNodes': 'No proxy nodes found in config',
  'proxyGroups': 'Proxy Groups',
  'searchNodes': 'Search nodes',
  'noMatchingNodes': 'No matching nodes',
  'proxyPreviewNotice': 'Selections are saved for the next connection. Load the profile into the engine to test latency.',
  'nodes': 'nodes',
  'latencyTest': 'Latency Test',
  'lowestLatency': 'Lowest latency',
  'notTested': 'N/A',
  'timeout': 'Timeout',
  'failed': 'Failed',
  'settingSaveFailed': 'Could not save this setting.',
  // Quick Actions
  'systemProxyEnabled': 'System proxy enabled',
  'systemProxyDisabled': 'System proxy disabled',
  'enableSystemProxyFailed': 'Failed to enable system proxy',
  'disableSystemProxyFailed': 'Failed to disable system proxy',
  'switchedTo': 'Switched to',
  'setSystemHttpSocksProxy': 'Set system HTTP/SOCKS proxy',
  'proxyModeDesc': 'Proxy Mode Description',
  'ruleModeDesc':
      'Each connection uses the first matching rule in the active profile.',
  'globalModeDesc': 'New connections use the outbound selected in GLOBAL.',
  'vpnProxy': 'VPN Proxy',
  'globalModeRunning': 'Global proxy running',
  'ruleModeRunning': 'Rule mode running',
  'smartRouting': 'Smart Routing',
  'allProxy': 'All Proxy',
  'recommended': 'Recommended',
  // Advanced Config Screen
  'tcpSettings': 'TCP Settings',
  'tcpKeepAlive': 'TCP Keep-Alive',
  'tcpKeepAliveInterval': 'TCP Keep-Alive Interval',
  'tcpConcurrent': 'TCP Concurrent',
  'tcpConcurrentDesc': 'Enable TCP concurrent connections',
  'speedTestSettings': 'Speed Test Settings',
  'speedTestUrl': 'Speed Test URL',
  'unifiedDelay': 'Unified Delay',
  'unifiedDelayDesc': 'Use unified delay calculation',
  'appendSystemDns': 'Append System DNS',
  'appendSystemDnsDesc': 'Append system DNS to nameserver',
  'processRelated': 'Process Related',
  'findProcess': 'Find Process',
  'findProcessDesc': 'Enable process name matching rules',
  'seconds': 's',
  // DNS Settings Screen
  'basicSettings': 'Basic Settings',
  'overrideDns': 'Override DNS',
  'overrideDnsDesc': 'Override system DNS when enabled',
  'dnsStatus': 'DNS Status',
  'listenAddress': 'Listen Address',
  'hostsSettings': 'Hosts Settings',
  'advancedSettings': 'Advanced Settings',
  'dnsMode': 'DNS Mode',
  'normalMode': 'Normal Mode',
  'fakeIpMode': 'Fake-IP Mode',
  'dnsServers': 'DNS Servers',
  'servers': 'servers',
  'fallbackServers': 'Fallback Servers',
  'nameservers': 'Nameservers',
  'addNewItem': 'Add new item...',
  'noDataYet': 'No data yet',
  // Rust Init Error Dialog
  'rustInitErrorTitle': 'Initialization Error',
  'rustInitErrorMessage':
      'The native core failed to load. ArcadiaPlus cannot start without it.',
  'rustInitErrorDetails': 'Error details',
  'rustInitErrorAffectedFeatures': 'Affected Features',
  'rustInitErrorFeatureVpn': '• VPN connection',
  'rustInitErrorFeatureProxy': '• Proxy functionality',
  'rustInitErrorFeatureProfiles': '• Profile activation',
  'rustInitErrorSuggestions': 'Suggestions',
  'rustInitErrorSuggestion1': '• Restart the app',
  'rustInitErrorSuggestion2': '• Update to the latest version',
  'rustInitErrorSuggestion3': '• Check device compatibility',
  'rustInitErrorRetry': 'Retry',
  'rustInitErrorContinue': 'Continue Anyway',
};

// =============================================================================
// Spanish (Español) - es
// =============================================================================
const Map<String, String> _esStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Configuración',
  'home': 'Inicio',
  'connections': 'Conexiones',
  'connectionsShort': 'Conex.',
  'logs': 'Registros',
  'profiles': 'Perfiles',
  'requests': 'Solicitudes',
  'tools': 'Herramientas',
  'dashboard': 'Panel',
  'proxies': 'Proxies',
  'serviceStatus': 'Estado del servicio',
  'running': 'Ejecutando',
  'stopped': 'Detenido',
  'starting': 'Iniciando...',
  'stopping': 'Deteniendo...',
  'startService': 'Iniciar servicio',
  'stopService': 'Detener servicio',
  'restartService': 'Reiniciar servicio',
  'serviceNotRunning': 'El servicio ArcadiaPlus no está ejecutándose',
  'trafficStatistics': 'Estadísticas de tráfico',
  'download': 'Descarga',
  'upload': 'Subida',
  'totalDownload': 'Descarga total',
  'totalUpload': 'Subida total',
  'downloadSpeed': 'Velocidad de descarga',
  'uploadSpeed': 'Velocidad de subida',
  'quickActions': 'Acciones rápidas',
  'ipCheck': 'Verificar IP',
  'reloadConfig': 'Recargar configuración',
  'clearStats': 'Limpiar estadísticas',
  'testConfig': 'Probar configuración',
  'viewLogs': 'Ver registros',
  'viewLogsDesc': 'Ver registros de ejecución e información de depuración',
  'systemInformation': 'Información del sistema',
  'platform': 'Plataforma',
  'version': 'Versión',
  'memory': 'Memoria',
  'cpuCores': 'Núcleos de CPU',
  'about': 'Acerca de',
  'appVersion': 'Versión de la app',
  'buildInfo': 'Información de compilación',
  'appearance': 'Apariencia',
  'themeMode': 'Modo de tema',
  'themeStyle': 'Estilo de tema',
  'dynamicColors': 'Colores dinámicos',
  'useSystemAccentColors': 'Usar colores de acento del sistema',
  'auto': 'Automático',
  'light': 'Claro',
  'dark': 'Oscuro',
  'theme': 'Tema',
  'themeColors': 'Colores del tema',
  'chooseTheme': 'Elegir tema',
  'service': 'Servicio',
  'logLevel': 'Nivel de registro',
  'autoStart': 'Inicio automático',
  'startOnBoot': 'Iniciar al arrancar',
  'language': 'Idioma',
  'selectLanguage': 'Seleccionar idioma',
  'systemDefault': 'Predeterminado del sistema',
  'system': 'Sistema',
  'hapticFeedback': 'Retroalimentación háptica',
  'hapticFeedbackDesc': 'Activar vibración al operar',
  'configuration': 'Configuración',
  'basicConfig': 'Configuración básica',
  'basicConfigDesc': 'Puerto, modo, registro y otras configuraciones básicas',
  'advancedConfig': 'Configuración avanzada',
  'rootCapture': 'Captura transparente de TCP',
  'rootCaptureScope': 'Sustituye la VPN de Android y solo captura conexiones TCP nuevas sobre IPv4. IPv6 y UDP no pasan por ArcadiaPlus.',
  'rootCleanupPending': 'Limpieza de root incompleta',
  'rootCleanupRetry': 'Reintentar limpieza',
  'advancedConfigDesc':
      'TCP, prueba de velocidad, proceso y otras configuraciones avanzadas',
  'dnsSettings': 'Configuración DNS',
  'dnsSettingsDesc': 'Servidor DNS, Fake-IP, Fallback, etc.',
  'network': 'Red',
  'networkSettings': 'Configuración de red',
  'systemProxyTunUwp': 'Proxy del sistema, TUN, Loopback UWP',
  'systemProxy': 'Proxy del sistema',
  'bypassDomains': 'Dominios de bypass',
  'bypassDomainsDesc':
      'Solo efectivo cuando el proxy del sistema está habilitado',
  'tunMode': 'Modo TUN',
  'tunModeDesc': 'Requiere privilegios de administrador',
  'uwpLoopback': 'Loopback UWP',
  'uwpLoopbackTool': 'Herramienta de loopback UWP',
  'uwpLoopbackToolDesc':
      'Permitir que las aplicaciones AppContainer usen el proxy local',
  'aboutUwpLoopback': 'Acerca del loopback UWP',
  'uwpLoopbackExplain': 'Las aplicaciones UWP de Windows no pueden acceder al proxy local por defecto.',
  'requiresAdmin': 'Esta operación requiere privilegios de administrador',
  'uwpToolUpdated': 'Loopback UWP actualizado',
  'uwpToolFailed': 'No se pudo cambiar el loopback UWP; ejecuta ArcadiaPlus como administrador',
  'enabled': 'Habilitado',
  'disabled': 'Deshabilitado',
  'activeConnections': 'Conexiones activas',
  'closeAll': 'Cerrar todo',
  'closeConnection': 'Cerrar conexión',
  'noConnections': 'Sin conexiones activas',
  'serviceNotRunningTitle': 'Servicio no ejecutándose',
  'startServiceToViewConnections2':
      'Inicie el servicio ArcadiaPlus para ver las conexiones activas',
  'noActiveConnectionsTitle': 'Sin conexiones activas',
  'connectionsWillAppear2': 'Las conexiones activas aparecerán aquí cuando los datos fluyan a través del proxy',
  'totalUploadShort': 'Subida total',
  'totalDownloadShort': 'Descarga total',
  'cancel': 'Cancelar',
  'confirm': 'Confirmar',
  'save': 'Guardar',
  'delete': 'Eliminar',
  'edit': 'Editar',
  'add': 'Añadir',
  'refresh': 'Actualizar',
  'copy': 'Copiar',
  'close': 'Cerrar',
  'back': 'Atrás',
  'actions': 'Acciones',
  'restartServiceDesc': 'Reiniciar servicio ArcadiaPlus',
  'resetSettings': 'Restablecer configuración',
  'resetSettingsDesc':
      'Restablecer toda la configuración a los valores predeterminados',
  'disclaimer': 'Descargo de responsabilidad',
  'disclaimerDesc': 'Términos de uso y avisos legales',
  'disclaimerTitle': 'Términos de uso',
  'disclaimerContent':
      'ArcadiaPlus es un cliente proxy de red que solo puede usarse donde '
      'la ley lo permita. Eres responsable de que tu uso cumpla la '
      'legislación local, las condiciones de las redes que utilices y '
      'las normas aplicables de control de exportaciones y sanciones. '
      'El uso ilícito no es un fin permitido y supone un incumplimiento '
      'de la licencia. En la medida en que la ley lo permita, los '
      'autores y colaboradores no asumen responsabilidad por las '
      'consecuencias del uso ilícito de este software o de una obra '
      'derivada por parte de terceros.',
  'disclaimerWarning':
      'Usar este software para infringir la ley incumple la licencia y '
      'puede acarrear consecuencias legales.',
  'understood': 'Entendido',
  'aboutArcadiaPlus': 'Acerca de ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'Más información sobre esta aplicación',
  'aboutDescription': 'ArcadiaPlus es un cliente proxy multiplataforma moderno construido con Flutter y Rust.',
  'features': 'Características',
  'featureSpeed': 'Núcleo Rust de alto rendimiento',
  'featureTheme': 'Colores dinámicos Material You',
  'featurePlatform': 'Soporte multiplataforma',
  'featureSecurity': 'Múltiples protocolos de proxy',
  'featureRules': 'Reglas de enrutamiento flexibles',
  'featureDns': 'Servidor DNS integrado',
  'supportedProtocols': 'Protocolos soportados',
  'openSource': 'Código disponible',
  'openSourceDesc': 'Construido con Flutter y Rust',
  'license': 'Licencia',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'ERROR',
  'warning': 'ADVERTENCIA',
  'info': 'INFO',
  'debug': 'DEBUG',
  // IP Check
  'ipCopied': 'Dirección IP copiada',
  'proxyConnection': 'Conexión proxy',
  'directConnection': 'Conexión directa',
  'loading': 'Cargando...',
  'networkRequestFailed': 'Solicitud de red fallida',
  'ipAddress': 'Dirección IP',
  'source': 'Fuente',
  'proxy': 'Proxy',
  'direct': 'Directo',
  // Status
  'startingService': 'Iniciando servicio...',
  'arcadiaplusRunning': 'ArcadiaPlus está ejecutándose',
  'uptime': 'Tiempo de actividad',
  // Traffic
  'realTimeTraffic': 'Tráfico en tiempo real',
  'noData': 'Sin datos',
  'total': 'Total',
  // Home Screen
  'changeTheme': 'Cambiar tema',
  'deviceModel': 'Modelo de dispositivo',
  'cpuThreads': 'Hilos de CPU',
  // Profiles
  'addProfile': 'Añadir perfil',
  'noProfiles': 'Sin perfiles',
  'addProfileHint': 'Añade un perfil para comenzar',
  'lastUpdated': 'Última actualización',
  'inUse': 'En uso',
  'updateProfile': 'Actualizar perfil',
  'editProfile': 'Editar perfil',
  'deleteProfile': 'Eliminar perfil',
  'expiresOn': 'Expira el',
  'importUrl': 'Importar desde URL',
  'importUrlDesc': 'Importar configuración desde URL de suscripción',
  'importFile': 'Importar desde archivo',
  'importFileDesc': 'Importar configuración desde archivo local',
  'importClipboard': 'Importar desde portapapeles',
  'importClipboardDesc': 'Importar configuración desde portapapeles',
  'profileName': 'Nombre del perfil',
  'profileNameHint': 'Ingrese nombre del perfil',
  'subscriptionUrl': 'URL de suscripción',
  'import': 'Importar',
  'deleteProfileConfirm': '¿Está seguro de que desea eliminar este perfil?',
  // Logs
  'logEntries': 'entradas de registro',
  'clearLogs': 'Borrar registros',
  'noLogs': 'Sin registros',
  // Basic Config Screen
  'portSettings': 'Configuración de puertos',
  'httpPort': 'Puerto HTTP',
  'socksPort': 'Puerto SOCKS',
  'mixedPort': 'Puerto mixto',
  'proxyMode': 'Modo proxy',
  'mode': 'Modo',
  'ruleMode': 'Regla',
  'globalProxy': 'Global',
  'ipv6': 'IPv6',
  'ipv6Support': 'Habilitar soporte IPv6',
  'allowLan': 'Permitir LAN',
  'allowLanEnabled': 'Habilitado - Otros dispositivos pueden conectarse',
  'allowLanDisabled': 'Deshabilitado - Solo local',
  'bindAddress': 'Dirección de enlace',
  'externalControl': 'Control externo',
  'externalController': 'Controlador externo',
  'controllerAddressHelp':
      'Ejemplo: 127.0.0.1:9090. Cada dirección requiere una clave.',
  'controllerInvalidAddress': 'Introduzca una dirección IP y un puerto válidos',
  'controllerNeedsSecret': 'Desactivado · Se requiere una clave válida',
  'controllerSecretFormat': 'Use caracteres ASCII visibles sin espacios',
  'notSet': 'No configurado',
  'externalUi': 'UI externa',
  'secret': 'Secreto',
  'ruleModeName': 'Modo regla',
  'globalModeName': 'Modo global',
  'directModeName': 'Modo directo',
  'allIpv4Interfaces': 'Todas las interfaces IPv4',
  'allIpv6Interfaces': 'Todas las interfaces IPv6',
  'localhostIpv4': 'Solo localhost IPv4',
  'localhostIpv6': 'Solo localhost IPv6',
  'bindAddressInfo': 'Info de dirección de enlace',
  'currentAddress': 'Dirección actual',
  'bindAddressAutoDesc':
      'La dirección de enlace se determina automáticamente por:',
  'yes': 'Sí',
  'no': 'No',
  'addressTable': 'Tabla de direcciones:',
  'understand': 'Entendido',
  'lan': 'LAN',
  'validPortHint': 'Por favor ingrese un puerto válido (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Por favor seleccione un perfil primero',
  'goToProfiles': 'Ir a perfiles',
  'noProxies': 'No hay proxies disponibles',
  'noProxyNodes': 'No se encontraron nodos proxy en la configuración',
  'proxyGroups': 'Grupos de proxy',
  'searchNodes': 'Buscar nodos',
  'noMatchingNodes': 'No hay nodos coincidentes',
  'proxyPreviewNotice': 'La selección se guarda para la próxima conexión. Carga el perfil en el motor para probar la latencia.',
  'nodes': 'nodos',
  'latencyTest': 'Prueba de latencia',
  'lowestLatency': 'Menor latencia',
  'notTested': 'N/A',
  'timeout': 'Tiempo agotado',
  'failed': 'Fallido',
  // Quick Actions
  'systemProxyEnabled': 'Proxy del sistema habilitado',
  'systemProxyDisabled': 'Proxy del sistema deshabilitado',
  'enableSystemProxyFailed': 'Error al habilitar proxy del sistema',
  'disableSystemProxyFailed': 'Error al deshabilitar proxy del sistema',
  'switchedTo': 'Cambiado a',
  'setSystemHttpSocksProxy': 'Configurar proxy HTTP/SOCKS del sistema',
  'proxyModeDesc': 'Descripción del modo proxy',
  'ruleModeDesc': 'Enrutar tráfico basado en reglas',
  'globalModeDesc':
      'Las conexiones nuevas usan la salida seleccionada en GLOBAL.',
  'settingSaveFailed': 'No se pudo guardar este ajuste.',
  'vpnProxy': 'Proxy VPN',
  'globalModeRunning': 'Proxy global ejecutándose',
  'ruleModeRunning': 'Modo regla ejecutándose',
  'smartRouting': 'Enrutamiento inteligente',
  'allProxy': 'Todo proxy',
  'recommended': 'Recomendado',
  'rustInitErrorTitle': 'Error de inicialización',
  'rustInitErrorMessage': 'No se pudo cargar el núcleo nativo. ArcadiaPlus no puede iniciarse sin él.',
  'rustInitErrorDetails': 'Detalles del error',
  'rustInitErrorAffectedFeatures': 'Funciones afectadas',
  'rustInitErrorFeatureVpn': '• Conexión VPN',
  'rustInitErrorFeatureProxy': '• Función de proxy',
  'rustInitErrorFeatureProfiles': '• Activación de perfiles',
  'rustInitErrorSuggestions': 'Sugerencias',
  'rustInitErrorSuggestion1': '• Reinicia la aplicación',
  'rustInitErrorSuggestion2': '• Reinstala la versión más reciente',
  'rustInitErrorSuggestion3': '• Comprueba la compatibilidad del dispositivo',
  'rustInitErrorRetry': 'Reintentar',
  'rustInitErrorContinue': 'Continuar de todos modos',
};

// =============================================================================
// French (Français) - fr
// =============================================================================
const Map<String, String> _frStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Paramètres',
  'home': 'Accueil',
  'connections': 'Connexions',
  'connectionsShort': 'Conn.',
  'logs': 'Journaux',
  'profiles': 'Profils',
  'requests': 'Requêtes',
  'tools': 'Outils',
  'dashboard': 'Tableau de bord',
  'proxies': 'Proxies',
  'serviceStatus': 'État du service',
  'running': 'En cours',
  'stopped': 'Arrêté',
  'starting': 'Démarrage...',
  'stopping': 'Arrêt...',
  'startService': 'Démarrer le service',
  'stopService': 'Arrêter le service',
  'restartService': 'Redémarrer le service',
  'serviceNotRunning': 'Le service ArcadiaPlus ne fonctionne pas',
  'trafficStatistics': 'Statistiques de trafic',
  'download': 'Téléchargement',
  'upload': 'Envoi',
  'totalDownload': 'Téléchargement total',
  'totalUpload': 'Envoi total',
  'downloadSpeed': 'Vitesse de téléchargement',
  'uploadSpeed': 'Vitesse d\'envoi',
  'quickActions': 'Actions rapides',
  'ipCheck': 'Vérification IP',
  'reloadConfig': 'Recharger la configuration',
  'clearStats': 'Effacer les statistiques',
  'testConfig': 'Tester la configuration',
  'viewLogs': 'Voir les journaux',
  'viewLogsDesc':
      'Voir les journaux d\'exécution et les informations de débogage',
  'systemInformation': 'Informations système',
  'platform': 'Plateforme',
  'version': 'Version',
  'memory': 'Mémoire',
  'cpuCores': 'Cœurs CPU',
  'about': 'À propos',
  'appVersion': 'Version de l\'app',
  'buildInfo': 'Informations de build',
  'appearance': 'Apparence',
  'themeMode': 'Mode de thème',
  'themeStyle': 'Style de thème',
  'dynamicColors': 'Couleurs dynamiques',
  'useSystemAccentColors': 'Utiliser les couleurs d\'accent du système',
  'auto': 'Automatique',
  'light': 'Clair',
  'dark': 'Sombre',
  'theme': 'Thème',
  'themeColors': 'Couleurs du thème',
  'chooseTheme': 'Choisir le thème',
  'service': 'Service',
  'logLevel': 'Niveau de journal',
  'autoStart': 'Démarrage automatique',
  'startOnBoot': 'Démarrer au démarrage',
  'language': 'Langue',
  'selectLanguage': 'Sélectionner la langue',
  'systemDefault': 'Par défaut du système',
  'system': 'Système',
  'hapticFeedback': 'Retour haptique',
  'hapticFeedbackDesc': 'Déclencher une vibration lors de l\'opération',
  'configuration': 'Configuration',
  'basicConfig': 'Configuration de base',
  'basicConfigDesc': 'Port, mode, journal et autres paramètres de base',
  'advancedConfig': 'Configuration avancée',
  'rootCapture': 'Capture TCP transparente',
  'rootCaptureScope': 'Remplace le VPN Android et ne capture que les nouvelles connexions TCP sur IPv4. IPv6 et UDP contournent ArcadiaPlus.',
  'rootCleanupPending': 'Nettoyage du mode root incomplet',
  'rootCleanupRetry': 'Réessayer le nettoyage',
  'advancedConfigDesc':
      'TCP, test de vitesse, processus et autres paramètres avancés',
  'dnsSettings': 'Paramètres DNS',
  'dnsSettingsDesc': 'Serveur DNS, Fake-IP, Fallback, etc.',
  'network': 'Réseau',
  'networkSettings': 'Paramètres réseau',
  'systemProxyTunUwp': 'Proxy système, TUN, Loopback UWP',
  'systemProxy': 'Proxy système',
  'bypassDomains': 'Domaines de contournement',
  'bypassDomainsDesc':
      'Effectif uniquement lorsque le proxy système est activé',
  'tunMode': 'Mode TUN',
  'tunModeDesc': 'Nécessite des privilèges administrateur',
  'uwpLoopback': 'Loopback UWP',
  'uwpLoopbackTool': 'Outil de loopback UWP',
  'uwpLoopbackToolDesc':
      'Autoriser les applications AppContainer à accéder au proxy local',
  'aboutUwpLoopback': 'À propos du loopback UWP',
  'uwpLoopbackExplain': 'Les applications UWP Windows ne peuvent pas accéder au proxy local par défaut.',
  'requiresAdmin': 'Cette opération nécessite des privilèges administrateur',
  'uwpToolUpdated': 'Loopback UWP mis à jour',
  'uwpToolFailed': 'Échec de la modification du loopback UWP ; exécutez ArcadiaPlus en administrateur',
  'enabled': 'Activé',
  'disabled': 'Désactivé',
  'activeConnections': 'Connexions actives',
  'closeAll': 'Tout fermer',
  'closeConnection': 'Fermer la connexion',
  'noConnections': 'Aucune connexion active',
  'serviceNotRunningTitle': 'Service non actif',
  'startServiceToViewConnections2':
      'Démarrez le service ArcadiaPlus pour voir les connexions actives',
  'noActiveConnectionsTitle': 'Aucune connexion active',
  'connectionsWillAppear2': 'Les connexions actives apparaîtront ici lorsque les données passeront par le proxy',
  'totalUploadShort': 'Envoi total',
  'totalDownloadShort': 'Téléchargement total',
  'cancel': 'Annuler',
  'confirm': 'Confirmer',
  'save': 'Enregistrer',
  'delete': 'Supprimer',
  'edit': 'Modifier',
  'add': 'Ajouter',
  'refresh': 'Actualiser',
  'copy': 'Copier',
  'close': 'Fermer',
  'back': 'Retour',
  'actions': 'Actions',
  'restartServiceDesc': 'Redémarrer le service ArcadiaPlus',
  'resetSettings': 'Réinitialiser les paramètres',
  'resetSettingsDesc': 'Réinitialiser tous les paramètres par défaut',
  'disclaimer': 'Avertissement',
  'disclaimerDesc': 'Conditions d\'utilisation et mentions légales',
  'disclaimerTitle': 'Conditions d\'utilisation',
  'disclaimerContent':
      'ArcadiaPlus est un client proxy réseau qui ne peut être utilisé '
      'que là où la loi le permet. Il vous appartient de veiller à ce '
      'que votre usage respecte la législation locale, les conditions '
      'des réseaux que vous utilisez ainsi que les règles applicables '
      'en matière de contrôle des exportations et de sanctions. Un '
      'usage illicite n\'est pas un objectif autorisé et constitue une '
      'violation de la licence. Dans la mesure permise par la loi, les '
      'auteurs et contributeurs déclinent toute responsabilité quant '
      'aux conséquences d\'un usage illicite de ce logiciel, ou d\'une '
      'œuvre dérivée, par des tiers.',
  'disclaimerWarning':
      'Utiliser ce logiciel pour enfreindre la loi viole la licence et '
      'peut entraîner des conséquences juridiques.',
  'understood': 'Compris',
  'aboutArcadiaPlus': 'À propos d\'ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'En savoir plus sur cette application',
  'aboutDescription': 'ArcadiaPlus est un client proxy multiplateforme moderne construit avec Flutter et Rust.',
  'features': 'Fonctionnalités',
  'featureSpeed': 'Noyau Rust haute performance',
  'featureTheme': 'Couleurs dynamiques Material You',
  'featurePlatform': 'Support multiplateforme',
  'featureSecurity': 'Plusieurs protocoles de proxy',
  'featureRules': 'Règles de routage flexibles',
  'featureDns': 'Serveur DNS intégré',
  'supportedProtocols': 'Protocoles supportés',
  'openSource': 'Source disponible',
  'openSourceDesc': 'Construit avec Flutter et Rust',
  'license': 'Licence',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'ERREUR',
  'warning': 'AVERTISSEMENT',
  'info': 'INFO',
  'debug': 'DEBUG',
  // IP Check
  'ipCopied': 'Adresse IP copiée',
  'proxyConnection': 'Connexion proxy',
  'directConnection': 'Connexion directe',
  'loading': 'Chargement...',
  'networkRequestFailed': 'Échec de la requête réseau',
  'ipAddress': 'Adresse IP',
  'source': 'Source',
  'proxy': 'Proxy',
  'direct': 'Direct',
  // Status
  'startingService': 'Démarrage du service...',
  'arcadiaplusRunning': 'ArcadiaPlus est en cours d\'exécution',
  'uptime': 'Temps de fonctionnement',
  // Traffic
  'realTimeTraffic': 'Trafic en temps réel',
  'noData': 'Aucune donnée',
  'total': 'Total',
  // Home Screen
  'changeTheme': 'Changer de thème',
  'deviceModel': 'Modèle d\'appareil',
  'cpuThreads': 'Threads CPU',
  // Profiles
  'addProfile': 'Ajouter un profil',
  'noProfiles': 'Aucun profil',
  'addProfileHint': 'Ajoutez un profil pour commencer',
  'lastUpdated': 'Dernière mise à jour',
  'inUse': 'En cours d\'utilisation',
  'updateProfile': 'Mettre à jour le profil',
  'editProfile': 'Modifier le profil',
  'deleteProfile': 'Supprimer le profil',
  'expiresOn': 'Expire le',
  'importUrl': 'Importer depuis URL',
  'importUrlDesc': 'Importer la configuration depuis l\'URL d\'abonnement',
  'importFile': 'Importer depuis un fichier',
  'importFileDesc': 'Importer la configuration depuis un fichier local',
  'importClipboard': 'Importer depuis le presse-papiers',
  'importClipboardDesc': 'Importer la configuration depuis le presse-papiers',
  'profileName': 'Nom du profil',
  'profileNameHint': 'Entrez le nom du profil',
  'subscriptionUrl': 'URL d\'abonnement',
  'import': 'Importer',
  'deleteProfileConfirm': 'Êtes-vous sûr de vouloir supprimer ce profil?',
  // Logs
  'logEntries': 'entrées de journal',
  'clearLogs': 'Effacer les journaux',
  'noLogs': 'Aucun journal',
  // Basic Config Screen
  'portSettings': 'Paramètres de port',
  'httpPort': 'Port HTTP',
  'socksPort': 'Port SOCKS',
  'mixedPort': 'Port mixte',
  'proxyMode': 'Mode proxy',
  'mode': 'Mode',
  'ruleMode': 'Règle',
  'globalProxy': 'Global',
  'ipv6': 'IPv6',
  'ipv6Support': 'Activer le support IPv6',
  'allowLan': 'Autoriser LAN',
  'allowLanEnabled': 'Activé - D\'autres appareils peuvent se connecter',
  'allowLanDisabled': 'Désactivé - Local uniquement',
  'bindAddress': 'Adresse de liaison',
  'externalControl': 'Contrôle externe',
  'externalController': 'Contrôleur externe',
  'controllerAddressHelp':
      'Exemple : 127.0.0.1:9090. Chaque adresse exige une clé.',
  'controllerInvalidAddress': 'Saisissez une adresse IP et un port valides',
  'controllerNeedsSecret': 'Désactivé · Clé valide requise',
  'controllerSecretFormat':
      'Utilisez des caractères ASCII visibles sans espaces',
  'notSet': 'Non défini',
  'externalUi': 'UI externe',
  'secret': 'Secret',
  'ruleModeName': 'Mode règle',
  'globalModeName': 'Mode global',
  'directModeName': 'Mode direct',
  'allIpv4Interfaces': 'Toutes les interfaces IPv4',
  'allIpv6Interfaces': 'Toutes les interfaces IPv6',
  'localhostIpv4': 'Localhost IPv4 uniquement',
  'localhostIpv6': 'Localhost IPv6 uniquement',
  'bindAddressInfo': 'Info adresse de liaison',
  'currentAddress': 'Adresse actuelle',
  'bindAddressAutoDesc':
      'L\'adresse de liaison est déterminée automatiquement par:',
  'yes': 'Oui',
  'no': 'Non',
  'addressTable': 'Table d\'adresses:',
  'understand': 'Compris',
  'lan': 'LAN',
  'validPortHint': 'Veuillez entrer un port valide (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Veuillez d\'abord sélectionner un profil',
  'goToProfiles': 'Aller aux profils',
  'noProxies': 'Aucun proxy disponible',
  'noProxyNodes': 'Aucun nœud proxy trouvé dans la configuration',
  'proxyGroups': 'Groupes de proxy',
  'searchNodes': 'Rechercher des nœuds',
  'noMatchingNodes': 'Aucun nœud correspondant',
  'proxyPreviewNotice': 'La sélection est enregistrée pour la prochaine connexion. Chargez le profil dans le moteur pour tester la latence.',
  'nodes': 'nœuds',
  'latencyTest': 'Test de latence',
  'lowestLatency': 'Latence minimale',
  'notTested': 'N/A',
  'timeout': 'Délai dépassé',
  'failed': 'Échoué',
  // Quick Actions
  'systemProxyEnabled': 'Proxy système activé',
  'systemProxyDisabled': 'Proxy système désactivé',
  'enableSystemProxyFailed': 'Échec de l\'activation du proxy système',
  'disableSystemProxyFailed': 'Échec de la désactivation du proxy système',
  'switchedTo': 'Basculé vers',
  'setSystemHttpSocksProxy': 'Définir le proxy HTTP/SOCKS système',
  'proxyModeDesc': 'Description du mode proxy',
  'ruleModeDesc': 'Router le trafic selon les règles',
  'globalModeDesc':
      'Les nouvelles connexions utilisent la sortie sélectionnée dans GLOBAL.',
  'settingSaveFailed': 'Impossible d’enregistrer ce paramètre.',
  'vpnProxy': 'Proxy VPN',
  'globalModeRunning': 'Proxy global en cours',
  'ruleModeRunning': 'Mode règle en cours',
  'smartRouting': 'Routage intelligent',
  'allProxy': 'Tout proxy',
  'recommended': 'Recommandé',
  'rustInitErrorTitle': "Erreur d'initialisation",
  'rustInitErrorMessage': 'Le cœur natif n’a pas pu être chargé. ArcadiaPlus ne peut pas démarrer sans lui.',
  'rustInitErrorDetails': "Détails de l'erreur",
  'rustInitErrorAffectedFeatures': 'Fonctions affectées',
  'rustInitErrorFeatureVpn': '• Connexion VPN',
  'rustInitErrorFeatureProxy': '• Fonction de proxy',
  'rustInitErrorFeatureProfiles': '• Activation des profils',
  'rustInitErrorSuggestions': 'Suggestions',
  'rustInitErrorSuggestion1': '• Redémarrez l’application',
  'rustInitErrorSuggestion2': '• Réinstallez la dernière version',
  'rustInitErrorSuggestion3': '• Vérifiez la compatibilité de l’appareil',
  'rustInitErrorRetry': 'Réessayer',
  'rustInitErrorContinue': 'Continuer quand même',
};

// =============================================================================
// Italian (Italiano) - it
// =============================================================================
const Map<String, String> _itStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Impostazioni',
  'home': 'Home',
  'connections': 'Connessioni',
  'connectionsShort': 'Conn.',
  'logs': 'Log',
  'profiles': 'Profili',
  'requests': 'Richieste',
  'tools': 'Strumenti',
  'dashboard': 'Dashboard',
  'proxies': 'Proxy',
  'serviceStatus': 'Stato del servizio',
  'running': 'In esecuzione',
  'stopped': 'Fermato',
  'starting': 'Avvio...',
  'stopping': 'Arresto...',
  'startService': 'Avvia servizio',
  'stopService': 'Ferma servizio',
  'restartService': 'Riavvia servizio',
  'serviceNotRunning': 'Il servizio ArcadiaPlus non è in esecuzione',
  'trafficStatistics': 'Statistiche traffico',
  'download': 'Download',
  'upload': 'Upload',
  'totalDownload': 'Download totale',
  'totalUpload': 'Upload totale',
  'downloadSpeed': 'Velocità download',
  'uploadSpeed': 'Velocità upload',
  'quickActions': 'Azioni rapide',
  'ipCheck': 'Verifica IP',
  'reloadConfig': 'Ricarica configurazione',
  'clearStats': 'Cancella statistiche',
  'testConfig': 'Testa configurazione',
  'viewLogs': 'Visualizza log',
  'viewLogsDesc': 'Visualizza log di runtime e informazioni di debug',
  'systemInformation': 'Informazioni di sistema',
  'platform': 'Piattaforma',
  'version': 'Versione',
  'memory': 'Memoria',
  'cpuCores': 'Core CPU',
  'about': 'Info',
  'appVersion': 'Versione app',
  'buildInfo': 'Info build',
  'appearance': 'Aspetto',
  'themeMode': 'Modalità tema',
  'themeStyle': 'Stile tema',
  'dynamicColors': 'Colori dinamici',
  'useSystemAccentColors': 'Usa colori di accento del sistema',
  'auto': 'Automatico',
  'light': 'Chiaro',
  'dark': 'Scuro',
  'theme': 'Tema',
  'themeColors': 'Colori tema',
  'chooseTheme': 'Scegli tema',
  'service': 'Servizio',
  'logLevel': 'Livello log',
  'autoStart': 'Avvio automatico',
  'startOnBoot': 'Avvia all\'avvio',
  'language': 'Lingua',
  'selectLanguage': 'Seleziona lingua',
  'systemDefault': 'Predefinito di sistema',
  'system': 'Sistema',
  'hapticFeedback': 'Feedback aptico',
  'hapticFeedbackDesc': 'Attiva vibrazione durante l\'operazione',
  'configuration': 'Configurazione',
  'basicConfig': 'Configurazione base',
  'basicConfigDesc': 'Porta, modalità, log e altre impostazioni di base',
  'advancedConfig': 'Configurazione avanzata',
  'rootCapture': 'Acquisizione TCP trasparente',
  'rootCaptureScope': 'Sostituisce la VPN di Android e intercetta solo le nuove connessioni TCP su IPv4. IPv6 e UDP non passano per ArcadiaPlus.',
  'rootCleanupPending': 'Pulizia della modalità root incompleta',
  'rootCleanupRetry': 'Riprova la pulizia',
  'advancedConfigDesc':
      'TCP, test velocità, processo e altre impostazioni avanzate',
  'dnsSettings': 'Impostazioni DNS',
  'dnsSettingsDesc': 'Server DNS, Fake-IP, Fallback, ecc.',
  'network': 'Rete',
  'networkSettings': 'Impostazioni di rete',
  'systemProxyTunUwp': 'Proxy di sistema, TUN, Loopback UWP',
  'systemProxy': 'Proxy di sistema',
  'bypassDomains': 'Domini bypass',
  'bypassDomainsDesc': 'Efficace solo quando il proxy di sistema è abilitato',
  'tunMode': 'Modalità TUN',
  'tunModeDesc': 'Richiede privilegi di amministratore',
  'uwpLoopback': 'Loopback UWP',
  'uwpLoopbackTool': 'Strumento loopback UWP',
  'uwpLoopbackToolDesc':
      'Consenti alle app AppContainer di raggiungere il proxy locale',
  'aboutUwpLoopback': 'Info su loopback UWP',
  'uwpLoopbackExplain': 'Le app UWP di Windows non possono accedere al proxy locale per impostazione predefinita.',
  'requiresAdmin': 'Questa operazione richiede privilegi di amministratore',
  'uwpToolUpdated': 'Loopback UWP aggiornato',
  'uwpToolFailed': 'Modifica del loopback UWP non riuscita; esegui ArcadiaPlus come amministratore',
  'enabled': 'Abilitato',
  'disabled': 'Disabilitato',
  'activeConnections': 'Connessioni attive',
  'closeAll': 'Chiudi tutto',
  'closeConnection': 'Chiudi connessione',
  'noConnections': 'Nessuna connessione attiva',
  'serviceNotRunningTitle': 'Servizio non attivo',
  'startServiceToViewConnections2':
      'Avvia il servizio ArcadiaPlus per visualizzare le connessioni attive',
  'noActiveConnectionsTitle': 'Nessuna connessione attiva',
  'connectionsWillAppear2': 'Le connessioni attive appariranno qui quando i dati passeranno attraverso il proxy',
  'totalUploadShort': 'Upload totale',
  'totalDownloadShort': 'Download totale',
  'cancel': 'Annulla',
  'confirm': 'Conferma',
  'save': 'Salva',
  'delete': 'Elimina',
  'edit': 'Modifica',
  'add': 'Aggiungi',
  'refresh': 'Aggiorna',
  'copy': 'Copia',
  'close': 'Chiudi',
  'back': 'Indietro',
  'actions': 'Azioni',
  'restartServiceDesc': 'Riavvia il servizio ArcadiaPlus',
  'resetSettings': 'Ripristina impostazioni',
  'resetSettingsDesc': 'Ripristina tutte le impostazioni ai valori predefiniti',
  'disclaimer': 'Disclaimer',
  'disclaimerDesc': 'Termini di utilizzo e avvisi legali',
  'disclaimerTitle': 'Termini di utilizzo',
  'disclaimerContent':
      'ArcadiaPlus è un client proxy di rete che può essere usato solo '
      'dove la legge lo consente. Sei responsabile della conformità '
      'del tuo uso alla legislazione locale, ai termini delle reti che '
      'utilizzi e alle norme applicabili in materia di controllo delle '
      'esportazioni e sanzioni. L\'uso illecito non è uno scopo '
      'consentito e costituisce una violazione della licenza. Nei '
      'limiti consentiti dalla legge, autori e contributori non '
      'assumono responsabilità per le conseguenze di un uso illecito '
      'di questo software o di un\'opera derivata da parte di terzi.',
  'disclaimerWarning':
      'Usare questo software per violare la legge infrange la licenza '
      'e può comportare conseguenze legali.',
  'understood': 'Capito',
  'aboutArcadiaPlus': 'Info su ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'Scopri di più su questa app',
  'aboutDescription': 'ArcadiaPlus è un client proxy multipiattaforma moderno costruito con Flutter e Rust.',
  'features': 'Funzionalità',
  'featureSpeed': 'Core Rust ad alte prestazioni',
  'featureTheme': 'Colori dinamici Material You',
  'featurePlatform': 'Supporto multipiattaforma',
  'featureSecurity': 'Protocolli proxy multipli',
  'featureRules': 'Regole di routing flessibili',
  'featureDns': 'Server DNS integrato',
  'supportedProtocols': 'Protocolli supportati',
  'openSource': 'Sorgente disponibile',
  'openSourceDesc': 'Costruito con Flutter e Rust',
  'license': 'Licenza',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'ERRORE',
  'warning': 'AVVISO',
  'info': 'INFO',
  'debug': 'DEBUG',
  // IP Check
  'ipCopied': 'Indirizzo IP copiato',
  'proxyConnection': 'Connessione proxy',
  'directConnection': 'Connessione diretta',
  'loading': 'Caricamento...',
  'networkRequestFailed': 'Richiesta di rete fallita',
  'ipAddress': 'Indirizzo IP',
  'source': 'Fonte',
  'proxy': 'Proxy',
  'direct': 'Diretto',
  // Status
  'startingService': 'Avvio del servizio...',
  'arcadiaplusRunning': 'ArcadiaPlus è in esecuzione',
  'uptime': 'Tempo di attività',
  // Traffic
  'realTimeTraffic': 'Traffico in tempo reale',
  'noData': 'Nessun dato',
  'total': 'Totale',
  // Home Screen
  'changeTheme': 'Cambia tema',
  'deviceModel': 'Modello dispositivo',
  'cpuThreads': 'Thread CPU',
  // Profiles
  'addProfile': 'Aggiungi profilo',
  'noProfiles': 'Nessun profilo',
  'addProfileHint': 'Aggiungi un profilo per iniziare',
  'lastUpdated': 'Ultimo aggiornamento',
  'inUse': 'In uso',
  'updateProfile': 'Aggiorna profilo',
  'editProfile': 'Modifica profilo',
  'deleteProfile': 'Elimina profilo',
  'expiresOn': 'Scade il',
  'importUrl': 'Importa da URL',
  'importUrlDesc': 'Importa configurazione da URL di abbonamento',
  'importFile': 'Importa da file',
  'importFileDesc': 'Importa configurazione da file locale',
  'importClipboard': 'Importa da appunti',
  'importClipboardDesc': 'Importa configurazione dagli appunti',
  'profileName': 'Nome profilo',
  'profileNameHint': 'Inserisci nome profilo',
  'subscriptionUrl': 'URL abbonamento',
  'import': 'Importa',
  'deleteProfileConfirm': 'Sei sicuro di voler eliminare questo profilo?',
  // Logs
  'logEntries': 'voci di registro',
  'clearLogs': 'Cancella log',
  'noLogs': 'Nessun log',
  // Basic Config Screen
  'portSettings': 'Impostazioni porta',
  'httpPort': 'Porta HTTP',
  'socksPort': 'Porta SOCKS',
  'mixedPort': 'Porta mista',
  'proxyMode': 'Modalità proxy',
  'mode': 'Modalità',
  'ruleMode': 'Regola',
  'globalProxy': 'Globale',
  'ipv6': 'IPv6',
  'ipv6Support': 'Abilita supporto IPv6',
  'allowLan': 'Consenti LAN',
  'allowLanEnabled': 'Abilitato - Altri dispositivi possono connettersi',
  'allowLanDisabled': 'Disabilitato - Solo locale',
  'bindAddress': 'Indirizzo di binding',
  'externalControl': 'Controllo esterno',
  'externalController': 'Controller esterno',
  'controllerAddressHelp':
      'Esempio: 127.0.0.1:9090. Ogni indirizzo richiede una chiave.',
  'controllerInvalidAddress': 'Inserire un indirizzo IP e una porta validi',
  'controllerNeedsSecret': 'Disattivato · Chiave valida richiesta',
  'controllerSecretFormat': 'Usare caratteri ASCII visibili senza spazi',
  'notSet': 'Non impostato',
  'externalUi': 'UI esterna',
  'secret': 'Segreto',
  'ruleModeName': 'Modalità regola',
  'globalModeName': 'Modalità globale',
  'directModeName': 'Modalità diretta',
  'allIpv4Interfaces': 'Tutte le interfacce IPv4',
  'allIpv6Interfaces': 'Tutte le interfacce IPv6',
  'localhostIpv4': 'Solo localhost IPv4',
  'localhostIpv6': 'Solo localhost IPv6',
  'bindAddressInfo': 'Info indirizzo di binding',
  'currentAddress': 'Indirizzo attuale',
  'bindAddressAutoDesc':
      'L\'indirizzo di binding è determinato automaticamente da:',
  'yes': 'Sì',
  'no': 'No',
  'addressTable': 'Tabella indirizzi:',
  'understand': 'Capito',
  'lan': 'LAN',
  'validPortHint': 'Inserisci una porta valida (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Seleziona prima un profilo',
  'goToProfiles': 'Vai ai profili',
  'noProxies': 'Nessun proxy disponibile',
  'noProxyNodes': 'Nessun nodo proxy trovato nella configurazione',
  'proxyGroups': 'Gruppi proxy',
  'searchNodes': 'Cerca nodi',
  'noMatchingNodes': 'Nessun nodo corrispondente',
  'proxyPreviewNotice': 'La selezione viene salvata per la prossima connessione. Carica il profilo nel motore per testare la latenza.',
  'nodes': 'nodi',
  'latencyTest': 'Test latenza',
  'lowestLatency': 'Latenza minima',
  'notTested': 'N/A',
  'timeout': 'Timeout',
  'failed': 'Fallito',
  // Quick Actions
  'systemProxyEnabled': 'Proxy di sistema abilitato',
  'systemProxyDisabled': 'Proxy di sistema disabilitato',
  'enableSystemProxyFailed': 'Impossibile abilitare il proxy di sistema',
  'disableSystemProxyFailed': 'Impossibile disabilitare il proxy di sistema',
  'switchedTo': 'Passato a',
  'setSystemHttpSocksProxy': 'Imposta proxy HTTP/SOCKS di sistema',
  'proxyModeDesc': 'Descrizione modalità proxy',
  'ruleModeDesc': 'Instrada il traffico in base alle regole',
  'globalModeDesc':
      'Le nuove connessioni usano l’uscita selezionata in GLOBAL.',
  'settingSaveFailed': 'Impossibile salvare questa impostazione.',
  'vpnProxy': 'Proxy VPN',
  'globalModeRunning': 'Proxy globale in esecuzione',
  'ruleModeRunning': 'Modalità regola in esecuzione',
  'smartRouting': 'Routing intelligente',
  'allProxy': 'Tutto proxy',
  'recommended': 'Consigliato',
  'rustInitErrorTitle': 'Errore di inizializzazione',
  'rustInitErrorMessage': 'Impossibile caricare il core nativo. ArcadiaPlus non può avviarsi senza di esso.',
  'rustInitErrorDetails': "Dettagli dell'errore",
  'rustInitErrorAffectedFeatures': 'Funzioni interessate',
  'rustInitErrorFeatureVpn': '• Connessione VPN',
  'rustInitErrorFeatureProxy': '• Funzione proxy',
  'rustInitErrorFeatureProfiles': '• Attivazione dei profili',
  'rustInitErrorSuggestions': 'Suggerimenti',
  'rustInitErrorSuggestion1': '• Riavvia l’app',
  'rustInitErrorSuggestion2': '• Reinstalla la versione più recente',
  'rustInitErrorSuggestion3': '• Verifica la compatibilità del dispositivo',
  'rustInitErrorRetry': 'Riprova',
  'rustInitErrorContinue': 'Continua comunque',
};

// =============================================================================
// Japanese (日本語) - ja
// =============================================================================
const Map<String, String> _jaStrings = {
  'appName': 'ArcadiaPlus',
  'settings': '設定',
  'home': 'ホーム',
  'connections': '接続',
  'connectionsShort': '接続',
  'logs': 'ログ',
  'profiles': 'プロファイル',
  'requests': 'リクエスト',
  'tools': 'ツール',
  'dashboard': 'ダッシュボード',
  'proxies': 'プロキシ',
  'serviceStatus': 'サービス状態',
  'running': '実行中',
  'stopped': '停止',
  'starting': '起動中...',
  'stopping': '停止中...',
  'startService': 'サービス開始',
  'stopService': 'サービス停止',
  'restartService': 'サービス再起動',
  'serviceNotRunning': 'ArcadiaPlusサービスは実行されていません',
  'trafficStatistics': 'トラフィック統計',
  'download': 'ダウンロード',
  'upload': 'アップロード',
  'totalDownload': '総ダウンロード',
  'totalUpload': '総アップロード',
  'downloadSpeed': 'ダウンロード速度',
  'uploadSpeed': 'アップロード速度',
  'quickActions': 'クイックアクション',
  'ipCheck': 'IP確認',
  'reloadConfig': '設定を再読み込み',
  'clearStats': '統計をクリア',
  'testConfig': '設定をテスト',
  'viewLogs': 'ログを表示',
  'viewLogsDesc': 'ランタイムログとデバッグ情報を表示',
  'systemInformation': 'システム情報',
  'platform': 'プラットフォーム',
  'version': 'バージョン',
  'memory': 'メモリ',
  'cpuCores': 'CPUコア',
  'about': '情報',
  'appVersion': 'アプリバージョン',
  'buildInfo': 'ビルド情報',
  'appearance': '外観',
  'themeMode': 'テーマモード',
  'themeStyle': 'テーマスタイル',
  'dynamicColors': 'ダイナミックカラー',
  'useSystemAccentColors': 'システムアクセントカラーを使用',
  'auto': '自動',
  'light': 'ライト',
  'dark': 'ダーク',
  'theme': 'テーマ',
  'themeColors': 'テーマカラー',
  'chooseTheme': 'テーマを選択',
  'service': 'サービス',
  'logLevel': 'ログレベル',
  'autoStart': '自動起動',
  'startOnBoot': '起動時に開始',
  'language': '言語',
  'selectLanguage': '言語を選択',
  'systemDefault': 'システムデフォルト',
  'system': 'システム',
  'hapticFeedback': '触覚フィードバック',
  'hapticFeedbackDesc': '操作時に振動を発生させる',
  'configuration': '設定',
  'basicConfig': '基本設定',
  'basicConfigDesc': 'ポート、モード、ログなどの基本設定',
  'advancedConfig': '詳細設定',
  'rootCapture': '透過 TCP プロキシ',
  'rootCaptureScope': 'Android VPN を停止し、新規の IPv4 TCP 接続のみを処理します。IPv6 と UDP は ArcadiaPlus を経由しません。',
  'rootCleanupPending': 'root モードの後処理が未完了です',
  'rootCleanupRetry': '後処理を再試行',
  'advancedConfigDesc': 'TCP、速度テスト、プロセスなどの詳細設定',
  'dnsSettings': 'DNS設定',
  'dnsSettingsDesc': 'DNSサーバー、Fake-IP、Fallbackなど',
  'network': 'ネットワーク',
  'networkSettings': 'ネットワーク設定',
  'systemProxyTunUwp': 'システムプロキシ、TUN、UWPループバック',
  'systemProxy': 'システムプロキシ',
  'bypassDomains': 'バイパスドメイン',
  'bypassDomainsDesc': 'システムプロキシが有効な場合のみ有効',
  'tunMode': 'TUNモード',
  'tunModeDesc': '管理者権限が必要',
  'uwpLoopback': 'UWPループバック',
  'uwpLoopbackTool': 'UWPループバックツール',
  'uwpLoopbackToolDesc': 'AppContainer アプリにローカルプロキシへの接続を許可',
  'aboutUwpLoopback': 'UWPループバックについて',
  'uwpLoopbackExplain': 'Windows UWPアプリはデフォルトでローカルプロキシにアクセスできません。',
  'requiresAdmin': 'この操作には管理者権限が必要です',
  'uwpToolUpdated': 'UWPループバックを更新しました',
  'uwpToolFailed': 'UWPループバックの変更に失敗しました。ArcadiaPlusを管理者として実行してください',
  'enabled': '有効',
  'disabled': '無効',
  'activeConnections': 'アクティブな接続',
  'closeAll': 'すべて閉じる',
  'closeConnection': '接続を閉じる',
  'noConnections': 'アクティブな接続はありません',
  'serviceNotRunningTitle': 'サービス未実行',
  'startServiceToViewConnections2': 'ArcadiaPlusサービスを開始してアクティブな接続を表示',
  'noActiveConnectionsTitle': 'アクティブな接続なし',
  'connectionsWillAppear2': 'データがプロキシを通過するとアクティブな接続がここに表示されます',
  'totalUploadShort': '総アップロード',
  'totalDownloadShort': '総ダウンロード',
  'cancel': 'キャンセル',
  'confirm': '確認',
  'save': '保存',
  'delete': '削除',
  'edit': '編集',
  'add': '追加',
  'refresh': '更新',
  'copy': 'コピー',
  'close': '閉じる',
  'back': '戻る',
  'actions': 'アクション',
  'restartServiceDesc': 'ArcadiaPlusサービスを再起動',
  'resetSettings': '設定をリセット',
  'resetSettingsDesc': 'すべての設定をデフォルトにリセット',
  'disclaimer': '免責事項',
  'disclaimerDesc': '利用規約と法的通知',
  'disclaimerTitle': '利用規約',
  'disclaimerContent':
      'ArcadiaPlus はネットワークプロキシクライアントであり、お使いの地域の法令が認める範囲でのみ利用できます。'
      '利用にあたっては、現地の法令、接続するネットワークの利用条件、および適用される輸出管理・制裁関連の規制を遵守する責任が利用者にあります。'
      '違法な用途は許容された目的に該当せず、ライセンス違反となります。'
      '法律で認められる範囲において、本ソフトウェアまたはその派生作品が第三者による違法行為に使用されたことによる結果について、作者および貢献者は責任を負いません。',
  'disclaimerWarning': '本ソフトウェアを違法行為に使用することはライセンス違反であり、法的な結果を招く可能性があります。',
  'understood': '了解',
  'aboutArcadiaPlus': 'ArcadiaPlusについて',
  'aboutArcadiaPlusDesc': 'このアプリについて詳しく',
  'aboutDescription':
      'ArcadiaPlusはFlutterとRustで構築された最新のクロスプラットフォームプロキシクライアントです。',
  'features': '機能',
  'featureSpeed': '高性能Rustコア',
  'featureTheme': 'Material Youダイナミックカラー',
  'featurePlatform': 'クロスプラットフォームサポート',
  'featureSecurity': '複数のプロキシプロトコル',
  'featureRules': '柔軟なルーティングルール',
  'featureDns': '内蔵DNSサーバー',
  'supportedProtocols': 'サポートされているプロトコル',
  'openSource': 'ソース公開',
  'openSourceDesc': 'FlutterとRustで構築',
  'license': 'ライセンス',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'エラー',
  'warning': '警告',
  'info': '情報',
  'debug': 'デバッグ',
  // IP Check
  'ipCopied': 'IPアドレスをコピーしました',
  'proxyConnection': 'プロキシ接続',
  'directConnection': '直接接続',
  'loading': '読み込み中...',
  'networkRequestFailed': 'ネットワークリクエストに失敗しました',
  'ipAddress': 'IPアドレス',
  'source': 'ソース',
  'proxy': 'プロキシ',
  'direct': '直接',
  // Status
  'startingService': 'サービスを開始しています...',
  'arcadiaplusRunning': 'ArcadiaPlusは実行中です',
  'uptime': '稼働時間',
  // Traffic
  'realTimeTraffic': 'リアルタイムトラフィック',
  'noData': 'データなし',
  'total': '合計',
  // Home Screen
  'changeTheme': 'テーマを変更',
  'deviceModel': 'デバイスモデル',
  'cpuThreads': 'CPUスレッド',
  // Profiles
  'addProfile': 'プロファイルを追加',
  'noProfiles': 'プロファイルなし',
  'addProfileHint': 'プロファイルを追加して開始',
  'lastUpdated': '最終更新',
  'inUse': '使用中',
  'updateProfile': 'プロファイルを更新',
  'editProfile': 'プロファイルを編集',
  'deleteProfile': 'プロファイルを削除',
  'expiresOn': '有効期限',
  'importUrl': 'URLからインポート',
  'importUrlDesc': 'サブスクリプションURLから設定をインポート',
  'importFile': 'ファイルからインポート',
  'importFileDesc': 'ローカルファイルから設定をインポート',
  'importClipboard': 'クリップボードからインポート',
  'importClipboardDesc': 'クリップボードから設定をインポート',
  'profileName': 'プロファイル名',
  'profileNameHint': 'プロファイル名を入力',
  'subscriptionUrl': 'サブスクリプションURL',
  'import': 'インポート',
  'deleteProfileConfirm': 'このプロファイルを削除してもよろしいですか？',
  // Logs
  'logEntries': 'ログエントリ',
  'clearLogs': 'ログをクリア',
  'noLogs': 'ログなし',
  // Basic Config Screen
  'portSettings': 'ポート設定',
  'httpPort': 'HTTPポート',
  'socksPort': 'SOCKSポート',
  'mixedPort': '混合ポート',
  'proxyMode': 'プロキシモード',
  'mode': 'モード',
  'ruleMode': 'ルール',
  'globalProxy': 'グローバル',
  'ipv6': 'IPv6',
  'ipv6Support': 'IPv6サポートを有効にする',
  'allowLan': 'LANを許可',
  'allowLanEnabled': '有効 - 他のデバイスが接続可能',
  'allowLanDisabled': '無効 - ローカルのみ',
  'bindAddress': 'バインドアドレス',
  'externalControl': '外部制御',
  'externalController': '外部コントローラー',
  'controllerAddressHelp': '例：127.0.0.1:9090。すべてのアドレスでシークレットが必要です。',
  'controllerInvalidAddress': '有効な IP アドレスとポートを入力してください',
  'controllerNeedsSecret': '無効 · 有効なシークレットが必要です',
  'controllerSecretFormat': '空白を除く表示可能な ASCII 文字を使用してください',
  'notSet': '未設定',
  'externalUi': '外部UI',
  'secret': 'シークレット',
  'ruleModeName': 'ルールモード',
  'globalModeName': 'グローバルモード',
  'directModeName': 'ダイレクトモード',
  'allIpv4Interfaces': 'すべてのIPv4インターフェース',
  'allIpv6Interfaces': 'すべてのIPv6インターフェース',
  'localhostIpv4': 'localhost IPv4のみ',
  'localhostIpv6': 'localhost IPv6のみ',
  'bindAddressInfo': 'バインドアドレス情報',
  'currentAddress': '現在のアドレス',
  'bindAddressAutoDesc': 'バインドアドレスは以下によって自動的に決定されます:',
  'yes': 'はい',
  'no': 'いいえ',
  'addressTable': 'アドレステーブル:',
  'understand': '了解',
  'lan': 'LAN',
  'validPortHint': '有効なポートを入力してください (1-65535)',
  // Proxies Screen
  'noActiveProfile': '最初にプロファイルを選択してください',
  'goToProfiles': 'プロファイルへ移動',
  'noProxies': '利用可能なプロキシがありません',
  'noProxyNodes': '設定にプロキシノードが見つかりません',
  'proxyGroups': 'プロキシグループ',
  'searchNodes': 'ノードを検索',
  'noMatchingNodes': '一致するノードがありません',
  'proxyPreviewNotice': '選択は次回の接続に向けて保存されます。遅延をテストするには、プロファイルをエンジンに読み込んでください。',
  'nodes': 'ノード',
  'latencyTest': 'レイテンシテスト',
  'lowestLatency': '最低遅延',
  'notTested': 'N/A',
  'timeout': 'タイムアウト',
  'failed': '失敗',
  // Quick Actions
  'systemProxyEnabled': 'システムプロキシが有効',
  'systemProxyDisabled': 'システムプロキシが無効',
  'enableSystemProxyFailed': 'システムプロキシの有効化に失敗',
  'disableSystemProxyFailed': 'システムプロキシの無効化に失敗',
  'switchedTo': '切り替え先',
  'setSystemHttpSocksProxy': 'システムHTTP/SOCKSプロキシを設定',
  'proxyModeDesc': 'プロキシモードの説明',
  'ruleModeDesc': 'ルールに基づいてトラフィックをルーティング',
  'globalModeDesc': '新しい接続には GLOBAL で選択した経路が使用されます。',
  'settingSaveFailed': 'この設定を保存できませんでした。',
  'vpnProxy': 'VPNプロキシ',
  'globalModeRunning': 'グローバルプロキシ実行中',
  'ruleModeRunning': 'ルールモード実行中',
  'smartRouting': 'スマートルーティング',
  'allProxy': 'すべてプロキシ',
  'recommended': '推奨',
  'rustInitErrorTitle': '初期化エラー',
  'rustInitErrorMessage': 'ネイティブコアを読み込めませんでした。ArcadiaPlus はコアなしでは起動できません。',
  'rustInitErrorDetails': 'エラーの詳細',
  'rustInitErrorAffectedFeatures': '影響を受ける機能',
  'rustInitErrorFeatureVpn': '• VPN 接続',
  'rustInitErrorFeatureProxy': '• プロキシ機能',
  'rustInitErrorFeatureProfiles': '• プロファイルの有効化',
  'rustInitErrorSuggestions': '対処方法',
  'rustInitErrorSuggestion1': '• アプリを再起動する',
  'rustInitErrorSuggestion2': '• 最新版を再インストールする',
  'rustInitErrorSuggestion3': '• 端末の互換性を確認する',
  'rustInitErrorRetry': '再試行',
  'rustInitErrorContinue': '続行',
};

// =============================================================================
// Korean (한국어) - ko
// =============================================================================
const Map<String, String> _koStrings = {
  'appName': 'ArcadiaPlus',
  'settings': '설정',
  'home': '홈',
  'connections': '연결',
  'connectionsShort': '연결',
  'logs': '로그',
  'profiles': '프로필',
  'requests': '요청',
  'tools': '도구',
  'dashboard': '대시보드',
  'proxies': '프록시',
  'serviceStatus': '서비스 상태',
  'running': '실행 중',
  'stopped': '중지됨',
  'starting': '시작 중...',
  'stopping': '중지 중...',
  'startService': '서비스 시작',
  'stopService': '서비스 중지',
  'restartService': '서비스 재시작',
  'serviceNotRunning': 'ArcadiaPlus 서비스가 실행되지 않습니다',
  'trafficStatistics': '트래픽 통계',
  'download': '다운로드',
  'upload': '업로드',
  'totalDownload': '총 다운로드',
  'totalUpload': '총 업로드',
  'downloadSpeed': '다운로드 속도',
  'uploadSpeed': '업로드 속도',
  'quickActions': '빠른 작업',
  'ipCheck': 'IP 확인',
  'reloadConfig': '설정 다시 로드',
  'clearStats': '통계 지우기',
  'testConfig': '설정 테스트',
  'viewLogs': '로그 보기',
  'viewLogsDesc': '런타임 로그 및 디버그 정보 보기',
  'systemInformation': '시스템 정보',
  'platform': '플랫폼',
  'version': '버전',
  'memory': '메모리',
  'cpuCores': 'CPU 코어',
  'about': '정보',
  'appVersion': '앱 버전',
  'buildInfo': '빌드 정보',
  'appearance': '외관',
  'themeMode': '테마 모드',
  'themeStyle': '테마 스타일',
  'dynamicColors': '동적 색상',
  'useSystemAccentColors': '시스템 강조 색상 사용',
  'auto': '자동',
  'light': '라이트',
  'dark': '다크',
  'theme': '테마',
  'themeColors': '테마 색상',
  'chooseTheme': '테마 선택',
  'service': '서비스',
  'logLevel': '로그 레벨',
  'autoStart': '자동 시작',
  'startOnBoot': '부팅 시 시작',
  'language': '언어',
  'selectLanguage': '언어 선택',
  'systemDefault': '시스템 기본값',
  'system': '시스템',
  'hapticFeedback': '햅틱 피드백',
  'hapticFeedbackDesc': '작동 시 진동 발생',
  'configuration': '구성',
  'basicConfig': '기본 설정',
  'basicConfigDesc': '포트, 모드, 로그 및 기타 기본 설정',
  'advancedConfig': '고급 설정',
  'rootCapture': '투명 TCP 프록시',
  'rootCaptureScope': 'Android VPN을 중지하고 새로운 IPv4 TCP 연결만 처리합니다. IPv6 및 UDP는 ArcadiaPlus를 거치지 않습니다.',
  'rootCleanupPending': '루트 모드 정리 미완료',
  'rootCleanupRetry': '정리 다시 시도',
  'advancedConfigDesc': 'TCP, 속도 테스트, 프로세스 및 기타 고급 설정',
  'dnsSettings': 'DNS 설정',
  'dnsSettingsDesc': 'DNS 서버, Fake-IP, Fallback 등',
  'network': '네트워크',
  'networkSettings': '네트워크 설정',
  'systemProxyTunUwp': '시스템 프록시, TUN, UWP 루프백',
  'systemProxy': '시스템 프록시',
  'bypassDomains': '바이패스 도메인',
  'bypassDomainsDesc': '시스템 프록시가 활성화된 경우에만 유효',
  'tunMode': 'TUN 모드',
  'tunModeDesc': '관리자 권한 필요',
  'uwpLoopback': 'UWP 루프백',
  'uwpLoopbackTool': 'UWP 루프백 도구',
  'uwpLoopbackToolDesc': 'AppContainer 앱이 로컬 프록시에 접속하도록 허용',
  'aboutUwpLoopback': 'UWP 루프백 정보',
  'uwpLoopbackExplain': 'Windows UWP 앱은 기본적으로 로컬 프록시에 액세스할 수 없습니다.',
  'requiresAdmin': '이 작업에는 관리자 권한이 필요합니다',
  'uwpToolUpdated': 'UWP 루프백이 업데이트되었습니다',
  'uwpToolFailed': 'UWP 루프백 변경에 실패했습니다. ArcadiaPlus를 관리자 권한으로 실행하세요',
  'enabled': '활성화됨',
  'disabled': '비활성화됨',
  'activeConnections': '활성 연결',
  'closeAll': '모두 닫기',
  'closeConnection': '연결 닫기',
  'noConnections': '활성 연결 없음',
  'serviceNotRunningTitle': '서비스 미실행',
  'startServiceToViewConnections2': 'ArcadiaPlus 서비스를 시작하여 활성 연결 보기',
  'noActiveConnectionsTitle': '활성 연결 없음',
  'connectionsWillAppear2': '데이터가 프록시를 통과하면 활성 연결이 여기에 표시됩니다',
  'totalUploadShort': '총 업로드',
  'totalDownloadShort': '총 다운로드',
  'cancel': '취소',
  'confirm': '확인',
  'save': '저장',
  'delete': '삭제',
  'edit': '편집',
  'add': '추가',
  'refresh': '새로고침',
  'copy': '복사',
  'close': '닫기',
  'back': '뒤로',
  'actions': '작업',
  'restartServiceDesc': 'ArcadiaPlus 서비스 재시작',
  'resetSettings': '설정 초기화',
  'resetSettingsDesc': '모든 설정을 기본값으로 초기화',
  'disclaimer': '면책 조항',
  'disclaimerDesc': '이용 약관 및 법적 고지',
  'disclaimerTitle': '이용 약관',
  'disclaimerContent':
      'ArcadiaPlus는 네트워크 프록시 클라이언트이며, 해당 지역 법률이 허용하는 범위에서만 사용할 수 있습니다. '
      '현지 법률, 이용하는 네트워크의 이용 조건, 적용되는 수출 통제 및 제재 규정을 준수할 책임은 사용자에게 있습니다. '
      '위법한 사용은 허용된 목적에 해당하지 않으며 라이선스 위반입니다. '
      '법률이 허용하는 범위에서, 제3자가 이 소프트웨어 또는 이를 기반으로 한 파생 저작물을 위법하게 사용함으로써 발생하는 결과에 대해 저자와 기여자는 책임을 지지 않습니다.',
  'disclaimerWarning': '이 소프트웨어를 위법하게 사용하는 것은 라이선스 위반이며 법적 결과를 초래할 수 있습니다.',
  'understood': '이해했습니다',
  'aboutArcadiaPlus': 'ArcadiaPlus 정보',
  'aboutArcadiaPlusDesc': '이 앱에 대해 자세히 알아보기',
  'aboutDescription':
      'ArcadiaPlus는 Flutter와 Rust로 구축된 현대적인 크로스 플랫폼 프록시 클라이언트입니다.',
  'features': '기능',
  'featureSpeed': '고성능 Rust 코어',
  'featureTheme': 'Material You 동적 색상',
  'featurePlatform': '크로스 플랫폼 지원',
  'featureSecurity': '다중 프록시 프로토콜',
  'featureRules': '유연한 라우팅 규칙',
  'featureDns': '내장 DNS 서버',
  'supportedProtocols': '지원되는 프로토콜',
  'openSource': '소스 공개',
  'openSourceDesc': 'Flutter와 Rust로 구축',
  'license': '라이선스',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': '오류',
  'warning': '경고',
  'info': '정보',
  'debug': '디버그',
  // IP Check
  'ipCopied': 'IP 주소가 복사되었습니다',
  'proxyConnection': '프록시 연결',
  'directConnection': '직접 연결',
  'loading': '로딩 중...',
  'networkRequestFailed': '네트워크 요청 실패',
  'ipAddress': 'IP 주소',
  'source': '소스',
  'proxy': '프록시',
  'direct': '직접',
  // Status
  'startingService': '서비스 시작 중...',
  'arcadiaplusRunning': 'ArcadiaPlus가 실행 중입니다',
  'uptime': '가동 시간',
  // Traffic
  'realTimeTraffic': '실시간 트래픽',
  'noData': '데이터 없음',
  'total': '총',
  // Home Screen
  'changeTheme': '테마 변경',
  'deviceModel': '기기 모델',
  'cpuThreads': 'CPU 스레드',
  // Profiles
  'addProfile': '프로필 추가',
  'noProfiles': '프로필 없음',
  'addProfileHint': '시작하려면 프로필을 추가하세요',
  'lastUpdated': '마지막 업데이트',
  'inUse': '사용 중',
  'updateProfile': '프로필 업데이트',
  'editProfile': '프로필 편집',
  'deleteProfile': '프로필 삭제',
  'expiresOn': '만료일',
  'importUrl': 'URL에서 가져오기',
  'importUrlDesc': '구독 URL에서 설정 가져오기',
  'importFile': '파일에서 가져오기',
  'importFileDesc': '로컬 파일에서 설정 가져오기',
  'importClipboard': '클립보드에서 가져오기',
  'importClipboardDesc': '클립보드에서 설정 가져오기',
  'profileName': '프로필 이름',
  'profileNameHint': '프로필 이름 입력',
  'subscriptionUrl': '구독 URL',
  'import': '가져오기',
  'deleteProfileConfirm': '이 프로필을 삭제하시겠습니까?',
  // Logs
  'logEntries': '로그 항목',
  'clearLogs': '로그 지우기',
  'noLogs': '로그 없음',
  // Basic Config Screen
  'portSettings': '포트 설정',
  'httpPort': 'HTTP 포트',
  'socksPort': 'SOCKS 포트',
  'mixedPort': '혼합 포트',
  'proxyMode': '프록시 모드',
  'mode': '모드',
  'ruleMode': '규칙',
  'globalProxy': '전역',
  'ipv6': 'IPv6',
  'ipv6Support': 'IPv6 지원 활성화',
  'allowLan': 'LAN 허용',
  'allowLanEnabled': '활성화됨 - 다른 장치가 연결 가능',
  'allowLanDisabled': '비활성화됨 - 로컬만',
  'bindAddress': '바인드 주소',
  'externalControl': '외부 제어',
  'externalController': '외부 컨트롤러',
  'controllerAddressHelp': '예: 127.0.0.1:9090. 모든 주소에 비밀 키가 필요합니다.',
  'controllerInvalidAddress': '올바른 IP 주소와 포트를 입력하세요',
  'controllerNeedsSecret': '사용 중지됨 · 유효한 비밀 키가 필요합니다',
  'controllerSecretFormat': '공백 없이 표시 가능한 ASCII 문자를 사용하세요',
  'notSet': '설정되지 않음',
  'externalUi': '외부 UI',
  'secret': '비밀',
  'ruleModeName': '규칙 모드',
  'globalModeName': '전역 모드',
  'directModeName': '직접 모드',
  'allIpv4Interfaces': '모든 IPv4 인터페이스',
  'allIpv6Interfaces': '모든 IPv6 인터페이스',
  'localhostIpv4': 'localhost IPv4만',
  'localhostIpv6': 'localhost IPv6만',
  'bindAddressInfo': '바인드 주소 정보',
  'currentAddress': '현재 주소',
  'bindAddressAutoDesc': '바인드 주소는 다음에 의해 자동으로 결정됩니다:',
  'yes': '예',
  'no': '아니오',
  'addressTable': '주소 테이블:',
  'understand': '이해했습니다',
  'lan': 'LAN',
  'validPortHint': '유효한 포트를 입력하세요 (1-65535)',
  // Proxies Screen
  'noActiveProfile': '먼저 프로필을 선택하세요',
  'goToProfiles': '프로필로 이동',
  'noProxies': '사용 가능한 프록시 없음',
  'noProxyNodes': '구성에서 프록시 노드를 찾을 수 없음',
  'proxyGroups': '프록시 그룹',
  'searchNodes': '노드 검색',
  'noMatchingNodes': '일치하는 노드가 없습니다',
  'proxyPreviewNotice': '선택 항목은 다음 연결을 위해 저장됩니다. 지연 시간을 테스트하려면 프로필을 엔진에 불러오세요.',
  'nodes': '노드',
  'latencyTest': '지연 테스트',
  'lowestLatency': '최저 지연 시간',
  'notTested': 'N/A',
  'timeout': '시간 초과',
  'failed': '실패',
  // Quick Actions
  'systemProxyEnabled': '시스템 프록시 활성화됨',
  'systemProxyDisabled': '시스템 프록시 비활성화됨',
  'enableSystemProxyFailed': '시스템 프록시 활성화 실패',
  'disableSystemProxyFailed': '시스템 프록시 비활성화 실패',
  'switchedTo': '전환됨',
  'setSystemHttpSocksProxy': '시스템 HTTP/SOCKS 프록시 설정',
  'proxyModeDesc': '프록시 모드 설명',
  'ruleModeDesc': '규칙에 따라 트래픽 라우팅',
  'globalModeDesc': '새 연결은 GLOBAL에서 선택한 경로를 사용합니다.',
  'settingSaveFailed': '이 설정을 저장할 수 없습니다.',
  'vpnProxy': 'VPN 프록시',
  'globalModeRunning': '전역 프록시 실행 중',
  'ruleModeRunning': '규칙 모드 실행 중',
  'smartRouting': '스마트 라우팅',
  'allProxy': '모두 프록시',
  'recommended': '권장',
  'rustInitErrorTitle': '초기화 오류',
  'rustInitErrorMessage': '네이티브 코어를 불러오지 못했습니다. ArcadiaPlus는 코어 없이 시작할 수 없습니다.',
  'rustInitErrorDetails': '오류 세부 정보',
  'rustInitErrorAffectedFeatures': '영향받는 기능',
  'rustInitErrorFeatureVpn': '• VPN 연결',
  'rustInitErrorFeatureProxy': '• 프록시 기능',
  'rustInitErrorFeatureProfiles': '• 프로필 활성화',
  'rustInitErrorSuggestions': '해결 방법',
  'rustInitErrorSuggestion1': '• 앱을 다시 시작하세요',
  'rustInitErrorSuggestion2': '• 최신 버전을 다시 설치하세요',
  'rustInitErrorSuggestion3': '• 기기 호환성을 확인하세요',
  'rustInitErrorRetry': '다시 시도',
  'rustInitErrorContinue': '계속',
};

// =============================================================================
// Portuguese (Português) - pt
// =============================================================================
const Map<String, String> _ptStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Configurações',
  'home': 'Início',
  'connections': 'Conexões',
  'connectionsShort': 'Conex.',
  'logs': 'Logs',
  'profiles': 'Perfis',
  'requests': 'Requisições',
  'tools': 'Ferramentas',
  'dashboard': 'Painel',
  'proxies': 'Proxies',
  'serviceStatus': 'Status do serviço',
  'running': 'Executando',
  'stopped': 'Parado',
  'starting': 'Iniciando...',
  'stopping': 'Parando...',
  'startService': 'Iniciar serviço',
  'stopService': 'Parar serviço',
  'restartService': 'Reiniciar serviço',
  'serviceNotRunning': 'O serviço ArcadiaPlus não está em execução',
  'trafficStatistics': 'Estatísticas de tráfego',
  'download': 'Download',
  'upload': 'Upload',
  'totalDownload': 'Download total',
  'totalUpload': 'Upload total',
  'downloadSpeed': 'Velocidade de download',
  'uploadSpeed': 'Velocidade de upload',
  'quickActions': 'Ações rápidas',
  'ipCheck': 'Verificar IP',
  'reloadConfig': 'Recarregar configuração',
  'clearStats': 'Limpar estatísticas',
  'testConfig': 'Testar configuração',
  'viewLogs': 'Ver logs',
  'viewLogsDesc': 'Ver logs de execução e informações de depuração',
  'systemInformation': 'Informações do sistema',
  'platform': 'Plataforma',
  'version': 'Versão',
  'memory': 'Memória',
  'cpuCores': 'Núcleos de CPU',
  'about': 'Sobre',
  'appVersion': 'Versão do app',
  'buildInfo': 'Informações de build',
  'appearance': 'Aparência',
  'themeMode': 'Modo de tema',
  'themeStyle': 'Estilo de tema',
  'dynamicColors': 'Cores dinâmicas',
  'useSystemAccentColors': 'Usar cores de destaque do sistema',
  'auto': 'Automático',
  'light': 'Claro',
  'dark': 'Escuro',
  'theme': 'Tema',
  'themeColors': 'Cores do tema',
  'chooseTheme': 'Escolher tema',
  'service': 'Serviço',
  'logLevel': 'Nível de log',
  'autoStart': 'Início automático',
  'startOnBoot': 'Iniciar na inicialização',
  'language': 'Idioma',
  'selectLanguage': 'Selecionar idioma',
  'systemDefault': 'Padrão do sistema',
  'system': 'Sistema',
  'hapticFeedback': 'Feedback tátil',
  'hapticFeedbackDesc': 'Ativar vibração ao operar',
  'configuration': 'Configuração',
  'basicConfig': 'Configuração básica',
  'basicConfigDesc': 'Porta, modo, log e outras configurações básicas',
  'advancedConfig': 'Configuração avançada',
  'rootCapture': 'Captura transparente de TCP',
  'rootCaptureScope': 'Substitui a VPN do Android e captura apenas novas conexões TCP por IPv4. IPv6 e UDP não passam pelo ArcadiaPlus.',
  'rootCleanupPending': 'Limpeza do modo root incompleta',
  'rootCleanupRetry': 'Tentar limpar novamente',
  'advancedConfigDesc':
      'TCP, teste de velocidade, processo e outras configurações avançadas',
  'dnsSettings': 'Configurações DNS',
  'dnsSettingsDesc': 'Servidor DNS, Fake-IP, Fallback, etc.',
  'network': 'Rede',
  'networkSettings': 'Configurações de rede',
  'systemProxyTunUwp': 'Proxy do sistema, TUN, Loopback UWP',
  'systemProxy': 'Proxy do sistema',
  'bypassDomains': 'Domínios de bypass',
  'bypassDomainsDesc':
      'Efetivo apenas quando o proxy do sistema está habilitado',
  'tunMode': 'Modo TUN',
  'tunModeDesc': 'Requer privilégios de administrador',
  'uwpLoopback': 'Loopback UWP',
  'uwpLoopbackTool': 'Ferramenta de loopback UWP',
  'uwpLoopbackToolDesc': 'Permitir que apps AppContainer acessem o proxy local',
  'aboutUwpLoopback': 'Sobre loopback UWP',
  'uwpLoopbackExplain':
      'Apps UWP do Windows não podem acessar proxy local por padrão.',
  'requiresAdmin': 'Esta operação requer privilégios de administrador',
  'uwpToolUpdated': 'Loopback UWP atualizado',
  'uwpToolFailed': 'Falha ao alterar o loopback UWP; execute o ArcadiaPlus como administrador',
  'enabled': 'Habilitado',
  'disabled': 'Desabilitado',
  'activeConnections': 'Conexões ativas',
  'closeAll': 'Fechar tudo',
  'closeConnection': 'Fechar conexão',
  'noConnections': 'Sem conexões ativas',
  'serviceNotRunningTitle': 'Serviço não executando',
  'startServiceToViewConnections2':
      'Inicie o serviço ArcadiaPlus para ver conexões ativas',
  'noActiveConnectionsTitle': 'Sem conexões ativas',
  'connectionsWillAppear2':
      'Conexões ativas aparecerão aqui quando dados passarem pelo proxy',
  'totalUploadShort': 'Upload total',
  'totalDownloadShort': 'Download total',
  'cancel': 'Cancelar',
  'confirm': 'Confirmar',
  'save': 'Salvar',
  'delete': 'Excluir',
  'edit': 'Editar',
  'add': 'Adicionar',
  'refresh': 'Atualizar',
  'copy': 'Copiar',
  'close': 'Fechar',
  'back': 'Voltar',
  'actions': 'Ações',
  'restartServiceDesc': 'Reiniciar serviço ArcadiaPlus',
  'resetSettings': 'Redefinir configurações',
  'resetSettingsDesc': 'Redefinir todas as configurações para o padrão',
  'disclaimer': 'Aviso legal',
  'disclaimerDesc': 'Termos de uso e avisos legais',
  'disclaimerTitle': 'Termos de uso',
  'disclaimerContent':
      'O ArcadiaPlus é um cliente proxy de rede que só pode ser usado '
      'onde a lei permitir. Você é responsável por manter o seu uso em '
      'conformidade com a legislação local, com os termos das redes que '
      'utilizar e com as normas aplicáveis de controle de exportação e '
      'sanções. O uso ilícito não é uma finalidade permitida e viola a '
      'licença. Na medida permitida pela lei, os autores e '
      'contribuidores não assumem responsabilidade pelas consequências '
      'do uso ilícito deste software, ou de uma obra derivada, por '
      'terceiros.',
  'disclaimerWarning':
      'Usar este software para infringir a lei viola a licença e pode '
      'acarretar consequências legais.',
  'understood': 'Entendido',
  'aboutArcadiaPlus': 'Sobre ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'Saiba mais sobre este app',
  'aboutDescription': 'ArcadiaPlus é um cliente proxy multiplataforma moderno construído com Flutter e Rust.',
  'features': 'Recursos',
  'featureSpeed': 'Núcleo Rust de alto desempenho',
  'featureTheme': 'Cores dinâmicas Material You',
  'featurePlatform': 'Suporte multiplataforma',
  'featureSecurity': 'Múltiplos protocolos de proxy',
  'featureRules': 'Regras de roteamento flexíveis',
  'featureDns': 'Servidor DNS integrado',
  'supportedProtocols': 'Protocolos suportados',
  'openSource': 'Código disponível',
  'openSourceDesc': 'Construído com Flutter e Rust',
  'license': 'Licença',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'ERRO',
  'warning': 'AVISO',
  'info': 'INFO',
  'debug': 'DEBUG',
  // IP Check
  'ipCopied': 'Endereço IP copiado',
  'proxyConnection': 'Conexão proxy',
  'directConnection': 'Conexão direta',
  'loading': 'Carregando...',
  'networkRequestFailed': 'Falha na requisição de rede',
  'ipAddress': 'Endereço IP',
  'source': 'Fonte',
  'proxy': 'Proxy',
  'direct': 'Direto',
  // Status
  'startingService': 'Iniciando serviço...',
  'arcadiaplusRunning': 'ArcadiaPlus está em execução',
  'uptime': 'Tempo de atividade',
  // Traffic
  'realTimeTraffic': 'Tráfego em tempo real',
  'noData': 'Sem dados',
  'total': 'Total',
  // Home Screen
  'changeTheme': 'Mudar tema',
  'deviceModel': 'Modelo do dispositivo',
  'cpuThreads': 'Threads de CPU',
  // Profiles
  'addProfile': 'Adicionar perfil',
  'noProfiles': 'Sem perfis',
  'addProfileHint': 'Adicione um perfil para começar',
  'lastUpdated': 'Última atualização',
  'inUse': 'Em uso',
  'updateProfile': 'Atualizar perfil',
  'editProfile': 'Editar perfil',
  'deleteProfile': 'Excluir perfil',
  'expiresOn': 'Expira em',
  'importUrl': 'Importar de URL',
  'importUrlDesc': 'Importar configuração de URL de assinatura',
  'importFile': 'Importar de arquivo',
  'importFileDesc': 'Importar configuração de arquivo local',
  'importClipboard': 'Importar da área de transferência',
  'importClipboardDesc': 'Importar configuração da área de transferência',
  'profileName': 'Nome do perfil',
  'profileNameHint': 'Digite o nome do perfil',
  'subscriptionUrl': 'URL de assinatura',
  'import': 'Importar',
  'deleteProfileConfirm': 'Tem certeza de que deseja excluir este perfil?',
  // Logs
  'logEntries': 'entradas de log',
  'clearLogs': 'Limpar logs',
  'noLogs': 'Sem logs',
  // Basic Config Screen
  'portSettings': 'Configurações de porta',
  'httpPort': 'Porta HTTP',
  'socksPort': 'Porta SOCKS',
  'mixedPort': 'Porta mista',
  'proxyMode': 'Modo proxy',
  'mode': 'Modo',
  'ruleMode': 'Regra',
  'globalProxy': 'Global',
  'ipv6': 'IPv6',
  'ipv6Support': 'Habilitar suporte IPv6',
  'allowLan': 'Permitir LAN',
  'allowLanEnabled': 'Habilitado - Outros dispositivos podem conectar',
  'allowLanDisabled': 'Desabilitado - Apenas local',
  'bindAddress': 'Endereço de ligação',
  'externalControl': 'Controle externo',
  'externalController': 'Controlador externo',
  'controllerAddressHelp':
      'Exemplo: 127.0.0.1:9090. Cada endereço exige uma chave.',
  'controllerInvalidAddress': 'Insira um endereço IP e uma porta válidos',
  'controllerNeedsSecret': 'Desativado · É necessária uma chave válida',
  'controllerSecretFormat': 'Use caracteres ASCII visíveis sem espaços',
  'notSet': 'Não definido',
  'externalUi': 'UI externa',
  'secret': 'Segredo',
  'ruleModeName': 'Modo regra',
  'globalModeName': 'Modo global',
  'directModeName': 'Modo direto',
  'allIpv4Interfaces': 'Todas as interfaces IPv4',
  'allIpv6Interfaces': 'Todas as interfaces IPv6',
  'localhostIpv4': 'Apenas localhost IPv4',
  'localhostIpv6': 'Apenas localhost IPv6',
  'bindAddressInfo': 'Info do endereço de ligação',
  'currentAddress': 'Endereço atual',
  'bindAddressAutoDesc':
      'O endereço de ligação é determinado automaticamente por:',
  'yes': 'Sim',
  'no': 'Não',
  'addressTable': 'Tabela de endereços:',
  'understand': 'Entendido',
  'lan': 'LAN',
  'validPortHint': 'Por favor insira uma porta válida (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Por favor selecione um perfil primeiro',
  'goToProfiles': 'Ir para perfis',
  'noProxies': 'Nenhum proxy disponível',
  'noProxyNodes': 'Nenhum nó proxy encontrado na configuração',
  'proxyGroups': 'Grupos de proxy',
  'searchNodes': 'Pesquisar nós',
  'noMatchingNodes': 'Nenhum nó correspondente',
  'proxyPreviewNotice': 'A seleção é salva para a próxima conexão. Carregue o perfil no mecanismo para testar a latência.',
  'nodes': 'nós',
  'latencyTest': 'Teste de latência',
  'lowestLatency': 'Menor latência',
  'notTested': 'N/A',
  'timeout': 'Tempo esgotado',
  'failed': 'Falhou',
  // Quick Actions
  'systemProxyEnabled': 'Proxy do sistema habilitado',
  'systemProxyDisabled': 'Proxy do sistema desabilitado',
  'enableSystemProxyFailed': 'Falha ao habilitar proxy do sistema',
  'disableSystemProxyFailed': 'Falha ao desabilitar proxy do sistema',
  'switchedTo': 'Alterado para',
  'setSystemHttpSocksProxy': 'Definir proxy HTTP/SOCKS do sistema',
  'proxyModeDesc': 'Descrição do modo proxy',
  'ruleModeDesc': 'Rotear tráfego com base em regras',
  'globalModeDesc': 'As novas conexões usam a saída selecionada em GLOBAL.',
  'settingSaveFailed': 'Não foi possível salvar esta configuração.',
  'vpnProxy': 'Proxy VPN',
  'globalModeRunning': 'Proxy global em execução',
  'ruleModeRunning': 'Modo regra em execução',
  'smartRouting': 'Roteamento inteligente',
  'allProxy': 'Tudo proxy',
  'recommended': 'Recomendado',
  'rustInitErrorTitle': 'Erro de inicialização',
  'rustInitErrorMessage': 'Não foi possível carregar o núcleo nativo. O ArcadiaPlus não pode iniciar sem ele.',
  'rustInitErrorDetails': 'Detalhes do erro',
  'rustInitErrorAffectedFeatures': 'Funções afetadas',
  'rustInitErrorFeatureVpn': '• Conexão VPN',
  'rustInitErrorFeatureProxy': '• Função de proxy',
  'rustInitErrorFeatureProfiles': '• Ativação de perfis',
  'rustInitErrorSuggestions': 'Sugestões',
  'rustInitErrorSuggestion1': '• Reinicie o aplicativo',
  'rustInitErrorSuggestion2': '• Reinstale a versão mais recente',
  'rustInitErrorSuggestion3': '• Verifique a compatibilidade do dispositivo',
  'rustInitErrorRetry': 'Tentar novamente',
  'rustInitErrorContinue': 'Continuar mesmo assim',
};

// =============================================================================
// Russian (Русский) - ru
// =============================================================================
const Map<String, String> _ruStrings = {
  'appName': 'ArcadiaPlus',
  'settings': 'Настройки',
  'home': 'Главная',
  'connections': 'Подключения',
  'connectionsShort': 'Подкл.',
  'logs': 'Логи',
  'profiles': 'Профили',
  'requests': 'Запросы',
  'tools': 'Инструменты',
  'dashboard': 'Панель',
  'proxies': 'Прокси',
  'serviceStatus': 'Статус сервиса',
  'running': 'Работает',
  'stopped': 'Остановлен',
  'starting': 'Запуск...',
  'stopping': 'Остановка...',
  'startService': 'Запустить сервис',
  'stopService': 'Остановить сервис',
  'restartService': 'Перезапустить сервис',
  'serviceNotRunning': 'Сервис ArcadiaPlus не запущен',
  'trafficStatistics': 'Статистика трафика',
  'download': 'Загрузка',
  'upload': 'Отправка',
  'totalDownload': 'Всего загружено',
  'totalUpload': 'Всего отправлено',
  'downloadSpeed': 'Скорость загрузки',
  'uploadSpeed': 'Скорость отправки',
  'quickActions': 'Быстрые действия',
  'ipCheck': 'Проверка IP',
  'reloadConfig': 'Перезагрузить конфигурацию',
  'clearStats': 'Очистить статистику',
  'testConfig': 'Тестировать конфигурацию',
  'viewLogs': 'Просмотр логов',
  'viewLogsDesc': 'Просмотр логов выполнения и отладочной информации',
  'systemInformation': 'Системная информация',
  'platform': 'Платформа',
  'version': 'Версия',
  'memory': 'Память',
  'cpuCores': 'Ядра CPU',
  'about': 'О программе',
  'appVersion': 'Версия приложения',
  'buildInfo': 'Информация о сборке',
  'appearance': 'Внешний вид',
  'themeMode': 'Режим темы',
  'themeStyle': 'Стиль темы',
  'dynamicColors': 'Динамические цвета',
  'useSystemAccentColors': 'Использовать системные акцентные цвета',
  'auto': 'Авто',
  'light': 'Светлая',
  'dark': 'Тёмная',
  'theme': 'Тема',
  'themeColors': 'Цвета темы',
  'chooseTheme': 'Выбрать тему',
  'service': 'Сервис',
  'logLevel': 'Уровень логирования',
  'autoStart': 'Автозапуск',
  'startOnBoot': 'Запуск при загрузке',
  'language': 'Язык',
  'selectLanguage': 'Выбрать язык',
  'systemDefault': 'Системный по умолчанию',
  'system': 'Система',
  'hapticFeedback': 'Тактильная обратная связь',
  'hapticFeedbackDesc': 'Вибрация при операции',
  'configuration': 'Конфигурация',
  'basicConfig': 'Базовая конфигурация',
  'basicConfigDesc': 'Порт, режим, логи и другие базовые настройки',
  'advancedConfig': 'Расширенная конфигурация',
  'rootCapture': 'Прозрачный TCP-прокси',
  'rootCaptureScope': 'Заменяет VPN Android и обрабатывает только новые подключения TCP по IPv4. Трафик IPv6 и UDP идёт в обход ArcadiaPlus.',
  'rootCleanupPending': 'Очистка правил root не завершена',
  'rootCleanupRetry': 'Повторить очистку',
  'advancedConfigDesc':
      'TCP, тест скорости, процесс и другие расширенные настройки',
  'dnsSettings': 'Настройки DNS',
  'dnsSettingsDesc': 'DNS сервер, Fake-IP, Fallback и т.д.',
  'network': 'Сеть',
  'networkSettings': 'Сетевые настройки',
  'systemProxyTunUwp': 'Системный прокси, TUN, UWP Loopback',
  'systemProxy': 'Системный прокси',
  'bypassDomains': 'Обход доменов',
  'bypassDomainsDesc': 'Действует только при включённом системном прокси',
  'tunMode': 'Режим TUN',
  'tunModeDesc': 'Требуются права администратора',
  'uwpLoopback': 'UWP Loopback',
  'uwpLoopbackTool': 'Инструмент UWP Loopback',
  'uwpLoopbackToolDesc':
      'Разрешить приложениям AppContainer доступ к локальному прокси',
  'aboutUwpLoopback': 'О UWP Loopback',
  'uwpLoopbackExplain': 'Приложения Windows UWP по умолчанию не могут получить доступ к локальному прокси.',
  'requiresAdmin': 'Эта операция требует прав администратора',
  'uwpToolUpdated': 'UWP loopback обновлён',
  'uwpToolFailed': 'Не удалось изменить UWP loopback; запустите ArcadiaPlus от имени администратора',
  'enabled': 'Включено',
  'disabled': 'Отключено',
  'activeConnections': 'Активные подключения',
  'closeAll': 'Закрыть все',
  'closeConnection': 'Закрыть подключение',
  'noConnections': 'Нет активных подключений',
  'serviceNotRunningTitle': 'Сервис не запущен',
  'startServiceToViewConnections2':
      'Запустите сервис ArcadiaPlus для просмотра активных подключений',
  'noActiveConnectionsTitle': 'Нет активных подключений',
  'connectionsWillAppear2':
      'Активные подключения появятся здесь, когда данные пройдут через прокси',
  'totalUploadShort': 'Всего отправлено',
  'totalDownloadShort': 'Всего загружено',
  'cancel': 'Отмена',
  'confirm': 'Подтвердить',
  'save': 'Сохранить',
  'delete': 'Удалить',
  'edit': 'Редактировать',
  'add': 'Добавить',
  'refresh': 'Обновить',
  'copy': 'Копировать',
  'close': 'Закрыть',
  'back': 'Назад',
  'actions': 'Действия',
  'restartServiceDesc': 'Перезапустить сервис ArcadiaPlus',
  'resetSettings': 'Сбросить настройки',
  'resetSettingsDesc': 'Сбросить все настройки по умолчанию',
  'disclaimer': 'Отказ от ответственности',
  'disclaimerDesc': 'Условия использования и юридические уведомления',
  'disclaimerTitle': 'Условия использования',
  'disclaimerContent':
      'ArcadiaPlus — это клиент сетевого прокси, и использовать его '
      'можно только там, где это допускает закон. Вы сами отвечаете '
      'за соблюдение местного законодательства, условий используемых '
      'сетей, а также применимых правил экспортного контроля и '
      'санкций. Противоправное использование не является разрешённой '
      'целью и нарушает лицензию. В пределах, допускаемых законом, '
      'авторы и участники не несут ответственности за последствия '
      'противоправного использования этого ПО или производных работ '
      'третьими лицами.',
  'disclaimerWarning':
      'Использование этого ПО в нарушение закона нарушает лицензию и '
      'может повлечь юридические последствия.',
  'understood': 'Понятно',
  'aboutArcadiaPlus': 'О ArcadiaPlus',
  'aboutArcadiaPlusDesc': 'Узнать больше об этом приложении',
  'aboutDescription': 'ArcadiaPlus - современный кроссплатформенный прокси-клиент, созданный на Flutter и Rust.',
  'features': 'Функции',
  'featureSpeed': 'Высокопроизводительное ядро Rust',
  'featureTheme': 'Динамические цвета Material You',
  'featurePlatform': 'Кроссплатформенная поддержка',
  'featureSecurity': 'Множество прокси-протоколов',
  'featureRules': 'Гибкие правила маршрутизации',
  'featureDns': 'Встроенный DNS-сервер',
  'supportedProtocols': 'Поддерживаемые протоколы',
  'openSource': 'Доступный исходный код',
  'openSourceDesc': 'Создано на Flutter и Rust',
  'license': 'Лицензия',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': 'ОШИБКА',
  'warning': 'ПРЕДУПРЕЖДЕНИЕ',
  'info': 'ИНФО',
  'debug': 'ОТЛАДКА',
  // IP Check
  'ipCopied': 'IP-адрес скопирован',
  'proxyConnection': 'Прокси-соединение',
  'directConnection': 'Прямое соединение',
  'loading': 'Загрузка...',
  'networkRequestFailed': 'Сетевой запрос не удался',
  'ipAddress': 'IP-адрес',
  'source': 'Источник',
  'proxy': 'Прокси',
  'direct': 'Прямой',
  // Status
  'startingService': 'Запуск сервиса...',
  'arcadiaplusRunning': 'ArcadiaPlus работает',
  'uptime': 'Время работы',
  // Traffic
  'realTimeTraffic': 'Трафик в реальном времени',
  'noData': 'Нет данных',
  'total': 'Всего',
  // Home Screen
  'changeTheme': 'Сменить тему',
  'deviceModel': 'Модель устройства',
  'cpuThreads': 'Потоки CPU',
  // Profiles
  'addProfile': 'Добавить профиль',
  'noProfiles': 'Нет профилей',
  'addProfileHint': 'Добавьте профиль для начала',
  'lastUpdated': 'Последнее обновление',
  'inUse': 'Используется',
  'updateProfile': 'Обновить профиль',
  'editProfile': 'Редактировать профиль',
  'deleteProfile': 'Удалить профиль',
  'expiresOn': 'Истекает',
  'importUrl': 'Импорт из URL',
  'importUrlDesc': 'Импорт конфигурации из URL подписки',
  'importFile': 'Импорт из файла',
  'importFileDesc': 'Импорт конфигурации из локального файла',
  'importClipboard': 'Импорт из буфера обмена',
  'importClipboardDesc': 'Импорт конфигурации из буфера обмена',
  'profileName': 'Имя профиля',
  'profileNameHint': 'Введите имя профиля',
  'subscriptionUrl': 'URL подписки',
  'import': 'Импорт',
  'deleteProfileConfirm': 'Вы уверены, что хотите удалить этот профиль?',
  // Logs
  'logEntries': 'записей журнала',
  'clearLogs': 'Очистить логи',
  'noLogs': 'Нет логов',
  // Basic Config Screen
  'portSettings': 'Настройки портов',
  'httpPort': 'HTTP порт',
  'socksPort': 'SOCKS порт',
  'mixedPort': 'Смешанный порт',
  'proxyMode': 'Режим прокси',
  'mode': 'Режим',
  'ruleMode': 'Правило',
  'globalProxy': 'Глобальный',
  'ipv6': 'IPv6',
  'ipv6Support': 'Включить поддержку IPv6',
  'allowLan': 'Разрешить LAN',
  'allowLanEnabled': 'Включено - Другие устройства могут подключаться',
  'allowLanDisabled': 'Отключено - Только локально',
  'bindAddress': 'Адрес привязки',
  'externalControl': 'Внешнее управление',
  'externalController': 'Внешний контроллер',
  'controllerAddressHelp':
      'Пример: 127.0.0.1:9090. Для любого адреса нужен ключ.',
  'controllerInvalidAddress': 'Введите корректный IP-адрес и порт',
  'controllerNeedsSecret': 'Отключено · Требуется действительный ключ',
  'controllerSecretFormat': 'Используйте видимые символы ASCII без пробелов',
  'notSet': 'Не задано',
  'externalUi': 'Внешний UI',
  'secret': 'Секрет',
  'ruleModeName': 'Режим правил',
  'globalModeName': 'Глобальный режим',
  'directModeName': 'Прямой режим',
  'allIpv4Interfaces': 'Все IPv4 интерфейсы',
  'allIpv6Interfaces': 'Все IPv6 интерфейсы',
  'localhostIpv4': 'Только localhost IPv4',
  'localhostIpv6': 'Только localhost IPv6',
  'bindAddressInfo': 'Информация об адресе привязки',
  'currentAddress': 'Текущий адрес',
  'bindAddressAutoDesc': 'Адрес привязки определяется автоматически:',
  'yes': 'Да',
  'no': 'Нет',
  'addressTable': 'Таблица адресов:',
  'understand': 'Понятно',
  'lan': 'LAN',
  'validPortHint': 'Введите допустимый порт (1-65535)',
  // Proxies Screen
  'noActiveProfile': 'Сначала выберите профиль',
  'goToProfiles': 'Перейти к профилям',
  'noProxies': 'Нет доступных прокси',
  'noProxyNodes': 'Прокси-узлы не найдены в конфигурации',
  'proxyGroups': 'Группы прокси',
  'searchNodes': 'Поиск узлов',
  'noMatchingNodes': 'Нет подходящих узлов',
  'proxyPreviewNotice': 'Выбор сохранён для следующего подключения. Загрузите профиль в ядро для проверки задержки.',
  'nodes': 'узлов',
  'latencyTest': 'Тест задержки',
  'lowestLatency': 'Минимальная задержка',
  'notTested': 'Н/Д',
  'timeout': 'Таймаут',
  'failed': 'Ошибка',
  // Quick Actions
  'systemProxyEnabled': 'Системный прокси включен',
  'systemProxyDisabled': 'Системный прокси отключен',
  'enableSystemProxyFailed': 'Не удалось включить системный прокси',
  'disableSystemProxyFailed': 'Не удалось отключить системный прокси',
  'switchedTo': 'Переключено на',
  'setSystemHttpSocksProxy': 'Установить системный HTTP/SOCKS прокси',
  'proxyModeDesc': 'Описание режима прокси',
  'ruleModeDesc': 'Маршрутизация трафика по правилам',
  'globalModeDesc': 'Новые подключения используют маршрут, выбранный в GLOBAL.',
  'settingSaveFailed': 'Не удалось сохранить эту настройку.',
  'vpnProxy': 'VPN прокси',
  'globalModeRunning': 'Глобальный прокси работает',
  'ruleModeRunning': 'Режим правил работает',
  'smartRouting': 'Умная маршрутизация',
  'allProxy': 'Всё через прокси',
  'recommended': 'Рекомендуется',
  'rustInitErrorTitle': 'Ошибка инициализации',
  'rustInitErrorMessage': 'Не удалось загрузить нативное ядро. Без него ArcadiaPlus не может запуститься.',
  'rustInitErrorDetails': 'Сведения об ошибке',
  'rustInitErrorAffectedFeatures': 'Затронутые функции',
  'rustInitErrorFeatureVpn': '• VPN-подключение',
  'rustInitErrorFeatureProxy': '• Работа прокси',
  'rustInitErrorFeatureProfiles': '• Активация профилей',
  'rustInitErrorSuggestions': 'Рекомендации',
  'rustInitErrorSuggestion1': '• Перезапустите приложение',
  'rustInitErrorSuggestion2': '• Переустановите последнюю версию',
  'rustInitErrorSuggestion3': '• Проверьте совместимость устройства',
  'rustInitErrorRetry': 'Повторить',
  'rustInitErrorContinue': 'Всё равно продолжить',
};

// =============================================================================
// Simplified Chinese (简体中文) - zh_CN
// =============================================================================
const Map<String, String> _zhCNStrings = {
  'appName': 'ArcadiaPlus',
  'settings': '设置',
  'home': '首页',
  'connections': '连接',
  'connectionsShort': '连接',
  'logs': '日志',
  'profiles': '配置',
  'requests': '请求',
  'tools': '工具',
  'dashboard': '仪表盘',
  'proxies': '代理',
  'serviceStatus': '服务状态',
  'running': '运行中',
  'stopped': '已停止',
  'starting': '启动中...',
  'stopping': '停止中...',
  'startService': '启动服务',
  'stopService': '停止服务',
  'restartService': '重启服务',
  'serviceNotRunning': 'ArcadiaPlus 服务未运行',
  'trafficStatistics': '流量统计',
  'download': '下载',
  'upload': '上传',
  'totalDownload': '总下载',
  'totalUpload': '总上传',
  'downloadSpeed': '下载速度',
  'uploadSpeed': '上传速度',
  'quickActions': '快捷操作',
  'ipCheck': 'IP 检测',
  'reloadConfig': '重载配置',
  'clearStats': '清除统计',
  'testConfig': '测试配置',
  'viewLogs': '查看日志',
  'viewLogsDesc': '查看运行时日志和调试信息',
  'systemInformation': '系统信息',
  'platform': '平台',
  'version': '版本',
  'memory': '内存',
  'cpuCores': 'CPU 核心',
  'about': '关于',
  'appVersion': '应用版本',
  'buildInfo': '构建信息',
  'appearance': '外观',
  'themeMode': '主题模式',
  'themeStyle': '主题风格',
  'dynamicColors': '动态颜色',
  'useSystemAccentColors': '使用系统强调色',
  'auto': '自动',
  'light': '浅色',
  'dark': '深色',
  'theme': '主题',
  'themeColors': '主题颜色',
  'chooseTheme': '选择主题',
  'service': '服务',
  'logLevel': '日志级别',
  'autoStart': '自动启动',
  'startOnBoot': '开机启动',
  'language': '语言',
  'selectLanguage': '选择语言',
  'systemDefault': '系统默认',
  'system': '跟随系统',
  'hapticFeedback': '震动反馈',
  'hapticFeedbackDesc': '操作时触发手机震动',
  'configuration': '配置',
  'basicConfig': '基本配置',
  'basicConfigDesc': '端口、模式、日志等基本设置',
  'advancedConfig': '高级配置',
  'rootCapture': '透明 TCP 接管',
  'rootCaptureScope':
      '启用后会停止 Android VPN，仅接管新建的 IPv4 TCP 连接。IPv6 和 UDP 流量不经过 ArcadiaPlus。',
  'rootCleanupPending': 'Root 规则尚未清理完毕',
  'rootCleanupRetry': '重试清理',
  'advancedConfigDesc': 'TCP、测速、进程等高级设置',
  'dnsSettings': 'DNS 设置',
  'dnsSettingsDesc': 'DNS 服务器、Fake-IP、Fallback 等',
  'network': '网络',
  'networkSettings': '网络设置',
  'systemProxyTunUwp': '系统代理、TUN、UWP 回环',
  'systemProxy': '系统代理',
  'bypassDomains': '绕过域名',
  'bypassDomainsDesc': '仅在系统代理启用时生效',
  'tunMode': 'TUN 模式',
  'tunModeDesc': '需要管理员权限',
  'uwpLoopback': 'UWP 回环',
  'uwpLoopbackTool': 'UWP 回环工具',
  'uwpLoopbackToolDesc': '按应用管理 AppContainer 回环豁免（访问本地代理）',
  'aboutUwpLoopback': '关于 UWP 回环',
  'uwpLoopbackExplain':
      'Windows UWP 应用默认无法访问本地代理。启用 UWP 回环豁免后，这些应用可以通过本地代理访问网络。',
  'requiresAdmin': '此操作需要管理员权限',
  'uwpToolUpdated': 'UWP 回环已更新',
  'uwpToolFailed': 'UWP 回环修改失败，请以管理员身份运行 ArcadiaPlus 后重试',
  'enabled': '已启用',
  'disabled': '已禁用',
  'activeConnections': '活动连接',
  'closeAll': '关闭全部',
  'closeConnection': '关闭连接',
  'noConnections': '无活动连接',
  'serviceNotRunningTitle': '服务未运行',
  'startServiceToViewConnections2': '启动 ArcadiaPlus 服务以查看活动连接',
  'noActiveConnectionsTitle': '无活动连接',
  'connectionsWillAppear2': '当数据流经代理时，活动连接将显示在此处',
  'totalUploadShort': '总上传',
  'totalDownloadShort': '总下载',
  'cancel': '取消',
  'confirm': '确认',
  'save': '保存',
  'delete': '删除',
  'edit': '编辑',
  'add': '添加',
  'refresh': '刷新',
  'copy': '复制',
  'close': '关闭',
  'back': '返回',
  'actions': '操作',
  'restartServiceDesc': '重启 ArcadiaPlus 服务',
  'resetSettings': '重置设置',
  'resetSettingsDesc': '重置所有设置为默认值',
  'disclaimer': '免责声明',
  'disclaimerDesc': '使用条款和法律声明',
  'disclaimerTitle': '使用条款',
  'disclaimerContent':
      'ArcadiaPlus 是网络代理客户端，只可在你所在司法辖区法律允许的范围内使用。'
      '你需要自行确保使用行为符合当地法律、所接入网络的条款以及适用的出口管制与制裁规定。'
      '违法用途不属于授权目的，并构成对许可条款的违反。'
      '在法律允许的范围内，任何人使用本软件或其衍生作品从事违法行为所产生的后果，作者与贡献者均不承担责任。',
  'disclaimerWarning': '将本软件用于违法用途会违反许可条款，并可能带来法律后果。',
  'understood': '我已了解',
  'aboutArcadiaPlus': '关于 ArcadiaPlus',
  'aboutArcadiaPlusDesc': '了解更多关于此应用',
  'aboutDescription': 'ArcadiaPlus 是一款现代化的跨平台代理客户端，使用 Flutter 和 Rust 构建。它提供了精美的 Material You 界面和强大的代理功能。',
  'features': '功能特性',
  'featureSpeed': '高性能 Rust 核心',
  'featureTheme': 'Material You 动态颜色',
  'featurePlatform': '跨平台支持',
  'featureSecurity': '多种代理协议',
  'featureRules': '灵活的路由规则',
  'featureDns': '内置 DNS 服务器',
  'supportedProtocols': '支持的协议',
  'openSource': '源码开放',
  'openSourceDesc': '使用 Flutter & Rust 构建',
  'license': '许可证',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': '错误',
  'warning': '警告',
  'info': '信息',
  'debug': '调试',
  // IP Check
  'ipCopied': 'IP 地址已复制',
  'proxyConnection': '代理连接',
  'directConnection': '直连',
  'loading': '加载中...',
  'networkRequestFailed': '网络请求失败',
  'ipAddress': 'IP 地址',
  'source': '来源',
  'proxy': '代理',
  'direct': '直连',
  // Status
  'startingService': '正在启动服务...',
  'arcadiaplusRunning': 'ArcadiaPlus 正在运行',
  'uptime': '运行时间',
  // Traffic
  'realTimeTraffic': '实时流量',
  'noData': '暂无数据',
  'total': '总计',
  // Home Screen
  'changeTheme': '更换主题',
  'deviceModel': '设备型号',
  'cpuThreads': 'CPU 线程',
  // Profiles
  'addProfile': '添加配置',
  'noProfiles': '暂无配置',
  'addProfileHint': '添加一个配置以开始使用',
  'lastUpdated': '最后更新',
  'inUse': '使用中',
  'updateProfile': '更新配置',
  'editProfile': '编辑配置',
  'deleteProfile': '删除配置',
  'expiresOn': '到期时间',
  'importUrl': '从 URL 导入',
  'importUrlDesc': '从订阅 URL 导入配置',
  'importFile': '从文件导入',
  'importFileDesc': '从本地文件导入配置',
  'importClipboard': '从剪贴板导入',
  'importClipboardDesc': '从剪贴板导入配置',
  'profileName': '配置名称',
  'profileNameHint': '输入配置名称',
  'subscriptionUrl': '订阅 URL',
  'import': '导入',
  'deleteProfileConfirm': '确定要删除此配置吗？',
  // Logs
  'logEntries': '条日志',
  'clearLogs': '清除日志',
  'noLogs': '暂无日志',
  // Basic Config Screen
  'portSettings': '端口设置',
  'httpPort': 'HTTP 端口',
  'socksPort': 'SOCKS 端口',
  'mixedPort': '混合端口',
  'proxyMode': '代理模式',
  'mode': '模式',
  'ruleMode': '规则',
  'globalProxy': '全局',
  'ipv6': 'IPv6',
  'ipv6Support': '启用 IPv6 支持',
  'allowLan': '允许局域网',
  'allowLanEnabled': '已启用 - 其他设备可以连接',
  'allowLanDisabled': '已禁用 - 仅本地',
  'bindAddress': '绑定地址',
  'externalControl': '外部控制',
  'externalController': '外部控制器',
  'controllerAddressHelp': '例如 127.0.0.1:9090。所有地址都需要密钥。',
  'controllerInvalidAddress': '请输入有效的 IP 地址和端口',
  'controllerNeedsSecret': '已停用 · 请设置有效密钥',
  'controllerSecretFormat': '密钥仅支持可见 ASCII 字符，不含空格',
  'notSet': '未设置',
  'externalUi': '外部 UI',
  'secret': '密钥',
  'ruleModeName': '规则模式',
  'globalModeName': '全局模式',
  'directModeName': '直连模式',
  'allIpv4Interfaces': '所有 IPv4 接口',
  'allIpv6Interfaces': '所有 IPv6 接口',
  'localhostIpv4': '仅本地 IPv4',
  'localhostIpv6': '仅本地 IPv6',
  'bindAddressInfo': '绑定地址信息',
  'currentAddress': '当前地址',
  'bindAddressAutoDesc': '绑定地址由以下设置自动确定：',
  'yes': '是',
  'no': '否',
  'addressTable': '地址表：',
  'understand': '了解',
  'lan': '局域网',
  'validPortHint': '请输入有效端口 (1-65535)',
  // Proxies Screen
  'noActiveProfile': '请先选择一个配置',
  'goToProfiles': '前往配置',
  'noProxies': '无可用代理',
  'noProxyNodes': '配置中未找到代理节点',
  'proxyGroups': '代理组',
  'searchNodes': '搜索节点',
  'noMatchingNodes': '没有匹配的节点',
  'proxyPreviewNotice': '当前为预选模式。启动连接后应用节点选择并启用延迟测试。',
  'nodes': '节点',
  'latencyTest': '延迟测试',
  'lowestLatency': '最低延迟',
  'notTested': '未测试',
  'timeout': '超时',
  'failed': '失败',
  'settingSaveFailed': '无法保存此设置。',
  // Quick Actions
  'systemProxyEnabled': '系统代理已启用',
  'systemProxyDisabled': '系统代理已禁用',
  'enableSystemProxyFailed': '启用系统代理失败',
  'disableSystemProxyFailed': '禁用系统代理失败',
  'switchedTo': '已切换到',
  'setSystemHttpSocksProxy': '设置系统 HTTP/SOCKS 代理',
  'proxyModeDesc': '代理模式说明',
  'ruleModeDesc': '按当前配置的规则顺序，为每个连接选择出口。',
  'globalModeDesc': '新连接使用 GLOBAL 策略组选定的出口。',
  'vpnProxy': 'VPN 代理',
  'globalModeRunning': '全局代理运行中',
  'ruleModeRunning': '规则模式运行中',
  'smartRouting': '智能路由',
  'allProxy': '全部代理',
  'recommended': '推荐',
  // Advanced Config Screen
  'tcpSettings': 'TCP 设置',
  'tcpKeepAlive': 'TCP Keep-Alive',
  'tcpKeepAliveInterval': 'TCP Keep-Alive 间隔',
  'tcpConcurrent': 'TCP 并发',
  'tcpConcurrentDesc': '启用 TCP 并发连接',
  'speedTestSettings': '测速设置',
  'speedTestUrl': '测速 URL',
  'unifiedDelay': '统一延迟',
  'unifiedDelayDesc': '使用统一的延迟计算方式',
  'appendSystemDns': '追加系统 DNS',
  'appendSystemDnsDesc': '将系统 DNS 追加到 nameserver',
  'processRelated': '进程相关',
  'findProcess': '查找进程',
  'findProcessDesc': '启用进程名匹配规则',
  'seconds': '秒',
  // DNS Settings Screen
  'basicSettings': '基础设置',
  'overrideDns': '覆盖 DNS',
  'overrideDnsDesc': '启用后将覆盖系统 DNS',
  'dnsStatus': 'DNS 状态',
  'listenAddress': '监听地址',
  'hostsSettings': 'Hosts 设置',
  'advancedSettings': '高级设置',
  'dnsMode': 'DNS 模式',
  'normalMode': '普通模式',
  'fakeIpMode': 'Fake-IP 模式',
  'dnsServers': 'DNS 服务器',
  'servers': '个服务器',
  'fallbackServers': 'Fallback 服务器',
  'nameservers': 'Nameservers',
  'addNewItem': '添加新项...',
  'noDataYet': '暂无数据',
  'rustInitErrorTitle': '初始化失败',
  'rustInitErrorMessage': '原生核心加载失败。缺少原生核心时 ArcadiaPlus 无法启动。',
  'rustInitErrorDetails': '错误详情',
  'rustInitErrorAffectedFeatures': '受影响的功能',
  'rustInitErrorFeatureVpn': '• VPN 连接',
  'rustInitErrorFeatureProxy': '• 代理功能',
  'rustInitErrorFeatureProfiles': '• 配置激活',
  'rustInitErrorSuggestions': '处理建议',
  'rustInitErrorSuggestion1': '• 重新启动应用',
  'rustInitErrorSuggestion2': '• 重新安装最新版本',
  'rustInitErrorSuggestion3': '• 检查设备兼容性',
  'rustInitErrorRetry': '重试',
  'rustInitErrorContinue': '仍然继续',
};

// =============================================================================
// Traditional Chinese (繁體中文) - zh_TW
// =============================================================================
const Map<String, String> _zhTWStrings = {
  'appName': 'ArcadiaPlus',
  'settings': '設定',
  'home': '首頁',
  'connections': '連線',
  'connectionsShort': '連線',
  'logs': '日誌',
  'profiles': '設定檔',
  'requests': '請求',
  'tools': '工具',
  'dashboard': '儀表板',
  'proxies': '代理',
  'serviceStatus': '服務狀態',
  'running': '執行中',
  'stopped': '已停止',
  'starting': '啟動中...',
  'stopping': '停止中...',
  'startService': '啟動服務',
  'stopService': '停止服務',
  'restartService': '重新啟動服務',
  'serviceNotRunning': 'ArcadiaPlus 服務未執行',
  'trafficStatistics': '流量統計',
  'download': '下載',
  'upload': '上傳',
  'totalDownload': '總下載',
  'totalUpload': '總上傳',
  'downloadSpeed': '下載速度',
  'uploadSpeed': '上傳速度',
  'quickActions': '快速操作',
  'ipCheck': 'IP 檢測',
  'reloadConfig': '重新載入設定',
  'clearStats': '清除統計',
  'testConfig': '測試設定',
  'viewLogs': '檢視日誌',
  'viewLogsDesc': '檢視執行時日誌和除錯資訊',
  'systemInformation': '系統資訊',
  'platform': '平台',
  'version': '版本',
  'memory': '記憶體',
  'cpuCores': 'CPU 核心',
  'about': '關於',
  'appVersion': '應用程式版本',
  'buildInfo': '建置資訊',
  'appearance': '外觀',
  'themeMode': '主題模式',
  'themeStyle': '主題風格',
  'dynamicColors': '動態顏色',
  'useSystemAccentColors': '使用系統強調色',
  'auto': '自動',
  'light': '淺色',
  'dark': '深色',
  'theme': '主題',
  'themeColors': '主題顏色',
  'chooseTheme': '選擇主題',
  'service': '服務',
  'logLevel': '日誌等級',
  'autoStart': '自動啟動',
  'startOnBoot': '開機啟動',
  'language': '語言',
  'selectLanguage': '選擇語言',
  'systemDefault': '系統預設',
  'system': '跟隨系統',
  'hapticFeedback': '震動反饋',
  'hapticFeedbackDesc': '操作時觸發手機震動',
  'configuration': '設定',
  'basicConfig': '基本設定',
  'basicConfigDesc': '連接埠、模式、日誌等基本設定',
  'advancedConfig': '進階設定',
  'rootCapture': '透明 TCP 代理',
  'rootCaptureScope':
      '啟用後會停止 Android VPN，僅接管新建立的 IPv4 TCP 連線。IPv6 和 UDP 流量不會經過 ArcadiaPlus。',
  'rootCleanupPending': 'Root 規則尚未清理完畢',
  'rootCleanupRetry': '重試清理',
  'advancedConfigDesc': 'TCP、測速、程序等進階設定',
  'dnsSettings': 'DNS 設定',
  'dnsSettingsDesc': 'DNS 伺服器、Fake-IP、Fallback 等',
  'network': '網路',
  'networkSettings': '網路設定',
  'systemProxyTunUwp': '系統代理、TUN、UWP 回環',
  'systemProxy': '系統代理',
  'bypassDomains': '繞過網域',
  'bypassDomainsDesc': '僅在系統代理啟用時生效',
  'tunMode': 'TUN 模式',
  'tunModeDesc': '需要管理員權限',
  'uwpLoopback': 'UWP 回環',
  'uwpLoopbackTool': 'UWP 回環工具',
  'uwpLoopbackToolDesc': '按應用管理 AppContainer 回環豁免（存取本機代理）',
  'aboutUwpLoopback': '關於 UWP 回環',
  'uwpLoopbackExplain':
      'Windows UWP 應用程式預設無法存取本機代理。啟用 UWP 回環豁免後，這些應用程式可以透過本機代理存取網路。',
  'requiresAdmin': '此操作需要管理員權限',
  'uwpToolUpdated': 'UWP 回環已更新',
  'uwpToolFailed': 'UWP 回環修改失敗，請以系統管理員身分執行 ArcadiaPlus 後重試',
  'enabled': '已啟用',
  'disabled': '已停用',
  'activeConnections': '活動連線',
  'closeAll': '關閉全部',
  'closeConnection': '關閉連線',
  'noConnections': '無活動連線',
  'serviceNotRunningTitle': '服務未執行',
  'startServiceToViewConnections2': '啟動 ArcadiaPlus 服務以檢視活動連線',
  'noActiveConnectionsTitle': '無活動連線',
  'connectionsWillAppear2': '當資料流經代理時，活動連線將顯示在此處',
  'totalUploadShort': '總上傳',
  'totalDownloadShort': '總下載',
  'cancel': '取消',
  'confirm': '確認',
  'save': '儲存',
  'delete': '刪除',
  'edit': '編輯',
  'add': '新增',
  'refresh': '重新整理',
  'copy': '複製',
  'close': '關閉',
  'back': '返回',
  'actions': '操作',
  'restartServiceDesc': '重新啟動 ArcadiaPlus 服務',
  'resetSettings': '重設設定',
  'resetSettingsDesc': '將所有設定重設為預設值',
  'disclaimer': '免責聲明',
  'disclaimerDesc': '使用條款和法律聲明',
  'disclaimerTitle': '使用條款',
  'disclaimerContent':
      'ArcadiaPlus 是網路代理客戶端，僅可在你所在司法管轄區法律允許的範圍內使用。'
      '你需要自行確保使用行為符合當地法律、所連接網路的條款以及適用的出口管制與制裁規定。'
      '違法用途不屬於授權目的，並構成對授權條款的違反。'
      '在法律允許的範圍內，任何人使用本軟體或其衍生作品從事違法行為所產生的後果，作者與貢獻者均不承擔責任。',
  'disclaimerWarning': '將本軟體用於違法用途會違反授權條款，並可能帶來法律後果。',
  'understood': '我已了解',
  'aboutArcadiaPlus': '關於 ArcadiaPlus',
  'aboutArcadiaPlusDesc': '了解更多關於此應用程式',
  'aboutDescription': 'ArcadiaPlus 是一款現代化的跨平台代理用戶端，使用 Flutter 和 Rust 建置。它提供了精美的 Material You 介面和強大的代理功能。',
  'features': '功能特性',
  'featureSpeed': '高效能 Rust 核心',
  'featureTheme': 'Material You 動態顏色',
  'featurePlatform': '跨平台支援',
  'featureSecurity': '多種代理協定',
  'featureRules': '靈活的路由規則',
  'featureDns': '內建 DNS 伺服器',
  'supportedProtocols': '支援的協定',
  'openSource': '原始碼開放',
  'openSourceDesc': '使用 Flutter & Rust 建置',
  'license': '授權條款',
  'licenseName': 'PolyForm Noncommercial 1.0.0',
  'error': '錯誤',
  'warning': '警告',
  'info': '資訊',
  'debug': '除錯',
  // IP Check
  'ipCopied': 'IP 位址已複製',
  'proxyConnection': '代理連線',
  'directConnection': '直接連線',
  'loading': '載入中...',
  'networkRequestFailed': '網路請求失敗',
  'ipAddress': 'IP 位址',
  'source': '來源',
  'proxy': '代理',
  'direct': '直連',
  // Status
  'startingService': '正在啟動服務...',
  'arcadiaplusRunning': 'ArcadiaPlus 正在執行',
  'uptime': '執行時間',
  // Traffic
  'realTimeTraffic': '即時流量',
  'noData': '暫無資料',
  'total': '總計',
  // Home Screen
  'changeTheme': '更換主題',
  'deviceModel': '裝置型號',
  'cpuThreads': 'CPU 執行緒',
  // Profiles
  'addProfile': '新增設定檔',
  'noProfiles': '暫無設定檔',
  'addProfileHint': '新增一個設定檔以開始使用',
  'lastUpdated': '最後更新',
  'inUse': '使用中',
  'updateProfile': '更新設定檔',
  'editProfile': '編輯設定檔',
  'deleteProfile': '刪除設定檔',
  'expiresOn': '到期時間',
  'importUrl': '從 URL 匯入',
  'importUrlDesc': '從訂閱 URL 匯入設定',
  'importFile': '從檔案匯入',
  'importFileDesc': '從本機檔案匯入設定',
  'importClipboard': '從剪貼簿匯入',
  'importClipboardDesc': '從剪貼簿匯入設定',
  'profileName': '設定檔名稱',
  'profileNameHint': '輸入設定檔名稱',
  'subscriptionUrl': '訂閱 URL',
  'import': '匯入',
  'deleteProfileConfirm': '確定要刪除此設定檔嗎？',
  // Logs
  'logEntries': '條日誌',
  'clearLogs': '清除日誌',
  'noLogs': '暫無日誌',
  // Basic Config Screen
  'portSettings': '連接埠設定',
  'httpPort': 'HTTP 連接埠',
  'socksPort': 'SOCKS 連接埠',
  'mixedPort': '混合連接埠',
  'proxyMode': '代理模式',
  'mode': '模式',
  'ruleMode': '規則',
  'globalProxy': '全域',
  'ipv6': 'IPv6',
  'ipv6Support': '啟用 IPv6 支援',
  'allowLan': '允許區域網路',
  'allowLanEnabled': '已啟用 - 其他裝置可以連線',
  'allowLanDisabled': '已停用 - 僅本機',
  'bindAddress': '繫結位址',
  'externalControl': '外部控制',
  'externalController': '外部控制器',
  'controllerAddressHelp': '例如 127.0.0.1:9090。所有位址都需要金鑰。',
  'controllerInvalidAddress': '請輸入有效的 IP 位址和連接埠',
  'controllerNeedsSecret': '已停用 · 請設定有效金鑰',
  'controllerSecretFormat': '金鑰僅支援可見 ASCII 字元，不含空格',
  'notSet': '未設定',
  'externalUi': '外部 UI',
  'secret': '金鑰',
  'ruleModeName': '規則模式',
  'globalModeName': '全域模式',
  'directModeName': '直連模式',
  'allIpv4Interfaces': '所有 IPv4 介面',
  'allIpv6Interfaces': '所有 IPv6 介面',
  'localhostIpv4': '僅本機 IPv4',
  'localhostIpv6': '僅本機 IPv6',
  'bindAddressInfo': '繫結位址資訊',
  'currentAddress': '目前位址',
  'bindAddressAutoDesc': '繫結位址由以下設定自動決定：',
  'yes': '是',
  'no': '否',
  'addressTable': '位址表：',
  'understand': '了解',
  'lan': '區域網路',
  'validPortHint': '請輸入有效連接埠 (1-65535)',
  // Proxies Screen
  'noActiveProfile': '請先選擇一個設定檔',
  'goToProfiles': '前往設定檔',
  'noProxies': '無可用代理',
  'noProxyNodes': '設定中未找到代理節點',
  'proxyGroups': '代理群組',
  'searchNodes': '搜尋節點',
  'noMatchingNodes': '沒有符合的節點',
  'proxyPreviewNotice': '目前為預選模式。啟動連線後套用節點選擇並啟用延遲測試。',
  'nodes': '節點',
  'latencyTest': '延遲測試',
  'lowestLatency': '最低延遲',
  'notTested': '未測試',
  'timeout': '逾時',
  'failed': '失敗',
  'settingSaveFailed': '無法儲存此設定。',
  // Quick Actions
  'systemProxyEnabled': '系統代理已啟用',
  'systemProxyDisabled': '系統代理已停用',
  'enableSystemProxyFailed': '啟用系統代理失敗',
  'disableSystemProxyFailed': '停用系統代理失敗',
  'switchedTo': '已切換至',
  'setSystemHttpSocksProxy': '設定系統 HTTP/SOCKS 代理',
  'proxyModeDesc': '代理模式說明',
  'ruleModeDesc': '依目前設定檔的規則順序，為每個連線選擇出口。',
  'globalModeDesc': '新連線使用 GLOBAL 策略群組選定的出口。',
  'vpnProxy': 'VPN 代理',
  'globalModeRunning': '全域代理執行中',
  'ruleModeRunning': '規則模式執行中',
  'smartRouting': '智慧路由',
  'allProxy': '全部代理',
  'recommended': '建議',
  'rustInitErrorTitle': '初始化失敗',
  'rustInitErrorMessage': '原生核心載入失敗。缺少原生核心時 ArcadiaPlus 無法啟動。',
  'rustInitErrorDetails': '錯誤詳情',
  'rustInitErrorAffectedFeatures': '受影響的功能',
  'rustInitErrorFeatureVpn': '• VPN 連線',
  'rustInitErrorFeatureProxy': '• 代理功能',
  'rustInitErrorFeatureProfiles': '• 設定檔啟用',
  'rustInitErrorSuggestions': '處理建議',
  'rustInitErrorSuggestion1': '• 重新啟動應用程式',
  'rustInitErrorSuggestion2': '• 重新安裝最新版本',
  'rustInitErrorSuggestion3': '• 檢查裝置相容性',
  'rustInitErrorRetry': '重試',
  'rustInitErrorContinue': '仍然繼續',
};

const Map<String, String> _deAdvancedStrings = {
  'tcpSettings': 'TCP-Einstellungen',
  'tcpKeepAlive': 'TCP-Keep-Alive',
  'tcpKeepAliveInterval': 'TCP-Keep-Alive-Intervall',
  'tcpConcurrent': 'Parallele TCP-Verbindungen',
  'tcpConcurrentDesc': 'Parallele TCP-Verbindungen aktivieren',
  'speedTestSettings': 'Geschwindigkeitstest-Einstellungen',
  'speedTestUrl': 'URL für Geschwindigkeitstest',
  'unifiedDelay': 'Einheitliche Verzögerung',
  'unifiedDelayDesc': 'Einheitliche Verzögerungsberechnung verwenden',
  'appendSystemDns': 'System-DNS anhängen',
  'appendSystemDnsDesc': 'System-DNS an die Nameserver anhängen',
  'processRelated': 'Prozessbezogen',
  'findProcess': 'Prozess suchen',
  'findProcessDesc': 'Regeln zur Prozessnamenszuordnung aktivieren',
  'seconds': 's',
  'basicSettings': 'Grundeinstellungen',
  'overrideDns': 'DNS überschreiben',
  'overrideDnsDesc': 'System-DNS überschreiben, wenn aktiviert',
  'dnsStatus': 'DNS-Status',
  'listenAddress': 'Abhöradresse',
  'hostsSettings': 'Hosts-Einstellungen',
  'advancedSettings': 'Erweiterte Einstellungen',
  'dnsMode': 'DNS-Modus',
  'normalMode': 'Normalmodus',
  'fakeIpMode': 'Fake-IP-Modus',
  'dnsServers': 'DNS-Server',
  'servers': 'Server',
  'fallbackServers': 'Ausweichserver',
  'nameservers': 'Nameserver',
  'addNewItem': 'Neues Element hinzufügen...',
  'noDataYet': 'Noch keine Daten',
};

const Map<String, String> _esAdvancedStrings = {
  'tcpSettings': 'Configuración TCP',
  'tcpKeepAlive': 'Conexión persistente TCP',
  'tcpKeepAliveInterval': 'Intervalo de conexión persistente TCP',
  'tcpConcurrent': 'Conexiones TCP simultáneas',
  'tcpConcurrentDesc': 'Activar conexiones TCP simultáneas',
  'speedTestSettings': 'Configuración de prueba de velocidad',
  'speedTestUrl': 'URL de prueba de velocidad',
  'unifiedDelay': 'Latencia unificada',
  'unifiedDelayDesc': 'Usar el cálculo de latencia unificada',
  'appendSystemDns': 'Añadir DNS del sistema',
  'appendSystemDnsDesc':
      'Añadir el DNS del sistema a los servidores de nombres',
  'processRelated': 'Opciones de procesos',
  'findProcess': 'Buscar proceso',
  'findProcessDesc': 'Activar reglas de coincidencia por nombre de proceso',
  'seconds': 's',
  'basicSettings': 'Configuración básica',
  'overrideDns': 'Sustituir DNS',
  'overrideDnsDesc': 'Sustituir el DNS del sistema al activarlo',
  'dnsStatus': 'Estado de DNS',
  'listenAddress': 'Dirección de escucha',
  'hostsSettings': 'Configuración de hosts',
  'advancedSettings': 'Configuración avanzada',
  'dnsMode': 'Modo DNS',
  'normalMode': 'Modo normal',
  'fakeIpMode': 'Modo Fake-IP',
  'dnsServers': 'Servidores DNS',
  'servers': 'servidores',
  'fallbackServers': 'Servidores alternativos',
  'nameservers': 'Servidores de nombres',
  'addNewItem': 'Añadir elemento...',
  'noDataYet': 'Aún no hay datos',
};

const Map<String, String> _frAdvancedStrings = {
  'tcpSettings': 'Paramètres TCP',
  'tcpKeepAlive': 'Maintien de connexion TCP',
  'tcpKeepAliveInterval': 'Intervalle de maintien TCP',
  'tcpConcurrent': 'Connexions TCP simultanées',
  'tcpConcurrentDesc': 'Activer les connexions TCP simultanées',
  'speedTestSettings': 'Paramètres du test de débit',
  'speedTestUrl': 'URL du test de débit',
  'unifiedDelay': 'Latence unifiée',
  'unifiedDelayDesc': 'Utiliser le calcul de latence unifiée',
  'appendSystemDns': 'Ajouter le DNS système',
  'appendSystemDnsDesc': 'Ajouter le DNS système aux serveurs de noms',
  'processRelated': 'Options des processus',
  'findProcess': 'Rechercher un processus',
  'findProcessDesc': 'Activer les règles basées sur le nom du processus',
  'seconds': 's',
  'basicSettings': 'Paramètres de base',
  'overrideDns': 'Remplacer le DNS',
  'overrideDnsDesc':
      'Remplacer le DNS système lorsque cette option est activée',
  'dnsStatus': 'État du DNS',
  'listenAddress': "Adresse d'écoute",
  'hostsSettings': 'Paramètres des hôtes',
  'advancedSettings': 'Paramètres avancés',
  'dnsMode': 'Mode DNS',
  'normalMode': 'Mode normal',
  'fakeIpMode': 'Mode Fake-IP',
  'dnsServers': 'Serveurs DNS',
  'servers': 'serveurs',
  'fallbackServers': 'Serveurs de secours',
  'nameservers': 'Serveurs de noms',
  'addNewItem': 'Ajouter un élément...',
  'noDataYet': 'Aucune donnée pour le moment',
};

const Map<String, String> _itAdvancedStrings = {
  'tcpSettings': 'Impostazioni TCP',
  'tcpKeepAlive': 'Mantenimento connessione TCP',
  'tcpKeepAliveInterval': 'Intervallo di mantenimento TCP',
  'tcpConcurrent': 'Connessioni TCP simultanee',
  'tcpConcurrentDesc': 'Abilita connessioni TCP simultanee',
  'speedTestSettings': 'Impostazioni test di velocità',
  'speedTestUrl': 'URL del test di velocità',
  'unifiedDelay': 'Latenza unificata',
  'unifiedDelayDesc': 'Usa il calcolo della latenza unificata',
  'appendSystemDns': 'Aggiungi DNS di sistema',
  'appendSystemDnsDesc': 'Aggiungi il DNS di sistema ai server dei nomi',
  'processRelated': 'Opzioni dei processi',
  'findProcess': 'Trova processo',
  'findProcessDesc': 'Abilita le regole basate sul nome del processo',
  'seconds': 's',
  'basicSettings': 'Impostazioni di base',
  'overrideDns': 'Sostituisci DNS',
  'overrideDnsDesc': 'Sostituisci il DNS di sistema quando abilitato',
  'dnsStatus': 'Stato DNS',
  'listenAddress': 'Indirizzo di ascolto',
  'hostsSettings': 'Impostazioni host',
  'advancedSettings': 'Impostazioni avanzate',
  'dnsMode': 'Modalità DNS',
  'normalMode': 'Modalità normale',
  'fakeIpMode': 'Modalità Fake-IP',
  'dnsServers': 'Server DNS',
  'servers': 'server',
  'fallbackServers': 'Server di riserva',
  'nameservers': 'Server dei nomi',
  'addNewItem': 'Aggiungi elemento...',
  'noDataYet': 'Nessun dato disponibile',
};

const Map<String, String> _jaAdvancedStrings = {
  'tcpSettings': 'TCP 設定',
  'tcpKeepAlive': 'TCP キープアライブ',
  'tcpKeepAliveInterval': 'TCP キープアライブ間隔',
  'tcpConcurrent': 'TCP 同時接続',
  'tcpConcurrentDesc': 'TCP 同時接続を有効にする',
  'speedTestSettings': '速度テスト設定',
  'speedTestUrl': '速度テスト URL',
  'unifiedDelay': '統一遅延',
  'unifiedDelayDesc': '統一された遅延計算を使用する',
  'appendSystemDns': 'システム DNS を追加',
  'appendSystemDnsDesc': 'システム DNS をネームサーバーに追加する',
  'processRelated': 'プロセス関連',
  'findProcess': 'プロセスを検索',
  'findProcessDesc': 'プロセス名による照合ルールを有効にする',
  'seconds': '秒',
  'basicSettings': '基本設定',
  'overrideDns': 'DNS を上書き',
  'overrideDnsDesc': '有効時にシステム DNS を上書きする',
  'dnsStatus': 'DNS 状態',
  'listenAddress': '待受アドレス',
  'hostsSettings': 'Hosts 設定',
  'advancedSettings': '詳細設定',
  'dnsMode': 'DNS モード',
  'normalMode': '通常モード',
  'fakeIpMode': 'Fake-IP モード',
  'dnsServers': 'DNS サーバー',
  'servers': 'サーバー',
  'fallbackServers': 'フォールバックサーバー',
  'nameservers': 'ネームサーバー',
  'addNewItem': '新しい項目を追加...',
  'noDataYet': 'データがありません',
};

const Map<String, String> _koAdvancedStrings = {
  'tcpSettings': 'TCP 설정',
  'tcpKeepAlive': 'TCP 연결 유지',
  'tcpKeepAliveInterval': 'TCP 연결 유지 간격',
  'tcpConcurrent': 'TCP 동시 연결',
  'tcpConcurrentDesc': 'TCP 동시 연결 사용',
  'speedTestSettings': '속도 테스트 설정',
  'speedTestUrl': '속도 테스트 URL',
  'unifiedDelay': '통합 지연 시간',
  'unifiedDelayDesc': '통합 지연 시간 계산 사용',
  'appendSystemDns': '시스템 DNS 추가',
  'appendSystemDnsDesc': '시스템 DNS를 네임 서버에 추가',
  'processRelated': '프로세스 관련',
  'findProcess': '프로세스 찾기',
  'findProcessDesc': '프로세스 이름 일치 규칙 사용',
  'seconds': '초',
  'basicSettings': '기본 설정',
  'overrideDns': 'DNS 재정의',
  'overrideDnsDesc': '사용할 때 시스템 DNS 재정의',
  'dnsStatus': 'DNS 상태',
  'listenAddress': '수신 주소',
  'hostsSettings': 'Hosts 설정',
  'advancedSettings': '고급 설정',
  'dnsMode': 'DNS 모드',
  'normalMode': '일반 모드',
  'fakeIpMode': 'Fake-IP 모드',
  'dnsServers': 'DNS 서버',
  'servers': '서버',
  'fallbackServers': '대체 서버',
  'nameservers': '네임 서버',
  'addNewItem': '새 항목 추가...',
  'noDataYet': '데이터가 없습니다',
};

const Map<String, String> _ptAdvancedStrings = {
  'tcpSettings': 'Configurações de TCP',
  'tcpKeepAlive': 'Manutenção de conexão TCP',
  'tcpKeepAliveInterval': 'Intervalo de manutenção TCP',
  'tcpConcurrent': 'Conexões TCP simultâneas',
  'tcpConcurrentDesc': 'Ativar conexões TCP simultâneas',
  'speedTestSettings': 'Configurações do teste de velocidade',
  'speedTestUrl': 'URL do teste de velocidade',
  'unifiedDelay': 'Latência unificada',
  'unifiedDelayDesc': 'Usar o cálculo de latência unificada',
  'appendSystemDns': 'Adicionar DNS do sistema',
  'appendSystemDnsDesc': 'Adicionar o DNS do sistema aos servidores de nomes',
  'processRelated': 'Opções de processos',
  'findProcess': 'Localizar processo',
  'findProcessDesc': 'Ativar regras baseadas no nome do processo',
  'seconds': 's',
  'basicSettings': 'Configurações básicas',
  'overrideDns': 'Substituir DNS',
  'overrideDnsDesc': 'Substituir o DNS do sistema quando ativado',
  'dnsStatus': 'Status do DNS',
  'listenAddress': 'Endereço de escuta',
  'hostsSettings': 'Configurações de hosts',
  'advancedSettings': 'Configurações avançadas',
  'dnsMode': 'Modo DNS',
  'normalMode': 'Modo normal',
  'fakeIpMode': 'Modo Fake-IP',
  'dnsServers': 'Servidores DNS',
  'servers': 'servidores',
  'fallbackServers': 'Servidores de contingência',
  'nameservers': 'Servidores de nomes',
  'addNewItem': 'Adicionar item...',
  'noDataYet': 'Ainda não há dados',
};

const Map<String, String> _ruAdvancedStrings = {
  'tcpSettings': 'Настройки TCP',
  'tcpKeepAlive': 'Поддержание TCP-соединения',
  'tcpKeepAliveInterval': 'Интервал поддержания TCP-соединения',
  'tcpConcurrent': 'Параллельные TCP-соединения',
  'tcpConcurrentDesc': 'Включить параллельные TCP-соединения',
  'speedTestSettings': 'Настройки проверки скорости',
  'speedTestUrl': 'URL для проверки скорости',
  'unifiedDelay': 'Унифицированная задержка',
  'unifiedDelayDesc': 'Использовать единый расчёт задержки',
  'appendSystemDns': 'Добавить системный DNS',
  'appendSystemDnsDesc': 'Добавить системный DNS к серверам имён',
  'processRelated': 'Параметры процессов',
  'findProcess': 'Найти процесс',
  'findProcessDesc': 'Включить правила по имени процесса',
  'seconds': 'с',
  'basicSettings': 'Основные настройки',
  'overrideDns': 'Переопределить DNS',
  'overrideDnsDesc': 'Переопределять системный DNS, когда включено',
  'dnsStatus': 'Состояние DNS',
  'listenAddress': 'Адрес прослушивания',
  'hostsSettings': 'Настройки hosts',
  'advancedSettings': 'Расширенные настройки',
  'dnsMode': 'Режим DNS',
  'normalMode': 'Обычный режим',
  'fakeIpMode': 'Режим Fake-IP',
  'dnsServers': 'DNS-серверы',
  'servers': 'серверы',
  'fallbackServers': 'Резервные серверы',
  'nameservers': 'Серверы имён',
  'addNewItem': 'Добавить элемент...',
  'noDataYet': 'Данных пока нет',
};

const Map<String, String> _zhTWAdvancedStrings = {
  'tcpSettings': 'TCP 設定',
  'tcpKeepAlive': 'TCP 連線保持',
  'tcpKeepAliveInterval': 'TCP 連線保持間隔',
  'tcpConcurrent': 'TCP 並行連線',
  'tcpConcurrentDesc': '啟用 TCP 並行連線',
  'speedTestSettings': '測速設定',
  'speedTestUrl': '測速 URL',
  'unifiedDelay': '統一延遲',
  'unifiedDelayDesc': '使用統一的延遲計算方式',
  'appendSystemDns': '附加系統 DNS',
  'appendSystemDnsDesc': '將系統 DNS 附加至名稱伺服器',
  'processRelated': '程序相關',
  'findProcess': '尋找程序',
  'findProcessDesc': '啟用程序名稱比對規則',
  'seconds': '秒',
  'basicSettings': '基本設定',
  'overrideDns': '覆寫 DNS',
  'overrideDnsDesc': '啟用時覆寫系統 DNS',
  'dnsStatus': 'DNS 狀態',
  'listenAddress': '監聽位址',
  'hostsSettings': 'Hosts 設定',
  'advancedSettings': '進階設定',
  'dnsMode': 'DNS 模式',
  'normalMode': '一般模式',
  'fakeIpMode': 'Fake-IP 模式',
  'dnsServers': 'DNS 伺服器',
  'servers': '個伺服器',
  'fallbackServers': '備用伺服器',
  'nameservers': '名稱伺服器',
  'addNewItem': '新增項目...',
  'noDataYet': '尚無資料',
};

// =============================================================================
// DNS screen, wallpaper, and settings actions
//
// Three feature-area maps rather than three more entries in every base map:
// the same shape as `_networkStrings` above, spread last into
// `_localizedValues` so a key here wins, with every locale carrying the same
// key set as `en` because `missingTranslationKeys` compares against it.
//
// Protocol badges (`DoH`, `DoT`, `UDP`) and the address syntax samples stay in
// one spelling for every locale on purpose: they are identifiers, not prose.
// =============================================================================
const Map<String, Map<String, String>> _dnsScreenStrings = {
  'de': {
    'dnsBehaviour': 'DNS-Verhalten',
    'dnsOverrideOffNotice':
        '„DNS überschreiben“ ist aus, daher nutzt die Engine den DNS-Abschnitt '
        'des aktiven Profils. Alles darunter gilt, sobald der Schalter an ist.',
    'recursiveResolver': 'Rekursiver Resolver',
    'recursiveResolverDesc':
        'Anfragen lokal von der DNS-Wurzel beantworten (RecurseX), statt sie '
        'an die Nameserver oben weiterzuleiten',
    'appendSystemDnsUnsupported':
        'Diese Plattform gibt ihre Resolver nicht an Anwendungen weiter; die '
        'Einstellung hat hier keine Wirkung',
    'dnsQuickAdd': 'Schnell hinzufügen',
    'dnsPresetRecommended': 'Empfohlen',
    'dnsPresetPrivacy': 'Datenschutz',
    'dnsPresetProtection': 'Schutz vor Bedrohungen',
    'dnsPresetDomestic': 'Festlandchina',
    'listenAddressDesc':
        'Adresse, auf der der DNS-Dienst der Engine lauscht; TUN-Abfragen '
        'werden im Tunnel beantwortet.',
    'dnsPresetAdded': 'Bereits in der Liste',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Unbekanntes Format: wird unverändert gespeichert und an die Engine '
        'übergeben, die entscheidet, was sie akzeptiert.',
    'dnsBootstrap': 'Bootstrap-Resolver',
    'dnsBootstrapDesc':
        'IPv4- oder IPv6-Endpunkte zum Auflösen der Namen anderer DNS-Server',
    'dnsBootstrapLiteralOnly':
        'Gib einen DNS-Endpunkt mit einer IPv4- oder IPv6-Adresse ein.',
  },
  'en': {
    'dnsBehaviour': 'DNS Behaviour',
    'dnsOverrideOffNotice':
        'Override DNS is off, so the engine uses the DNS section of the active '
        'profile. Encryption preferences and local recursion apply independently.',
    'recursiveResolver': 'Recursive Resolver',
    'recursiveResolverDesc':
        'Prefer local root recursion (RecurseX); keep configured DNS servers '
        'as recovery upstreams. Applies on next service start.',
    'appendSystemDnsUnsupported':
        'This platform does not expose its resolvers to applications, so this '
        'setting has no effect here',
    'dnsQuickAdd': 'Quick add',
    'dnsPresetRecommended': 'Recommended',
    'dnsPresetPrivacy': 'Privacy',
    'dnsPresetProtection': 'Threat protection',
    'dnsPresetDomestic': 'Mainland China',
    'listenAddressDesc':
        'Where the engine’s own DNS service listens. Queries captured by TUN '
        'are answered inside the tunnel, not here.',
    'dnsPresetAdded': 'Already in the list',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Unrecognised format: kept exactly as typed and passed to the engine, '
        'which has the final say on what it accepts.',
    'dnsBootstrap': 'Bootstrap resolvers',
    'dnsBootstrapDesc':
        'IPv4 or IPv6 endpoints used to resolve upstream host names',
    'dnsBootstrapLiteralOnly':
        'Enter a DNS endpoint with an IPv4 or IPv6 address.',
  },
  'es': {
    'dnsBehaviour': 'Comportamiento de DNS',
    'dnsOverrideOffNotice':
        'La sustitución de DNS está desactivada, así que el motor usa la '
        'sección DNS del perfil activo. Todo lo de abajo se aplica al activar '
        'el interruptor.',
    'recursiveResolver': 'Resolutor recursivo',
    'recursiveResolverDesc':
        'Responder desde la raíz DNS en este equipo (RecurseX) en lugar de '
        'reenviar a los servidores de nombres de arriba',
    'appendSystemDnsUnsupported':
        'Esta plataforma no expone sus resolutores a las aplicaciones, así que '
        'esta opción no tiene efecto aquí',
    'dnsQuickAdd': 'Añadir rápido',
    'dnsPresetRecommended': 'Recomendado',
    'dnsPresetPrivacy': 'Privacidad',
    'dnsPresetProtection': 'Protección contra amenazas',
    'dnsPresetDomestic': 'China continental',
    'listenAddressDesc':
        'Dirección donde escucha el servicio DNS del motor. Las consultas de '
        'TUN se responden dentro del túnel, no aquí.',
    'dnsPresetAdded': 'Ya está en la lista',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Formato no reconocido: se guarda tal cual y se entrega al motor, que '
        'decide qué acepta.',
    'dnsBootstrap': 'Resolutores de arranque',
    'dnsBootstrapDesc': 'Servidores con dirección IPv4 o IPv6 para resolver los nombres de otros servidores DNS',
    'dnsBootstrapLiteralOnly':
        'Introduce un servidor DNS con una dirección IPv4 o IPv6.',
  },
  'fr': {
    'dnsBehaviour': 'Comportement DNS',
    'dnsOverrideOffNotice':
        'Le remplacement du DNS est désactivé : le moteur utilise la section '
        'DNS du profil actif. Tout ce qui suit s’applique dès que '
        'l’interrupteur est activé.',
    'recursiveResolver': 'Résolveur récursif',
    'recursiveResolverDesc':
        'Répondre depuis la racine DNS sur cette machine (RecurseX) au lieu de '
        'transmettre aux serveurs de noms ci-dessus',
    'appendSystemDnsUnsupported':
        'Cette plateforme n’expose pas ses résolveurs aux applications : ce '
        'réglage reste sans effet ici',
    'dnsQuickAdd': 'Ajout rapide',
    'dnsPresetRecommended': 'Recommandé',
    'dnsPresetPrivacy': 'Confidentialité',
    'dnsPresetProtection': 'Protection contre les menaces',
    'dnsPresetDomestic': 'Chine continentale',
    'listenAddressDesc':
        'Adresse d’écoute du service DNS du moteur. Les requêtes interceptées '
        'par TUN reçoivent leur réponse dans le tunnel, pas ici.',
    'dnsPresetAdded': 'Déjà dans la liste',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Format non reconnu : conservé tel quel et transmis au moteur, qui '
        'décide de ce qu’il accepte.',
    'dnsBootstrap': 'Résolveurs d’amorçage',
    'dnsBootstrapDesc': 'Points de terminaison IPv4 ou IPv6 pour résoudre les noms des autres serveurs DNS',
    'dnsBootstrapLiteralOnly':
        'Saisissez un point de terminaison DNS avec une adresse IPv4 ou IPv6.',
  },
  'it': {
    'dnsBehaviour': 'Comportamento DNS',
    'dnsOverrideOffNotice':
        'La sostituzione del DNS è disattivata, quindi il motore usa la '
        'sezione DNS del profilo attivo. Tutto ciò che segue vale quando '
        'l’interruttore è attivo.',
    'recursiveResolver': 'Resolver ricorsivo',
    'recursiveResolverDesc':
        'Rispondere dalla radice DNS su questa macchina (RecurseX) invece di '
        'inoltrare ai server dei nomi qui sopra',
    'appendSystemDnsUnsupported':
        'Questa piattaforma non espone i propri resolver alle applicazioni, '
        'quindi l’opzione qui non ha effetto',
    'dnsQuickAdd': 'Aggiunta rapida',
    'dnsPresetRecommended': 'Consigliati',
    'dnsPresetPrivacy': 'Privacy',
    'dnsPresetProtection': 'Protezione dalle minacce',
    'dnsPresetDomestic': 'Cina continentale',
    'listenAddressDesc':
        'Indirizzo su cui resta in ascolto il servizio DNS del motore. Le '
        'query catturate da TUN ricevono risposta nel tunnel, non qui.',
    'dnsPresetAdded': 'Già nell’elenco',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Formato non riconosciuto: viene salvato così com’è e passato al '
        'motore, che decide cosa accettare.',
    'dnsBootstrap': 'Resolver di bootstrap',
    'dnsBootstrapDesc':
        'Endpoint IPv4 o IPv6 per risolvere i nomi degli altri server DNS',
    'dnsBootstrapLiteralOnly':
        'Inserisci un endpoint DNS con un indirizzo IPv4 o IPv6.',
  },
  'ja': {
    'dnsBehaviour': 'DNS の動作',
    'dnsOverrideOffNotice':
        'DNS の上書きが無効のため、エンジンは有効なプロファイルの DNS '
        'セクションを使用します。以下はスイッチを有効にした時点で適用されます。',
    'recursiveResolver': '再帰リゾルバー',
    'recursiveResolverDesc':
        '上のネームサーバーへ転送せず、この端末で DNS ルートから解決します'
        '（RecurseX）',
    'appendSystemDnsUnsupported': 'このプラットフォームはリゾルバーをアプリに公開しないため、この設定は効果がありません',
    'dnsQuickAdd': 'クイック追加',
    'dnsPresetRecommended': 'おすすめ',
    'dnsPresetPrivacy': 'プライバシー',
    'dnsPresetProtection': '脅威対策',
    'dnsPresetDomestic': '中国本土',
    'listenAddressDesc':
        'エンジン自身の DNS サービスが待ち受けるアドレスです。TUN が捕捉したクエリはトンネル内で応答します。',
    'dnsPresetAdded': 'すでに追加済み',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown': '形式を判別できません。入力どおりに保存してエンジンに渡し、採用可否はエンジンが判断します。',
    'dnsBootstrap': 'ブートストラップリゾルバー',
    'dnsBootstrapDesc': '他の DNS サーバーの名前を解決するための IPv4 または IPv6 エンドポイント',
    'dnsBootstrapLiteralOnly': 'IPv4 または IPv6 アドレスを指定した DNS エンドポイントを入力してください。',
  },
  'ko': {
    'dnsBehaviour': 'DNS 동작',
    'dnsOverrideOffNotice':
        'DNS 재정의가 꺼져 있어 엔진은 활성 프로필의 DNS 섹션을 사용합니다. '
        '아래 설정은 스위치를 켠 뒤에 적용됩니다.',
    'recursiveResolver': '재귀 리졸버',
    'recursiveResolverDesc':
        '위 네임 서버로 전달하지 않고 이 기기에서 DNS 루트부터 직접 '
        '조회합니다(RecurseX)',
    'appendSystemDnsUnsupported': '이 플랫폼은 리졸버를 앱에 공개하지 않으므로 이 설정은 아무 효과가 없습니다',
    'dnsQuickAdd': '빠른 추가',
    'dnsPresetRecommended': '추천',
    'dnsPresetPrivacy': '개인정보 보호',
    'dnsPresetProtection': '위협 차단',
    'dnsPresetDomestic': '중국 본토',
    'listenAddressDesc':
        '엔진 자체 DNS 서비스가 수신 대기하는 주소입니다. TUN이 가로챈 쿼리는 터널 안에서 응답합니다.',
    'dnsPresetAdded': '이미 목록에 있음',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        '형식을 인식하지 못했습니다. 입력한 그대로 저장해 엔진에 전달하며, 허용 여부는 엔진이 판단합니다.',
    'dnsBootstrap': '부트스트랩 리졸버',
    'dnsBootstrapDesc': '다른 DNS 서버의 이름을 확인하는 IPv4 또는 IPv6 엔드포인트',
    'dnsBootstrapLiteralOnly': 'IPv4 또는 IPv6 주소가 있는 DNS 엔드포인트를 입력하세요.',
  },
  'pt': {
    'dnsBehaviour': 'Comportamento do DNS',
    'dnsOverrideOffNotice':
        'A substituição de DNS está desativada, por isso o motor usa a secção '
        'DNS do perfil ativo. Tudo o que está abaixo passa a valer quando a '
        'chave é ligada.',
    'recursiveResolver': 'Resolvedor recursivo',
    'recursiveResolverDesc':
        'Responder a partir da raiz do DNS nesta máquina (RecurseX) em vez de '
        'encaminhar para os servidores de nomes acima',
    'appendSystemDnsUnsupported':
        'Esta plataforma não expõe os seus resolvedores às aplicações, por isso '
        'esta opção não tem efeito aqui',
    'dnsQuickAdd': 'Adição rápida',
    'dnsPresetRecommended': 'Recomendado',
    'dnsPresetPrivacy': 'Privacidade',
    'dnsPresetProtection': 'Proteção contra ameaças',
    'dnsPresetDomestic': 'China continental',
    'listenAddressDesc':
        'Endereço onde o serviço DNS do motor escuta. Os pedidos capturados '
        'pelo TUN são respondidos dentro do túnel, não aqui.',
    'dnsPresetAdded': 'Já está na lista',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Formato não reconhecido: é guardado tal como escrito e entregue ao '
        'motor, que decide o que aceita.',
    'dnsBootstrap': 'Resolvedores de bootstrap',
    'dnsBootstrapDesc': 'Endpoints IPv4 ou IPv6 para resolver os nomes dos outros servidores DNS',
    'dnsBootstrapLiteralOnly':
        'Introduza um endpoint DNS com um endereço IPv4 ou IPv6.',
  },
  'ru': {
    'dnsBehaviour': 'Поведение DNS',
    'dnsOverrideOffNotice':
        'Замена DNS выключена, поэтому движок использует раздел DNS активного '
        'профиля. Всё ниже вступит в силу после включения переключателя.',
    'recursiveResolver': 'Рекурсивный резолвер',
    'recursiveResolverDesc':
        'Отвечать от корня DNS на этом компьютере (RecurseX), а не '
        'пересылать запросы на серверы имён выше',
    'appendSystemDnsUnsupported':
        'Эта платформа не предоставляет свои резолверы приложениям, поэтому '
        'здесь настройка ни на что не влияет',
    'dnsQuickAdd': 'Быстрое добавление',
    'dnsPresetRecommended': 'Рекомендуемые',
    'dnsPresetPrivacy': 'Приватность',
    'dnsPresetProtection': 'Защита от угроз',
    'dnsPresetDomestic': 'Материковый Китай',
    'listenAddressDesc':
        'Адрес, на котором слушает DNS-служба движка. Запросы, перехваченные '
        'TUN, обрабатываются внутри туннеля, а не здесь.',
    'dnsPresetAdded': 'Уже в списке',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown':
        'Формат не распознан: значение сохраняется как есть и передаётся '
        'движку — он решает, что принимает.',
    'dnsBootstrap': 'Bootstrap-резолверы',
    'dnsBootstrapDesc':
        'Узлы с адресом IPv4 или IPv6 для разрешения имён других DNS-серверов',
    'dnsBootstrapLiteralOnly': 'Введите адрес DNS-сервера с IPv4 или IPv6.',
  },
  'zh_CN': {
    'dnsBehaviour': 'DNS 行为',
    'dnsOverrideOffNotice': '“覆盖 DNS” 关闭时使用订阅里的 DNS 配置；加密偏好和本机递归选项仍独立生效。',
    'recursiveResolver': '本机递归解析',
    'recursiveResolverDesc':
        '优先在本机从 DNS 根递归解析（RecurseX），不可用时使用已配置的 DNS；下次启动服务生效',
    'appendSystemDnsUnsupported': '该平台不向应用暴露系统解析器，此开关在这里不会生效',
    'dnsQuickAdd': '快捷添加',
    'dnsPresetRecommended': '推荐',
    'dnsPresetPrivacy': '隐私',
    'dnsPresetProtection': '威胁防护',
    'dnsPresetDomestic': '中国大陆',
    'listenAddressDesc': '引擎自带 DNS 服务的监听地址；被 TUN 截获的查询由隧道内部应答，不走这个地址。',
    'dnsPresetAdded': '已在列表中',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown': '格式无法识别：按原样保存并交给引擎，由引擎判断是否接受。',
    'dnsBootstrap': '引导解析器',
    'dnsBootstrapDesc': '通过 IPv4 或 IPv6 端点解析其他 DNS 服务器的域名',
    'dnsBootstrapLiteralOnly': '请输入使用 IPv4 或 IPv6 地址的 DNS 端点。',
  },
  'zh_TW': {
    'dnsBehaviour': 'DNS 行為',
    'dnsOverrideOffNotice': '「覆寫 DNS」關閉時使用訂閱的 DNS 設定；加密偏好與本機遞迴選項仍獨立生效。',
    'recursiveResolver': '本機遞迴解析',
    'recursiveResolverDesc':
        '優先在本機從 DNS 根遞迴解析（RecurseX），不可用時使用已設定的 DNS；下次啟動服務生效',
    'appendSystemDnsUnsupported': '此平台不向應用程式公開系統解析器，這個開關在這裡不會生效',
    'dnsQuickAdd': '快速新增',
    'dnsPresetRecommended': '推薦',
    'dnsPresetPrivacy': '隱私',
    'dnsPresetProtection': '威脅防護',
    'dnsPresetDomestic': '中國大陸',
    'listenAddressDesc': '引擎內建 DNS 服務的監聽位址；被 TUN 攔截的查詢由通道內部回應，不走這個位址。',
    'dnsPresetAdded': '已在清單中',
    'dnsUpstreamHint':
        '1.1.1.1 · 1.1.1.1:53 · tls://1.1.1.1 · https://dns.example/dns-query',
    'dnsUpstreamUnknown': '格式無法識別：依原樣保存並交給引擎，由引擎判斷是否接受。',
    'dnsBootstrap': '引導解析器',
    'dnsBootstrapDesc': '透過 IPv4 或 IPv6 端點解析其他 DNS 伺服器的網域',
    'dnsBootstrapLiteralOnly': '請輸入使用 IPv4 或 IPv6 位址的 DNS 端點。',
  },
};

const Map<String, Map<String, String>> _wallpaperStrings = {
  'de': {
    'wallpaper': 'Hintergrundbild',
    'wallpaperDesc': 'Ein Bild hinter der Oberfläche anzeigen',
    'wallpaperChoose': 'Bild auswählen',
    'wallpaperChange': 'Bild wechseln',
    'wallpaperRemove': 'Hintergrundbild entfernen',
    'wallpaperPreview': 'Vorschau',
    'wallpaperBlur': 'Weichzeichnen',
    'wallpaperBlurDesc': 'Gaußscher Weichzeichner über dem Bild',
    'wallpaperDim': 'Abdunkeln',
    'wallpaperDimDesc': 'Dunkelt das Bild ab, damit Text lesbar bleibt',
    'wallpaperScreenTitle': 'Hintergrundbild und Darstellung',
    'wallpaperUnsupported':
        'Hintergrundbilder werden auf dieser Plattform nicht unterstützt',
    'wallpaperFailed':
        'Das Bild konnte nicht gelesen werden. Bitte eine andere Datei wählen.',
    'wallpaperRemoveConfirm':
        'Die gespeicherte Kopie des Bildes wird gelöscht. Die von dir gewählte '
        'Datei bleibt, wo sie ist.',
    'wallpaperZoom': 'Zoom',
    'wallpaperRepositionHint':
        'Ziehe die Vorschau, um den Ausschnitt zu verschieben; mit zwei Fingern '
        'zoomen',
    'wallpaperResetFraming': 'Ausschnitt zurücksetzen',
  },
  'en': {
    'wallpaper': 'Wallpaper',
    'wallpaperDesc': 'Show a picture behind the interface',
    'wallpaperChoose': 'Choose image',
    'wallpaperChange': 'Change image',
    'wallpaperRemove': 'Remove wallpaper',
    'wallpaperPreview': 'Preview',
    'wallpaperBlur': 'Blur',
    'wallpaperBlurDesc': 'Gaussian blur applied to the picture',
    'wallpaperDim': 'Dim',
    'wallpaperDimDesc': 'Darkens the picture so text stays readable',
    'wallpaperScreenTitle': 'Wallpaper and appearance',
    'wallpaperUnsupported': 'Wallpaper is not supported on this platform',
    'wallpaperFailed': 'That image could not be read. Pick another file.',
    'wallpaperRemoveConfirm':
        'The app’s stored copy of the picture is deleted. The file you picked '
        'is left where it is.',
    'wallpaperZoom': 'Zoom',
    'wallpaperRepositionHint': 'Drag the preview to reposition; pinch to zoom',
    'wallpaperResetFraming': 'Reset framing',
  },
  'es': {
    'wallpaper': 'Fondo de pantalla',
    'wallpaperDesc': 'Mostrar una imagen detrás de la interfaz',
    'wallpaperChoose': 'Elegir imagen',
    'wallpaperChange': 'Cambiar imagen',
    'wallpaperRemove': 'Quitar fondo',
    'wallpaperPreview': 'Vista previa',
    'wallpaperBlur': 'Desenfoque',
    'wallpaperBlurDesc': 'Desenfoque gaussiano aplicado a la imagen',
    'wallpaperDim': 'Oscurecer',
    'wallpaperDimDesc': 'Oscurece la imagen para que el texto siga legible',
    'wallpaperScreenTitle': 'Fondo y apariencia',
    'wallpaperUnsupported': 'Esta plataforma no admite fondos de pantalla',
    'wallpaperFailed': 'No se pudo leer la imagen. Elige otro archivo.',
    'wallpaperRemoveConfirm':
        'Se elimina la copia guardada de la imagen. El archivo que elegiste no '
        'se toca.',
    'wallpaperZoom': 'Zoom',
    'wallpaperRepositionHint':
        'Arrastra la vista previa para recolocar; pellizca para ampliar',
    'wallpaperResetFraming': 'Restablecer encuadre',
  },
  'fr': {
    'wallpaper': 'Fond d’écran',
    'wallpaperDesc': 'Afficher une image derrière l’interface',
    'wallpaperChoose': 'Choisir une image',
    'wallpaperChange': 'Changer d’image',
    'wallpaperRemove': 'Retirer le fond d’écran',
    'wallpaperPreview': 'Aperçu',
    'wallpaperBlur': 'Flou',
    'wallpaperBlurDesc': 'Flou gaussien appliqué à l’image',
    'wallpaperDim': 'Assombrir',
    'wallpaperDimDesc': 'Assombrit l’image pour garder le texte lisible',
    'wallpaperScreenTitle': 'Fond d’écran et apparence',
    'wallpaperUnsupported':
        'Les fonds d’écran ne sont pas pris en charge sur cette plateforme',
    'wallpaperFailed':
        'Impossible de lire l’image. Choisissez un autre fichier.',
    'wallpaperRemoveConfirm':
        'La copie enregistrée de l’image est supprimée. Le fichier que vous '
        'avez choisi reste où il est.',
    'wallpaperZoom': 'Zoom',
    'wallpaperRepositionHint':
        'Faites glisser l’aperçu pour repositionner ; pincez pour zoomer',
    'wallpaperResetFraming': 'Réinitialiser le cadrage',
  },
  'it': {
    'wallpaper': 'Sfondo',
    'wallpaperDesc': 'Mostra un’immagine dietro l’interfaccia',
    'wallpaperChoose': 'Scegli immagine',
    'wallpaperChange': 'Cambia immagine',
    'wallpaperRemove': 'Rimuovi sfondo',
    'wallpaperPreview': 'Anteprima',
    'wallpaperBlur': 'Sfocatura',
    'wallpaperBlurDesc': 'Sfocatura gaussiana applicata all’immagine',
    'wallpaperDim': 'Scurisci',
    'wallpaperDimDesc': 'Scurisce l’immagine per mantenere leggibile il testo',
    'wallpaperScreenTitle': 'Sfondo e aspetto',
    'wallpaperUnsupported':
        'Gli sfondi non sono supportati su questa piattaforma',
    'wallpaperFailed': 'Impossibile leggere l’immagine. Scegli un altro file.',
    'wallpaperRemoveConfirm':
        'La copia salvata dell’immagine viene eliminata. Il file che hai scelto '
        'resta dov’è.',
    'wallpaperZoom': 'Zoom',
    'wallpaperRepositionHint':
        'Trascina l’anteprima per riposizionare; pizzica per zoomare',
    'wallpaperResetFraming': 'Reimposta inquadratura',
  },
  'ja': {
    'wallpaper': '壁紙',
    'wallpaperDesc': '画面の背景に画像を表示します',
    'wallpaperChoose': '画像を選択',
    'wallpaperChange': '画像を変更',
    'wallpaperRemove': '壁紙を削除',
    'wallpaperPreview': 'プレビュー',
    'wallpaperBlur': 'ぼかし',
    'wallpaperBlurDesc': '画像にガウスぼかしを適用します',
    'wallpaperDim': '暗さ',
    'wallpaperDimDesc': '文字が読めるように画像を暗くします',
    'wallpaperScreenTitle': '壁紙と外観',
    'wallpaperUnsupported': 'このプラットフォームでは壁紙を利用できません',
    'wallpaperFailed': '画像を読み込めませんでした。別のファイルを選んでください。',
    'wallpaperRemoveConfirm': '保存した画像のコピーを削除します。選択した元のファイルはそのまま残ります。',
    'wallpaperZoom': 'ズーム',
    'wallpaperRepositionHint': 'プレビューをドラッグして位置を調整、ピンチで拡大',
    'wallpaperResetFraming': '構図をリセット',
  },
  'ko': {
    'wallpaper': '배경 화면',
    'wallpaperDesc': '인터페이스 뒤에 이미지를 표시합니다',
    'wallpaperChoose': '이미지 선택',
    'wallpaperChange': '이미지 변경',
    'wallpaperRemove': '배경 화면 제거',
    'wallpaperPreview': '미리보기',
    'wallpaperBlur': '흐림',
    'wallpaperBlurDesc': '이미지에 가우시안 블러를 적용합니다',
    'wallpaperDim': '어둡게',
    'wallpaperDimDesc': '글자가 잘 보이도록 이미지를 어둡게 합니다',
    'wallpaperScreenTitle': '배경 화면과 모양',
    'wallpaperUnsupported': '이 플랫폼에서는 배경 화면을 지원하지 않습니다',
    'wallpaperFailed': '이미지를 읽을 수 없습니다. 다른 파일을 선택하세요.',
    'wallpaperRemoveConfirm': '저장된 이미지 복사본을 삭제합니다. 선택한 원본 파일은 그대로 남습니다.',
    'wallpaperZoom': '확대/축소',
    'wallpaperRepositionHint': '미리보기를 드래그해 위치를 조정하고, 핀치로 확대하세요',
    'wallpaperResetFraming': '구도 초기화',
  },
  'pt': {
    'wallpaper': 'Papel de parede',
    'wallpaperDesc': 'Mostrar uma imagem atrás da interface',
    'wallpaperChoose': 'Escolher imagem',
    'wallpaperChange': 'Trocar imagem',
    'wallpaperRemove': 'Remover papel de parede',
    'wallpaperPreview': 'Pré-visualização',
    'wallpaperBlur': 'Desfoque',
    'wallpaperBlurDesc': 'Desfoque gaussiano aplicado à imagem',
    'wallpaperDim': 'Escurecer',
    'wallpaperDimDesc': 'Escurece a imagem para manter o texto legível',
    'wallpaperScreenTitle': 'Papel de parede e aparência',
    'wallpaperUnsupported':
        'Papéis de parede não são suportados nesta plataforma',
    'wallpaperFailed': 'Não foi possível ler a imagem. Escolha outro ficheiro.',
    'wallpaperRemoveConfirm':
        'A cópia guardada da imagem é eliminada. O ficheiro que escolheu fica '
        'onde está.',
    'wallpaperZoom': 'Zoom',
    'wallpaperRepositionHint':
        'Arraste a pré-visualização para reposicionar; use o gesto de pinça '
        'para ampliar',
    'wallpaperResetFraming': 'Redefinir enquadramento',
  },
  'ru': {
    'wallpaper': 'Обои',
    'wallpaperDesc': 'Показывать изображение за интерфейсом',
    'wallpaperChoose': 'Выбрать изображение',
    'wallpaperChange': 'Сменить изображение',
    'wallpaperRemove': 'Убрать обои',
    'wallpaperPreview': 'Предпросмотр',
    'wallpaperBlur': 'Размытие',
    'wallpaperBlurDesc': 'Размытие по Гауссу для изображения',
    'wallpaperDim': 'Затемнение',
    'wallpaperDimDesc': 'Затемняет изображение, чтобы текст оставался читаемым',
    'wallpaperScreenTitle': 'Обои и оформление',
    'wallpaperUnsupported': 'Обои не поддерживаются на этой платформе',
    'wallpaperFailed':
        'Не удалось прочитать изображение. Выберите другой файл.',
    'wallpaperRemoveConfirm':
        'Сохранённая копия изображения будет удалена. Выбранный вами файл '
        'останется на месте.',
    'wallpaperZoom': 'Масштаб',
    'wallpaperRepositionHint':
        'Перетаскивайте предпросмотр для смещения; сведите пальцы для '
        'масштаба',
    'wallpaperResetFraming': 'Сбросить кадрирование',
  },
  'zh_CN': {
    'wallpaper': '壁纸',
    'wallpaperDesc': '在界面背后显示一张图片',
    'wallpaperChoose': '选择图片',
    'wallpaperChange': '更换图片',
    'wallpaperRemove': '移除壁纸',
    'wallpaperPreview': '预览',
    'wallpaperBlur': '模糊',
    'wallpaperBlurDesc': '对壁纸应用高斯模糊',
    'wallpaperDim': '暗化',
    'wallpaperDimDesc': '压暗壁纸，保证文字依然清晰',
    'wallpaperScreenTitle': '壁纸与外观',
    'wallpaperUnsupported': '当前平台不支持自定义壁纸',
    'wallpaperFailed': '无法读取该图片，请换一个文件。',
    'wallpaperRemoveConfirm': '会删除应用保存的那份图片副本，你选择的原文件不受影响。',
    'wallpaperZoom': '缩放',
    'wallpaperRepositionHint': '拖动预览调整位置，双指缩放',
    'wallpaperResetFraming': '重置构图',
  },
  'zh_TW': {
    'wallpaper': '桌布',
    'wallpaperDesc': '在介面背後顯示一張圖片',
    'wallpaperChoose': '選擇圖片',
    'wallpaperChange': '更換圖片',
    'wallpaperRemove': '移除桌布',
    'wallpaperPreview': '預覽',
    'wallpaperBlur': '模糊',
    'wallpaperBlurDesc': '對桌布套用高斯模糊',
    'wallpaperDim': '暗化',
    'wallpaperDimDesc': '壓暗桌布，讓文字依然清晰',
    'wallpaperScreenTitle': '桌布與外觀',
    'wallpaperUnsupported': '目前平台不支援自訂桌布',
    'wallpaperFailed': '無法讀取該圖片，請換一個檔案。',
    'wallpaperRemoveConfirm': '會刪除應用程式保存的圖片副本，你選擇的原始檔案不受影響。',
    'wallpaperZoom': '縮放',
    'wallpaperRepositionHint': '拖曳預覽調整位置，雙指縮放',
    'wallpaperResetFraming': '重設構圖',
  },
};

const Map<String, Map<String, String>> _settingsActionStrings = {
  'de': {
    'autoSystemProxy': 'Automatischer Systemproxy',
    'autoSystemProxyDesc': 'Systemproxy beim Start des Dienstes aktivieren',
    'restartServiceConfirm':
        'ArcadiaPlus-Dienst neu starten? Dabei brechen alle aktiven '
        'Verbindungen ab.',
    'resetSettingsConfirm':
        'Alle Einstellungen auf die Standardwerte zurücksetzen? Das lässt sich '
        'nicht rückgängig machen.',
    'resetSettingsDone': 'Einstellungen zurückgesetzt',
    'reset': 'Zurücksetzen',
    'appearancePreview': 'Farbvorschau des Themas',
    'dynamicColorUnavailable':
        'Dynamische Farben sind auf dieser Plattform nicht verfügbar; es gilt '
        'die gewählte Themenfarbe',
  },
  'en': {
    'autoSystemProxy': 'Automatic system proxy',
    'autoSystemProxyDesc': 'Enable the system proxy when the service starts',
    'restartServiceConfirm':
        'Restart the ArcadiaPlus service? Every active connection drops while '
        'it restarts.',
    'resetSettingsConfirm':
        'Reset every setting to its default? This cannot be undone.',
    'resetSettingsDone': 'Settings reset',
    'reset': 'Reset',
    'appearancePreview': 'Theme colour preview',
    'dynamicColorUnavailable':
        'Dynamic colours are not available on this platform; the selected '
        'theme colour is used instead',
  },
  'es': {
    'autoSystemProxy': 'Proxy del sistema automático',
    'autoSystemProxyDesc':
        'Activar el proxy del sistema al iniciar el servicio',
    'restartServiceConfirm':
        '¿Reiniciar el servicio ArcadiaPlus? Se cortarán todas las conexiones '
        'activas.',
    'resetSettingsConfirm':
        '¿Restablecer todos los ajustes a sus valores predeterminados? No se '
        'puede deshacer.',
    'resetSettingsDone': 'Ajustes restablecidos',
    'reset': 'Restablecer',
    'appearancePreview': 'Vista previa de colores del tema',
    'dynamicColorUnavailable':
        'Los colores dinámicos no están disponibles en esta plataforma; se '
        'usa el tema seleccionado',
  },
  'fr': {
    'autoSystemProxy': 'Proxy système automatique',
    'autoSystemProxyDesc': 'Activer le proxy système au démarrage du service',
    'restartServiceConfirm':
        'Redémarrer le service ArcadiaPlus ? Toutes les connexions actives '
        'seront coupées.',
    'resetSettingsConfirm': 'Rétablir tous les réglages par défaut ? Cette action est irréversible.',
    'resetSettingsDone': 'Réglages rétablis',
    'reset': 'Rétablir',
    'appearancePreview': 'Aperçu des couleurs du thème',
    'dynamicColorUnavailable':
        'Les couleurs dynamiques ne sont pas disponibles sur cette '
        'plateforme ; le thème sélectionné est utilisé',
  },
  'it': {
    'autoSystemProxy': 'Proxy di sistema automatico',
    'autoSystemProxyDesc': 'Attiva il proxy di sistema all’avvio del servizio',
    'restartServiceConfirm':
        'Riavviare il servizio ArcadiaPlus? Tutte le connessioni attive '
        'verranno interrotte.',
    'resetSettingsConfirm':
        'Ripristinare tutte le impostazioni ai valori predefiniti? '
        'L’operazione non è reversibile.',
    'resetSettingsDone': 'Impostazioni ripristinate',
    'reset': 'Ripristina',
    'appearancePreview': 'Anteprima colori del tema',
    'dynamicColorUnavailable':
        'I colori dinamici non sono disponibili su questa piattaforma; viene '
        'usato il tema selezionato',
  },
  'ja': {
    'autoSystemProxy': 'システムプロキシの自動設定',
    'autoSystemProxyDesc': 'サービス開始時にシステムプロキシを設定します',
    'restartServiceConfirm': 'ArcadiaPlus サービスを再起動しますか？ 実行中の接続はすべて切断されます。',
    'resetSettingsConfirm': 'すべての設定を初期値に戻しますか？ この操作は取り消せません。',
    'resetSettingsDone': '設定をリセットしました',
    'reset': 'リセット',
    'appearancePreview': 'テーマの配色プレビュー',
    'dynamicColorUnavailable': 'このプラットフォームではダイナミックカラーを利用できません。選択したテーマ色を使用します',
  },
  'ko': {
    'autoSystemProxy': '시스템 프록시 자동 설정',
    'autoSystemProxyDesc': '서비스 시작 시 시스템 프록시를 설정합니다',
    'restartServiceConfirm': 'ArcadiaPlus 서비스를 다시 시작할까요? 활성 연결이 모두 끊깁니다.',
    'resetSettingsConfirm': '모든 설정을 기본값으로 되돌릴까요? 되돌릴 수 없습니다.',
    'resetSettingsDone': '설정을 초기화했습니다',
    'reset': '초기화',
    'appearancePreview': '테마 색상 미리보기',
    'dynamicColorUnavailable': '이 플랫폼에서는 동적 색상을 사용할 수 없습니다. 선택한 테마 색을 사용합니다',
  },
  'pt': {
    'autoSystemProxy': 'Proxy de sistema automático',
    'autoSystemProxyDesc': 'Ativar o proxy do sistema ao iniciar o serviço',
    'restartServiceConfirm':
        'Reiniciar o serviço ArcadiaPlus? Todas as conexões ativas serão '
        'cortadas.',
    'resetSettingsConfirm':
        'Repor todas as definições nos valores predefinidos? Não é possível '
        'anular.',
    'resetSettingsDone': 'Definições repostas',
    'reset': 'Repor',
    'appearancePreview': 'Pré-visualização das cores do tema',
    'dynamicColorUnavailable':
        'As cores dinâmicas não estão disponíveis nesta plataforma; é usado o '
        'tema selecionado',
  },
  'ru': {
    'autoSystemProxy': 'Автоматический системный прокси',
    'autoSystemProxyDesc': 'Включать системный прокси при запуске службы',
    'restartServiceConfirm':
        'Перезапустить службу ArcadiaPlus? Все активные соединения оборвутся.',
    'resetSettingsConfirm':
        'Сбросить все настройки к значениям по умолчанию? Отменить это нельзя.',
    'resetSettingsDone': 'Настройки сброшены',
    'reset': 'Сбросить',
    'appearancePreview': 'Предпросмотр цветов темы',
    'dynamicColorUnavailable':
        'Динамические цвета недоступны на этой платформе; используется '
        'выбранная тема',
  },
  'zh_CN': {
    'autoSystemProxy': '自动系统代理',
    'autoSystemProxyDesc': '启动服务时自动配置系统代理',
    'restartServiceConfirm': '确定重启 ArcadiaPlus 服务吗？所有活动连接会暂时中断。',
    'resetSettingsConfirm': '确定把所有设置恢复为默认值吗？此操作无法撤销。',
    'resetSettingsDone': '设置已重置',
    'reset': '重置',
    'appearancePreview': '主题配色预览',
    'dynamicColorUnavailable': '当前平台不支持动态取色；将使用所选主题色',
  },
  'zh_TW': {
    'autoSystemProxy': '自動系統代理',
    'autoSystemProxyDesc': '啟動服務時自動設定系統代理',
    'restartServiceConfirm': '確定要重新啟動 ArcadiaPlus 服務嗎？所有連線會暫時中斷。',
    'resetSettingsConfirm': '確定要把所有設定回復為預設值嗎？此操作無法復原。',
    'resetSettingsDone': '設定已重設',
    'reset': '重設',
    'appearancePreview': '主題配色預覽',
    'dynamicColorUnavailable': '目前平台不支援動態取色；將使用所選主題色',
  },
};

// =============================================================================
// Rule diagnostics screen.
//
// Every locale carries the same key set as `en`, because
// `missingTranslationKeys` compares against it.
// =============================================================================
const Map<String, Map<String, String>> _rulesScreenStrings = {
  'de': {
    'rulesOpen': 'Regeldiagnose',
    'rulesOpenDesc': 'Treffer pro Regel und Status der Regelsätze',
    'rulesTitle': 'Regeln',
    'rulesSubtitle':
        'Von oben nach unten geprüft; der erste Treffer bestimmt den Ausgang',
    'rulesSummaryRules': 'Regeln',
    'rulesSummaryHits': 'Treffer',
    'rulesSummaryRuleSets': 'Regelsätze',
    'rulesWarningsTitle': 'Konvertierungswarnungen',
    'rulesWarningsEmpty': 'Nichts wurde verworfen oder umgeschrieben',
    'rulesRulesEmpty': 'Die Engine hat keine Regeln geladen',
    'rulesEngineOff':
        'Die Engine läuft nicht, Trefferzahlen sind nicht verfügbar',
    'rulesRuleSetsEmpty': 'Dieses Profil deklariert keine Regelsätze',
    'rulesEntries': 'Einträge',
    'rulesSkipped': 'übersprungen',
    'rulesUpdated': 'aktualisiert',
    'rulesNever': 'nie',
    'rulesReady': 'bereit',
    'rulesFailed': 'fehlgeschlagen',
    'rulesBehavior': 'Verhalten',
    'rulesSearchHint': 'Typ, Inhalt oder Ausgang durchsuchen',
    'rulesSearchEmpty': 'Keine Regel passt zu dieser Suche',
    'rulesSearchSummary': '{matched} Treffer · {shown} angezeigt',
    'rulesSearchTruncated': 'Nur die ersten {shown} Treffer werden angezeigt',
    'rulesLoadLimitReached':
        'Nach {loaded} von {total} Regeln gestoppt; grenze die Suche ein, um '
        'weiterzukommen',
  },
  'en': {
    'rulesOpen': 'Rule diagnostics',
    'rulesOpenDesc': 'Per-rule hit counts and rule set status',
    'rulesTitle': 'Rules',
    'rulesSubtitle':
        'Evaluated top to bottom; the first match decides the outbound',
    'rulesSummaryRules': 'Rules',
    'rulesSummaryHits': 'Matches',
    'rulesSummaryRuleSets': 'Rule sets',
    'rulesWarningsTitle': 'Conversion warnings',
    'rulesWarningsEmpty': 'Nothing was dropped or rewritten',
    'rulesRulesEmpty': 'The engine has no rules loaded',
    'rulesEngineOff':
        'The engine is not running, so hit counts are unavailable',
    'rulesRuleSetsEmpty': 'This profile declares no rule sets',
    'rulesEntries': 'entries',
    'rulesSkipped': 'skipped',
    'rulesUpdated': 'updated',
    'rulesNever': 'never',
    'rulesReady': 'ready',
    'rulesFailed': 'failed',
    'rulesBehavior': 'behavior',
    'rulesSearchHint': 'Search type, payload or outbound',
    'rulesSearchEmpty': 'No rule matches that query',
    'rulesSearchSummary': '{matched} matches · showing {shown}',
    'rulesSearchTruncated': 'Showing only the first {shown} matches',
    'rulesLoadLimitReached':
        'Stopped after {loaded} of {total} rules; narrow the search to reach '
        'the rest',
  },
  'es': {
    'rulesOpen': 'Diagnóstico de reglas',
    'rulesOpenDesc': 'Coincidencias por regla y estado de los conjuntos',
    'rulesTitle': 'Reglas',
    'rulesSubtitle':
        'Se evalúan de arriba abajo; la primera coincidencia decide la salida',
    'rulesSummaryRules': 'Reglas',
    'rulesSummaryHits': 'Coincidencias',
    'rulesSummaryRuleSets': 'Conjuntos',
    'rulesWarningsTitle': 'Avisos de conversión',
    'rulesWarningsEmpty': 'No se descartó ni reescribió nada',
    'rulesRulesEmpty': 'El motor no tiene reglas cargadas',
    'rulesEngineOff':
        'El motor no está en ejecución; no hay recuento de coincidencias',
    'rulesRuleSetsEmpty': 'Este perfil no declara conjuntos de reglas',
    'rulesEntries': 'entradas',
    'rulesSkipped': 'omitidas',
    'rulesUpdated': 'actualizado',
    'rulesNever': 'nunca',
    'rulesReady': 'listo',
    'rulesFailed': 'fallido',
    'rulesBehavior': 'comportamiento',
    'rulesSearchHint': 'Buscar por tipo, contenido o salida',
    'rulesSearchEmpty': 'Ninguna regla coincide con esa búsqueda',
    'rulesSearchSummary': '{matched} coincidencias · mostrando {shown}',
    'rulesSearchTruncated':
        'Solo se muestran las primeras {shown} coincidencias',
    'rulesLoadLimitReached':
        'Detenido tras {loaded} de {total} reglas; acota la búsqueda para '
        'llegar al resto',
  },
  'fr': {
    'rulesOpen': 'Diagnostic des règles',
    'rulesOpenDesc': 'Correspondances par règle et état des jeux de règles',
    'rulesTitle': 'Règles',
    'rulesSubtitle':
        'Évaluées de haut en bas ; la première correspondance décide la sortie',
    'rulesSummaryRules': 'Règles',
    'rulesSummaryHits': 'Correspondances',
    'rulesSummaryRuleSets': 'Jeux de règles',
    'rulesWarningsTitle': 'Avertissements de conversion',
    'rulesWarningsEmpty': "Rien n'a été écarté ni réécrit",
    'rulesRulesEmpty': "Le moteur n'a chargé aucune règle",
    'rulesEngineOff':
        'Le moteur ne tourne pas, les compteurs sont indisponibles',
    'rulesRuleSetsEmpty': 'Ce profil ne déclare aucun jeu de règles',
    'rulesEntries': 'entrées',
    'rulesSkipped': 'ignorées',
    'rulesUpdated': 'mis à jour',
    'rulesNever': 'jamais',
    'rulesReady': 'prêt',
    'rulesFailed': 'échec',
    'rulesBehavior': 'comportement',
    'rulesSearchHint': 'Rechercher par type, contenu ou sortie',
    'rulesSearchEmpty': 'Aucune règle ne correspond à cette recherche',
    'rulesSearchSummary': '{matched} correspondances · {shown} affichées',
    'rulesSearchTruncated':
        'Seules les {shown} premières correspondances sont affichées',
    'rulesLoadLimitReached':
        'Arrêt après {loaded} règles sur {total} ; affinez la recherche pour '
        'atteindre le reste',
  },
  'it': {
    'rulesOpen': 'Diagnostica delle regole',
    'rulesOpenDesc': 'Conteggio dei match per regola e stato dei set',
    'rulesTitle': 'Regole',
    'rulesSubtitle':
        "Valutate dall'alto verso il basso; il primo match decide l'uscita",
    'rulesSummaryRules': 'Regole',
    'rulesSummaryHits': 'Match',
    'rulesSummaryRuleSets': 'Set di regole',
    'rulesWarningsTitle': 'Avvisi di conversione',
    'rulesWarningsEmpty': 'Nulla è stato scartato o riscritto',
    'rulesRulesEmpty': 'Il motore non ha regole caricate',
    'rulesEngineOff': 'Il motore non è in esecuzione: conteggi non disponibili',
    'rulesRuleSetsEmpty': 'Questo profilo non dichiara set di regole',
    'rulesEntries': 'voci',
    'rulesSkipped': 'saltate',
    'rulesUpdated': 'aggiornato',
    'rulesNever': 'mai',
    'rulesReady': 'pronto',
    'rulesFailed': 'non riuscito',
    'rulesBehavior': 'comportamento',
    'rulesSearchHint': 'Cerca tipo, contenuto o uscita',
    'rulesSearchEmpty': 'Nessuna regola corrisponde a questa ricerca',
    'rulesSearchSummary': '{matched} corrispondenze · {shown} mostrate',
    'rulesSearchTruncated': 'Mostrate solo le prime {shown} corrispondenze',
    'rulesLoadLimitReached':
        'Interrotto dopo {loaded} regole su {total}; restringi la ricerca per '
        'raggiungere il resto',
  },
  'ja': {
    'rulesOpen': 'ルール診断',
    'rulesOpenDesc': 'ルールごとのヒット数とルールセットの状態',
    'rulesTitle': 'ルール',
    'rulesSubtitle': '上から順に評価し、最初の一致が出口を決めます',
    'rulesSummaryRules': 'ルール',
    'rulesSummaryHits': 'ヒット',
    'rulesSummaryRuleSets': 'ルールセット',
    'rulesWarningsTitle': '変換の警告',
    'rulesWarningsEmpty': '破棄・書き換えられた項目はありません',
    'rulesRulesEmpty': 'エンジンはルールを読み込んでいません',
    'rulesEngineOff': 'エンジンが動作していないため、ヒット数は取得できません',
    'rulesRuleSetsEmpty': 'このプロファイルにはルールセットがありません',
    'rulesEntries': 'エントリ',
    'rulesSkipped': 'スキップ',
    'rulesUpdated': '更新',
    'rulesNever': 'なし',
    'rulesReady': '有効',
    'rulesFailed': '失敗',
    'rulesBehavior': '動作',
    'rulesSearchHint': 'タイプ・内容・出口で検索',
    'rulesSearchEmpty': 'この検索に一致するルールはありません',
    'rulesSearchSummary': '{matched} 件一致 · {shown} 件表示',
    'rulesSearchTruncated': '最初の {shown} 件のみ表示しています',
    'rulesLoadLimitReached': '{loaded}/{total} 件で読み込みを停止しました。残りは検索で絞り込んでください',
  },
  'ko': {
    'rulesOpen': '규칙 진단',
    'rulesOpenDesc': '규칙별 적중 수와 규칙 세트 상태',
    'rulesTitle': '규칙',
    'rulesSubtitle': '위에서 아래로 평가하며 첫 일치가 출구를 결정합니다',
    'rulesSummaryRules': '규칙',
    'rulesSummaryHits': '적중',
    'rulesSummaryRuleSets': '규칙 세트',
    'rulesWarningsTitle': '변환 경고',
    'rulesWarningsEmpty': '버려지거나 다시 쓰인 항목이 없습니다',
    'rulesRulesEmpty': '엔진에 로드된 규칙이 없습니다',
    'rulesEngineOff': '엔진이 실행 중이 아니어서 적중 수를 가져올 수 없습니다',
    'rulesRuleSetsEmpty': '이 프로필은 규칙 세트를 선언하지 않습니다',
    'rulesEntries': '항목',
    'rulesSkipped': '건너뜀',
    'rulesUpdated': '업데이트',
    'rulesNever': '없음',
    'rulesReady': '준비됨',
    'rulesFailed': '실패',
    'rulesBehavior': '동작',
    'rulesSearchHint': '유형, 내용 또는 출구 검색',
    'rulesSearchEmpty': '이 검색과 일치하는 규칙이 없습니다',
    'rulesSearchSummary': '{matched}개 일치 · {shown}개 표시',
    'rulesSearchTruncated': '처음 {shown}개 일치만 표시합니다',
    'rulesLoadLimitReached':
        '{total}개 중 {loaded}개에서 로드를 중단했습니다. 나머지는 검색으로 좁히세요',
  },
  'pt': {
    'rulesOpen': 'Diagnóstico de regras',
    'rulesOpenDesc':
        'Contagem de correspondências por regra e estado dos conjuntos',
    'rulesTitle': 'Regras',
    'rulesSubtitle': 'Avaliadas de cima para baixo; a primeira correspondência decide a saída',
    'rulesSummaryRules': 'Regras',
    'rulesSummaryHits': 'Correspondências',
    'rulesSummaryRuleSets': 'Conjuntos de regras',
    'rulesWarningsTitle': 'Avisos de conversão',
    'rulesWarningsEmpty': 'Nada foi descartado nem reescrito',
    'rulesRulesEmpty': 'O motor não tem regras carregadas',
    'rulesEngineOff': 'O motor não está em execução; contagens indisponíveis',
    'rulesRuleSetsEmpty': 'Este perfil não declara conjuntos de regras',
    'rulesEntries': 'entradas',
    'rulesSkipped': 'ignoradas',
    'rulesUpdated': 'atualizado',
    'rulesNever': 'nunca',
    'rulesReady': 'pronto',
    'rulesFailed': 'falhou',
    'rulesBehavior': 'comportamento',
    'rulesSearchHint': 'Pesquisar tipo, conteúdo ou saída',
    'rulesSearchEmpty': 'Nenhuma regra corresponde a essa pesquisa',
    'rulesSearchSummary': '{matched} correspondências · a mostrar {shown}',
    'rulesSearchTruncated':
        'A mostrar apenas as primeiras {shown} correspondências',
    'rulesLoadLimitReached':
        'Parou após {loaded} de {total} regras; refine a pesquisa para '
        'alcançar o resto',
  },
  'ru': {
    'rulesOpen': 'Диагностика правил',
    'rulesOpenDesc': 'Совпадения по каждому правилу и состояние наборов',
    'rulesTitle': 'Правила',
    'rulesSubtitle': 'Проверяются сверху вниз; первое совпадение задаёт выход',
    'rulesSummaryRules': 'Правила',
    'rulesSummaryHits': 'Совпадения',
    'rulesSummaryRuleSets': 'Наборы правил',
    'rulesWarningsTitle': 'Предупреждения преобразования',
    'rulesWarningsEmpty': 'Ничего не отброшено и не переписано',
    'rulesRulesEmpty': 'Движок не загрузил ни одного правила',
    'rulesEngineOff': 'Движок не запущен — счётчики недоступны',
    'rulesRuleSetsEmpty': 'В этом профиле нет наборов правил',
    'rulesEntries': 'записей',
    'rulesSkipped': 'пропущено',
    'rulesUpdated': 'обновлено',
    'rulesNever': 'никогда',
    'rulesReady': 'готов',
    'rulesFailed': 'сбой',
    'rulesBehavior': 'поведение',
    'rulesSearchHint': 'Искать по типу, содержимому или выходу',
    'rulesSearchEmpty': 'Ни одна правила не соответствует запросу',
    'rulesSearchSummary': '{matched} совпадений · показано {shown}',
    'rulesSearchTruncated': 'Показаны только первые {shown} совпадений',
    'rulesLoadLimitReached':
        'Загрузка остановлена после {loaded} из {total} правил; уточните поиск',
  },
  'zh_CN': {
    'rulesOpen': '规则诊断',
    'rulesOpenDesc': '查看每条规则的命中情况与规则集状态',
    'rulesTitle': '规则',
    'rulesSubtitle': '自上而下逐条求值，首个命中决定出口',
    'rulesSummaryRules': '规则',
    'rulesSummaryHits': '命中',
    'rulesSummaryRuleSets': '规则集',
    'rulesWarningsTitle': '转换警告',
    'rulesWarningsEmpty': '没有条目被丢弃或改写',
    'rulesRulesEmpty': '引擎尚未加载规则',
    'rulesEngineOff': '引擎未运行，命中数不可用',
    'rulesRuleSetsEmpty': '此配置没有声明规则集',
    'rulesEntries': '条目',
    'rulesSkipped': '跳过',
    'rulesUpdated': '更新于',
    'rulesNever': '从未',
    'rulesReady': '可用',
    'rulesFailed': '失败',
    'rulesBehavior': '行为',
    'rulesSearchHint': '搜索类型、内容或出口',
    'rulesSearchEmpty': '没有规则匹配该搜索',
    'rulesSearchSummary': '{matched} 条命中 · 显示 {shown} 条',
    'rulesSearchTruncated': '仅显示前 {shown} 条命中',
    'rulesLoadLimitReached': '已加载 {loaded}/{total} 条规则后停止；用搜索定位其余规则',
  },
  'zh_TW': {
    'rulesOpen': '規則診斷',
    'rulesOpenDesc': '檢視每條規則的命中情形與規則集狀態',
    'rulesTitle': '規則',
    'rulesSubtitle': '由上而下逐條求值，首個命中決定出口',
    'rulesSummaryRules': '規則',
    'rulesSummaryHits': '命中',
    'rulesSummaryRuleSets': '規則集',
    'rulesWarningsTitle': '轉換警告',
    'rulesWarningsEmpty': '沒有任何條目被捨棄或改寫',
    'rulesRulesEmpty': '引擎尚未載入規則',
    'rulesEngineOff': '引擎未執行，命中數無法取得',
    'rulesRuleSetsEmpty': '此設定未宣告規則集',
    'rulesEntries': '條目',
    'rulesSkipped': '略過',
    'rulesUpdated': '更新於',
    'rulesNever': '從未',
    'rulesReady': '可用',
    'rulesFailed': '失敗',
    'rulesBehavior': '行為',
    'rulesSearchHint': '搜尋類型、內容或出口',
    'rulesSearchEmpty': '沒有規則符合此搜尋',
    'rulesSearchSummary': '{matched} 筆命中 · 顯示 {shown} 筆',
    'rulesSearchTruncated': '僅顯示前 {shown} 筆命中',
    'rulesLoadLimitReached': '已載入 {loaded}/{total} 條規則後停止；用搜尋定位其餘規則',
  },
};
