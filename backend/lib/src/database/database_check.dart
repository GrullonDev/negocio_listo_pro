import 'dart:io';

import 'package:postgres/postgres.dart';

enum MigrationState { recorded, pending, changed }

class DatabaseStatus {
  const DatabaseStatus({
    required this.serverVersion,
    required this.database,
    required this.hasRegistry,
    required this.migrations,
  });

  final String serverVersion;
  final String database;

  /// Si existe la tabla `schema_migrations`.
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
  final row = (await connection.execute(
    "SELECT current_setting('server_version'), current_database(), "
    "to_regclass('schema_migrations') IS NOT NULL",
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
          'SELECT checksum = md5(@sql) FROM schema_migrations '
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
    hasRegistry: hasRegistry,
    migrations: migrations,
  );
}
