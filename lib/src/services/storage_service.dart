import 'dart:convert';
import 'dart:io';
import 'dart:ui' show RootIsolateToken;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/serial_task_queue.dart';
import '../utils/bounded_bytes.dart';
import 'profile_download.dart';
import 'dashboard_layout.dart';
import 'domain_filter_settings.dart';
import 'encrypted_dns_policy.dart';
import 'profile_files.dart';
import 'profile_metadata_migration.dart';
import 'profile_preview.dart';
import 'profile_rule_overrides.dart';
import 'sniffer_settings.dart';
import 'string_preference.dart';

enum TunDnsMode { auto, disabled, native, hijack }

typedef ProfileFileStamp = ({
  String path,
  String previewIndex,
  int revision,
  int size,
  DateTime modified,
});

typedef PreviewRequest = (ProfileFileStamp, RootIsolateToken?);

extension ProfileReadRequest on ProfileFileStamp {
  PreviewRequest get preview => (
    this,
    Platform.isAndroid && previewIndex.isNotEmpty
        ? RootIsolateToken.instance
        : null,
  );
}

/// DNS settings model.
///
/// Only the knobs the engine can actually carry are modelled here
/// (`dns.enable`, `dns.listen`, `dns.nameservers`, `dns.fallback`,
/// `dns.enhanced_mode`). Everything else the profile may declare
/// (`nameserver-policy`, `fallback-filter`, `fake-ip-range`, `fake-ip-filter`,
/// `fake-ip-ttl`, `cache-size`, a hosts table) is passed through by the config
/// converter untouched: it is a profile-level knob, and duplicating it here
/// would mean two owners for one value.
///
/// Records carry [nameserversRevision] so a list this app shipped as a default
/// can be told apart from one the user built, which is what makes it safe to
/// grow the former and leave the latter alone.
class DnsSettings {
  /// Every value `dns.enhanced_mode` may hold.
  ///
  /// The engine accepts all three: `normal` and `redir-host` are two spellings
  /// of one behaviour (it answers with the real address and routes on the
  /// resolved IP), and `fake-ip` answers from a reserved pool instead. The
  /// `normal` remains valid for profiles and saved settings.
  static const List<String> modes = ['fake-ip', 'redir-host', 'normal'];

  /// What a profile that names no mode gets, and what a stored value that is
  /// not in [modes] falls back to.
  ///
  /// Preserve the destination hostname for filtered traffic when possible.
  static const String defaultMode = 'fake-ip';

  /// The upstreams a fresh install starts with.
  ///
  /// The same encrypted IPv4 and IPv6 endpoints used by profiles without DNS.
  static const List<String> defaultNameservers = EncryptedDnsPolicy.defaults;

  static const _revisionFourNameservers = [
    'https://223.5.5.5/dns-query',
    'https://223.6.6.6/dns-query',
    'tls://dot.pub',
  ];

  static const _revisionThreeNameservers = [
    'https://223.5.5.5/dns-query#dns.alidns.com',
    'https://223.6.6.6/dns-query#dns.alidns.com',
    'https://doh.pub/dns-query',
  ];

  static const _revisionTwoNameservers = [
    'https://dns.cloudflare.com/dns-query',
    'https://dns.google/dns-query',
    'https://doh.pub/dns-query',
    'https://dns.alidns.com/dns-query',
  ];

  /// The list an earlier build shipped. A stored list that still matches it
  /// exactly was never touched by the user, so it is safe to grow.
  static const List<String> _legacyDefaultNameservers = [
    'https://dns.google/dns-query',
    'https://cloudflare-dns.com/dns-query',
  ];

  /// Bumped when [defaultNameservers] changes so the migration runs once.
  static const int nameserverDefaultsRevision = 5;

  /// The revision this record was written with.
  final int nameserversRevision;

  final bool enable;
  final bool overrideDns;
  final String listen;
  final bool useRecursiveResolver;
  final bool requireEncryptedDns;
  final bool preferEncryptedDns;
  final String dnsMode;
  final TunDnsMode tunDnsMode;
  TunDnsMode get effectiveTunDnsMode =>
      requireEncryptedDns &&
          (tunDnsMode == TunDnsMode.disabled || tunDnsMode == TunDnsMode.auto)
      ? TunDnsMode.hijack
      : tunDnsMode;
  final List<String> nameservers;
  final List<String> fallback;

  /// Resolvers with literal dial addresses used to look up the names of other
  /// servers — the `default-nameserver` entry of the engine's DNS section.
  ///
  /// Without one, a server named by a host name (a DoH endpoint, or a
  /// subscription's private TCP resolver) has to be resolved by whatever
  /// happens to answer first, which on a restricted network is exactly the
  /// lookup that fails. A bootstrap resolver has to be an address literal for
  /// the same reason: it has to work before any name resolves.
  final List<String> bootstrap;

  DnsSettings({
    this.enable = true,
    this.overrideDns = false,
    this.listen = '127.0.0.1:53',
    bool useRecursiveResolver = true,
    this.requireEncryptedDns = false,
    bool preferEncryptedDns = true,
    this.dnsMode = defaultMode,
    this.tunDnsMode = TunDnsMode.hijack,
    this.nameservers = defaultNameservers,
    this.fallback = const [],
    this.bootstrap = const [],
    this.nameserversRevision = nameserverDefaultsRevision,
  }) : useRecursiveResolver = useRecursiveResolver && !requireEncryptedDns,
       preferEncryptedDns = preferEncryptedDns || requireEncryptedDns,
       assert(
         modes.contains(dnsMode),
         'dnsMode must be one of ${DnsSettings.modes}',
       );

  Map<String, dynamic> toJson() => {
    'enable': enable,
    'overrideDns': overrideDns,
    'listen': listen,
    'useRecursiveResolver': useRecursiveResolver,
    'requireEncryptedDns': requireEncryptedDns,
    'preferEncryptedDns': preferEncryptedDns,
    'dnsMode': dnsMode,
    'tunDnsMode': tunDnsMode.name,
    'nameservers': nameservers,
    'fallback': fallback,
    'bootstrap': bootstrap,
    'nameserversRevision': nameserversRevision,
  };

