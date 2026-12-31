import 'dart:io';

import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:backend/src/database/migrator.dart';
import 'package:backend/src/database/schema_check.dart';

import 'support/test_database.dart';

/// Adopción de bases anteriores: solo se registra lo que coincide.
void main() {
  final migrations = Directory('migrations');
  const firstThree = ['001_initial_schema.sql', '003_sync_indexes.sql'];
  const all = [...firstThree, '004_platform_admin.sql', '005_seed_brands.sql'];

  Future<Connection> freshDatabase() async {
    final database = TestDatabase.reserve();
    await database.create();
    addTearDown(database.drop);
    final connection = await database.connect();
    addTearDown(connection.close);
    return connection;
  }

  /// Como con `psql -f`: sin tabla de versiones.
  Future<void> applyByHand(Connection db, List<String> files) async {
    for (final file in files) {
      await db.execute(
        File('migrations/$file').readAsStringSync(),
        queryMode: QueryMode.simple,
        ignoreRows: true,
      );
    }
  }

  Future<void> sql(Connection db, String statements) =>
      db.execute(statements, queryMode: QueryMode.simple, ignoreRows: true);

  /// Filas sintéticas en las tablas de 001.
  Future<void> seed(Connection db) => sql(db, '''
    INSERT INTO tenants (id, name)
      VALUES ('10000000-0000-0000-0000-000000000001', 'Sintético');
    INSERT INTO customers (tenant_id, name, points)
      VALUES ('10000000-0000-0000-0000-000000000001', 'Cliente sintético', 7);
    INSERT INTO transactions
      (tenant_id, description, amount, type, occurred_at)
      VALUES ('10000000-0000-0000-0000-000000000001', 'x', 1.50, 'income',
              '2026-01-01');
  ''');

  Future<List<String>> column(Connection db, String query) async => [
    for (final row in await db.execute(query)) row[0]! as String,
  ];

  /// Todas las filas de todas las tablas, como texto.
  Future<Map<String, List<String>>> rows(Connection db) async => {
    for (final table in await column(
      db,
      "SELECT tablename::text FROM pg_tables WHERE schemaname = 'public' "
      "AND tablename <> 'schema_migrations' ORDER BY 1",
    ))
      table: await column(db, 'SELECT t::text FROM $table t ORDER BY 1'),
  };

  /// Columnas, restricciones e índices, y los esquemas existentes.
  Future<List<String>> structure(Connection db) => column(db, '''
    SELECT concat_ws(' ', 'columna', table_name, column_name, data_type,
                     is_nullable, column_default)
    FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name <> 'schema_migrations'
    UNION ALL
    SELECT concat_ws(' ', 'restriccion', conrelid::regclass, conname,
                     pg_get_constraintdef(oid), convalidated)
    FROM pg_constraint
    WHERE connamespace = 'public'::regnamespace
      AND conrelid IS DISTINCT FROM to_regclass('schema_migrations')
    UNION ALL
    SELECT concat_ws(' ', 'indice', indexdef) FROM pg_indexes
    WHERE schemaname = 'public' AND tablename <> 'schema_migrations'
    UNION ALL
    SELECT concat_ws(' ', 'esquema', nspname) FROM pg_namespace
    ORDER BY 1
  ''');

  Future<List<String>> recorded(Connection db) =>
      column(db, 'SELECT version FROM schema_migrations ORDER BY 1');

  Future<List<String>> scratchSchemas(Connection db) => column(
    db,
    r"SELECT nspname::text FROM pg_namespace WHERE nspname LIKE 'nlp\_ref%'",
  );

  Future<String> searchPath(Connection db) async =>
      (await column(db, "SELECT current_setting('search_path')")).single;

  for (final legacy in [firstThree, all]) {
    test('adopta una base anterior con ${legacy.length} archivos', () async {
      final db = await freshDatabase();
      final path = await searchPath(db);
      await applyByHand(db, legacy);
      await seed(db);
      final before = await rows(db);

      final report = await Migrator(directory: migrations).run(db);

      expect(report.applied, all);
      expect(await recorded(db), all);
      final after = await rows(db);
      // 004 añade columnas a tenants: las filas previas conservan su valor.
      for (final MapEntry(key: table, value: old) in before.entries) {
        if (table == 'tenants' && legacy.length < all.length) {
          expect(after[table], hasLength(old.length));
          expect(
            after[table]!.single,
            startsWith(old.single.substring(0, old.single.length - 1)),
          );
        } else {
          expect(after[table], old, reason: table);
        }
      }
      expect(await scratchSchemas(db), isEmpty);
      expect(await searchPath(db), path);
      // Ya adoptada, repetir no cambia nada.
      expect((await Migrator(directory: migrations).run(db)).applied, isEmpty);
    });
  }

  /// Cambios que dejan una base de 001-003 incompatible, con su arreglo.
  final incompatible = <String, ({String change, String repair, String says})>{
    'falta un CHECK': (
      change:
          'ALTER TABLE transactions DROP CONSTRAINT '
          'transactions_type_check',
      repair:
          'ALTER TABLE transactions ADD CONSTRAINT otro_nombre '
          "CHECK (type IN ('income', 'expense'))",
      says: 'transactions: falta la restricción CHECK',
    ),
    'falta una columna': (
      change: 'ALTER TABLE customers DROP COLUMN phone',
      repair: 'ALTER TABLE customers ADD COLUMN phone TEXT',
      says: 'customers: falta la columna phone',
    ),
    'otro tipo': (
      change: 'ALTER TABLE customers ALTER COLUMN points TYPE BIGINT',
      repair: 'ALTER TABLE customers ALTER COLUMN points TYPE INTEGER',
      says: 'customers.points',
    ),
    'falta NOT NULL': (
      change: 'ALTER TABLE customers ALTER COLUMN name DROP NOT NULL',
      repair: 'ALTER TABLE customers ALTER COLUMN name SET NOT NULL',
      says: 'customers.name',
    ),
    'otro valor por defecto': (
      change: "ALTER TABLE tenants ALTER COLUMN currency_code SET DEFAULT 'X'",
      repair:
          'ALTER TABLE tenants ALTER COLUMN currency_code '
          "SET DEFAULT 'DOP'",
      says: 'tenants.currency_code',
    ),
    'falta una clave única': (
      change: 'ALTER TABLE coupons DROP CONSTRAINT coupons_tenant_id_code_key',
      repair: 'ALTER TABLE coupons ADD UNIQUE (tenant_id, code)',
      says: 'coupons: falta la restricción UNIQUE',
    ),
    'una restricción NOT VALID': (
      change:
          'ALTER TABLE transactions DROP CONSTRAINT '
          'transactions_type_check; ALTER TABLE transactions ADD CONSTRAINT '
          "transactions_type_check CHECK (type IN ('income', 'expense')) "
          'NOT VALID',
      repair:
          'ALTER TABLE transactions VALIDATE CONSTRAINT '
          'transactions_type_check',
      says: 'NOT VALID',
    ),
    'un índice con el mismo nombre y otras columnas': (
      change:
          'DROP INDEX idx_coupons_tenant; '
          'CREATE INDEX idx_coupons_tenant ON coupons(code)',
      repair: 'DROP INDEX idx_coupons_tenant',
      says: 'coupons: falta el índice',
    ),
    'una columna obligatoria de más': (
      change:
          "ALTER TABLE customers ADD COLUMN extra TEXT NOT NULL DEFAULT 'a';"
          ' ALTER TABLE customers ALTER COLUMN extra DROP DEFAULT',
      repair: 'ALTER TABLE customers ALTER COLUMN extra DROP NOT NULL',
      says: 'columna adicional obligatoria sin valor por defecto: extra',
    ),
    'una restricción de más': (
      change: 'ALTER TABLE customers ADD CONSTRAINT extra CHECK (points < 100)',
      repair: 'ALTER TABLE customers DROP CONSTRAINT extra',
      says: 'customers: restricción adicional CHECK',
    ),
    'un índice único de más': (
      change: 'CREATE UNIQUE INDEX extra ON customers(name)',
      repair: 'DROP INDEX extra',
      says: 'customers: índice único adicional',
    ),
  };

  for (final MapEntry(key: name, value: problem) in incompatible.entries) {
    test('rechaza $name sin cambiar nada y admite la reparación', () async {
      final db = await freshDatabase();
      final path = await searchPath(db);
      await applyByHand(db, firstThree);
      await seed(db);
      await sql(db, problem.change);
      final data = await rows(db);
      final schema = await structure(db);

      await expectLater(
        Migrator(directory: migrations).run(db),
        throwsA(
          isA<SchemaMismatchException>().having(
            (e) => '$e',
            'mensaje',
            allOf(contains(problem.says), isNot(contains('sintético'))),
          ),
        ),
      );

      expect(await recorded(db), isEmpty);
      expect(await structure(db), schema);
      expect(await rows(db), data);
      expect(await scratchSchemas(db), isEmpty);
      expect(await searchPath(db), path);

      await sql(db, problem.repair);
      expect((await Migrator(directory: migrations).run(db)).applied, all);
    });
  }

  test('admite una columna opcional y un índice de más', () async {
    final db = await freshDatabase();
    await applyByHand(db, all);
    await sql(db, '''
      ALTER TABLE customers ADD COLUMN notas TEXT;
      ALTER TABLE customers ADD COLUMN revisado BOOLEAN NOT NULL DEFAULT false;
      CREATE INDEX extra ON customers(name);
      CREATE TABLE local (id INT);
    ''');

    expect((await Migrator(directory: migrations).run(db)).applied, all);
  });

  test('detecta una base registrada sin coincidir', () async {
    final db = await freshDatabase();
    await Migrator(directory: migrations).run(db);
    await seed(db);
    // Lo que dejaba la versión anterior: registrada con otro esquema.
    await sql(db, 'ALTER TABLE customers DROP COLUMN phone');
    final data = await rows(db);
    final schema = await structure(db);

    await expectLater(
      Migrator(directory: migrations).run(db),
      throwsA(
        isA<SchemaMismatchException>()
            .having((e) => e.migration, 'archivo', isNull)
            .having((e) => e.differences, 'diferencias', [
              'customers: falta la columna phone',
            ]),
      ),
    );

    expect(await recorded(db), all);
    expect(await structure(db), schema);
    expect(await rows(db), data);
    expect(await scratchSchemas(db), isEmpty);
  });

  test('un fallo a mitad conserva lo anterior y se reanuda', () async {
    final db = await freshDatabase();
    await applyByHand(db, all);
    await seed(db);
    await sql(db, 'ALTER TABLE brands DROP COLUMN tagline');

    // 005 inserta en la columna que falta: 004 lo detecta antes.
    await expectLater(
      Migrator(directory: migrations).run(db),
      throwsA(isA<SchemaMismatchException>()),
    );
    expect(await recorded(db), firstThree);
    final data = await rows(db);

    await sql(db, "ALTER TABLE brands ADD tagline TEXT NOT NULL DEFAULT ''");
    final report = await Migrator(directory: migrations).run(db);

    expect(report.alreadyApplied, firstThree);
    expect(report.applied, all.skip(2));
    expect((await rows(db))['customers'], data['customers']);
  });
}
