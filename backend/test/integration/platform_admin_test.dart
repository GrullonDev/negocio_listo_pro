import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:backend/src/auth/password_service.dart';
import 'package:backend/src/database/migrator.dart';
import 'package:backend/src/platform/platform_admin_policy.dart';
import 'package:backend/src/platform/platform_admin_provisioner.dart';

import 'support/test_database.dart';
import 'support/test_server.dart';

/// Alta y recuperación de administradores con `tool/platform_admin.dart`.
void main() {
  const email = 'ops@example.test';
  late TestDatabase database;
  late Connection db;
  late Directory workingDirectory;

  setUpAll(() async {
    // Sin `.env`: solo cuentan las variables de la base de pruebas.
    workingDirectory = Directory.systemTemp.createTempSync('nlp014_');
    database = TestDatabase.reserve();
    await database.create();
    db = await database.connect();
    await Migrator(directory: Directory('migrations')).run(db);
  });

  tearDownAll(() async {
    await db.close();
    await database.drop();
    workingDirectory.deleteSync(recursive: true);
  });

  setUp(() => db.execute('TRUNCATE platform_users CASCADE'));

  Future<List<List<Object?>>> admins() async =>
      (await db.execute('SELECT * FROM platform_users ORDER BY id'))
          .map((row) => row.toList())
          .toList();

  Future<String> storedHash() async =>
      (await db.execute('SELECT password_hash FROM platform_users')).single[0]!
          as String;

  Future<void> insert({
    String as = email,
    bool active = true,
    required String password,
  }) => db.execute(
    Sql.named('''
          INSERT INTO platform_users (name, email, password_hash, is_active)
          VALUES ('Previa', @email, @hash, @active)
        '''),
    parameters: {
      'email': as,
      'hash': PasswordService.hash(password),
      'active': active,
    },
  );

  /// Ejecuta la herramienta como lo haría quien opera el servidor.
  Future<({int code, String output})> tool(
    List<String> args, {
    String? password,
    List<int>? rawInput,
    Map<String, String> environment = const {},
  }) async {
    final process = await Process.start(
      Platform.resolvedExecutable,
      [File('tool/platform_admin.dart').absolute.path, ...args],
      workingDirectory: workingDirectory.path,
      environment: {...database.environment, ...environment},
    );
    final stdoutText = process.stdout.transform(utf8.decoder).join();
    final stderrText = process.stderr.transform(utf8.decoder).join();
    if (password != null) process.stdin.writeln(password);
    if (rawInput != null) process.stdin.add(rawInput);
    try {
      await process.stdin.close();
    } on SocketException {
      // Terminó sin leer la contraseña.
    }
    return (
      code: await process.exitCode,
      output: '${await stdoutText}${await stderrText}',
    );
  }

  const create = ['create', '--name', 'Operaciones', '--email', email];
  const reset = ['reset-password', '--email', email];

  /// Sin volcar la salida ni el hash: podrían contener lo que se busca.
  Future<void> expectHidden(String password, String output) async {
    expect(output.contains(password), isFalse);
    final logs = await db.execute(
      'SELECT coalesce(string_agg(l::text, chr(10)), chr(32)) '
      'FROM platform_audit_logs l',
    );
    expect((logs.single[0]! as String).contains(password), isFalse);
  }

  group('alta', () {
    test('crea el primer administrador sin mostrar la contraseña', () async {
      final password = randomSecret();
      final result = await tool([
        'create',
        '--name',
        ' Ana ',
        '--email',
        ' Ops@Example.TEST ',
      ], password: password);
      expect(result.code, 0);
      final row = (await db.execute(
        'SELECT name, email, role, is_active, must_change_password '
        'FROM platform_users',
      )).single;
      expect(row, ['Ana', email, 'super_admin', true, false]);
      final hash = await storedHash();
      expect(PasswordService.verify(password, hash), isTrue);
      expect(result.output.contains(hash), isFalse);
      await expectHidden(password, result.output);
      final audit = await db.execute(
        'SELECT l.action FROM platform_audit_logs l '
        'JOIN platform_users u ON u.id = l.actor_id',
      );
      expect(audit.single[0], 'provision_platform_admin');
    });

    for (final active in [true, false]) {
      test('se niega si ya existe uno (activo: $active)', () async {
        await insert(active: active, password: randomSecret());
        final before = await admins();
        for (final other in [email, 'otro@example.test']) {
          final result = await tool([
            'create',
            '--name',
            'X',
            '--email',
            other,
          ], password: randomSecret());
          expect(result.code, 1);
          expect(result.output.contains('Ya existe'), isTrue);
        }
        expect(await admins(), before);
      });
    }

    test('varias altas simultáneas crean una sola cuenta', () async {
      final connections = [
        for (var i = 0; i < 6; i++) await database.connect(),
      ];
      final results = await Future.wait([
        for (final (i, connection) in connections.indexed)
          PlatformAdminProvisioner(connection)
              .createFirst(
                name: 'Admin $i',
                email: 'ops$i@example.test',
                password: randomSecret(),
              )
              .then<Object?>((_) => null, onError: (Object error) => error),
      ]);
      for (final connection in connections) {
        await connection.close();
      }
      expect(results.where((error) => error == null), hasLength(1));
      expect(results.whereType<PlatformAdminException>(), hasLength(5));
      expect(await admins(), hasLength(1));
    });

    test('dos procesos simultáneos crean una sola cuenta', () async {
      final results = await Future.wait([
        for (var i = 0; i < 2; i++) tool(create, password: randomSecret()),
      ]);
      expect(results.map((r) => r.code), unorderedEquals([0, 1]));
      expect(await admins(), hasLength(1));
    });
  });

  group('configuración rechazada', () {
    final strong = randomSecret();
    final cases = <String, ({List<String> args, String? password, int code})>{
      'sin orden': (args: [], password: null, code: 64),
      'orden desconocida': (args: ['borrar'], password: null, code: 64),
      'sin correo': (
        args: ['create', '--name', 'X'],
        password: strong,
        code: 64,
      ),
      'sin nombre': (
        args: ['create', '--email', email],
        password: strong,
        code: 64,
      ),
      'nombre vacío': (
        args: ['create', '--name', ' ', '--email', email],
        password: strong,
        code: 1,
      ),
      'correo no válido': (
        args: ['create', '--name', 'X', '--email', 'ops'],
        password: strong,
        code: 1,
      ),
      'sin contraseña': (args: create, password: null, code: 1),
      'contraseña vacía': (args: create, password: '', code: 1),
      'contraseña corta': (
        args: create,
        password: strong.substring(0, 11),
        code: 1,
      ),
      'contraseña publicada': (args: create, password: 'admin123', code: 1),
      'una opción en lugar de un valor': (
        args: ['create', '--name', '--email', '--email', email],
        password: strong,
        code: 64,
      ),
      'contraseña como argumento': (
        args: [...create, '--password', strong],
        password: null,
        code: 64,
      ),
    };
    for (final MapEntry(key: name, value: scenario) in cases.entries) {
      test('$name: no crea nada ni muestra la contraseña', () async {
        final result = await tool(scenario.args, password: scenario.password);
        expect(result.code, scenario.code);
        expect(await admins(), isEmpty);
        await expectHidden(strong, result.output);
        final password = scenario.password ?? '';
        if (password.isNotEmpty) await expectHidden(password, result.output);
      });
    }

    test('las variables retiradas no sustituyen a los datos', () async {
      final result = await tool(
        ['create'],
        environment: {
          'BOOTSTRAP_SUPER_ADMIN': 'true',
          'SUPER_ADMIN_NAME': 'X',
          'SUPER_ADMIN_EMAIL': email,
          'SUPER_ADMIN_PASSWORD': strong,
        },
      );
      expect(result.code, 64);
      expect(await admins(), isEmpty);
      await expectHidden(strong, result.output);
    });

    test('una entrada que no es UTF-8 se rechaza con su motivo', () async {
      final result = await tool(
        create,
        rawInput: [...latin1.encode('contraseñ4-Larga'), 10],
      );
      expect(result.code, 1);
      expect(result.output.contains('UTF-8'), isTrue);
      expect(await admins(), isEmpty);
    });

    test('un fallo de la base no muestra credenciales', () async {
      final result = await tool(
        create,
        password: strong,
        environment: {'DATABASE_NAME': 'base_que_no_existe'},
      );
      expect(result.code, 1);
      expect(result.output.contains('la base de datos'), isTrue);
      expect(result.output.contains(database.password), isFalse);
      await expectHidden(strong, result.output);
    });
  });

  group('recuperación', () {
    test('cambia solo la contraseña de la cuenta indicada', () async {
      final old = randomSecret();
      final fresh = randomSecret();
      await insert(as: 'Ops@Example.test', password: old);
      await insert(as: 'otra@example.test', password: old);
      Future<List<Object?>> others() async => (await db.execute(
        'SELECT * FROM platform_users '
        "WHERE email = 'otra@example.test'",
      )).single.toList();
      final untouched = await others();

      final result = await tool(reset, password: fresh);
      expect(result.code, 0);
      final row = (await db.execute(
        'SELECT password_hash, name, email, is_active FROM platform_users '
        "WHERE email = 'Ops@Example.test'",
      )).single;
      expect(PasswordService.verify(fresh, row[0]! as String), isTrue);
      expect(PasswordService.verify(old, row[0]! as String), isFalse);
      expect(row.sublist(1), ['Previa', 'Ops@Example.test', true]);
      expect(await others(), untouched);
      await expectHidden(fresh, result.output);
      final audit = await db.execute('SELECT action FROM platform_audit_logs');
      expect(audit.single[0], 'reset_platform_admin_password');
    });

    test('no crea ni elige cuentas', () async {
      Future<void> refused(String reason) async {
        final before = await admins();
        final result = await tool(reset, password: randomSecret());
        expect(result.code, 1);
        expect(result.output.contains(reason), isTrue);
        expect(await admins(), before);
      }

      await refused('No hay ningún administrador');
      await insert(password: randomSecret());
      await insert(as: 'OPS@example.test', password: randomSecret());
      await refused('varios administradores');
    });

    test('cambia una cuenta desactivada sin reactivarla', () async {
      final old = randomSecret();
      final fresh = randomSecret();
      await insert(active: false, password: old);
      final result = await tool(reset, password: fresh);
      expect(result.code, 0);
      expect(result.output.contains('sigue desactivada'), isTrue);
      final row = (await db.execute(
        'SELECT is_active, password_hash FROM platform_users',
      )).single;
      expect(row[0], isFalse);
      expect(PasswordService.verify(fresh, row[1]! as String), isTrue);
      expect(PasswordService.verify(old, row[1]! as String), isFalse);
    });

    // Correos que `--email` no puede señalar: vacíos o repetidos.
    for (final (name, unreachable, other) in [
      ('vacío', '', 'otra@example.test'),
      ('de solo espacios', '  ', 'otra@example.test'),
      ('repetido', 'OPS@example.test', email),
    ]) {
      test('--id recupera solo la cuenta con el correo $name', () async {
        final fresh = randomSecret();
        await insert(as: unreachable, password: 'admin123');
        await insert(as: other, password: randomSecret());
        Future<List<Object?>> row(String as) async => (await db.execute(
          Sql.named('SELECT * FROM platform_users WHERE email = @email'),
          parameters: {'email': as},
        )).single.toList();
        final untouched = await row(other);
        final id =
            (await db.execute(
                  Sql.named(
                    'SELECT id FROM platform_users WHERE email = @email',
                  ),
                  parameters: {'email': unreachable},
                )).single[0]!
                as String;

        final result = await tool([
          'reset-password',
          '--id',
          id,
        ], password: fresh);
        expect(result.code, 0);
        final hash =
            (await db.execute(
                  Sql.named(
                    'SELECT password_hash FROM platform_users WHERE id = @id',
                  ),
                  parameters: {'id': id},
                )).single[0]!
                as String;
        expect(PasswordService.verify(fresh, hash), isTrue);
        expect(await row(other), untouched);
      });
    }

    test('--id no cambia nada si no existe, falla o sobra --email', () async {
      await insert(password: randomSecret());
      final before = await admins();
      final id =
          (await db.execute('SELECT id FROM platform_users')).single[0]!
              as String;
      for (final (args, password, code) in [
        (['--id', 'no-es-uuid'], randomSecret(), 1),
        (['--id', ' '], randomSecret(), 1),
        (['--id', '00000000-0000-0000-0000-000000000000'], randomSecret(), 1),
        (['--id', id, '--email', email], randomSecret(), 64),
      ]) {
        final result = await tool([
          'reset-password',
          ...args,
        ], password: password);
        expect(result.code, code);
        expect(await admins(), before);
      }
    });

    test('--id también rechaza el usuario del correo guardado', () async {
      await insert(as: 'operaciones@example.test', password: randomSecret());
      final before = await admins();
      final id =
          (await db.execute('SELECT id FROM platform_users')).single[0]!
              as String;
      final result = await tool([
        'reset-password',
        '--id',
        id,
      ], password: 'Operaciones-9zTq');
      expect(result.code, 1);
      expect(await admins(), before);
    });

    // El alta automática anterior no comprobaba el formato del correo.
    for (final legacy in ['admin@localhost', 'Admin']) {
      test('recupera una cuenta anterior con el correo $legacy', () async {
        final fresh = randomSecret();
        await insert(as: legacy, password: 'admin123');
        final result = await tool([
          'reset-password',
          '--email',
          legacy,
        ], password: fresh);
        expect(result.code, 0);
        expect(PasswordService.verify(fresh, await storedHash()), isTrue);
      });
    }

    test('una contraseña débil no cambia la cuenta', () async {
      await insert(password: randomSecret());
      final before = await admins();
      expect((await tool(reset, password: 'admin123')).code, 1);
      expect(await admins(), before);
    });
  });
}
