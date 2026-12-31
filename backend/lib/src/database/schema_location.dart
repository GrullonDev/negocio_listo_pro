import 'package:postgres/postgres.dart';

import 'package:backend/src/database/schema_check.dart';

/// Esquema donde se trabaja (el primero de `search_path`) y nombre completo de
/// su `schema_migrations`. Con el nombre completo no la suplanta otra de otro
/// esquema ni una temporal.
Future<({String name, String registry})> currentSchema(Session session) async {
  final row = (await session.execute(
    'SELECT current_schema()::text, '
    "quote_ident(current_schema()) || '.schema_migrations'",
  )).first;
  final name = row[0] as String?;
  if (name == null) {
    throw StateError(
      'search_path no apunta a ningún esquema existente. No se cambió nada.',
    );
  }
  return (name: name, registry: row[1]! as String);
}

/// Indica si los datos están en un esquema distinto del primero de
/// `search_path`, que es donde se crearía o se usaría todo. Un esquema tiene la
/// base de la app si tiene las tablas `tenants` y `users`. Solo consulta.
Future<SchemaElsewhereException?> findSchemaElsewhere(Session session) async {
  final rows = await session.execute('''
    SELECT n.nspname::text,
           n.nspname IS NOT DISTINCT FROM current_schema(),
           current_schema()::text,
           format('%I.tenants', n.nspname),
           has_schema_privilege(n.oid, 'USAGE')
             AND has_table_privilege(t.oid, 'SELECT')
    FROM pg_namespace n
    JOIN pg_class t ON t.relnamespace = n.oid
      AND t.relname = 'tenants' AND t.relkind IN ('r', 'p')
    JOIN pg_class u ON u.relnamespace = n.oid
      AND u.relname = 'users' AND u.relkind IN ('r', 'p')
    WHERE n.nspname <> 'information_schema' AND n.nspname !~ '^pg_'
    ORDER BY 1
  ''');
  final others = rows.where((row) => !(row[1]! as bool)).toList();
  if (others.isEmpty) return null;

  final current = rows.where((row) => row[1]! as bool).firstOrNull;
  if (current == null) {
    final path = await session.execute('SELECT current_schema()::text');
    return SchemaElsewhereException(
      others.first[0]! as String,
      path.first[0] as String?,
    );
  }

  // Con las tablas en los dos, solo delata un problema que aquí no haya
  // negocios y en el otro sí: una versión anterior pudo dejarlo así.
  Future<bool> hasRows(ResultRow row) async =>
      (await session.execute(
            'SELECT EXISTS (SELECT 1 FROM ${row[3]! as String})',
          )).first[0]!
          as bool;
  if (!(current[4]! as bool) || await hasRows(current)) return null;
  for (final other in others.where((row) => row[4]! as bool)) {
    if (await hasRows(other)) {
      return SchemaElsewhereException(
        other[0]! as String,
        current[0]! as String,
        currentIsEmpty: true,
      );
    }
  }
  return null;
}
