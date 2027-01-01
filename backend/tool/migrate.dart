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
  final problem = Env.databaseTargetProblem;
  if (problem != null) {
    stderr.writeln('$problem No se conectó ni se cambió nada.');
    exitCode = 78; // EX_CONFIG
    return;
  }
  // Antes de escribir nada, para poder detenerse si no es la base esperada.
  stdout.writeln('Base: ${Env.databaseTarget}');
  Connection? connection;
  String? failing;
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
    final report = await Migrator(
      directory: Directory('migrations'),
      includeDemoData: args.contains('--seed-demo'),
      onMigration: (version) => failing = version,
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
    _fail('$error');
  } on SchemaElsewhereException catch (error) {
    _fail('$error');
  } on StateError catch (error) {
    // Mensajes propios del migrador: solo nombran archivos.
    _fail(error.message);
  } on ServerException catch (error) {
    // Sin el texto del servidor: puede incluir el usuario o datos de filas.
    final what = connection == null
        ? 'No se pudo conectar'
        : failing == null
        ? 'No se pudo migrar'
        : 'Falló la migración $failing';
    final kept = failing == null
        ? ''
        : ' Ese archivo no cambió ni registró nada; los anteriores se '
              'conservan.';
    final hint = error.code == '42501'
        ? ' El usuario necesita permiso CREATE en la base y ser dueño de las '
              'tablas.'
        : '';
    _fail('$what (SQLSTATE ${error.code}).$kept$hint');
  } on Exception catch (error) {
    _fail(
      'No se pudo ${connection == null ? 'conectar' : 'migrar'} '
      '(${error.runtimeType}). Compruebe el estado con '
      'tool/check_database.dart.',
    );
  } finally {
    await connection?.close();
  }
}

void _fail(String message) {
  stderr.writeln(message);
  exitCode = 1;
}
