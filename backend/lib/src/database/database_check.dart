import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:backend/src/database/schema_check.dart';
import 'package:backend/src/database/schema_location.dart';

enum MigrationState { recorded, pending, changed }

class DatabaseStatus {
  const DatabaseStatus({
    required this.serverVersion,
    required this.database,
    required this.schema,
    required this.warning,
    required this.hasRegistry,
    required this.migrations,
  });

  final String serverVersion;
  final String database;

  /// Primer esquema de `search_path`: el único que se consulta.
  final String schema;

  /// Los datos parecen estar en otro esquema.
  final SchemaElsewhereException? warning;

  /// Si [schema] tiene la tabla `schema_migrations`.
  final bool hasRegistry;
  final Map<String, MigrationState> migrations;
}

/// Consulta el estado de la base sin escribir nada.
///
/// Deja la sesión de [connection] en solo lectura: PostgreSQL rechaza cualquier
/// escritura posterior.
Future<DatabaseStatus> checkDatabase(
  Connection connection,
  Directory directory,
) async {
  await connection.execute(
    'SET SESSION CHARACTERISTICS AS TRANSACTION READ ONLY',
  );
  final warning = await findSchemaElsewhere(connection);
  // Falla con un mensaje claro si no hay esquema.
  final (:name, :registry) = await currentSchema(connection);
  final row = (await connection.execute(
    Sql.named(
      "SELECT current_setting('server_version'), current_database(), "
      'to_regclass(@registry) IS NOT NULL',
    ),
    parameters: {'registry': registry},
  )).first;
  final hasRegistry = row[2]! as bool;

  final files =
      directory
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.sql'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  final migrations = <String, MigrationState>{};
  for (final file in files) {
    final version = file.uri.pathSegments.last;
    var state = MigrationState.pending;
    if (hasRegistry) {
      final found = await connection.execute(
        Sql.named(
          'SELECT checksum = md5(@sql) FROM $registry '
          'WHERE version = @version',
        ),
        parameters: {
          'sql': file.readAsStringSync().replaceAll('\r\n', '\n'),
          'version': version,
        },
      );
      if (found.isNotEmpty) {
        state = found.first[0] == true
            ? MigrationState.recorded
            : MigrationState.changed;
      }
    }
    migrations[version] = state;
  }
  return DatabaseStatus(
    serverVersion: row[0]! as String,
    database: row[1]! as String,
    schema: name,
    warning: warning,
    hasRegistry: hasRegistry,
    migrations: migrations,
  );
}
