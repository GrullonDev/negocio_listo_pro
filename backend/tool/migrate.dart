import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:backend/src/config/env.dart';
import 'package:backend/src/database/migrator.dart';

/// Ejecutar desde `backend/`:
///
///     dart run tool/migrate.dart              # esquema y datos de referencia
///     dart run tool/migrate.dart --seed-demo  # además, datos demo
Future<void> main(List<String> args) async {
  Env.load();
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

    stdout.writeln('Base: ${Env.databaseName}');
    for (final version in report.alreadyApplied) {
      stdout.writeln('  ya aplicada  $version');
    }
    for (final version in report.applied) {
      stdout.writeln('  aplicada     $version');
    }
    for (final version in report.skippedDemo) {
      stdout.writeln('  omitida      $version (demo; use --seed-demo)');
    }
  } finally {
    await connection.close();
  }
}
