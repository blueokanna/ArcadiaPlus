import 'dart:convert';
import 'dart:io';

import 'package:arcadiaplus/src/services/profile_metadata_migration.dart';
import 'package:arcadiaplus/src/services/storage_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a damaged profile catalog cannot leak or be overwritten by import',
    () async {
      final dir = await Directory.systemTemp.createTemp('arcadia-catalog-');
      addTearDown(() => dir.delete(recursive: true));
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final output = <String?>[];
      final original = debugPrint;
      debugPrint = (message, {wrapWidth}) => output.add(message);
      addTearDown(() => debugPrint = original);

      final storage = StorageService.instance;
      final profile = ProfileConfig(
        id: 'new',
        name: 'New',
        type: 'file',
        source: 'manual',
      );
      for (final damaged in [
        '[{"id":"old","source":"https://example.org/private-marker',
        '[{"id":"old","configContent":"private-marker',
        jsonEncode([profile.toJson(), profile.toJson()]),
        jsonEncode([profile.copyWith(id: '../outside').toJson()]),
        jsonEncode([profile.copyWith(id: 'nested\\file').toJson()]),
      ]) {
        SharedPreferences.setMockInitialValues({
          'profiles': damaged,
          'activeProfileId': 'old',
        });
        await storage.init();
        expect(await storage.getProfiles(), isEmpty);
        final rejected = throwsA(
          isA<FormatException>()
              .having((e) => e.source, 'source', isNull)
              .having(
                (e) => e.toString(),
                'error',
                isNot(contains('private-marker')),
              ),
        );
        await expectLater(
          storage.addProfile(profile, content: 'rules: [MATCH]'),
          rejected,
        );
        await expectLater(storage.deleteProfile('old'), rejected);
        await expectLater(storage.saveProfiles([profile]), rejected);
        await expectLater(storage.reorderProfiles(['old']), rejected);
        await expectLater(storage.activateProfile('new'), rejected);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getString('profiles'), damaged);
        expect(await storage.getActiveProfileId(), 'old');
        expect(await storage.getProfileConfig('new'), isNull);
      }
      expect(output.join(), isNot(contains('private-marker')));
      SharedPreferences.setMockInitialValues({});
      await storage.init();
      await storage.addProfile(profile);
      await expectLater(
        storage.saveProfiles([profile, profile]),
        throwsFormatException,
      );
      expect((await storage.getProfiles()).single.id, profile.id);
      final outside = File('${dir.path}/outside.yaml');
      await outside.writeAsString('unchanged');
      await expectLater(
        storage.saveProfileConfig('../outside', 'oops'),
        throwsFormatException,
      );
      await expectLater(
        storage.deleteProfile('../outside'),
        throwsFormatException,
      );
      await expectLater(
        storage.getProfileConfig('../outside'),
        throwsFormatException,
      );
      await expectLater(
        storage.setActiveProfileId('../outside'),
        throwsFormatException,
      );
      expect(await outside.readAsString(), 'unchanged');
    },
  );
  test(
    'source and versioned snapshots preserve UTF-8 across write boundaries',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'arcadia-profile-chunks-',
      );
      addTearDown(() => dir.delete(recursive: true));
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({});
      final storage = StorageService.instance;
      await storage.init();
      final source = '${'a' * 16383}🌐\r\n${'配置' * 75000}';
      final snapshot = '${'条' * 16383}🛰️\n$source';
      final profile = ProfileConfig(
        id: 'chunks',
        name: 'chunks',
        type: 'file',
        source: 'local',
        providerRevision: 1,
      );
      await storage.addProfile(profile, content: source, snapshot: snapshot);
      expect(await storage.getProfileConfig(profile.id), source);
      expect(await storage.getResolvedProfileConfig(profile.id), snapshot);
      await storage.updateProfile(
        profile.copyWith(providerRevision: 2),
        content: snapshot,
        snapshot: source,
      );
      expect(await storage.getProfileConfig(profile.id), snapshot);
      expect(await storage.getResolvedProfileConfig(profile.id), source);
      final names = await Directory('${dir.path}/profiles')
          .list()
          .map((e) => e.uri.pathSegments.last)
          .toList();
      expect(names, unorderedEquals(['chunks.yaml', 'chunks.2.nodes']));
    },
  );
  test('duplicate legacy IDs cannot publish files before validation', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-legacy-');
    addTearDown(() => dir.delete(recursive: true));
    final source = jsonEncode([
      {'id': 'dup', 'configContent': 'a'},
      {'id': 'dup', 'configContent': 'b'},
    ]);
    SharedPreferences.setMockInitialValues({'profiles': source});
    final prefs = await SharedPreferences.getInstance();
    await expectLater(
      migrateProfileMetadata(prefs, dir),
      throwsFormatException,
    );
    expect(await dir.list().toList(), isEmpty);
    expect(prefs.getString('profiles'), source);
  });
  test(
    'legacy YAML is recovered before duplicate preferences are removed',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'arcadia-metadata-',
      );
      addTearDown(() => directory.delete(recursive: true));
      await File('${directory.path}/existing.yaml').writeAsString('newer file');
      SharedPreferences.setMockInitialValues({
        'profiles': jsonEncode([
          {
            'id': 'existing',
            'name': 'Existing',
            'configContent': 'older backup',
          },
          {
            'id': 'missing',
            'name': 'Recovered',
            'configContent': 'recovered YAML',
          },
        ]),
      });
      final prefs = await SharedPreferences.getInstance();
      await migrateProfileMetadata(prefs, directory);
      expect(
        await File('${directory.path}/existing.yaml').readAsString(),
        'newer file',
      );
      expect(
        await File('${directory.path}/existing.legacy.yaml').readAsString(),
        'older backup',
      );
      expect(
        await File('${directory.path}/missing.yaml').readAsString(),
        'recovered YAML',
      );
      final metadata = prefs.getString('profiles')!;
      expect(metadata, isNot(contains('configContent')));
      expect(metadata, contains('Recovered'));
      await migrateProfileMetadata(prefs, directory);
      expect(prefs.getString('profiles'), metadata);
    },
  );
  test(
    'invalid IDs preserve the backup and cannot escape the profile directory',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'arcadia-metadata-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = jsonEncode([
        {'id': '../escape', 'configContent': 'private'},
      ]);
      SharedPreferences.setMockInitialValues({'profiles': source});
      final prefs = await SharedPreferences.getInstance();
      await expectLater(
        migrateProfileMetadata(prefs, directory),
        throwsFormatException,
      );
      expect(prefs.getString('profiles'), source);
      expect(await directory.list().toList(), isEmpty);
    },
  );
}
