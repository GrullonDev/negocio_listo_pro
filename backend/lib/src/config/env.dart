import 'dart:io';

import 'package:dotenv/dotenv.dart';

import 'package:backend/src/config/jwt_secret_policy.dart';

class Env {
  Env._();

  static late DotEnv _dotenv;

  static void load() {
    _dotenv = DotEnv();
    final envFile = File('.env');
    if (envFile.existsSync()) {
      _dotenv.load(['.env']);
    }
    // Las variables reales del entorno tienen prioridad sobre `.env`.
    _dotenv.addAll(Platform.environment);
  }

  /// Destino que las herramientas de `tool/` exigen de forma explícita: no usan
  /// los valores de reserva. Devuelve qué está mal, sin mostrar valores, o
  /// `null` si se puede conectar.
  static String? get databaseTargetProblem {
    final missing = const ['DATABASE_HOST', 'DATABASE_PORT', 'DATABASE_NAME']
        .where((name) => (_dotenv[name] ?? '').trim().isEmpty)
        .toList();
    if (missing.isNotEmpty) {
      return 'Falta ${missing.join(' y ')} en backend/.env o en el entorno.';
    }
    final port = int.tryParse(_dotenv['DATABASE_PORT']!);
    if (port == null || port < 1 || port > 65535) {
      return 'DATABASE_PORT no es un número de puerto válido.';
    }
    return null;
  }

  /// Destino para mostrar: sin usuario ni contraseña.
  static String get databaseTarget =>
      '$databaseName en $databaseHost:$databasePort';

  static String get databaseHost => _dotenv['DATABASE_HOST'] ?? 'localhost';

  static int get databasePort => int.parse(_dotenv['DATABASE_PORT'] ?? '5432');

  static String get databaseName =>
      _dotenv['DATABASE_NAME'] ?? 'negociolisto_dev';

  static String get databaseUser => _dotenv['DATABASE_USER'] ?? 'negociolisto';

  static String get databasePassword => _dotenv['DATABASE_PASSWORD'] ?? '';

  /// Secreto que firma las sesiones de negocio y de plataforma. No tiene valor
  /// de reserva: lanza [InsecureConfigurationException] si no es aceptable.
  static String get jwtSecret =>
      JwtSecretPolicy.validate(_dotenv[JwtSecretPolicy.variable]);

  /// Comprueba lo imprescindible para atender peticiones. Se llama antes de
  /// abrir el puerto; `tool/migrate.dart` no firma sesiones y no lo necesita.
  static void validateServerSecurity() {
    jwtSecret;
  }

  static int get jwtAccessExpiryMinutes =>
      int.parse(_dotenv['JWT_ACCESS_EXPIRY_MINUTES'] ?? '15');

  static int get jwtRefreshExpiryDays =>
      int.parse(_dotenv['JWT_REFRESH_EXPIRY_DAYS'] ?? '7');

  static int get port => int.parse(_dotenv['PORT'] ?? '8080');

  /// Variables del alta automática de administradores, ya retirada, que siguen
  /// definidas. Nada las usa.
  static List<String> get retiredAdminVariables => const [
        'BOOTSTRAP_SUPER_ADMIN',
        'SUPER_ADMIN_NAME',
        'SUPER_ADMIN_EMAIL',
        'SUPER_ADMIN_PASSWORD',
      ].where(_dotenv.isDefined).toList();
}
