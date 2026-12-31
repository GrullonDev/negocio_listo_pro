import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:backend/src/config/env.dart';
import 'package:backend/src/database/migrator.dart';
import 'package:backend/src/database/schema_check.dart';

/// Ejecutar desde `backend/`:
///
///     dart run tool/migrate.dart              # esquema y datos de referencia
///     dart run tool/migrate.dart --seed-demo  # además, datos demo
Future<void> main(List<String> args) async {
  Env.load();
  final missing = Env.missingDatabaseTarget;
  if (missing.isNotEmpty) {
    stderr.writeln(
      'Falta ${missing.join(' y ')} en backend/.env o en el entorno. No se '
      'conectó ni se cambió nada.',
    );
    exitCode = 78; // EX_CONFIG
    return;
  }
  // Antes de escribir nada, para poder detenerse si no es la base esperada.
  stdout.writeln('Base: ${Env.databaseName} en ${Env.databaseHost}');
  final connection = await Connection.open(
    Endpoint(
      host: Env.databaseHost,
      port: Env.databasePort,
      database: Env.databaseName,
      username: Env.databaseUser,
      password: Env.databasePassword,
    ),
    settings: const ConnectionSettings(sslMode: SslMode.disable),
  );

  try {
    final report = await Migrator(
      directory: Directory('migrations'),
      includeDemoData: args.contains('--seed-demo'),
    ).run(connection);

    for (final version in report.alreadyApplied) {
      stdout.writeln('  ya aplicada  $version');
    }
    for (final version in report.applied) {
      stdout.writeln('  aplicada     $version');
    }
    for (final version in report.skippedDemo) {
      stdout.writeln('  omitida      $version (demo; use --seed-demo)');
    }
  } on SchemaMismatchException catch (error) {
    stderr.writeln(error);
    exitCode = 1;
  } finally {
    await connection.close();
  }
}
