import 'dart:io';

import 'package:postgres/postgres.dart';

/// Resultado de una ejecución del migrador.
class MigrationReport {
  const MigrationReport({
    required this.applied,
    required this.alreadyApplied,
    required this.skippedDemo,
  });

  final List<String> applied;
  final List<String> alreadyApplied;
  final List<String> skippedDemo;
}

/// Aplica en orden los `.sql` de `migrations/` y los registra en
/// `schema_migrations`.
///
/// Cada archivo y su registro van en una sola transacción: o queda completo o
/// no queda. No borra ni recrea nada.
class Migrator {
  const Migrator({required this.directory, this.includeDemoData = false});

  final Directory directory;

  /// Los archivos `*_seed_demo.sql` solo se aplican si es `true`.
  final bool includeDemoData;

  /// Clave del bloqueo que impide dos migraciones simultáneas.
  static const _lockKey = 727001;

  static final _transactionStatement = RegExp(
    r'^[ \t]*(BEGIN|COMMIT)[ \t]*;[ \t]*$',
    multiLine: true,
    caseSensitive: false,
  );

  Future<MigrationReport> run(Connection connection) async {
    final files = directory
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.sql'))
        .toList()
      ..sort((a, b) => _name(a).compareTo(_name(b)));
    if (files.isEmpty) {
      throw StateError('No hay migraciones en ${directory.path}');
    }

    final applied = <String>[];
    final alreadyApplied = <String>[];
    final skippedDemo = <String>[];

    await connection.execute('SELECT pg_advisory_lock($_lockKey)');
    try {
      await connection.execute('''
        CREATE TABLE IF NOT EXISTS schema_migrations (
          version    TEXT PRIMARY KEY,
          checksum   TEXT NOT NULL,
          applied_at TIMESTAMPTZ NOT NULL DEFAULT now()
        )
      ''');

      for (final file in files) {
        final version = _name(file);
        // Git en Windows puede cambiar los finales de línea: no cuentan.
        final sql = file.readAsStringSync().replaceAll('\r\n', '\n');

        final previous = await connection.execute(
          Sql.named(
            'SELECT checksum = md5(@sql) FROM schema_migrations '
            'WHERE version = @version',
          ),
          parameters: {'sql': sql, 'version': version},
        );
        if (previous.isNotEmpty) {
          if (previous.first[0] != true) {
            throw StateError(
              'La migración $version cambió después de aplicarse. '
              'Cree una migración nueva en lugar de editarla.',
            );
          }
          alreadyApplied.add(version);
          continue;
        }

        if (!includeDemoData && version.endsWith('_seed_demo.sql')) {
          skippedDemo.add(version);
          continue;
        }

        await connection.runTx((tx) async {
          await tx.execute(
            sql.replaceAll(_transactionStatement, ''),
            queryMode: QueryMode.simple,
            ignoreRows: true,
          );
          await tx.execute(
            Sql.named(
              'INSERT INTO schema_migrations (version, checksum) '
              'VALUES (@version, md5(@sql))',
            ),
            parameters: {'version': version, 'sql': sql},
          );
        });
        applied.add(version);
      }
    } finally {
      await connection.execute('SELECT pg_advisory_unlock($_lockKey)');
    }

    return MigrationReport(
      applied: applied,
      alreadyApplied: alreadyApplied,
      skippedDemo: skippedDemo,
    );
  }

  static String _name(File file) => file.uri.pathSegments.last;
}
