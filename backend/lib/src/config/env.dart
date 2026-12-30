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

  static bool get bootstrapSuperAdmin =>
      (_dotenv['BOOTSTRAP_SUPER_ADMIN'] ?? 'true').toLowerCase() == 'true';

  static String get superAdminName =>
      _dotenv['SUPER_ADMIN_NAME'] ?? 'Global Administrator';

  static String get superAdminEmail =>
      _dotenv['SUPER_ADMIN_EMAIL'] ?? 'admin@admin.com';

  static String? get superAdminPassword =>
      _dotenv['SUPER_ADMIN_PASSWORD'] ?? 'admin123';
}
