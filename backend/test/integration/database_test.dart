import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:backend/src/database/migrator.dart';

import 'support/test_database.dart';

const _schema = [
  '001_initial_schema.sql',
  '003_sync_indexes.sql',
  '004_platform_admin.sql',
  '005_seed_brands.sql',
];

void main() {
  late TestDatabase database;
  late Connection db;
  final migrations = Directory('migrations');

  setUpAll(() async {
    database = TestDatabase.reserve();
    await database.create();
    db = await database.connect();
  });

  tearDownAll(() async {
    await db.close();
    await database.drop();
  });

  Future<int> count(String sql) async =>
      (await db.execute(sql)).first[0]! as int;

  Future<String> newTenant() async => (await db.execute(
        "INSERT INTO tenants (name) VALUES ('t') RETURNING id",
      ))
          .first[0]! as String;

  Matcher violates(String sqlState) => throwsA(
        isA<ServerException>().having((e) => e.code, 'code', sqlState),
      );

  test('conecta con la base aislada', () async {
    final row = (await db.execute('SELECT current_database()')).first;
    expect(row[0], database.name);
  });

  group('migraciones', () {
    test('desde cero: aplica el esquema y omite los datos demo', () async {
      final report = await Migrator(directory: migrations).run(db);
      expect(report.applied, _schema);
      expect(report.skippedDemo, ['002_seed_demo.sql']);
      expect(await count('SELECT count(*) FROM tenants'), 0);
      expect(await count('SELECT count(*) FROM brands'), 4);
    });

    test('repetir no cambia nada', () async {
      final report = await Migrator(directory: migrations).run(db);
      expect(report.applied, isEmpty);
      expect(report.alreadyApplied, _schema);
      expect(await count('SELECT count(*) FROM brands'), 4);
    });

    test('los datos demo se aplican solo si se piden', () async {
      final report = await Migrator(
        directory: migrations,
        includeDemoData: true,
      ).run(db);
      expect(report.applied, ['002_seed_demo.sql']);
      expect(await count('SELECT count(*) FROM customers'), 6);
    });

    test('rechaza una migración editada y revierte una que falla', () async {
      final copy = Directory.systemTemp.createTempSync('nlp_migrations_');
      addTearDown(() => copy.deleteSync(recursive: true));
      final other = TestDatabase.reserve();
      await other.create();
      addTearDown(other.drop);
      final connection = await other.connect();
      addTearDown(connection.close);

      final first = File('${copy.path}/001_a.sql')
        ..writeAsStringSync('BEGIN;\nCREATE TABLE a (id INT);\nCOMMIT;\n');
      File('${copy.path}/002_b.sql').writeAsStringSync(
        'BEGIN;\nCREATE TABLE b (id INT);\nSELECT 1/0;\nCOMMIT;\n',
      );
      await expectLater(
        Migrator(directory: copy).run(connection),
        throwsA(isA<ServerException>()),
      );
      final tables = await connection.execute(
        "SELECT to_regclass('a') IS NOT NULL, to_regclass('b') IS NOT NULL",
      );
      expect(tables.first, [true, false]);

      // Recuperación: corregida la migración fallida, continúa desde ella.
      File('${copy.path}/002_b.sql')
          .writeAsStringSync('BEGIN;\nCREATE TABLE b (id INT);\nCOMMIT;\n');
      final retry = await Migrator(directory: copy).run(connection);
      expect(retry.alreadyApplied, ['001_a.sql']);
      expect(retry.applied, ['002_b.sql']);

      first.writeAsStringSync('CREATE TABLE a (id BIGINT);\n');
      await expectLater(
        Migrator(directory: copy).run(connection),
        throwsA(isA<StateError>()),
      );
    });

    /// Cuenta objetos del esquema y filas sembradas.
    Future<List<Object?>> snapshot(Connection connection) async =>
        (await connection.execute('''
          SELECT
            (SELECT count(*) FROM pg_tables WHERE schemaname = 'public'),
            (SELECT count(*) FROM pg_indexes WHERE schemaname = 'public'),
            (SELECT count(*) FROM pg_constraint
              WHERE connamespace = 'public'::regnamespace),
            (SELECT count(*) FROM tenants),
            (SELECT count(*) FROM users),
            (SELECT count(*) FROM customers),
            (SELECT count(*) FROM coupons),
            (SELECT count(*) FROM brands)
        '''))
            .first
            .toList();

    test('dos ejecuciones simultáneas aplican cada archivo una vez', () async {
      final other = TestDatabase.reserve();
      await other.create();
      addTearDown(other.drop);
      final a = await other.connect();
      addTearDown(a.close);
      final b = await other.connect();
      addTearDown(b.close);

      final reports = await Future.wait([
        Migrator(directory: migrations).run(a),
        Migrator(directory: migrations).run(b),
      ]);
      expect(reports.expand((r) => r.applied).toList()..sort(), _schema);
    });

    test('adopta una base creada a mano sin duplicar nada', () async {
      final other = TestDatabase.reserve();
      await other.create();
      addTearDown(other.drop);
      final connection = await other.connect();
      addTearDown(connection.close);

      // Como con `psql -f`: sin tabla de versiones.
      final files = migrations
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.sql'))
          .toList()
        ..sort((x, y) => x.path.compareTo(y.path));
      for (final file in files) {
        await connection.execute(
          file.readAsStringSync(),
          queryMode: QueryMode.simple,
          ignoreRows: true,
        );
      }
      final before = await snapshot(connection);

      final report = await Migrator(
        directory: migrations,
        includeDemoData: true,
      ).run(connection);
      expect(report.applied, hasLength(files.length));
      final after = await snapshot(connection);
      // La única tabla, índice y restricción nuevos son los del registro.
      expect(after.skip(3).toList(), before.skip(3).toList());
      expect(after[0], (before[0]! as int) + 1);
    });

    test('la base exige la contraseña correcta', () async {
      final env = database.environment;
      await expectLater(
        Connection.open(
          Endpoint(
            host: env['DATABASE_HOST']!,
            port: int.parse(env['DATABASE_PORT']!),
            database: database.name,
            username: env['DATABASE_USER'],
            password: '${database.password}-incorrecta',
          ),
          settings: const ConnectionSettings(sslMode: SslMode.disable),
        ),
        violates('28P01'),
      );
    });
  });

  group('restricciones', () {
    test('clave foránea: no hay registros de un negocio inexistente', () {
      expect(
        db.execute(
          'INSERT INTO customers (tenant_id, name) '
          "VALUES (gen_random_uuid(), 'x')",
        ),
        violates('23503'),
      );
    });

    test('check: tipo de movimiento y tipo de descuento', () async {
      final tenant = await newTenant();
      await expectLater(
        db.execute(
          'INSERT INTO transactions '
          '(tenant_id, description, amount, type, occurred_at) '
          "VALUES ('$tenant', 'x', 1, 'otro', now())",
        ),
        violates('23514'),
      );
      await expectLater(
        db.execute(
          'INSERT INTO coupons (tenant_id, code, discount_type, value, '
          "max_uses, expiration_date) VALUES ('$tenant', 'X', 'fixedAmount', "
          '1, 1, now())',
        ),
        violates('23514'),
      );
    });

    test('cupón: código único por negocio, repetible entre negocios', () async {
      Future<Result> coupon(String tenant) => db.execute(
            'INSERT INTO coupons (tenant_id, code, discount_type, value, '
            "max_uses, expiration_date) VALUES ('$tenant', 'PROMO', "
            "'percentage', 10, 1, now())",
          );
      final a = await newTenant();
      final b = await newTenant();
      await coupon(a);
      await coupon(b);
      await expectLater(coupon(a), violates('23505'));
    });

    test(
      'una cita no puede apuntar al cliente de otro negocio',
      () async {
        final a = await newTenant();
        final b = await newTenant();
        final customer = (await db.execute(
          'INSERT INTO customers (tenant_id, name) '
          "VALUES ('$a', 'de A') RETURNING id",
        ))
            .first[0];
        await expectLater(
          db.execute(
            'INSERT INTO bookings '
            '(tenant_id, customer_id, client_name, service, start_at) '
            "VALUES ('$b', '$customer', 'x', 'y', now())",
          ),
          violates('23503'),
        );
      },
      skip: 'Defecto conocido (R07): las claves foráneas no incluyen '
          'tenant_id. Pertenece a NLP-005.',
    );
  });
}
