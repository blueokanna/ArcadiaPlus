import 'dart:io';

import 'package:arcadiaplus/src/utils/applied_configuration.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'large configurations retain identity without retaining their source',
    () {
      final source =
          '{"rules":[${List.filled(10000, '"域名.example"').join(',')}]}';
      final applied = AppliedConfiguration(source);
      expect(applied.rollbackSource, isNull);
      expect(applied.matches(source), isTrue);
      expect(applied.matches(source.replaceFirst('域名', '域明')), isFalse);
      expect(applied.matches('$source '), isFalse);
    },
  );

  test('extension staging restores UTF-8 and preserves the previous file on failure', () async {
    final dir = await Directory.systemTemp.createTemp('arcadia-stage-');
    addTearDown(() => dir.delete(recursive: true));
    final target = File('${dir.path}${Platform.pathSeparator}config.json');
    await target.writeAsString('{"profile":"旧文档"}');
    const source = '{"profile":"备份"}\n';
    await AppliedConfiguration(
      source,
      keepRollback: true,
    ).writeRollback(target);
    await expectLater(
      AppliedConfiguration('{}').writeRollback(target),
      throwsStateError,
    );
    expect(await target.readAsString(), source);
    expect(await dir.list().length, 1);
  });

  test(
    'extension rollback keeps the exact previous document when requested',
    () {
      const previous = '{"profile":"旧配置"}';
      final saved = AppliedConfiguration(previous, keepRollback: true);
      final replacement = AppliedConfiguration(
        '{"profile":"新配置"}',
        keepRollback: true,
      );
      expect(saved.rollbackSource, previous);
      expect(saved.matches(previous), isTrue);
      expect(replacement.matches(previous), isFalse);
    },
  );
}
