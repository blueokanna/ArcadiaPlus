import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  test('Cargokit uses the pinned release toolchain in every build mode', () {
    final rustup = File('rust-toolchain.toml').readAsStringSync();
    final channel = RegExp(
      r'^channel\s*=\s*"([^"]+)"',
      multiLine: true,
    ).firstMatch(rustup)?.group(1);
    expect(channel, isNotNull);
    final config = loadYaml(File('rust/cargokit.yaml').readAsStringSync());
    final cargo = config['cargo'] as YamlMap;
    for (final mode in ['debug', 'profile', 'release']) {
      final options = cargo[mode] as YamlMap;
      expect(options['toolchain'], channel, reason: mode);
      expect(options['extra_flags'], contains('--locked'), reason: mode);
    }
  });

  test('the current app revision has release notes before tagging', () {
    final pubspec =
        loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    final version = (pubspec['version'] as String).split('+');
    final revision = version.length == 2 ? version[1] : '1';
    final lines = File('CHANGELOG.md').readAsLinesSync();
    var heading = '## ${version[0]}+$revision';
    if (revision == '1' && !lines.contains(heading)) {
      heading = '## ${version[0]}';
    }
    expect(
      lines,
      contains(heading),
      reason: 'Write release notes when bumping pubspec.yaml',
    );
    final entries = lines
        .skip(lines.indexOf(heading) + 1)
        .takeWhile((line) => !line.startsWith('## '));
    expect(
      entries.any((line) => line.startsWith('- ') && line.trim().length > 2),
      isTrue,
      reason: '$heading must describe this revision, not the previous release',
    );
  });

  test('stable release supports manual and tag triggers', () {
    final source = File('.github/workflows/release.yml').readAsStringSync();
    final workflow = loadYaml(source) as YamlMap;
    final triggers = workflow['on'] as YamlMap;

    expect(triggers.containsKey('push'), isTrue);
    expect(triggers.containsKey('workflow_dispatch'), isTrue);
    expect(source, contains(r'group: stable-release-${{ github.repository }}'));
    expect(source, isNot(contains('skip=true')));
    expect(source, contains("Release '\$tag' already exists"));
    expect(source, contains('flutter pub get --enforce-lockfile'));
    expect(
      source,
      contains('cargo test --manifest-path rust/Cargo.toml --workspace'),
    );
    for (final abi in ['', '-armeabi-v7a', '-arm64-v8a']) {
      for (final mode in ['debug', 'release']) {
        expect(source, contains('"ArcadiaPlus-\${TAG}-android$abi-$mode.apk"'));
      }
    }
    expect(source, contains('flutter build hap --release'));
    expect(source, contains('flutter build windows --release'));
    expect(source, contains('flutter build macos --release'));
    expect(source, contains('flutter build linux --release'));
    expect(source, contains('update-manifest.json'));
    expect(source, contains('SHA256SUMS'));
    expect(source, contains('ARCADIAPLUS_KEYSTORE_BASE64'));
    for (final secret in const [
      'ARCADIAPLUS_OHOS_KEYSTORE_BASE64',
      'ARCADIAPLUS_OHOS_KEYSTORE_PASSWORD',
      'ARCADIAPLUS_OHOS_KEY_ALIAS',
      'ARCADIAPLUS_OHOS_KEY_PASSWORD',
      'ARCADIAPLUS_OHOS_CERT_BASE64',
      'ARCADIAPLUS_OHOS_PROFILE_BASE64',
      'ARCADIAPLUS_OHOS_SIGN_ALG',
    ]) {
      expect(source, contains(secret));
    }
    expect(
      'secrets.ARCADIAPLUS_KEYSTORE_BASE64'.allMatches(source).length,
      1,
      reason: 'the Android and HarmonyOS signing identities stay separate',
    );
    expect(source, contains(r'ArcadiaPlus-${TAG}-ohos-arm64-'));
    expect(source, contains('hap-sign-tool.jar'));
    expect(source, contains('verify-app'));
    expect(source, contains('signature: signed package, verified'));
    expect(source, contains('::warning title=Signed HAP failed verification'));
    expect(
      source,
      contains('::warning title=Unsigned label on a signed package'),
    );
    expect(
      source,
      isNot(contains('::error title=Signed HAP failed verification')),
    );
    expect(source, isNot(contains('::error title=Mislabeled HAP')));
    expect(source, contains('./gradlew :app:lintRelease'));
    expect(source, isNot(contains('run: ./gradlew lintRelease')));
    expect(source.toLowerCase(), isNot(contains('nightly')));
  });

  test('a stable release pins its remote tag before building', () {
    final workflow = loadYaml(
      File('.github/workflows/release.yml').readAsStringSync(),
    ) as YamlMap;
    final jobs = workflow['jobs'] as YamlMap;
    expect(workflow['permissions']['contents'], 'read');
    final validate = jobs['validate'] as YamlMap;
    expect(validate['permissions']['contents'], 'write');
    expect(
      validate['outputs']['commit'],
      r'${{ steps.release.outputs.commit }}',
    );
    final identity = (validate['steps'] as YamlList)
        .cast<YamlMap>()
        .singleWhere((step) => step['id'] == 'release');
    expect(
      identity['run'],
      contains(
        r'python3 scripts/release_tag.py pin "$tag" "$commit" "$DEFAULT_BRANCH"',
      ),
    );
    expect(
      identity['run'],
      contains(r'python3 scripts/release_tag.py verify "$tag" "$commit"'),
    );

    final publish = jobs['publish'] as YamlMap;
    expect(publish['permissions']['contents'], 'write');
    final steps = (publish['steps'] as YamlList).cast<YamlMap>();
    final publisher = steps.singleWhere(
      (step) => step['name'] == 'Publish the stable GitHub release',
    );
    expect(publisher['env']['COMMIT'], r'${{ needs.validate.outputs.commit }}');
    final script = publisher['run'] as String;
    final verification = script.indexOf(
      r'python3 scripts/release_tag.py verify "$TAG" "$COMMIT"',
    );
    expect(verification, greaterThanOrEqualTo(0));
    expect(
      script.indexOf(r'gh release create "$TAG" dist/*'),
      greaterThan(verification),
    );
    expect(script, contains('--verify-tag'));
    expect(script, contains('--prerelease=false --latest'));
    expect(script, isNot(contains('--target')));
  });

  test('only opted-in manual releases require Apple installers to succeed', () {
    final workflow = loadYaml(
      File('.github/workflows/release.yml').readAsStringSync(),
    ) as YamlMap;
    final inputs = workflow['on']['workflow_dispatch']['inputs'];
    final jobs = workflow['jobs'] as YamlMap;
    final publish = jobs['publish'] as YamlMap;
    const requiredJobs = ['validate', 'android', 'windows', 'linux', 'ohos'];
    expect(
      publish['needs'],
      unorderedEquals([...requiredJobs, 'macos', 'ios']),
    );
    final condition = publish['if'] as String;
    expect(condition, contains('!cancelled()'));
    for (final job in requiredJobs) {
      expect(condition, contains("needs.$job.result == 'success'"));
    }
    for (final input in ['build_macos', 'build_ios', 'require_signed_ios']) {
      expect(inputs[input]['type'], 'boolean');
      expect(inputs[input]['default'], isFalse);
    }
    expect(
      jobs['macos']['if'],
      contains(
        "github.event_name == 'workflow_dispatch' && inputs.build_macos",
      ),
    );
    const iosRequested = '(inputs.build_ios || inputs.require_signed_ios)';
    expect(
      jobs['ios']['if'],
      contains("github.event_name == 'workflow_dispatch' && $iosRequested"),
    );
    expect(
      condition,
      contains(
        "needs.macos.result == (inputs.build_macos && 'success' || 'skipped')",
      ),
    );
    expect(
      condition,
      contains("needs.ios.result == ($iosRequested && 'success' || 'skipped')"),
    );
    expect(
      condition,
      contains(
        "!inputs.require_signed_ios || needs.ios.outputs.signed_ipa == 'true'",
      ),
    );
  });

  test('a compile-only iOS release never adds an IPA to the manifest', () {
    final workflow = loadYaml(
      File('.github/workflows/release.yml').readAsStringSync(),
    ) as YamlMap;
    final jobs = workflow['jobs'] as YamlMap;
    final ios = jobs['ios'] as YamlMap;
    final steps = (ios['steps'] as YamlList).cast<YamlMap>();
    final signing = steps.singleWhere((step) => step['id'] == 'signing');
    final sdk = steps.indexWhere(
      (step) => '${step['uses']}'.startsWith('subosito/flutter-action@'),
    );
    expect(steps.indexOf(signing), lessThan(sdk));
    expect(
      signing['run'],
      contains('python3 scripts/build_ios_release.py --signing-mode'),
    );
    expect(
      signing['env']['REQUIRE_SIGNED_IOS'],
      r'${{ inputs.require_signed_ios }}',
    );
    final unsigned = steps.singleWhere(
      (step) =>
          step['run'] == 'python3 scripts/build_ios_release.py --unsigned',
    );
    expect(unsigned['if'], "steps.signing.outputs.mode == 'compile-only'");
    expect(
      unsigned['env'].keys.where((key) => '$key'.startsWith('IOS_')),
      isEmpty,
    );
    final signed = steps.singleWhere(
      (step) => step['run'] == 'python3 scripts/build_ios_release.py',
    );
    final artifact = steps.singleWhere((step) => step['id'] == 'ipa');
    for (final step in [signed, artifact]) {
      expect(step['if'], "steps.signing.outputs.mode == 'signed'");
    }
    expect(artifact['with']['if-no-files-found'], 'error');
    expect(
      ios['outputs']['signed_ipa'],
      r"${{ steps.ipa.outcome == 'success' }}",
    );
    expect(
      jobs['publish']['env']['INCLUDE_IOS'],
      r"${{ needs.ios.outputs.signed_ipa == 'true' }}",
    );
  });

  test('release manifests keep primary assets compatible and add local alternatives', () {
    final workflow = loadYaml(
      File('.github/workflows/release.yml').readAsStringSync(),
    ) as YamlMap;
    final jobs = workflow['jobs'] as YamlMap;
    final steps = (jobs['publish']['steps'] as YamlList).cast<YamlMap>();
    final manifest = steps.singleWhere(
      (step) => step['name'] == 'Create the update manifest and checksums',
    );
    final script = manifest['run'] as String;
    expect(
      RegExp(r'asset android "([^"]+)"').allMatches(script).map((m) => m[1]),
      [
        r'ArcadiaPlus-${TAG}-android-release.apk',
        r'ArcadiaPlus-${TAG}-android-armeabi-v7a-release.apk',
        r'ArcadiaPlus-${TAG}-android-arm64-v8a-release.apk',
      ],
    );
    expect(script, contains('sha256sum --check --strict SHA256SUMS'));
    expect(
      script,
      contains(r'asset ios "ArcadiaPlus-${TAG}-ios-arm64-ad-hoc.ipa" ad-hoc'),
    );
    for (final (primary, alternative) in [
      ('windows-x64-setup.exe', 'windows-x64-portable.zip'),
      ('linux-x64.deb', 'linux-x64.tar.gz'),
      ('macos-universal.dmg', 'macos-universal.pkg'),
    ]) {
      expect(script.indexOf(primary), greaterThanOrEqualTo(0));
      expect(script.indexOf(alternative), greaterThan(script.indexOf(primary)));
    }
    expect(
      manifest['env']['HAP_SIGNING'],
      r'${{ needs.ohos.outputs.hap_signing }}',
    );
    expect(script, contains(r'asset ohos "${hap##*/}" "$HAP_SIGNING"'));
    final windows = (jobs['windows']['steps'] as YamlList).cast<YamlMap>();
    final setup = windows.singleWhere(
      (step) => step['name'] == 'Build the installer',
    );
    expect(setup['run'], contains('CloseApplications=yes'));
    expect(setup['run'], isNot(contains('CheckForMutexes')));
    expect(
      setup['run'],
      contains('Parameters: "--wait-for-previous-instance"'),
    );
    expect(setup['run'], contains('runasoriginaluser shellexec'));
  });

  test('Windows checks unzip in Git Bash before Flutter downloads the SDK', () {
    final workflow = loadYaml(
      File('.github/workflows/release.yml').readAsStringSync(),
    ) as YamlMap;
    final steps = (workflow['jobs']['windows']['steps'] as YamlList)
        .cast<YamlMap>();
    final flutter = steps.indexWhere(
      (step) =>
          (step['uses'] as String?)?.startsWith('subosito/flutter-action@') ??
          false,
    );
    expect(flutter, greaterThan(0));
    final setup = steps
        .take(flutter)
        .singleWhere(
          (step) =>
              (step['run'] as String?)?.contains('choco install unzip') ??
              false,
        );
    expect(setup['shell'], 'bash');
    expect(setup['run'], contains('unzip -v'));
  });

  test(
    'continuous integration covers Flutter, Android, Rust, and HarmonyOS',
    () {
      final source = File('.github/workflows/ci.yml').readAsStringSync();
      final workflow = loadYaml(source) as YamlMap;
      final triggers = workflow['on'] as YamlMap;
      final jobs = workflow['jobs'] as YamlMap;
      final preflight = jobs['validate-release-notes'] as YamlMap;
      final steps = (preflight['steps'] as YamlList).cast<YamlMap>();

      expect(triggers.containsKey('push'), isTrue);
      expect(triggers.containsKey('pull_request'), isTrue);
      expect(triggers.containsKey('workflow_dispatch'), isTrue);
      expect(
        steps.map((step) => step['run']),
        contains('python3 scripts/check_release_notes.py'),
      );
      for (final job in ['flutter', 'ohos']) {
        expect((jobs[job] as YamlMap)['needs'], 'validate-release-notes');
      }
      expect(source, contains('flutter pub get --enforce-lockfile'));
      expect(
        source,
        contains('dart format --output=none --set-exit-if-changed'),
      );
      expect(source, contains('flutter analyze'));
      expect(source, contains('flutter test'));
      expect(source, contains('scripts/verify_android_apks.py'));
      expect(source, contains('./gradlew :app:lintRelease'));
      expect(source, isNot(contains('run: ./gradlew lintRelease')));
      expect(source, contains('cargo fmt --all -- --check'));
      expect(source, contains('--all-targets --all-features --locked'));
      expect(source, contains('-D warnings'));
      expect(source, contains('name: HarmonyOS release HAP (unsigned)'));
      expect(source, contains('uses: ./.github/actions/setup-ohos'));
      expect(source, contains('uses: ./.github/actions/checkout-flutter-ohos'));
      expect(source, contains('flutter build hap --release --no-codesign'));
      expect(source, contains('python3 ohos/scripts/build_rust_ohos.py'));
    },
  );

  test(
    'Linux jobs provision native asset dependencies before using Flutter',
    () {
      const setup = './.github/actions/setup-linux-flutter';
      final action = File('${setup.substring(2)}/action.yml')
          .readAsStringSync();
      for (final dependency in [
        'pkg-config',
        'libgtk-3-dev',
        'libx11-dev',
        'libxi-dev',
      ]) {
        expect(action, contains(dependency));
      }
      expect(
        action,
        contains('pkg-config --print-errors --cflags --libs gtk+-3.0 x11 xi'),
      );

      for (final (file, job, command) in [
        ('.github/workflows/ci.yml', 'flutter', 'flutter test'),
        ('.github/workflows/release.yml', 'quality', 'flutter test'),
        (
          '.github/workflows/release.yml',
          'linux',
          'flutter build linux --release --no-pub',
        ),
      ]) {
        final workflow = loadYaml(File(file).readAsStringSync()) as YamlMap;
        final jobs = workflow['jobs'] as YamlMap;
        final definition = jobs[job] as YamlMap;
        final steps = (definition['steps'] as YamlList).cast<YamlMap>();
        final setupIndex = steps.indexWhere((step) => step['uses'] == setup);
        final commandIndex = steps.indexWhere(
          (step) =>
              (step['run'] as String?)?.split('\n').contains(command) ?? false,
        );
        expect(setupIndex, greaterThanOrEqualTo(0), reason: '$file / $job');
        expect(commandIndex, greaterThan(setupIndex), reason: '$file / $job');
        if (job == 'linux') {
          final assetsIndex = steps.indexWhere(
            (step) => step['run'] == 'python3 scripts/check_profile_assets.py build/linux/x64/release/bundle',
          );
          expect(assetsIndex, greaterThan(commandIndex));
          expect(
            (steps[setupIndex]['with'] as YamlMap)['desktop-build'],
            'true',
          );
        }
        if (job == 'flutter') {
          final ndkIndex = steps.indexWhere(
            (step) => step['uses'] == './.github/actions/setup-android-ndk',
          );
          expect(ndkIndex, greaterThan(commandIndex));
        }
      }
    },
  );

  test('Android CI and release cache Gradle and retry transient downloads', () {
    const gradleSetup = './.github/actions/setup-android-gradle';
    for (final (file, job) in [
      ('.github/workflows/ci.yml', 'flutter'),
      ('.github/workflows/release.yml', 'android'),
    ]) {
      final workflow = loadYaml(File(file).readAsStringSync()) as YamlMap;
      final definition = (workflow['jobs'] as YamlMap)[job] as YamlMap;
      final steps = (definition['steps'] as YamlList).cast<YamlMap>();
      final setupIndex = steps.indexWhere(
        (step) => step['uses'] == gradleSetup,
      );
      expect(setupIndex, greaterThanOrEqualTo(0), reason: file);
      final commands = [for (final step in steps) step['run'] as String? ?? ''];
      final build = commands.singleWhere(
        (run) => run.contains('flutter build apk'),
      );
      expect(commands.indexOf(build), greaterThan(setupIndex), reason: file);
      expect(build, contains('for mode in debug release; do'));
      expect(
        build,
        contains(
          r'retry_gradle_network.py flutter build apk "--$mode" --no-pub',
        ),
      );
      expect(
        build,
        contains(
          '--split-per-abi --target-platform android-arm,android-arm64,android-x64',
        ),
      );
      final verify = commands.singleWhere(
        (run) => run.contains('scripts/verify_android_apks.py'),
      );
      expect(commands.indexOf(verify), greaterThan(commands.indexOf(build)));
      expect(verify, contains(r'--llvm-nm "$ANDROID_NDK_NM"'), reason: file);
      expect(verify, isNot(contains('--mode')), reason: file);
      expect(verify.contains(r'--stage-tag "$TAG"'), job == 'android');
      expect(
        commands.singleWhere((run) => run.contains(':app:testDebugUnitTest')),
        contains('retry_gradle_network.py ./gradlew :app:testDebugUnitTest'),
      );
      expect(
        commands.singleWhere((run) => run.contains(':app:lintRelease')),
        contains('retry_gradle_network.py ./gradlew :app:lintRelease'),
      );
    }
  });

  test('the OHOS toolchain archive is cached once, keyed by its digest', () {
    final setup = File('.github/actions/setup-ohos/action.yml')
        .readAsStringSync();
    final ci = File('.github/workflows/ci.yml').readAsStringSync();
    final release = File('.github/workflows/release.yml').readAsStringSync();

    final steps =
        (((loadYaml(setup) as YamlMap)['runs'] as YamlMap)['steps'] as YamlList)
            .cast<YamlMap>();
    final uses = steps.map((step) => step['uses']).whereType<String>();
    expect(uses, contains('actions/cache/restore@v4'));
    expect(uses, contains('actions/cache/save@v4'));
    expect(setup, contains('expected-clt-sha'));
    expect(setup, contains(r'ohos-clt-${{ runner.os }}'));
    expect(setup, contains(r'ohos-toolchain-archives-${{ runner.os }}'));

    expect(setup, contains('steps.download.outputs.verified'));
    expect(setup, contains(r'rm -f "$CLT_ARCHIVE"'));

    expect(setup, isNot(contains('openharmony-sdk')));
    expect(setup, isNot(contains('SDK_ARCHIVE')));
    expect(setup, isNot(contains('SDK_URL')));
    expect(setup, contains('sdk/default/openharmony/toolchains/restool'));
    expect(
      setup,
      contains('sdk/default/hms/toolchains/lib/libimage_transcoder_shared.so'),
    );

    expect(ci, isNot(contains('ohos-downloads-v1')));
    expect(release, isNot(contains('ohos-downloads-v1')));
  });

  test(
    'the OHOS product keeps the fork-template SDK versions, never rewritten',
    () {
      final profile = File('ohos/build-profile.json5').readAsStringSync();
      final prepare = File('.github/actions/prepare-ohos-build/action.yml')
          .readAsStringSync();
      final setup = File('.github/actions/setup-ohos/action.yml')
          .readAsStringSync();
      expect(profile, contains('"compatibleSdkVersion": "5.1.0(18)"'));
      expect(profile, isNot(contains('"targetSdkVersion"')));
      expect(prepare, contains('OHOS compatibleSdkVersion drifted'));
      expect(prepare, contains('OHOS targetSdkVersion reappeared'));
      expect(prepare, isNot(contains('OHOS_SDK_COMPATIBLE_VERSION')));
      expect(setup, isNot(contains('OHOS_SDK_COMPATIBLE_VERSION')));
      expect(prepare, contains('scripts/prepare_ohos_pubspec.py'));
      expect(prepare, contains('analyze --no-pub lib test'));
      expect(prepare, contains('test --no-pub'));
    },
  );

  test(
    'the OHOS hvigorfile keeps the layout the Flutter toolchain detects',
    () {
      final source = File('ohos/hvigorfile.ts').readAsStringSync();
      expect(source, contains('flutter-hvigor-plugin'));
      expect(source, contains('flutterHvigorPlugin'));
    },
  );

  test('the OHOS bridge compiles its native entry points', () {
    final lib = File('rust/src/lib.rs').readAsStringSync();
    final ffi = File('rust/src/ohos_ffi.rs').readAsStringSync();
    final build = File('ohos/scripts/build_rust_ohos.py').readAsStringSync();

    expect(lib, contains('mod ohos_ffi'));
    expect(lib, contains('target_env = "ohos"'));
    for (final symbol in [
      'arcadia_ohos_start',
      'arcadia_ohos_stop',
      'arcadia_ohos_running',
      'arcadia_ohos_selector',
      'arcadia_ohos_query',
      'arcadia_ohos_set_proxy_mode',
      'arcadia_ohos_set_protect_callback',
    ]) {
      expect(ffi, contains('fn $symbol('));
      expect(build, contains(symbol));
    }
  });

  test('the OHOS ArkTS surface keeps the toolchain contracts', () {
    final entryPkg = File('ohos/entry/oh-package.json5').readAsStringSync();
    final vpn = File(
      'ohos/entry/src/main/ets/vpnextension/ArcadiaPlusVpnAbility.ets',
    ).readAsStringSync();
    final plugin = File('ohos/entry/src/main/ets/plugins/ArcadiaPlusPlugin.ets')
        .readAsStringSync();

    expect(entryPkg, contains('libarcadia_core.so'));
    expect(entryPkg, contains('src/main/cpp/types/libarcadia_core'));

    // `CommonEventSubscriber` has no `on` member; subscribers are wired
    // through `commonEventManager.subscribe`.
    expect(vpn, contains('commonEventManager.subscribe('));
    expect(plugin, contains('commonEventManager.subscribe('));
    expect(vpn, isNot(contains('subscriber.on(')));
    expect(plugin, isNot(contains('subscriber.on(')));

    // `RouteInfo.gateway` is a `NetAddress` (`address` is the string),
    // not a `LinkAddress`, and `ESObject` trips `arkts-no-any-unknown`.
    expect(vpn, contains('gateway: { address: TUN_ADDRESS, family: 1 }'));
    expect(vpn, contains('gateway: { address: TUN_V6_ADDRESS, family: 2 }'));
    expect(vpn, isNot(contains('as ESObject')));

    // The plugin follows the fork's own plugin template, and no result
    // object is a `Record`-cast literal.
    expect(plugin, contains('FlutterPluginBinding'));
    expect(plugin, contains('MethodCallHandler'));
    expect(plugin, contains('getUniqueClassName'));
    expect(plugin, isNot(contains('result.success({')));
  });

  test('the HAP jobs bring the hvigor log forward when the build fails', () {
    for (final path in [
      '.github/workflows/ci.yml',
      '.github/workflows/release.yml',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, contains('Report why the HAP build failed'));
      expect(source, contains('if: failure()'));
      expect(source, contains('.hvigor/outputs/build-logs'));
      expect(source, contains('hap-build.log'));
      expect(source, contains('::error title='));
    }
  });

  test('the OHOS build warms and patches the embedding har', () {
    final prepare = File('.github/actions/prepare-ohos-build/action.yml')
        .readAsStringSync();
    final script = File('ohos/scripts/patch-flutter-ohos-har.py')
        .readAsStringSync();
    expect(prepare, contains('precache --ohos --ohos_internal_build'));
    expect(prepare, contains('patch-flutter-ohos-har.py'));
    expect(script, contains('isCapsLockOn'));
    expect(script, contains('isNumLockOn'));
    expect(script, contains('getGlobalWindowMode'));
  });
}
