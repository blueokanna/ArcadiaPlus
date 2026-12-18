import 'dart:io';

import 'package:arcadiaplus/src/services/ohos_preferences.dart';
import 'package:arcadiaplus/src/services/profile_selections.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory directory;
  OhosPreferences open() => OhosPreferences(directory: () async => directory);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('arcadia-preferences-');
    addTearDown(() => directory.delete(recursive: true));
  });

  test(
    'concurrent updates survive reopening and preserve numeric types',
    () async {
      final store = open();
      await Future.wait([
        store.setValue('Double', 'flutter.scale', 2.0),
        store.setValue('StringList', 'flutter.groups', ['香港', '東京']),
        store.setValue('Bool', 'flutter.enabled', true),
        store.remove('flutter.enabled'),
      ]);
      final saved = await open().getAll();
      expect(saved['flutter.scale'], isA<double>());
      expect(saved['flutter.groups'], ['香港', '東京']);
      expect(saved.containsKey('flutter.enabled'), isFalse);
      await store.clear();
      expect(await open().getAll(), isEmpty);
    },
  );

  test('failed writes leave the last good preferences intact', () async {
    final store = open();
    await store.setValue('Int', 'flutter.port', 8888);
    await Directory('${directory.path}/preferences.bin.tmp').create();
    await expectLater(
      store.setValue('Int', 'flutter.port', 9999),
      throwsA(isA<FileSystemException>()),
    );
    expect((await store.getAll())['flutter.port'], 8888);
  });

  test('only scoped selections reach the VPN extension', () async {
    SharedPreferences.setMockInitialValues({
      'profile.a%2Fb.selection.%GG': 'bad escape',
      'profile.a%2Fb.selection.%FF': 'bad UTF-8',
      ProfileSelections.key('a/b', '日本 / 1'): '東京',
      ProfileSelections.key('a', '日本 / 1'): '大阪',
      ProfileSelections.key(null, 'GLOBAL'): '香港',
      ProfileSelections.groupKey('a/b'): '日本 / 1',
    });
    expect(await ProfileSelections.saved('a/b'), {'日本 / 1': '東京'});
    expect(await ProfileSelections.saved(null), isEmpty);
  });
}
