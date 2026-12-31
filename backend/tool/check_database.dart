import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:backend/src/config/env.dart';
import 'package:backend/src/database/database_check.dart';

/// Comprueba la conexión y el estado de las migraciones sin escribir nada.
/// Ejecutar desde `backend/`:
///
///     dart run tool/check_database.dart
Future<void> main() async {
  Env.load();
  final missing = Env.missingDatabaseTarget;
  if (missing.isNotEmpty) {
    stderr.writeln(
      'Falta ${missing.join(' y ')} en backend/.env o en el entorno. No se '
      'conectó.',
    );
    exitCode = 78; // EX_CONFIG
    return;
  }

  Connection? connection;
  try {
    connection = await Connection.open(
      Endpoint(
        host: Env.databaseHost,
        port: Env.databasePort,
        database: Env.databaseName,
        username: Env.databaseUser,
        password: Env.databasePassword,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    final status = await checkDatabase(connection, Directory('migrations'));
    stdout
      ..writeln('Conexión correcta (solo lectura).')
      ..writeln('  PostgreSQL ${status.serverVersion}')
      ..writeln('  Base: ${status.database} en ${Env.databaseHost}');
    if (!status.hasRegistry) {
      stdout.writeln('  No existe schema_migrations: nada registrado todavía.');
    }
    for (final MapEntry(key: version, value: state)
        in status.migrations.entries) {
      final label = switch (state) {
        MigrationState.recorded => 'registrada',
        MigrationState.pending => 'pendiente ',
        MigrationState.changed => 'modificada',
      };
      stdout.writeln('  $label  $version');
    }
  } on Exception catch (error) {
    // Sin el detalle: podría incluir datos de la conexión.
    final code = error is ServerException ? ', código ${error.code}' : '';
    stderr.writeln('No se pudo comprobar (${error.runtimeType}$code).');
    exitCode = 1;
  } finally {
    await connection?.close();
  }
}
