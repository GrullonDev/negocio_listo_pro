import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:backend/src/database/database_check.dart';
import 'package:backend/src/database/migrator.dart';

import 'support/test_database.dart';
import 'support/test_server.dart';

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

    /// Base nueva y conexión con su `search_path` fijado para la herramienta.
    Future<(TestDatabase, Connection)> otherSchemaDatabase(String setup) async {
      final other = TestDatabase.reserve();
      await other.create();
      addTearDown(other.drop);
      final connection = await other.connect();
      addTearDown(connection.close);
      await connection.execute(
        setup,
        queryMode: QueryMode.simple,
        ignoreRows: true,
      );
      return (other, connection);
    }

    const path = 'ALTER ROLE CURRENT_USER IN DATABASE';
    final sql001 = File('migrations/001_initial_schema.sql')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');

    final foreign = <String, String>{
      'sin checksum':
          'CREATE TABLE public.schema_migrations (version TEXT); '
          "INSERT INTO public.schema_migrations VALUES ('x')",
      'con las mismas filas':
          'CREATE TABLE public.schema_migrations '
          '(version TEXT, checksum TEXT); '
          'INSERT INTO public.schema_migrations VALUES '
          "('001_initial_schema.sql', md5(\$m\$$sql001\$m\$))",
    };
    for (final MapEntry(key: name, value: registry) in foreign.entries) {
      test('no lee un registro de otro esquema ($name)', () async {
        final (other, connection) = await otherSchemaDatabase(
          'CREATE SCHEMA app; $registry',
        );
        await connection.execute(
          '$path "${other.name}" SET search_path TO app, public',
        );

        final result = await tool('check_database.dart', other.environment);

        expect(result.code, 0, reason: result.output);
        expect(result.output, contains('Esquema: app'));
        expect(result.output, contains('pendiente   001_initial_schema.sql'));
        expect(result.output, isNot(contains('Aviso')));
      });
    }

    test('avisa sin escribir si los datos están en otro esquema', () async {
      final (other, connection) = await otherSchemaDatabase(
        'CREATE SCHEMA app',
      );
      await Migrator(directory: migrations).run(connection);
      await connection.execute(
        '$path "${other.name}" SET search_path TO app, public',
      );

      final result = await tool('check_database.dart', other.environment);

      expect(result.code, 0, reason: result.output);
      expect(result.output, contains('Aviso'));
      expect(result.output, contains('esquema "public"'));
      final created = await connection.execute(
        "SELECT count(*) FROM pg_tables WHERE schemaname = 'app'",
      );
      expect(created.first[0], 0);
    });

    test('sin ningún esquema en search_path lo dice', () async {
      final (other, connection) = await otherSchemaDatabase('SELECT 1');
      await connection.execute(
        '$path "${other.name}" SET search_path TO no_existe',
      );

      for (final name in ['check_database.dart', 'migrate.dart']) {
        final result = await tool(name, other.environment);
        expect(result.code, 1, reason: result.output);
        expect(result.output, contains('search_path no apunta a ningún'));
        expect(result.output, isNot(contains('Unhandled')));
      }
    });

    test('una tabla temporal no suplanta al registro', () async {
      final (_, connection) = await otherSchemaDatabase('SELECT 1');
      await Migrator(directory: migrations).run(connection);
      await connection.execute(
        'CREATE TEMP TABLE schema_migrations (version TEXT, checksum TEXT)',
      );

      // El migrador y la comprobación siguen usando el del esquema.
      final report = await Migrator(directory: migrations).run(connection);
      expect(report.applied, isEmpty);
      final status = await checkDatabase(connection, migrations);
      expect(
        status.migrations['001_initial_schema.sql'],
        MigrationState.recorded,
      );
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
      for (final missing in [
        'DATABASE_HOST',
        'DATABASE_PORT',
        'DATABASE_NAME',
      ]) {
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

    for (final MapEntry(key: name, value: args) in commands.entries) {
      test('$name rechaza un puerto que no es un número', () async {
        final result = await tool(name, {
          ...database.environment,
          'DATABASE_PORT': 'cinco',
        }, args);

        expect(result.code, 78, reason: result.output);
        expect(result.output, contains('DATABASE_PORT'));
        expect(result.output, isNot(contains('cinco')));
      });
    }

    test('migrate muestra el destino sin usuario ni contraseña', () async {
      final result = await tool('migrate.dart', database.environment);

      final host = database.environment['DATABASE_HOST'];
      final port = database.environment['DATABASE_PORT'];
      expect(
        result.output,
        startsWith('Base: ${database.name} en $host:$port'),
      );
      expect(result.output.contains(database.password), isFalse);
    });
  });

  group('errores de migrate', () {
    Future<(TestDatabase, Connection)> freshDatabase() async {
      final other = TestDatabase.reserve();
      await other.create();
      addTearDown(other.drop);
      final connection = await other.connect();
      addTearDown(connection.close);
      return (other, connection);
    }

    /// Mensaje corto: sin traza, sin usuario, contraseña ni texto del servidor.
    Future<String> fails(
      Map<String, String> environment, {
      List<String> without = const [],
    }) async {
      final result = await tool('migrate.dart', environment);
      expect(result.code, 1, reason: result.output);
      for (final hidden in [
        '"${environment['DATABASE_USER']}"',
        environment['DATABASE_PASSWORD']!,
        'Unhandled',
        '#0',
        'does not exist',
        ...without,
      ]) {
        expect(result.output.contains(hidden), isFalse);
      }
      return result.output;
    }

    test('SQL que falla: dice el archivo y el código', () async {
      final (other, connection) = await freshDatabase();
      // Tabla anterior sin tenant_id: falla el índice de 001.
      await connection.execute('CREATE TABLE customers (id UUID PRIMARY KEY)');

      final output = await fails(other.environment, without: ['tenant_id']);

      expect(output, contains('001_initial_schema.sql'));
      expect(output, contains('SQLSTATE 42703'));
      expect(output, contains('no cambió ni registró nada'));
    });

    test('usuario sin permiso CREATE: lo indica', () async {
      final (other, connection) = await freshDatabase();
      final role = 'nlp_limitado_${DateTime.now().microsecondsSinceEpoch}';
      final secret = randomSecret();
      await connection.execute("CREATE ROLE $role LOGIN PASSWORD '$secret'");
      addTearDown(() async {
        await connection.execute('DROP OWNED BY $role');
        await connection.execute('DROP ROLE $role');
      });
      await connection.execute('GRANT CREATE ON SCHEMA public TO $role');

      final output = await fails({
        ...other.environment,
        'DATABASE_USER': role,
        'DATABASE_PASSWORD': secret,
      });

      expect(output, contains('SQLSTATE 42501'));
      expect(output, contains('permiso CREATE'));
      final left = await connection.execute(
        "SELECT count(*) FROM pg_tables WHERE schemaname = 'public'",
      );
      expect(left.first[0], 0);
    });

    test('no muestra expresiones de la base real', () async {
      const marker = 'dato-privado-qa';
      final changes = {
        'valor por defecto':
            "ALTER TABLE tenants ALTER COLUMN currency_code SET DEFAULT '$marker'",
        'CHECK':
            'ALTER TABLE customers ADD CONSTRAINT extra '
            "CHECK (name <> '$marker')",
        'índice parcial':
            'CREATE UNIQUE INDEX parcial ON customers (phone) '
            "WHERE name = '$marker'",
        'índice de expresión':
            'CREATE UNIQUE INDEX expresion ON customers '
            "((coalesce(phone, '$marker')))",
      };
      final (other, connection) = await freshDatabase();
      await Migrator(directory: migrations).run(connection);
      for (final statement in changes.values) {
        await connection.execute(statement);
      }

      final output = await fails(other.environment, without: [marker]);
      final check = await tool('check_database.dart', other.environment);

      expect(
        output,
        allOf(
          contains('tenants.currency_code'),
          contains('otro valor por defecto'),
          contains('restricción adicional extra (CHECK: name)'),
          contains('índice único adicional parcial (phone)'),
          contains('índice único adicional expresion (expresión)'),
        ),
      );
      expect(check.output.contains(marker), isFalse);
      await expectLater(
        Migrator(directory: migrations).run(connection),
        throwsA(
          predicate((e) => !'$e'.contains(marker), 'sin el literal privado'),
        ),
      );
    });

    test('contraseña incorrecta', () async {
      final output = await fails({
        ...database.environment,
        'DATABASE_PASSWORD': randomSecret(),
      });

      expect(output, contains('No se pudo conectar (SQLSTATE 28P01)'));
    });

    test('servidor que no responde', () async {
      final output = await fails({
        ...database.environment,
        'DATABASE_PORT': '1',
      });

      expect(output, contains('No se pudo conectar'));
    });

    test('migración editada después de aplicarse', () async {
      final (other, connection) = await freshDatabase();
      await Migrator(directory: migrations).run(connection);
      await connection.execute("UPDATE schema_migrations SET checksum = 'x'");

      final output = await fails(other.environment);

      expect(output, contains('001_initial_schema.sql cambió'));
    });
  });
}
