import 'dart:io';
import 'dart:math';

import 'package:dotenv/dotenv.dart';
import 'package:postgres/postgres.dart';

/// Base de datos desechable para pruebas de integración.
///
/// Toma el servidor y el usuario de `backend/.env` (o del entorno), pero nunca
/// usa la base de desarrollo para datos: crea una propia con el prefijo
/// [prefix] y solo borra esa.
class TestDatabase {
  TestDatabase._(this.name, this._settings);

  static const prefix = 'negociolisto_test_';

  final String name;
  final Map<String, String> _settings;

  static Map<String, String> _readSettings() {
    final env = DotEnv(quiet: true);
    if (File('.env').existsSync()) env.load(['.env']);
    env.addAll(Platform.environment);
    String need(String key) {
      final value = env[key];
      if (value == null || value.isEmpty) {
        throw StateError(
          'Falta $key. Las pruebas de integración necesitan backend/.env y '
          'PostgreSQL en marcha (ver backend/README.md).',
        );
      }
      return value;
    }

    // Las pruebas crean y borran bases: nunca contra un servidor remoto.
    final host = env['DATABASE_HOST'] ?? '127.0.0.1';
    if (!const {'127.0.0.1', 'localhost', '::1'}.contains(host)) {
      throw StateError(
        'Las pruebas de integración solo se ejecutan contra un PostgreSQL '
        'local; DATABASE_HOST apunta a otro equipo.',
      );
    }

    return {
      'DATABASE_HOST': host,
      'DATABASE_PORT': env['DATABASE_PORT'] ?? '5432',
      'DATABASE_NAME': need('DATABASE_NAME'),
      'DATABASE_USER': need('DATABASE_USER'),
      'DATABASE_PASSWORD': need('DATABASE_PASSWORD'),
    };
  }

  /// Reserva un nombre sin crear todavía la base.
  factory TestDatabase.reserve() {
    final suffix = '${DateTime.now().millisecondsSinceEpoch}_'
        '${Random.secure().nextInt(1 << 32)}';
    return TestDatabase._('$prefix$suffix', _readSettings());
  }

  /// Variables para que un proceso del backend use esta base.
  Map<String, String> get environment => {..._settings, 'DATABASE_NAME': name};

  String get password => _settings['DATABASE_PASSWORD']!;

  Future<Connection> _open(String database) => Connection.open(
        Endpoint(
          host: _settings['DATABASE_HOST']!,
          port: int.parse(_settings['DATABASE_PORT']!),
          database: database,
          username: _settings['DATABASE_USER'],
          password: password,
        ),
        settings: const ConnectionSettings(sslMode: SslMode.disable),
      );

  /// Conexión a la base de pruebas.
  Future<Connection> connect() => _open(name);

  Future<void> create() => _admin('CREATE DATABASE "$name"');

  Future<void> drop() async {
    if (!name.startsWith(prefix)) {
      throw StateError('Se rechaza borrar "$name": no es una base de pruebas.');
    }
    await _admin('DROP DATABASE IF EXISTS "$name" WITH (FORCE)');
  }

  Future<void> _admin(String statement) async {
    final admin = await _open(_settings['DATABASE_NAME']!);
    try {
      await admin.execute(statement);
    } finally {
      await admin.close();
    }
  }
}
