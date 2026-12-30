import 'dart:io';

import 'package:test/test.dart';

import '../integration/support/test_server.dart';

/// Validación del secreto al arrancar, sin PostgreSQL: ejecuta el `run()` de
/// `main.dart` en un proceso aparte con una base de datos inalcanzable.
void main() {
  late Directory directory;
  late File program;

  setUpAll(() {
    directory = Directory.systemTemp.createTempSync('nlp015_');
    // Una ruta con `'` o `$` rompería el literal del import generado.
    final entrypoint = File('main.dart').absolute.uri
        .toString()
        .replaceAll("'", '%27')
        .replaceAll(r'$', '%24');
    // Arranca dos veces, como hace la recarga en caliente de `dart_frog dev`.
    program = File('${directory.path}/startup.dart')
      ..writeAsStringSync('''
import 'dart:io';
import 'package:dart_frog/dart_frog.dart';
import '$entrypoint' as backend;

Future<void> main() async {
  for (var i = 1; i <= 2; i++) {
    final server = await backend.run(
      (_) => Response(),
      InternetAddress.loopbackIPv4,
      0,
    );
    stdout.writeln('listening \$i');
    await server.close(force: true);
  }
}
''');
  });

  tearDownAll(() => directory.deleteSync(recursive: true));

  Future<ProcessResult> start(String? secret) => Process.run(
    Platform.resolvedExecutable,
    [
      '--packages=${File('.dart_tool/package_config.json').absolute.path}',
      program.path,
    ],
    workingDirectory: directory.path,
    includeParentEnvironment: false,
    environment: {
      ...Map.of(Platform.environment)..remove('JWT_SECRET'),
      'BACKEND_HOST': '127.0.0.1',
      'DATABASE_HOST': '127.0.0.1',
      'DATABASE_PORT': '1',
      'JWT_SECRET': ?secret,
    },
  );

  final rejected = <String, String?>{
    'ausente': null,
    'vacío': '',
    'corto': randomSecret().substring(0, 20),
    'repetitivo': 'ab' * 32,
  };
  for (final MapEntry(key: name, value: secret) in rejected.entries) {
    test('sin base de datos, un secreto $name impide escuchar', () async {
      final result = await start(secret);
      // Sin volcar la salida: si algo falla, podría contener el secreto.
      final output = '${result.stdout}${result.stderr}';
      expect(result.exitCode, 78);
      expect(output.contains('listening'), isFalse);
      expect(output.contains('JWT_SECRET'), isTrue);
      if (secret != null && secret.isNotEmpty) {
        expect(output.contains(secret), isFalse);
      }
    });
  }

  test('sin base de datos, un secreto válido permite escuchar', () async {
    final secret = randomSecret();
    final result = await start(secret);
    final output = '${result.stdout}${result.stderr}';
    expect(result.exitCode, 0);
    expect(output.contains('listening 1'), isTrue);
    expect(output.contains('listening 2'), isTrue);
    expect(output.contains(secret), isFalse);
  });
}
