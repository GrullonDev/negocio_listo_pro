import 'dart:math';

import 'package:postgres/postgres.dart';

/// La base no coincide con las migraciones. Solo nombra objetos del esquema,
/// nunca datos.
class SchemaMismatchException implements Exception {
  const SchemaMismatchException(this.migration, this.differences);

  /// Archivo que se comprobaba, o `null` si eran los ya registrados.
  final String? migration;
  final List<String> differences;

  @override
  String toString() {
    final summary = migration == null
        ? 'El esquema no coincide con las migraciones ya registradas. No se '
              'cambió nada.'
        : 'El esquema no coincide con la migración $migration. Ese archivo no '
              'cambió ni registró nada; los anteriores se conservan.';
    return '$summary\n${differences.map((d) => '  - $d').join('\n')}';
  }
}

/// Las tablas están en un esquema que `search_path` no pone primero.
class SchemaElsewhereException implements Exception {
  const SchemaElsewhereException(this.schema, this.current);

  final String schema;
  final String? current;

  @override
  String toString() =>
      'La base ya tiene tablas en el esquema "$schema", pero search_path pone '
      'primero ${current == null ? 'un esquema que no existe' : '"$current"'}: '
      'se crearían tablas vacías allí. No se cambió nada. Ajuste el '
      'search_path del usuario o de la base para que "$schema" vaya primero.';
}

typedef _Column = ({
  String type,
  bool notNull,
  String? fallback,
  String identity,
  String generated,
  String? collation,
});

class _Table {
  _Table(this.kind);

  final String kind;
  final columns = <String, _Column>{};

  /// Definición (sin nombre) y si está validada.
  final constraints = <String, bool>{};
  final indexes = <({String definition, bool usable, bool ownIndex})>[];

  /// Columnas que no admiten quedar vacías por su dominio.
  final requiredByDomain = <String>{};

  /// Características que cambian qué se guarda o quién lo ve.
  final traits = <String>{};

  bool hasIndex(String definition) =>
      indexes.any((i) => i.definition == definition);
}

/// Compara el esquema actual con el que producen las migraciones [upTo].
///
/// [later] son las siguientes: lo que ellas añaden se admite, pero no se exige.
/// La referencia se crea en un esquema temporal dentro de un punto de guarda que
/// siempre se revierte, así que no deja nada en la base.
Future<List<String>> compareSchema(
  TxSession tx, {
  required List<String> upTo,
  required List<String> later,
}) async {
  final target =
      (await tx.execute('SELECT current_schema()')).first[0]! as String;
  final actual = await _readSchema(tx, target);

  final scratch = 'nlp_ref_${Random.secure().nextInt(1 << 32)}';
  await tx.execute('SAVEPOINT reference_schema');
  await tx.execute('CREATE SCHEMA $scratch');
  // Cada lectura tiene su esquema primero en `search_path`: así PostgreSQL
  // escribe las definiciones sin prefijo y se pueden comparar.
  await tx.execute('SET LOCAL search_path TO $scratch');
  for (final sql in upTo) {
    await _run(tx, sql);
  }
  final expected = await _readSchema(tx, scratch);
  for (final sql in later) {
    await tx.execute('SAVEPOINT later_migration');
    try {
      await _run(tx, sql);
    } on ServerException {
      // Fallará cuando le toque; no impide comprobar las anteriores.
      await tx.execute('ROLLBACK TO SAVEPOINT later_migration');
      break;
    }
  }
  final full = await _readSchema(tx, scratch);
  // Deshace el esquema temporal y devuelve `search_path` a su valor.
  await tx.execute('ROLLBACK TO SAVEPOINT reference_schema');
  await tx.execute('RELEASE SAVEPOINT reference_schema');

  return _differences(expected: expected, full: full, actual: actual);
}

Future<void> _run(TxSession tx, String sql) =>
    tx.execute(sql, queryMode: QueryMode.simple, ignoreRows: true);