  factory DnsSettings.fromJson(Map<String, dynamic> json) => DnsSettings(
    enable: json['enable'] as bool? ?? true,
    overrideDns: json['overrideDns'] as bool? ?? false,
    listen: json['listen'] as String? ?? '127.0.0.1:53',
    useRecursiveResolver: json['useRecursiveResolver'] as bool? ?? true,
    requireEncryptedDns: json['requireEncryptedDns'] as bool? ?? false,
    preferEncryptedDns: json['preferEncryptedDns'] as bool? ?? true,
    dnsMode: normaliseMode(json['dnsMode']),
    tunDnsMode:
        TunDnsMode.values
            .where((m) => m.name == json['tunDnsMode'])
            .firstOrNull ??
        TunDnsMode.hijack,
    nameservers: (json['nameservers'] as List?)?.cast<String>() ?? const [],
    fallback: (json['fallback'] as List?)?.cast<String>() ?? const [],
    bootstrap: (json['bootstrap'] as List?)?.cast<String>() ?? const [],
    // Records written before the revision existed carry the first default set.
    nameserversRevision: (json['nameserversRevision'] as num?)?.toInt() ?? 1,
  );

  /// A stored mode, or [defaultMode] when it is missing or no longer one of
  /// [modes].
  ///
  /// Persisted values outlive the vocabulary that wrote them, and the picker
  /// asserts that its value is one of its items — so an unknown string read
  /// back from disk would not merely be wrong, it would take the screen down.
  /// Normalising on read keeps that class of failure out of the UI.
  static String normaliseMode(Object? stored) =>
      stored is String && modes.contains(stored) ? stored : defaultMode;

  /// Updates an untouched nameserver list to the current defaults and stamps
  /// the record, so this happens once rather than on every load.
  ///
  /// A list that no longer matches the old default is the user's own choice —
  /// including an empty one — and is left exactly as it is, because silently
  /// adding resolvers to a list somebody pruned would undo their decision.
  DnsSettings withCurrentNameserverDefaults() {
    if (nameserversRevision >= nameserverDefaultsRevision) return this;

    final untouched =
        [
          _legacyDefaultNameservers,
          _revisionTwoNameservers,
          _revisionThreeNameservers,
          _revisionFourNameservers,
        ].any(
          (previous) =>
              nameservers.length == previous.length &&
              nameservers.toSet().containsAll(previous),
        );

    return copyWith(
      nameservers: untouched ? defaultNameservers : nameservers,
      nameserversRevision: nameserverDefaultsRevision,
    );
  }

  DnsSettings copyWith({
    bool? enable,
    bool? overrideDns,
    String? listen,
    bool? useRecursiveResolver,
    bool? requireEncryptedDns,
    bool? preferEncryptedDns,
    String? dnsMode,
    TunDnsMode? tunDnsMode,
    List<String>? nameservers,
    List<String>? fallback,
    List<String>? bootstrap,
    int? nameserversRevision,
  }) {
    return DnsSettings(
      enable: enable ?? this.enable,
      overrideDns: overrideDns ?? this.overrideDns,
      listen: listen ?? this.listen,
      useRecursiveResolver: useRecursiveResolver ?? this.useRecursiveResolver,
      requireEncryptedDns: requireEncryptedDns ?? this.requireEncryptedDns,
      preferEncryptedDns: preferEncryptedDns ?? this.preferEncryptedDns,
      dnsMode: dnsMode ?? this.dnsMode,
      tunDnsMode: tunDnsMode ?? this.tunDnsMode,
      nameservers: nameservers ?? this.nameservers,
      fallback: fallback ?? this.fallback,
      bootstrap: bootstrap ?? this.bootstrap,
      nameserversRevision: nameserversRevision ?? this.nameserversRevision,
    );
  }
}

/// General settings model
class GeneralSettings {
  static const defaultSpeedTestUrl = 'https://www.gstatic.com/generate_204';

