import 'dart:io';

import 'package:arcadiaplus/src/providers/app_state_provider.dart';
import 'package:arcadiaplus/src/services/log_source.dart';
import 'package:arcadiaplus/src/services/service_diagnostics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ServiceDiagnostics.clear();
  });

  test(
    'failure before native initialization is visible in state and logs',
    () async {
      if (Platform.isWindows) {
        final directory = await Directory.systemTemp.createTemp(
          'arcadia-diagnostics-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        const windowsProxy = MethodChannel('com.arcadiaplus/windows_proxy');
        messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
        messenger.setMockMethodCallHandler(windowsProxy, (call) async {
          expect(call.method, 'read');
          return {'flags': 1, 'server': '', 'bypass': '', 'autoConfigUrl': ''};
        });
        addTearDown(() {
          messenger.setMockMethodCallHandler(paths, null);
          messenger.setMockMethodCallHandler(windowsProxy, null);
        });
      }
      final state = AppStateProvider();
      addTearDown(state.dispose);
      expect(await state.startService(), isFalse);
      expect(state.isServiceRunning, isFalse);
      expect(state.serviceError, contains('Native core'));
      const logs = NativeLogSource();
      expect((await logs.read()).single, contains(state.serviceError!));
      await logs.clear();
      expect(ServiceDiagnostics.entries, isEmpty);
    },
  );

  test('startup diagnostics are bounded and single-line', () {
    for (var i = 0; i < 50; i++) {
      ServiceDiagnostics.failure('failure $i\nrollback');
    }
    expect(ServiceDiagnostics.entries, hasLength(32));
    expect(ServiceDiagnostics.entries.last, contains('failure 49 rollback'));
  });
}
