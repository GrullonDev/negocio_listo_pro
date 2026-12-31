import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:backend/src/database/schema_check.dart';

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
///
/// Antes de registrar un archivo comprueba que el esquema resultante sea el
/// esperado: `IF NOT EXISTS` deja pasar tablas anteriores distintas. Para ello
/// necesita permiso de crear esquemas en la base.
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

      final scripts = {
        for (final file in files)
          // Git en Windows puede cambiar los finales de línea: no cuentan.
          _name(file): file.readAsStringSync().replaceAll('\r\n', '\n'),
      };
      final recorded = {
        for (final row
            in await connection.execute('SELECT version FROM schema_migrations'))
          row[0]! as String,
      };

      for (final MapEntry(key: version, value: sql) in scripts.entries) {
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

        if (!includeDemoData && _isDemo(version)) {
          skippedDemo.add(version);
          continue;
        }

        await connection.runTx((tx) async {
          await tx.execute(
            _body(sql),
            queryMode: QueryMode.simple,
            ignoreRows: true,
          );
          final differences = await _verify(
            tx,
            scripts,
            (other) =>
                recorded.contains(other) || other.compareTo(version) <= 0,
          );
          if (differences.isNotEmpty) {
            throw SchemaMismatchException(version, differences);
          }
          await tx.execute(
            Sql.named(
              'INSERT INTO schema_migrations (version, checksum) '
              'VALUES (@version, md5(@sql))',
            ),
            parameters: {'version': version, 'sql': sql},
          );
        });
        applied.add(version);
        recorded.add(version);
      }

      // Sin nada pendiente, revisa lo ya registrado: una versión anterior pudo
      // registrar un esquema distinto. La transacción no deja cambios.
      if (applied.isEmpty && recorded.isNotEmpty) {
        final differences = await connection.runTx((tx) async {
          final found = await _verify(tx, scripts, recorded.contains);
          await tx.rollback();
          return found;
        });
        if (differences.isNotEmpty) {
          throw SchemaMismatchException(null, differences);
        }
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

  /// Compara con los archivos que cumplen [isIncluded]; los demás solo se
  /// admiten. Los datos demo nunca se ejecutan en la referencia.
  static Future<List<String>> _verify(
    TxSession tx,
    Map<String, String> scripts,
    bool Function(String version) isIncluded,
  ) {
    final schema = scripts.keys.where((version) => !_isDemo(version));
    return compareSchema(
      tx,
      upTo: [
        for (final version in schema.where(isIncluded)) _body(scripts[version]!),
      ],
      later: [
        for (final version in schema.where((v) => !isIncluded(v)))
          _body(scripts[version]!),
      ],
    );
  }

  static bool _isDemo(String version) => version.endsWith('_seed_demo.sql');

  static String _body(String sql) => sql.replaceAll(_transactionStatement, '');

  static String _name(File file) => file.uri.pathSegments.last;
}