  static String checkedSpeedTestUrl(String input) {
    final text = input.trim();
    final uri = Uri.tryParse(text);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.authority.contains('@') ||
        uri.hasFragment ||
        (uri.hasPort && (uri.port < 1 || uri.port > 65535)) ||
        RegExp(r'[\x00-\x20\x7f]').hasMatch(text)) {
      throw const FormatException('Enter an HTTP or HTTPS latency test URL.');
    }
    return uri.toString();
  }

  final SnifferSettings sniffer;
  final int tcpKeepAliveInterval;
  final String speedTestUrl;
  final String networkSpeedServer;
  final int httpPort;
  final int socksPort;
  final int mixedPort;
  final bool ipv6;
  final bool allowLan;
  final bool unifiedDelay;
  final bool appendSystemDns;
  final bool findProcess;
  final bool tcpConcurrent;
  final String bindAddress;
  final String mode; // 'rule', 'global', 'direct'
  final String logLevel;
  final String? externalController;
  final String? externalUi;
  final String? secret;
  final bool hapticFeedbackEnabled; // 震动反馈开关

  GeneralSettings({
    this.sniffer = const SnifferSettings(),
    this.tcpKeepAliveInterval = 30,
    this.speedTestUrl = defaultSpeedTestUrl,
    this.networkSpeedServer = '',
    this.httpPort = 7890,
    this.socksPort = 7891,
    this.mixedPort = 7897,
    this.ipv6 = false,
    this.allowLan = false,
    this.unifiedDelay = false,
    this.appendSystemDns = false,
    this.findProcess = true,
    this.tcpConcurrent = false,
    this.bindAddress = '127.0.0.1',
    this.mode = 'rule',
    this.logLevel = 'info',
    this.externalController,
    this.externalUi,
    this.secret,
    this.hapticFeedbackEnabled = false,
  });

  Map<String, dynamic> toJson() => {
    if (!sniffer.isEmpty) 'sniffer': sniffer.toJson(),
    'tcpKeepAliveInterval': tcpKeepAliveInterval,
    'speedTestUrl': speedTestUrl,
    if (networkSpeedServer.isNotEmpty) 'networkSpeedServer': networkSpeedServer,
    'httpPort': httpPort,
    'socksPort': socksPort,
    'mixedPort': mixedPort,
    'ipv6': ipv6,
    'allowLan': allowLan,
    'unifiedDelay': unifiedDelay,
    'appendSystemDns': appendSystemDns,
    'findProcess': findProcess,
    'tcpConcurrent': tcpConcurrent,
    'bindAddress': bindAddress,
    'mode': mode,
    'logLevel': logLevel,
    'externalController': externalController,
    'externalUi': externalUi,
    'secret': secret,
    'hapticFeedbackEnabled': hapticFeedbackEnabled,
  };

  factory GeneralSettings.fromJson(Map<String, dynamic> json) {
    final allowLan = json['allowLan'] as bool? ?? false;
    final ipv6 = json['ipv6'] as bool? ?? false;
    var bindAddress = json['bindAddress'] as String? ?? '127.0.0.1';

    // Convert '*' or invalid addresses to proper IP format
    if (bindAddress == '*') {
      if (allowLan) {
        bindAddress = ipv6 ? '::' : '0.0.0.0';
      } else {
        bindAddress = ipv6 ? '::1' : '127.0.0.1';
      }
    }

    return GeneralSettings(
      sniffer: SnifferSettings.fromJson(json['sniffer']),
      tcpKeepAliveInterval: json['tcpKeepAliveInterval'] as int? ?? 30,
      speedTestUrl: json['speedTestUrl'] as String? ?? defaultSpeedTestUrl,
      networkSpeedServer: json['networkSpeedServer'] is String
          ? json['networkSpeedServer'] as String
          : '',
      httpPort: json['httpPort'] as int? ?? 7890,
      socksPort: json['socksPort'] as int? ?? 7891,
      mixedPort: json['mixedPort'] as int? ?? 7897,
      ipv6: ipv6,
      allowLan: allowLan,
      unifiedDelay: json['unifiedDelay'] as bool? ?? false,
      appendSystemDns: json['appendSystemDns'] as bool? ?? false,
      findProcess: json['findProcess'] as bool? ?? true,
      tcpConcurrent: json['tcpConcurrent'] as bool? ?? false,
      bindAddress: bindAddress,
      mode: json['mode'] as String? ?? 'rule',
      logLevel: json['logLevel'] as String? ?? 'info',
      externalController: json['externalController'] as String?,
      externalUi: json['externalUi'] as String?,
      secret: json['secret'] as String?,
      hapticFeedbackEnabled: json['hapticFeedbackEnabled'] as bool? ?? false,
    );
  }

  GeneralSettings copyWith({
    SnifferSettings? sniffer,
    int? tcpKeepAliveInterval,
    String? speedTestUrl,
    String? networkSpeedServer,
    int? httpPort,
    int? socksPort,
    int? mixedPort,
    bool? ipv6,
    bool? allowLan,
    bool? unifiedDelay,
    bool? appendSystemDns,
    bool? findProcess,
    bool? tcpConcurrent,
    String? bindAddress,
    String? mode,
    String? logLevel,
    Object? externalController = _unset,
    Object? externalUi = _unset,
    Object? secret = _unset,
    bool? hapticFeedbackEnabled,
  }) {
    return GeneralSettings(
      sniffer: sniffer ?? this.sniffer,
      tcpKeepAliveInterval: tcpKeepAliveInterval ?? this.tcpKeepAliveInterval,
      speedTestUrl: speedTestUrl ?? this.speedTestUrl,
      networkSpeedServer: networkSpeedServer ?? this.networkSpeedServer,
      httpPort: httpPort ?? this.httpPort,
      socksPort: socksPort ?? this.socksPort,
      mixedPort: mixedPort ?? this.mixedPort,
      ipv6: ipv6 ?? this.ipv6,
      allowLan: allowLan ?? this.allowLan,
      unifiedDelay: unifiedDelay ?? this.unifiedDelay,
      appendSystemDns: appendSystemDns ?? this.appendSystemDns,
      findProcess: findProcess ?? this.findProcess,
      tcpConcurrent: tcpConcurrent ?? this.tcpConcurrent,
      bindAddress: bindAddress ?? this.bindAddress,
      mode: mode ?? this.mode,
      logLevel: logLevel ?? this.logLevel,
      externalController: identical(externalController, _unset)
          ? this.externalController
          : externalController as String?,
      externalUi: identical(externalUi, _unset)
          ? this.externalUi
          : externalUi as String?,
      secret: identical(secret, _unset) ? this.secret : secret as String?,
      hapticFeedbackEnabled:
          hapticFeedbackEnabled ?? this.hapticFeedbackEnabled,
    );
  }
}

/// Profile configuration model with JSON serialization
class ProfileConfig {
  static const defaultUpdateInterval = 120;

  final String id;
  final String name;
  final String type; // 'url', 'file', 'qrcode'
  final String source;
  final DateTime? lastUpdated;
  final DateTime? expiresAt;
  final int? usedTraffic;
  final int? totalTraffic;
  final bool autoUpdate;
  final int autoUpdateInterval; // in minutes
  final String ruleOverrides;
  final bool localListeners;
  final int providerRevision;
  final String previewIndex;

  /// Millisecond deadlines in source order. Zero means manual refresh only.
  final List<int> providerRefreshAt;

