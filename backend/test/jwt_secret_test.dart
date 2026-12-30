import 'dart:io';

import 'package:backend/src/config/env.dart';
import 'package:test/test.dart';

import 'integration/support/test_server.dart';

void main() {
  test('rechaza configuraciones ausentes, cortas o triviales', () {
    for (final value in [null, '', 'dev-secret-change-me', 'a' * 64]) {
      expect(() => Env.validateJwtSecret(value), throwsStateError);
    }
  });

  test('conserva la clave configurada', () {
    final key = randomSecret(length: 64);
    expect(Env.validateJwtSecret(key), key);
  });

  test('el servidor valida el secreto antes de escuchar', () async {
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    final probe = File('${dir.path}/startup.dart');
    final entry = File('main.dart').absolute.uri;
    await probe.writeAsString('''
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '$entry' as backend;

Future<void> main() async {
  final server = await backend.run((_) => Response(), InternetAddress.loopbackIPv4, 0);
  stdout.writeln('bound');
  await server.close(force: true);
}
''');
    Future<ProcessResult> start(String key) => Process.run(
      Platform.resolvedExecutable,
      [
        '--packages=${File('.dart_tool/package_config.json').absolute.path}',
        probe.path,
      ],
      workingDirectory: dir.path,
      environment: {'JWT_SECRET': key, 'BACKEND_HOST': '127.0.0.1'},
    );
    final invalid = await start('');
    expect(invalid.exitCode, isNot(0));
    expect(invalid.stderr, contains('JWT_SECRET'));
    expect(invalid.stdout, isNot(contains('bound')));
    final valid = await start(randomSecret(length: 64));
    expect(valid.exitCode, 0, reason: valid.stderr.toString());
    expect(valid.stdout, contains('bound'));
  });
}