Future<Map<String, _Table>> _readSchema(TxSession tx, String schema) async {
  Future<Result> query(String sql) =>
      tx.execute(Sql.named(sql), parameters: {'schema': schema});

  final tables = <String, _Table>{};
  final columns = await query('''
    SELECT c.relname::text, c.relkind::text, a.attname::text,
           format_type(a.atttypid, a.atttypmod), a.attnotnull,
           pg_get_expr(d.adbin, d.adrelid),
           a.attidentity::text, a.attgenerated::text, co.collname::text,
           t.typnotnull AND t.typdefault IS NULL,
           c.relpersistence = 'u', c.relrowsecurity, c.relforcerowsecurity
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    JOIN pg_attribute a
      ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    JOIN pg_type t ON t.oid = a.atttypid
    LEFT JOIN pg_collation co ON co.oid = a.attcollation
    LEFT JOIN pg_attrdef d ON d.adrelid = c.oid AND d.adnum = a.attnum
    WHERE n.nspname = @schema AND c.relkind IN ('r', 'p', 'v', 'm', 'f')
  ''');
  for (final row in columns) {
    final table = tables.putIfAbsent(
      row[0]! as String,
      () => _Table(row[1]! as String),
    );
    table.columns[row[2]! as String] = (
      type: row[3]! as String,
      notNull: row[4]! as bool,
      fallback: row[5] as String?,
      identity: row[6]! as String,
      generated: row[7]! as String,
      collation: row[8] as String?,
    );
    if (row[9]! as bool) table.requiredByDomain.add(row[2]! as String);
    if (row[10]! as bool) table.traits.add('tabla UNLOGGED');
    if (row[11]! as bool) table.traits.add('seguridad por filas activada');
    if (row[12]! as bool) table.traits.add('seguridad por filas forzada');
  }

  // Reglas añadidas y comprobaciones internas (claves foráneas) desactivadas.
  final traits = await query('''
    SELECT c.relname::text, 'regla ' || r.rulename
    FROM pg_rewrite r
    JOIN pg_class c ON c.oid = r.ev_class
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = @schema AND r.rulename <> '_RETURN'
    UNION ALL
    SELECT c.relname::text,
           'comprobación desactivada de ' || pg_get_constraintdef(k.oid)
    FROM pg_trigger g
    JOIN pg_constraint k ON k.oid = g.tgconstraint
    JOIN pg_class c ON c.oid = g.tgrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = @schema AND g.tgisinternal AND g.tgenabled IN ('D', 'R')
  ''');
  for (final row in traits) {
    tables[row[0]! as String]?.traits.add(row[1]! as String);
  }

  final constraints = await query('''
    SELECT c.relname::text, pg_get_constraintdef(k.oid), k.convalidated
    FROM pg_constraint k
    JOIN pg_class c ON c.oid = k.conrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = @schema AND k.contype IN ('p', 'f', 'u', 'c', 'x')
  ''');
  for (final row in constraints) {
    final table = tables[row[0]! as String];
    if (table == null) continue;
    final definition = (row[1]! as String).replaceFirst(
      RegExp(r' NOT VALID$'),
      '',
    );
    final validated = row[2]! as bool;
    table.constraints[definition] =
        validated || (table.constraints[definition] ?? false);
  }

  final indexes = await query('''
    SELECT c.relname::text, pg_get_indexdef(x.indexrelid),
           x.indisvalid AND x.indisready,
           NOT EXISTS (
             SELECT 1 FROM pg_constraint k
             WHERE k.conindid = x.indexrelid AND k.conrelid = x.indrelid)
    FROM pg_index x
    JOIN pg_class c ON c.oid = x.indrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = @schema
  ''');
  for (final row in indexes) {
    tables[row[0]! as String]?.indexes.add((
      // Sin el nombre del índice ni el de la tabla: solo lo que hace.
      definition: (row[1]! as String).replaceFirstMapped(
        RegExp(r'^CREATE (UNIQUE )?INDEX .+? ON .+? USING '),
        (m) => '${m[1] ?? ''}USING ',
      ),
      usable: row[2]! as bool,
      ownIndex: row[3]! as bool,
    ));
  }
  return tables;
}

List<String> _differences({
  required Map<String, _Table> expected,
  required Map<String, _Table> full,
  required Map<String, _Table> actual,
}) {
  final found = <String>[];
  for (final MapEntry(key: name, value: table) in expected.entries) {
    final complete = full[name];
    if (complete == null) continue; // Una migración posterior la elimina.
    final real = actual[name];
    if (real == null) {
      found.add('falta la tabla $name');
      continue;
    }
    if (real.kind != 'r' && real.kind != 'p') {
      found.add('$name existe pero no es una tabla');
      continue;
    }

    for (final MapEntry(key: column, value: wanted) in table.columns.entries) {
      if (!complete.columns.containsKey(column)) continue;
      final current = real.columns[column];
      if (current == null) {
        found.add('$name: falta la columna $column');
      } else if (current != wanted && current != complete.columns[column]) {
        found.add(
          '$name.$column: se esperaba ${_describe(wanted)} y es '
          '${_describe(current)}',
        );
      }
    }
    for (final definition in table.constraints.keys) {
      if (!complete.constraints.containsKey(definition)) continue;
      final validated = real.constraints[definition];
      if (validated == null) {
        found.add('$name: falta la restricción $definition');
      } else if (!validated) {
        found.add('$name: restricción sin validar (NOT VALID) $definition');
      }
    }
    for (final index in table.indexes.where((i) => i.ownIndex)) {
      if (!complete.hasIndex(index.definition)) continue;
      if (!real.indexes.any(
        (i) => i.definition == index.definition && i.usable,
      )) {
        found.add('$name: falta el índice o no es válido: ${index.definition}');
      }
    }

    // De más: solo importa lo que puede hacer rechazar escrituras válidas.
    for (final MapEntry(key: column, value: extra) in real.columns.entries) {
      if (table.columns.containsKey(column) ||
          complete.columns.containsKey(column)) {
        continue;
      }
      if ((extra.notNull || real.requiredByDomain.contains(column)) &&
          extra.fallback == null &&
          extra.identity.isEmpty &&
          extra.generated.isEmpty) {
        found.add(
          '$name: columna adicional obligatoria sin valor por defecto: $column',
        );
      }
    }
    for (final trait in real.traits) {
      if (!table.traits.contains(trait) && !complete.traits.contains(trait)) {
        found.add('$name: $trait');
      }
    }
    for (final definition in real.constraints.keys) {
      if (!table.constraints.containsKey(definition) &&
          !complete.constraints.containsKey(definition)) {
        found.add('$name: restricción adicional $definition');
      }
    }
    for (final index in real.indexes) {
      if (index.ownIndex &&
          index.definition.startsWith('UNIQUE ') &&
          !table.hasIndex(index.definition) &&
          !complete.hasIndex(index.definition)) {
        found.add('$name: índice único adicional ${index.definition}');
      }
    }
  }
  return found;
}

String _describe(_Column column) => [
  column.type,
  if (column.notNull) 'NOT NULL',
  if (column.fallback != null) 'DEFAULT ${column.fallback}',
  if (column.identity.isNotEmpty) 'identidad',
  if (column.generated.isNotEmpty) 'generada',
  if (column.collation != null && column.collation != 'default')
    'COLLATE ${column.collation}',
].join(' ');
