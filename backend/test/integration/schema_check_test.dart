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

  Future<List<String>> recorded(Connection db) async {
    final exists = await db.execute(
      "SELECT to_regclass('schema_migrations') IS NOT NULL",
    );
    if (exists.first[0] != true) return [];
    return column(db, 'SELECT version FROM schema_migrations ORDER BY 1');
  }

  /// Tablas de todos los esquemas.
  Future<List<String>> tables(Connection db) => column(
    db,
    "SELECT format('%I.%I', schemaname, tablename) FROM pg_tables "
    'WHERE schemaname '
    "NOT IN ('pg_catalog', 'information_schema') ORDER BY 1",
  );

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
      says: 'columna adicional no admitida: extra',
    ),
    'una restricción de más': (
      change: 'ALTER TABLE customers ADD CONSTRAINT extra CHECK (points < 100)',
      repair: 'ALTER TABLE customers DROP CONSTRAINT extra',
      says: 'customers: restricción adicional extra (CHECK: points)',
    ),
    'un índice único de más': (
      change: 'CREATE UNIQUE INDEX extra ON customers(name)',
      repair: 'DROP INDEX extra',
      says: 'customers: índice único adicional',
    ),
    'una tabla UNLOGGED': (
      change: 'ALTER TABLE transactions SET UNLOGGED',
      repair: 'ALTER TABLE transactions SET LOGGED',
      says: 'transactions: tabla UNLOGGED',
    ),
    'seguridad por filas activada': (
      change: 'ALTER TABLE customers ENABLE ROW LEVEL SECURITY',
      repair: 'ALTER TABLE customers DISABLE ROW LEVEL SECURITY',
      says: 'customers: seguridad por filas activada',
    ),
    'seguridad por filas forzada': (
      change: 'ALTER TABLE customers FORCE ROW LEVEL SECURITY',
      repair: 'ALTER TABLE customers NO FORCE ROW LEVEL SECURITY',
      says: 'customers: seguridad por filas forzada',
    ),
    'un disparador que descarta filas': (
      change:
          'CREATE FUNCTION descartar() RETURNS trigger LANGUAGE plpgsql '
          r'AS $$ BEGIN RETURN NULL; END $$; '
          'CREATE TRIGGER descarta BEFORE INSERT ON customers '
          'FOR EACH ROW EXECUTE FUNCTION descartar()',
      repair: 'DROP TRIGGER descarta ON customers',
      says: 'customers: disparador adicional descarta',
    ),
    'una tabla hija': (
      change: 'CREATE TABLE hija () INHERITS (customers)',
      repair: 'DROP TABLE hija',
      says: 'customers: participa en herencia o particiones',
    ),
    'un dominio de más que rechaza vacíos con CHECK': (
      change:
          'CREATE DOMAIN lleno AS TEXT CHECK (VALUE IS NOT NULL); '
          "ALTER TABLE customers ADD COLUMN extra lleno DEFAULT 'a'; "
          'ALTER TABLE customers ALTER COLUMN extra DROP DEFAULT',
      repair: 'ALTER TABLE customers DROP COLUMN extra',
      says: 'columna adicional no admitida: extra (lleno)',
    ),
    'un dominio basado en otro obligatorio': (
      change:
          'CREATE DOMAIN base AS TEXT NOT NULL; CREATE DOMAIN hijo AS base; '
          "ALTER TABLE customers ADD COLUMN extra hijo DEFAULT 'a'; "
          'ALTER TABLE customers ALTER COLUMN extra DROP DEFAULT',
      repair: 'ALTER TABLE customers DROP COLUMN extra',
      says: 'columna adicional no admitida: extra (hijo)',
    ),
    'una columna generada de más': (
      change:
          'ALTER TABLE customers ADD COLUMN extra INT '
          'GENERATED ALWAYS AS (100 / points) STORED',
      repair: 'ALTER TABLE customers DROP COLUMN extra',
      says: 'columna adicional no admitida: extra (integer)',
    ),
    'un índice de expresión de más': (
      change: 'CREATE INDEX extra ON customers ((100 / points))',
      repair: 'DROP INDEX extra',
      says: 'customers: índice adicional no admitido extra (expresión)',
    ),
    'un índice parcial de más': (
      change: 'CREATE INDEX extra ON customers (name) WHERE 100 / points > 0',
      repair: 'DROP INDEX extra',
      says: 'customers: índice adicional no admitido extra (name)',
    ),
    'una regla': (
      change: 'CREATE RULE ignora AS ON INSERT TO customers DO INSTEAD NOTHING',
      repair: 'DROP RULE ignora ON customers',
      says: 'customers: regla ignora',
    ),
    'claves foráneas desactivadas': (
      change: 'ALTER TABLE bookings DISABLE TRIGGER ALL',
      repair: 'ALTER TABLE bookings ENABLE TRIGGER ALL',
      says: 'bookings: comprobación desactivada de la restricción bookings_',
    ),
    'una columna de más con dominio obligatorio': (
      change:
          'CREATE DOMAIN obligatorio AS TEXT NOT NULL; '
          "ALTER TABLE customers ADD COLUMN extra obligatorio DEFAULT 'a'; "
          'ALTER TABLE customers ALTER COLUMN extra DROP DEFAULT',
      repair: 'ALTER TABLE customers DROP COLUMN extra',
      says: 'columna adicional no admitida: extra',
    ),
    'otra intercalación': (
      change: 'ALTER TABLE customers ALTER COLUMN name TYPE TEXT COLLATE "C"',
      repair:
          'ALTER TABLE customers ALTER COLUMN name TYPE TEXT '
          'COLLATE "default"',
      says: 'COLLATE C',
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
      final existing = await tables(db);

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
      expect(await tables(db), existing);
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
      ALTER TABLE customers ADD COLUMN orden INT
        GENERATED ALWAYS AS IDENTITY;
      CREATE TABLE local (id INT);
    ''');

    expect((await Migrator(directory: migrations).run(db)).applied, all);
  });

  /// Filas de una tabla concreta de cada esquema, como texto.
  Future<Map<String, List<String>>> everyRow(Connection db) async => {
    for (final table in await tables(db))
      table: await column(db, 'SELECT t::text FROM $table t ORDER BY 1'),
  };

  /// El migrador debe detenerse sin tocar ningún esquema.
  Future<SchemaElsewhereException> rejected(Connection db) async {
    final before = await everyRow(db);
    late SchemaElsewhereException thrown;
    try {
      await Migrator(directory: migrations).run(db);
      fail('debía detenerse');
    } on SchemaElsewhereException catch (error) {
      thrown = error;
    }
    expect(await everyRow(db), before);
    expect('$thrown', isNot(contains('sintético')));
    return thrown;
  }

  const registry =
      'CREATE TABLE schema_migrations (version TEXT PRIMARY KEY, '
      'checksum TEXT NOT NULL, applied_at TIMESTAMPTZ DEFAULT now())';

  final misplaced = <String, String>{
    'en un esquema nuevo': '',
    'con un registro vacío abandonado': registry,
    'con restos sin tenants ni users':
        '$registry; CREATE TABLE brands (id INT); '
        'CREATE TABLE customers (id INT)',
  };

  for (final MapEntry(key: name, value: leftover) in misplaced.entries) {
    test('rechaza los datos en otro esquema: $name', () async {
      final db = await freshDatabase();
      await applyByHand(db, firstThree);
      await seed(db);
      await sql(db, 'CREATE SCHEMA app; SET search_path TO app');
      if (leftover.isNotEmpty) await sql(db, leftover);
      // Las tablas de `public` se consultan con su prefijo.
      final error = await rejected(db);

      expect(error.schema, 'public');
      expect(error.currentIsEmpty, isFalse);
      expect('$error', contains('search_path'));
    });
  }

  /// Dos juegos de tablas: el de `public` y otro vacío en "Otra app".
  Future<Connection> twoSets() async {
    final db = await freshDatabase();
    await sql(db, 'CREATE SCHEMA "Otra app"; SET search_path TO "Otra app"');
    await Migrator(directory: migrations).run(db);
    await sql(db, 'SET search_path TO public');
    await applyByHand(db, firstThree);
    return db;
  }

  test('rechaza un juego vacío duplicado junto a otro con datos', () async {
    final db = await twoSets();
    await seed(db);
    await sql(db, 'SET search_path TO "Otra app", public');

    final error = await rejected(db);

    expect(error.schema, 'public');
    expect(error.current, 'Otra app');
    expect(error.currentIsEmpty, isTrue);
  });

  test('admite dos juegos si el actual tiene datos', () async {
    final db = await twoSets();
    await seed(db);
    await sql(db, 'INSERT INTO "Otra app".tenants (name) VALUES (\'otro\')');

    expect((await Migrator(directory: migrations).run(db)).applied, all);
  });

  test('un registro ajeno no impide una instalación nueva', () async {
    final db = await freshDatabase();
    await sql(
      db,
      'CREATE SCHEMA ajena; '
      'CREATE TABLE ajena.schema_migrations (version TEXT)',
    );

    expect((await Migrator(directory: migrations).run(db)).applied, all);
  });

  test('admite un disparador de más desactivado', () async {
    final db = await freshDatabase();
    await applyByHand(db, all);
    await sql(db, r'''
      CREATE FUNCTION descartar() RETURNS trigger LANGUAGE plpgsql
        AS $$ BEGIN RETURN NULL; END $$;
      CREATE TRIGGER descarta BEFORE INSERT ON customers
        FOR EACH ROW EXECUTE FUNCTION descartar();
      ALTER TABLE customers DISABLE TRIGGER descarta;
    ''');

    expect((await Migrator(directory: migrations).run(db)).applied, all);
  });

  test('exige activo el disparador que crean las migraciones', () async {
    final copy = Directory.systemTemp.createTempSync('nlp_migrations_');
    addTearDown(() => copy.deleteSync(recursive: true));
    File('${copy.path}/001_a.sql').writeAsStringSync(r'''
      CREATE TABLE a (id INT);
      CREATE FUNCTION nada() RETURNS trigger LANGUAGE plpgsql
        AS $$ BEGIN RETURN NEW; END $$;
      CREATE TRIGGER propio BEFORE INSERT ON a
        FOR EACH ROW EXECUTE FUNCTION nada();
    ''');
    final db = await freshDatabase();
    await Migrator(directory: copy).run(db);
    await Migrator(directory: copy).run(db);
    await sql(db, 'ALTER TABLE a DISABLE TRIGGER propio');

    await expectLater(
      Migrator(directory: copy).run(db),
      throwsA(
        isA<SchemaMismatchException>().having(
          (e) => e.differences,
          'diferencias',
          ['a: falta el disparador propio o está desactivado'],
        ),
      ),
    );
  });

  test('el dominio que rechaza vacíos hace fallar el alta de la app', () async {
    final db = await freshDatabase();
    await applyByHand(db, firstThree);
    await seed(db);
    await sql(
      db,
      'CREATE DOMAIN lleno AS TEXT CHECK (VALUE IS NOT NULL); '
      "ALTER TABLE customers ADD COLUMN extra lleno DEFAULT 'a'; "
      'ALTER TABLE customers ALTER COLUMN extra DROP DEFAULT',
    );

    // Las columnas que envía `CustomerService.create`.
    await expectLater(
      sql(
        db,
        'INSERT INTO customers (id, tenant_id, name, phone) VALUES '
        "(gen_random_uuid(), '10000000-0000-0000-0000-000000000001', "
        "'Otro', NULL)",
      ),
      throwsA(isA<ServerException>().having((e) => e.code, 'code', '23514')),
    );
    await expectLater(
      Migrator(directory: migrations).run(db),
      throwsA(isA<SchemaMismatchException>()),
    );
    expect(await recorded(db), isEmpty);
  });

  test(
    'distingue un disparador con el mismo nombre y otra definición',
    () async {
      final copy = Directory.systemTemp.createTempSync('nlp_migrations_');
      addTearDown(() => copy.deleteSync(recursive: true));
      File('${copy.path}/001_a.sql').writeAsStringSync(r'''
      CREATE TABLE a (id INT);
      CREATE FUNCTION nada() RETURNS trigger LANGUAGE plpgsql
        AS $$ BEGIN RETURN NEW; END $$;
      CREATE TRIGGER propio BEFORE INSERT ON a
        FOR EACH ROW EXECUTE FUNCTION nada();
    ''');
      final db = await freshDatabase();
      await Migrator(directory: copy).run(db);
      await sql(
        db,
        'DROP TRIGGER propio ON a; CREATE TRIGGER propio BEFORE INSERT ON a '
        'FOR EACH ROW WHEN (NEW.id > 100) EXECUTE FUNCTION nada()',
      );

      await expectLater(
        Migrator(directory: copy).run(db),
        throwsA(
          isA<SchemaMismatchException>().having(
            (e) => e.differences,
            'diferencias',
            ['a: el disparador propio es distinto'],
          ),
        ),
      );
    },
  );

  test('rechaza una tabla particionada', () async {
    final db = await freshDatabase();
    await applyByHand(db, firstThree);
    await sql(
      db,
      'CREATE TABLE nueva (LIKE transactions INCLUDING ALL) '
      'PARTITION BY HASH (id); DROP TABLE transactions; '
      'ALTER TABLE nueva RENAME TO transactions',
    );

    await expectLater(
      Migrator(directory: migrations).run(db),
      throwsA(
        isA<SchemaMismatchException>().having(
          (e) => e.differences,
          'diferencias',
          contains('transactions: tabla particionada'),
        ),
      ),
    );
  });

  for (final path in ['app', 'app, public']) {
    test('funciona con el esquema propio primero en "$path"', () async {
      final db = await freshDatabase();
      await sql(db, 'CREATE SCHEMA app; SET search_path TO $path');

      expect((await Migrator(directory: migrations).run(db)).applied, all);
      expect((await Migrator(directory: migrations).run(db)).applied, isEmpty);
      expect(await tables(db), everyElement(startsWith('app.')));
    });
  }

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
