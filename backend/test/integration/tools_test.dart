import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:backend/src/database/database_check.dart';
import 'package:backend/src/database/migrator.dart';

import 'support/test_database.dart';

/// `tool/check_database.dart` y el destino explícito de las herramientas.
void main() {
  late TestDatabase database;
  late Connection db;
  late Directory workingDirectory;
  final migrations = Directory('migrations');

  setUpAll(() async {
    database = TestDatabase.reserve();
    await database.create();
    db = await database.connect();
    // Sin `.env`: solo cuentan las variables que se pasan.
    workingDirectory = Directory.systemTemp.createTempSync('nlp_tools_');
    Directory('${workingDirectory.path}/migrations').createSync();
    for (final file in migrations.listSync().whereType<File>()) {
      file.copySync(
        '${workingDirectory.path}/migrations/${file.uri.pathSegments.last}',
      );
    }
  });

  tearDownAll(() async {
    await db.close();
    await database.drop();
    workingDirectory.deleteSync(recursive: true);
  });

  Future<({int code, String output})> tool(
    String name,
    Map<String, String> environment, [
    List<String> args = const [],
  ]) async {
    final process = await Process.start(
      Platform.resolvedExecutable,
      [File('tool/$name').absolute.path, ...args],
      workingDirectory: workingDirectory.path,
      includeParentEnvironment: false,
      environment: {
        ...Map.of(Platform.environment)
          ..removeWhere((key, _) => key.startsWith('DATABASE_')),
        ...environment,
      },
    );
    final stdoutText = process.stdout.transform(utf8.decoder).join();
    final stderrText = process.stderr.transform(utf8.decoder).join();
    await process.stdin.close();
    return (
      code: await process.exitCode,
      output: '${await stdoutText}${await stderrText}',
    );
  }

  Future<List<Object?>> snapshot() async => [
    for (final row in await db.execute('''
          SELECT n.nspname || '.' || c.relname FROM pg_class c
          JOIN pg_namespace n ON n.oid = c.relnamespace
          WHERE n.nspname NOT IN ('pg_catalog', 'information_schema', 'pg_toast')
          UNION ALL SELECT nspname FROM pg_namespace
          ORDER BY 1
        '''))
      row[0],
  ];

  group('comprobación de solo lectura', () {
    test('en una base vacía no crea nada', () async {
      final before = await snapshot();

      final result = await tool('check_database.dart', database.environment);

      expect(result.code, 0, reason: result.output);
      expect(result.output, contains(database.name));
      expect(result.output, contains('No existe schema_migrations'));
      expect(result.output, contains('pendiente   001_initial_schema.sql'));
      expect(result.output.contains(database.password), isFalse);
      expect(await snapshot(), before);
    });

    test('distingue registradas, pendientes y modificadas', () async {
      await Migrator(directory: migrations).run(db);
      await db.execute(
        "UPDATE schema_migrations SET checksum = 'otro' "
        "WHERE version = '003_sync_indexes.sql'",
      );
      final before = await snapshot();
      Future<List<Object?>> registry() async => (await db.execute(
        'SELECT s::text FROM schema_migrations s ORDER BY 1',
      )).map((row) => row[0]).toList();
      final registered = await registry();

      final result = await tool('check_database.dart', database.environment);

      expect(result.code, 0, reason: result.output);
      expect(result.output, contains('registrada  001_initial_schema.sql'));
      expect(result.output, contains('pendiente   002_seed_demo.sql'));
      expect(result.output, contains('modificada  003_sync_indexes.sql'));
      expect(await snapshot(), before);
      expect(await registry(), registered);
    });

    test('PostgreSQL rechaza escribir en su sesión', () async {
      final session = await database.connect();
      addTearDown(session.close);
      await checkDatabase(session, migrations);
      final readOnly = throwsA(
        isA<ServerException>().having((e) => e.code, 'code', '25006'),
      );

      await expectLater(session.execute('CREATE TABLE x (id INT)'), readOnly);
      await expectLater(
        session.runTx((tx) => tx.execute('DELETE FROM schema_migrations')),
        readOnly,
      );
    });

    test('sin conexión termina con 1 sin mostrar la contraseña', () async {
      final result = await tool('check_database.dart', {
        ...database.environment,
        'DATABASE_NAME': 'base_que_no_existe',
      });

      expect(result.code, 1);
      expect(result.output.contains(database.password), isFalse);
    });
  });

  group('destino explícito', () {
    const commands = {
      'migrate.dart': <String>[],
      'check_database.dart': <String>[],
      'platform_admin.dart': ['reset-password', '--email', 'ops@example.test'],
    };

    for (final MapEntry(key: name, value: args) in commands.entries) {
      for (final missing in ['DATABASE_HOST', 'DATABASE_NAME']) {
        test('$name se detiene sin $missing', () async {
          final environment = database.environment..remove(missing);
          final before = await snapshot();

          final result = await tool(name, environment, args);

          expect(result.code, 78, reason: result.output);
          expect(result.output, contains('Falta $missing'));
          expect(result.output, isNot(contains('Contraseña')));
          expect(result.output.contains(database.password), isFalse);
          expect(await snapshot(), before);
        });
      }
    }

    test('migrate muestra el destino sin usuario ni contraseña', () async {
      final result = await tool('migrate.dart', database.environment);

      final host = database.environment['DATABASE_HOST'];
      expect(result.output, startsWith('Base: ${database.name} en $host'));
      expect(result.output.contains(database.password), isFalse);
    });
  });
}