  ProfileConfig({
    required this.id,
    required this.name,
    required this.type,
    required this.source,
    this.lastUpdated,
    this.expiresAt,
    this.usedTraffic,
    this.totalTraffic,
    bool? autoUpdate,
    this.autoUpdateInterval = defaultUpdateInterval,
    this.ruleOverrides = '',
    this.localListeners = false,
    this.providerRevision = 0,
    this.previewIndex = '',
    this.providerRefreshAt = const [],
  }) : autoUpdate =
           autoUpdate ?? (type == 'url' || providerRefreshAt.isNotEmpty);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'type': type,
    'source': source,
    'lastUpdated': lastUpdated?.toIso8601String(),
    'expiresAt': expiresAt?.toIso8601String(),
    'usedTraffic': usedTraffic,
    'totalTraffic': totalTraffic,
    'autoUpdate': autoUpdate,
    'autoUpdateInterval': autoUpdateInterval,
    if (ruleOverrides.isNotEmpty) 'ruleOverrides': ruleOverrides,
    if (localListeners) 'localListeners': true,
    if (providerRevision != 0) 'providerRevision': providerRevision,
    if (previewIndex.isNotEmpty) 'previewIndex': previewIndex,
    if (providerRefreshAt.isNotEmpty) 'providerRefreshAt': providerRefreshAt,
  };

  factory ProfileConfig.fromJson(Map<String, dynamic> json) => ProfileConfig(
    id: json['id'] as String,
    name: json['name'] as String,
    type: json['type'] as String,
    source: json['source'] as String,
    lastUpdated: json['lastUpdated'] != null
        ? DateTime.parse(json['lastUpdated'] as String)
        : null,
    expiresAt: json['expiresAt'] != null
        ? DateTime.parse(json['expiresAt'] as String)
        : null,
    usedTraffic: json['usedTraffic'] as int?,
    totalTraffic: json['totalTraffic'] as int?,
    autoUpdate: json['autoUpdate'] as bool?,
    autoUpdateInterval:
        json['autoUpdateInterval'] as int? ?? defaultUpdateInterval,
    ruleOverrides: json['ruleOverrides'] as String? ?? '',
    localListeners: json['type'] == 'file' && json['localListeners'] == true,
    providerRevision: json['providerRevision'] as int? ?? 0,
    previewIndex: json['previewIndex'] as String? ?? '',
    providerRefreshAt: List<int>.unmodifiable(
      json['providerRefreshAt'] as List? ?? const [],
    ),
  );

  ProfileConfig copyWith({
    String? id,
    String? name,
    String? type,
    String? source,
    DateTime? lastUpdated,
    DateTime? expiresAt,
    int? usedTraffic,
    int? totalTraffic,
    bool? autoUpdate,
    int? autoUpdateInterval,
    String? ruleOverrides,
    int? providerRevision,
    String? previewIndex,
    List<int>? providerRefreshAt,
  }) {
    return ProfileConfig(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      source: source ?? this.source,
      lastUpdated: lastUpdated ?? this.lastUpdated,
      expiresAt: expiresAt ?? this.expiresAt,
      usedTraffic: usedTraffic ?? this.usedTraffic,
      totalTraffic: totalTraffic ?? this.totalTraffic,
      autoUpdate: autoUpdate ?? this.autoUpdate,
      autoUpdateInterval: autoUpdateInterval ?? this.autoUpdateInterval,
      ruleOverrides: ruleOverrides ?? this.ruleOverrides,
      localListeners: (type ?? this.type) == 'file' && localListeners,
      providerRevision: providerRevision ?? this.providerRevision,
      previewIndex: previewIndex ?? this.previewIndex,
      providerRefreshAt: providerRefreshAt ?? this.providerRefreshAt,
    );
  }
}

/// Network settings model.
///
/// [systemProxy] and [tunEnabled] are descriptions of what the platform is
/// doing right now, not preferences: they are read back from the OS (or from
/// the tunnel) whenever settings load, and the stored copy exists only so the
/// record is complete on disk.
class NetworkSettings {
  /// The bypass entries a proxy client is expected to ship with: loopback,
  /// link-local and the private ranges. Sending a router page, a NAS share or
  /// a printer through a tunnel is never what anyone meant, and on most home
  /// LANs those names only resolve locally anyway.
  ///
  /// Entries are in this app's canonical form — host names, `*.suffix`
  /// patterns and CIDR blocks. Each platform renders them into the dialect its
  /// own proxy setting understands; see `PlatformProxyService`.
  static const List<String> defaultBypassDomains = <String>[
    'localhost',
    '127.0.0.1',
    '127.0.0.0/8',
    '::1',
    '10.0.0.0/8',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '169.254.0.0/16',
    'fc00::/7',
    'fe80::/10',
    'ff00::/8',
    '*.local',
    '*.lan',
    '*.home.arpa',
  ];

  /// Revision of [defaultBypassDomains] an install has been brought up to.
  ///
  /// Bump this when the list gains an entry existing installs should get too:
  /// [StorageService.getNetworkSettings] then merges the missing entries once
  /// and stamps the record, so an entry the user deletes afterwards stays gone
  /// until the default list itself next changes.
  static const int bypassDefaultsRevision = 3;

  final bool systemProxy;
  final List<String> bypassDomains;
  final bool tunEnabled;
  final int bypassRevision;

  NetworkSettings({
    this.systemProxy = false,
    this.bypassDomains = defaultBypassDomains,
    this.tunEnabled = false,
    this.bypassRevision = bypassDefaultsRevision,
  });

  Map<String, dynamic> toJson() => {
    'systemProxy': systemProxy,
    'bypassDomains': bypassDomains,
    'tunEnabled': tunEnabled,
    'bypassRevision': bypassRevision,
  };

  factory NetworkSettings.fromJson(Map<String, dynamic> json) =>
      NetworkSettings(
        systemProxy: json['systemProxy'] as bool? ?? false,
        bypassDomains:
            (json['bypassDomains'] as List<dynamic>?)
                ?.map((e) => e as String)
                .toList() ??
            const [],
        tunEnabled: json['tunEnabled'] as bool? ?? false,
        bypassRevision: json['bypassRevision'] as int? ?? 0,
      );

  /// This record with every default entry it does not already carry, stamped
  /// with [bypassDefaultsRevision]. Order is preserved so the user's own
  /// entries stay where they put them.
  NetworkSettings withDefaultBypassDomains() {
    final merged = List<String>.of(bypassDomains);
    for (final entry in defaultBypassDomains) {
      if (!merged.contains(entry)) merged.add(entry);
    }
    return copyWith(
      bypassDomains: merged,
      bypassRevision: bypassDefaultsRevision,
    );
  }

