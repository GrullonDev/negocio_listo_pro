import 'dart:io';

import 'package:test/test.dart';

/// `tool/database_volume.dart` con un motor simulado.
void main() {
  test('si falla la creación avisa de que el volumen puede existir', () async {
    final bin = Directory.systemTemp.createTempSync('nlp_engine_');
    addTearDown(() => bin.deleteSync(recursive: true));
    final engine = File('${bin.path}/podman')
      ..writeAsStringSync('#!/bin/sh\n[ "\$2" = create ] && exit 1\nexit 0\n');
    await Process.run('chmod', ['+x', engine.path]);

    final result = await Process.run(
      Platform.resolvedExecutable,
      ['tool/database_volume.dart', '--create', '--engine', 'podman'],
      environment: {'PATH': '${bin.path}:${Platform.environment['PATH']}'},
    );

    expect(result.exitCode, 1);
    expect(result.stderr, contains('puede haberse creado'));
    expect(result.stderr, isNot(contains('no se cambió nada')));
  }, skip: Platform.isWindows ? 'El motor simulado es un script sh.' : null);
}