  NetworkSettings copyWith({
    bool? systemProxy,
    List<String>? bypassDomains,
    bool? tunEnabled,
    int? bypassRevision,
  }) {
    return NetworkSettings(
      systemProxy: systemProxy ?? this.systemProxy,
      bypassDomains: bypassDomains ?? this.bypassDomains,
      tunEnabled: tunEnabled ?? this.tunEnabled,
      bypassRevision: bypassRevision ?? this.bypassRevision,
    );
  }
}

/// Wallpaper settings model.
///
/// [imagePath] is a file this app owns a copy of, not the file the user picked:
/// a mobile picker hands out a path in a cache directory the OS is free to
/// reclaim, and a picture that silently disappears after a week is worse than
/// no picture at all. `WallpaperService` does the copying.
///
/// [blur] and [dim] are what make a photograph usable as a background: without
/// blur, details compete with text; without dim, a bright photo does the same.
/// [alignmentX] / [alignmentY] and [zoom] are the framing controls: a picture
/// cropped to a screen is almost never cropped where the user wants, and the
/// way to show the region they meant is to let them move and magnify the sheet
/// rather than guess a crop for them.
class WallpaperSettings {
  /// Sigma of the gaussian blur, in logical pixels. The ceiling keeps the cost
  /// of the filter bounded — a full-screen blur is not free.
  static const double maxBlur = 40;

  /// Alpha of the scrim drawn between the picture and the interface.
  static const double maxDim = 0.8;

  /// How far the picture can be magnified. Below 1 there would be nothing to
  /// crop, so 1 — fill the screen — is the floor.
  static const double minZoom = 1.0;
  static const double maxZoom = 3.0;

  final String? imagePath;
  final BackgroundMode _mode;
  final bool animateShapes;
  final PetalShape shape;
  final double blur;
  final double dim;

  /// Horizontal framing, `-1` (left edge) to `1` (right edge).
  final double alignmentX;

  /// Vertical framing, `-1` (top edge) to `1` (bottom edge).
  final double alignmentY;

  /// Magnification on top of the fill that cropping needs.
  final double zoom;

  const WallpaperSettings({
    this.imagePath,
    bool enabled = true,
    BackgroundMode? mode,
    this.animateShapes = true,
    this.shape = PetalShape.flower,
    this.blur = 18,
    this.dim = 0.35,
    this.alignmentX = 0,
    this.alignmentY = 0,
    this.zoom = minZoom,
  }) : _mode =
           mode ?? (enabled ? BackgroundMode.image : BackgroundMode.expressive);

  /// Whether a picture exists to draw.
  bool get hasImage => (imagePath ?? '').isNotEmpty;

  BackgroundMode get mode => _mode == BackgroundMode.image && !hasImage
      ? BackgroundMode.expressive
      : _mode;

  bool get enabled => mode == BackgroundMode.image;
  bool get isVisible => enabled;

  Map<String, dynamic> toJson() => {
    'imagePath': imagePath,
    'enabled': enabled,
    'mode': mode.name,
    'animateShapes': animateShapes,
    'shape': shape.name,
    'blur': blur,
    'dim': dim,
    'alignmentX': alignmentX,
    'alignmentY': alignmentY,
    'zoom': zoom,
  };

  factory WallpaperSettings.fromJson(
    Map<String, dynamic> json,
  ) => WallpaperSettings(
    imagePath: json['imagePath'] is String ? json['imagePath'] as String : null,
    enabled: json['enabled'] != false,
    mode: BackgroundMode.values.asNameMap()[json['mode']],
    animateShapes: json['animateShapes'] != false,
    shape: PetalShape.values.asNameMap()[json['shape']] ?? PetalShape.flower,
    blur: _clamp(json['blur'], 0, maxBlur, 18),
    dim: _clamp(json['dim'], 0, maxDim, 0.35),
    alignmentX: _clamp(json['alignmentX'], -1, 1, 0),
    alignmentY: _clamp(json['alignmentY'], -1, 1, 0),
    zoom: _clamp(json['zoom'], minZoom, maxZoom, minZoom),
  );

  WallpaperSettings copyWith({
    Object? imagePath = _unset,
    bool? enabled,
    BackgroundMode? mode,
    bool? animateShapes,
    PetalShape? shape,
    double? blur,
    double? dim,
    double? alignmentX,
    double? alignmentY,
    double? zoom,
  }) {
    return WallpaperSettings(
      imagePath: imagePath == _unset ? this.imagePath : imagePath as String?,
      mode:
          mode ??
          (enabled == null
              ? _mode
              : enabled
              ? BackgroundMode.image
              : BackgroundMode.expressive),
      animateShapes: animateShapes ?? this.animateShapes,
      shape: shape ?? this.shape,
      blur: _clamp(blur, 0, maxBlur, this.blur),
      dim: _clamp(dim, 0, maxDim, this.dim),
      alignmentX: _clamp(alignmentX, -1, 1, this.alignmentX),
      alignmentY: _clamp(alignmentY, -1, 1, this.alignmentY),
      zoom: _clamp(zoom, minZoom, maxZoom, this.zoom),
    );
  }

  /// A stored number, or [fallback] when it is missing or outside `[min, max]`.
  ///
  /// A slider whose value is out of range throws at build time, and these
  /// numbers outlive the code that wrote them, so they are bounded on read.
  static double _clamp(Object? value, double min, double max, double fallback) {
    if (value is! num) return fallback;
    final number = value.toDouble();
    if (number.isNaN || number.isInfinite) return fallback;
    return number.clamp(min, max);
  }
}

enum BackgroundMode { plain, expressive, image }

enum PetalShape { flower, clover8, cookie12, clover4 }

/// Distinguishes an omitted optional setting from an explicit request to clear it.
const Object _unset = Object();

/// Storage service for persisting app data
class StorageService {
  static StorageService? _instance;
  static StorageService get instance => _instance ??= StorageService._();

  StorageService._();

  SharedPreferences? _prefs;
  String? _dataDir;
  final _generalChanges = SerialTaskQueue();
  final _dnsChanges = SerialTaskQueue();
  final _wallpaperChanges = SerialTaskQueue();
  static const _dashboardKey = 'dashboardLayout';
  final _dashboardChanges = SerialTaskQueue();
  final _dashboardLayout = ValueNotifier(const DashboardLayout.defaults());
  ValueListenable<DashboardLayout> get dashboardLayout => _dashboardLayout;
  // A profile commit can update both the override preference and its YAML.
  // Runtime readers must observe both sides of the same commit.
  final _profileChanges = SerialTaskQueue();
  int _profileRevision = 0;
  int get profileRevision => _profileRevision;
  final _generalSettings = ValueNotifier<GeneralSettings?>(null);
  ValueListenable<GeneralSettings?> get generalSettings => _generalSettings;

  Future<void> init() async {
    await _generalChanges.run(() async {
      final prefs = await SharedPreferences.getInstance();
      if (!identical(prefs, _prefs)) {
        _prefs = prefs;
        _generalSettings.value = null;
      }
      await _readGeneralSettings();
    });
    await _dashboardChanges.run(() async {
      _dashboardLayout.value = DashboardLayout.decode(
        _prefs?.get(_dashboardKey),
      );
    });
    final appDir = await getApplicationSupportDirectory();
    _dataDir = appDir.path;

    // Ensure data directories exist
    await Directory('$_dataDir/profiles').create(recursive: true);
    await Directory('$_dataDir/config').create(recursive: true);
    try {
      await migrateProfileMetadata(_prefs!, Directory('$_dataDir/profiles'));
    } catch (_) {
      // The legacy preference can contain a complete subscription.
      debugPrint('Profile metadata migration deferred');
    }
  }

  Future<void> saveDashboardLayout(DashboardLayout layout) =>
      _dashboardChanges.run(() async {
        _prefs ??= await SharedPreferences.getInstance();
        await _savePreference(_dashboardKey, layout.encode());
        _dashboardLayout.value = layout;
      });

  // ==================== Profile Management ====================

  Future<List<ProfileConfig>> getProfiles() async {
    try {
      return _readProfiles();
    } on FormatException {
      debugPrint('Could not read profile metadata');
      return [];
    }
  }

  // Only the list view can fall back to an empty list. Treating a damaged
  // catalog as empty during an import would overwrite every existing entry.
  List<ProfileConfig> _readProfiles() {
    try {
      final profilesJson = _prefs?.getString('profiles');
      if (profilesJson == null) return [];
      final List<dynamic> decoded = jsonDecode(profilesJson);
      final ids = <String>{};
      final profiles = <ProfileConfig>[];
      for (final record in decoded) {
        final profile = ProfileConfig.fromJson(record as Map<String, dynamic>);
        if (!ids.add(checkedProfileId(profile.id))) {
          throw const FormatException('Duplicate profile ID');
        }
        profiles.add(profile);
      }
      return profiles;
    } catch (_) {
      // JSON decoder errors may quote the URL and its access token.
      throw const FormatException('Invalid profile metadata');
    }
  }

  Future<void> _savePreference(
    String key,
    String? value, {
    Future<void> Function()? afterWrite,
  }) => writeStringPreference(_prefs!, key, value, afterWrite: afterWrite);

  Future<void> saveProfiles(
    List<ProfileConfig> profiles, {
    Future<void> Function()? afterWrite,
  }) => _profileChanges.run(() async {
    _readProfiles();
    if (profiles
            .map((profile) => checkedProfileId(profile.id))
            .toSet()
            .length !=
        profiles.length) {
      throw const FormatException('Duplicate profile ID');
    }
    await _saveProfiles(profiles, afterWrite: afterWrite);
  });

  Future<void> _saveProfiles(
    List<ProfileConfig> profiles, {
    Future<void> Function()? afterWrite,
  }) async {
    final preferences = _prefs;
    final directory = _dataDir;
    if (preferences == null || directory == null) {
      throw StateError('Profile storage is not initialized');
    }
    // A deferred migration may still own the only YAML copy. Metadata edits
    // cannot discard it just because the list model no longer carries YAML.
    await migrateProfileMetadata(preferences, Directory('$directory/profiles'));
    final jsonList = profiles.map((p) => p.toJson()).toList();
    await _savePreference(
      'profiles',
      jsonEncode(jsonList),
      afterWrite: afterWrite,
    );
    _profileRevision++;
  }

  /// Resolve the order against the catalog at commit time. Refresh and reorder
  /// share the same lock so an order change cannot replace newer metadata.
  Future<List<ProfileConfig>?> reorderProfiles(List<String> ids) {
    final order = List<String>.of(ids, growable: false);
    return _profileChanges.run(() async {
      final current = _readProfiles();
      if (order.isEmpty || order.length != current.length) return null;
      final remaining = {for (final profile in current) profile.id: profile};
      final sorted = <ProfileConfig>[];
      for (final id in order) {
        final profile = remaining.remove(id);
        if (profile == null) return null;
        sorted.add(profile);
      }
      await _saveProfiles(sorted);
      return sorted;
    });
  }

  File _profileFile(String id) =>
      File('$_dataDir/profiles/${checkedProfileId(id)}.yaml');

  File _snapshot(ProfileConfig profile) => File(
    '$_dataDir/profiles/${checkedProfileId(profile.id)}.${profile.providerRevision}.nodes',
  );

  Future<void> _discardSnapshot(ProfileConfig? profile) async {
    if (profile == null || profile.providerRevision == 0) return;
    try {
      await _snapshot(profile).delete();
    } on FileSystemException {
      // A retired snapshot cannot roll back a completed metadata commit.
    }
  }

  Future<void> _commitProfile(
    List<ProfileConfig> profiles,
    ProfileConfig profile,
    ProfileConfig? previous,
    String? content,
    String? snapshot,
  ) async {
    checkedProfileId(profile.id);
    final replacing =
        (previous?.providerRevision ?? 0) != profile.providerRevision;
    if ((replacing && profile.providerRevision != 0) != (snapshot != null)) {
      throw StateError('Missing or stale provider snapshot');
    }
    // Stage the new generation before publishing its pointer. The source is
    // still replaced atomically by saveProfileConfig, with preference rollback.
    try {
      if (snapshot != null) {
        await _replaceProfileText(_snapshot(profile), snapshot);
      }
      await _saveProfiles(
        profiles,
        afterWrite: content == null
            ? null
            : () => saveProfileConfig(profile.id, content),
      );
    } catch (_) {
      if (snapshot != null) await _discardSnapshot(profile);
      rethrow;
    }
    if (replacing) await _discardSnapshot(previous);
  }

  Future<void> addProfile(
    ProfileConfig profile, {
    String? content,
    String? snapshot,
  }) => _profileChanges.run(() async {
    final profiles = _readProfiles();
    if (profiles.any((p) => p.id == profile.id)) {
      throw StateError('Profile already exists');
    }
    profiles.add(profile);
    await _commitProfile(profiles, profile, null, content, snapshot);
  });

  Future<void> updateProfile(
    ProfileConfig profile, {
    String? content,
    String? snapshot,
  }) => _profileChanges.run(() async {
    final profiles = _readProfiles();
    final index = profiles.indexWhere((p) => p.id == profile.id);
    if (index == -1) throw StateError('Profile not found');
    final previous = profiles[index];
    profiles[index] = profile;
    await _commitProfile(profiles, profile, previous, content, snapshot);
  });

  Future<void> deleteProfile(String id) => _profileChanges.run(() async {
    final profiles = _readProfiles();
    final configFile = _profileFile(id);
    final previous = profiles.where((p) => p.id == id).firstOrNull;
    profiles.removeWhere((p) => p.id == id);
    Future<void> deleteConfig() async {
      if (await configFile.exists()) await configFile.delete();
    }

    final active = await getActiveProfileId() == id;
    await _saveProfiles(
      profiles,
      afterWrite: active
          ? () => _savePreference(
              'activeProfileId',
              null,
              afterWrite: deleteConfig,
            )
          : deleteConfig,
    );
    await _discardSnapshot(previous);
  });

  Future<void> saveProfileConfig(String profileId, String configContent) async {
    await _replaceProfileText(_profileFile(profileId), configContent);
    _profileRevision++;
  }

  static Future<void> _replaceProfileText(
    File configFile,
    String configContent,
  ) async {
    final staging = await configFile.parent.createTemp('.profile-');
    try {
      final candidate = File('${staging.path}/profile.yaml');
      await writeProfileText(candidate, configContent);
      await candidate.rename(configFile.path);
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // An empty staging directory cannot invalidate an installed profile.
      }
    }
  }

  Future<int?> getProfileConfigSize(String profileId) async {
    final stat = await _profileFile(profileId).stat();
    return stat.type == FileSystemEntityType.file ? stat.size : null;
  }

  Future<String?> getProfileConfig(String profileId) async {
    final configFile = _profileFile(profileId);
    if (await configFile.exists()) {
      return readProfileText(configFile.path);
    }
    return null;
  }

  static Future<String> readProfileText(String path) => boundedBytes(
    File(path).openRead(),
    ProfileDownload.maxBytes,
    overflow: const SubscriptionTooLarge(),
  ).transform(utf8.decoder).join();

  static Future<String> readPreview(PreviewRequest request) async =>
      (await readPreviewData(request)).source;

  /// A verified cut is always a nonempty rules list. An invalid index falls
  /// back to the full file, which can legitimately have an empty list.
  static Future<({String source, bool rulesOmitted})> readPreviewData(
    PreviewRequest request,
  ) async {
    final (stamp, root) = request;
    final preview = await ProfilePreview.read(
      stamp.path,
      stamp.previewIndex,
      root,
    );
    return (
      source: preview ?? await readProfileText(stamp.path),
      rulesOmitted: preview != null,
    );
  }

  Future<ProfileFileStamp?> resolvedFileStamp(String id) =>
      _profileChanges.run(() async {
        final profile = _readProfiles().where((p) => p.id == id).firstOrNull;
        final file = profile != null && profile.providerRevision != 0
            ? _snapshot(profile)
            : _profileFile(id);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file) return null;
        return (
          path: file.path,
          previewIndex: profile?.previewIndex ?? '',
          revision: _profileRevision,
          size: stat.size,
          modified: stat.modified,
        );
      });

  /// Runtime and validation share the same effective document. The raw file is
  /// kept available for subscription comparison and source editing.
  Future<String?> getEffectiveProfileConfig(String profileId) =>
      _profileChanges.run(() => _effectiveProfile(profileId));

  /// Check a prepared document after asynchronous downloads or conversion.
  /// Unrelated edits do not require abandoning a valid candidate.
  Future<bool> profileStillMatches(int revision, String id, String source) =>
      _profileChanges.run(
        () async =>
            revision == _profileRevision ||
            await _effectiveProfile(id) == source,
      );

  Future<String?> _profileSource(String id, ProfileConfig? profile) async {
    if (profile != null && profile.providerRevision != 0) {
      return readProfileText(_snapshot(profile).path);
    }
    return getProfileConfig(id);
  }

  Future<String?> getResolvedProfileConfig(String id) => _profileChanges.run(
    () async {
      final profiles = _readProfiles();
      return _profileSource(id, profiles.where((p) => p.id == id).firstOrNull);
    },
  );

  Future<String?> _effectiveProfile(String profileId) async {
    final profiles = _readProfiles();
    final profile = profiles
        .where((profile) => profile.id == profileId)
        .firstOrNull;
    final source = await _profileSource(profileId, profile);
    if (source == null) return null;
    final overrides = profile?.ruleOverrides ?? '';
    return overrides.isEmpty
        ? source
        : compute(ProfileRuleOverrides.compose, (source, overrides));
  }

  // ==================== Active Profile ====================

  Future<String?> getActiveProfileId() async {
    return _prefs?.getString('activeProfileId');
  }

  Future<void> setActiveProfileId(String? id) => _profileChanges.run(
    () => _savePreference(
      'activeProfileId',
      id == null ? null : checkedProfileId(id),
    ),
  );

  Future<void> activateProfile(String id) => _profileChanges.run(() async {
    final profiles = _readProfiles();
    if (!profiles.any((profile) => profile.id == id) ||
        (await getProfileConfigSize(id) ?? 0) == 0) {
      throw StateError('Profile config not found');
    }
    await _savePreference('activeProfileId', id);
  });

  // ==================== Network Settings ====================

  Future<NetworkSettings> getNetworkSettings() async {
    final json = _prefs?.getString('networkSettings');
    if (json == null) return NetworkSettings();

    try {
      final settings = NetworkSettings.fromJson(jsonDecode(json));
      if (settings.bypassRevision >= NetworkSettings.bypassDefaultsRevision) {
        return settings;
      }
      // The bypass list gained entries since this install last saved it. Merge
      // them in and stamp the record, so this happens once rather than on
      // every load.
      final migrated = settings.withDefaultBypassDomains();
      await saveNetworkSettings(migrated);
      return migrated;
    } catch (e) {
      debugPrint('Failed to load network settings: $e');
      return NetworkSettings();
    }
  }

  Future<void> saveNetworkSettings(NetworkSettings settings) async {
    await _prefs?.setString('networkSettings', jsonEncode(settings.toJson()));
  }

  DomainFilterSettings getDomainFilterSettings() {
    final json = _prefs?.getString('domainFilterSettings');
    if (json == null) return const DomainFilterSettings.disabled();
    try {
      return DomainFilterSettings.fromJson(jsonDecode(json));
    } catch (error) {
      debugPrint('Failed to load domain filter settings: $error');
      return const DomainFilterSettings.disabled();
    }
  }

  Future<void> saveDomainFilterSettings(
    DomainFilterSettings settings, {
    Future<void> Function()? afterWrite,
  }) => _savePreference(
    'domainFilterSettings',
    jsonEncode(settings.toJson()),
    afterWrite: afterWrite,
  );

  // ==================== Language Settings ====================

  Future<String?> getLocale() async {
    return _prefs?.getString('locale');
  }

  Future<void> setLocale(String? locale) async {
    if (locale != null) {
      await _prefs?.setString('locale', locale);
    } else {
      await _prefs?.remove('locale');
    }
  }

  // ==================== General Settings ====================

  Future<String> getLogLevel() async {
    return _prefs?.getString('logLevel') ?? 'info';
  }

  Future<void> setLogLevel(String level) async {
    await _prefs?.setString('logLevel', level);
  }

  // ==================== DNS Settings ====================

  // Startup and live reload must never see a pending SharedPreferences value.
  Future<DnsSettings> getDnsSettings() => _dnsChanges.run(() async {
    final json = _prefs?.getString('dnsSettings');
    if (json == null) return DnsSettings();

    final DnsSettings settings;
    final DnsSettings migrated;
    try {
      settings = DnsSettings.fromJson(jsonDecode(json) as Map<String, dynamic>);
      migrated = settings.withCurrentNameserverDefaults();
    } catch (_) {
      debugPrint('Failed to decode DNS settings');
      return DnsSettings();
    }
    if (identical(migrated, settings)) return settings;
    try {
      await _writeDnsSettings(migrated);
      return migrated;
    } catch (_) {
      // Keep the saved encryption policy and retry the migration on next read.
      debugPrint('DNS settings migration deferred');
      return settings;
    }
  });

  Future<void> saveDnsSettings(DnsSettings settings) =>
      _dnsChanges.run(() => _writeDnsSettings(settings));

  Future<void> _writeDnsSettings(DnsSettings settings) async {
    _prefs ??= await SharedPreferences.getInstance();
    await _savePreference('dnsSettings', jsonEncode(settings.toJson()));
  }

  // ==================== General Settings ====================

  Future<GeneralSettings> getGeneralSettings() =>
      _generalChanges.run(_readGeneralSettings);

  Future<GeneralSettings> _readGeneralSettings() async {
    if (_generalSettings.value case final loaded?) return loaded;
    final prefs = _prefs ??= await SharedPreferences.getInstance();
    final json = prefs.getString('generalSettings');
    var settings = GeneralSettings();
    if (json != null) {
      try {
        settings = GeneralSettings.fromJson(jsonDecode(json));
      } catch (e) {
        debugPrint('Failed to load general settings: $e');
      }
    }
    return _generalSettings.value = settings;
  }

  /// Apply each edit to the last committed record, including edits made by
  /// another screen while the platform preference write was pending.
  Future<void> updateGeneralSettings(
    GeneralSettings Function(GeneralSettings current) edit,
  ) => _generalChanges.run(() async {
    final next = edit(await _readGeneralSettings());
    await _savePreference('generalSettings', jsonEncode(next.toJson()));
    _generalSettings.value = next;
  });

  // ==================== Wallpaper ====================

  Future<WallpaperSettings> getWallpaperSettings() async {
    final json = _prefs?.get('wallpaperSettings');
    if (json is! String) return const WallpaperSettings();

    try {
      return WallpaperSettings.fromJson(jsonDecode(json));
    } catch (e) {
      debugPrint('Failed to load wallpaper settings: $e');
      return const WallpaperSettings();
    }
  }

  Future<void> saveWallpaperSettings(WallpaperSettings settings) =>
      _wallpaperChanges.run(() async {
        if (_prefs == null) {
          throw StateError('Wallpaper storage is not initialized');
        }
        await _savePreference(
          'wallpaperSettings',
          jsonEncode(settings.toJson()),
        );
      });

  // ==================== Data Directory ====================

  String get dataDirectory => _dataDir ?? '';
  Future<String> getConfigPath() async {
    return '$_dataDir/config';
  }
}
