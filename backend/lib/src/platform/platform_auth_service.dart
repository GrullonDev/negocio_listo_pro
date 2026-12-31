import 'package:postgres/postgres.dart';

import 'package:backend/src/auth/password_service.dart';
import 'package:backend/src/database/database.dart';
import 'package:backend/src/platform/platform_admin_policy.dart';
import 'package:backend/src/platform/platform_jwt.dart';

class PlatformAuthService {
  const PlatformAuthService();

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) async {
    final results = await Database.pool.execute(
      Sql.named('''
        SELECT id, name, email, password_hash, role, is_active, must_change_password
        FROM platform_users
        WHERE LOWER(email) = LOWER(@email)
      '''),
      parameters: {'email': email},
    );

    if (results.isEmpty) return {};

    final row = results.first;
    final isActive = row[5] as bool;
    if (!isActive) return {};

    if (!_accepts(password, row[3] as String)) return {};

    final userId = row[0] as String;
    final role = row[4] as String;

    return {
      'user': {
        'id': userId,
        'name': row[1],
        'email': row[2],
        'role': role,
        'must_change_password': row[6],
      },
      'access_token': PlatformJwt.generateAccessToken(userId, role),
    };
  }

  /// Si [password] es la de [storedHash] y no es una de las publicadas.
  static bool _accepts(String password, String storedHash) {
    // Antes de comprobar la contraseña: ni la respuesta ni el tiempo confirman
    // que una contraseña publicada es la de esta cuenta.
    final disclosed = PlatformAdminPolicy.isDisclosed(password);
    if (!PasswordService.verify(password, storedHash)) return false;
    if (disclosed) {
      // ignore: avoid_print
      print(
        'Operación de plataforma rechazada: la cuenta conserva una contraseña '
        'publicada. Cámbiela con tool/platform_admin.dart reset-password.',
      );
    }
    return !disclosed;
  }

  Future<Map<String, dynamic>?> getMe(String userId) async {
    final results = await Database.pool.execute(
      Sql.named('''
        SELECT id, name, email, role, is_active, must_change_password, created_at
        FROM platform_users WHERE id = @id
      '''),
      parameters: {'id': userId},
    );
    if (results.isEmpty) return null;
    final row = results.first;
    return {
      'id': row[0],
      'name': row[1],
      'email': row[2],
      'role': row[3],
      'is_active': row[4],
      'must_change_password': row[5],
      'created_at': (row[6] as DateTime).toIso8601String(),
    };
  }

  /// Devuelve `false` si [currentPassword] no es la actual o es una publicada:
  /// un token anterior no puede sustituir a la recuperación autorizada. Lanza
  /// [PlatformAdminException] si [newPassword] no es aceptable.
  Future<bool> changePassword({
    required String userId,
    required String currentPassword,
    required String newPassword,
  }) async {
    final results = await Database.pool.execute(
      Sql.named('SELECT password_hash, email FROM platform_users WHERE id = @id'),
      parameters: {'id': userId},
    );
    if (results.isEmpty) return false;

    final storedHash = results.first[0] as String;
    if (!_accepts(currentPassword, storedHash)) return false;

    if (newPassword == currentPassword) {
      throw const PlatformAdminException(
        'La contraseña nueva debe ser distinta de la actual.',
      );
    }
    final newHash = PasswordService.hash(
      PlatformAdminPolicy.validatePassword(
        newPassword,
        email: results.first[1]! as String,
      ),
    );
    // Si alguien recuperó la cuenta entretanto, la contraseña comprobada ya no
    // es la actual y este cambio no debe pisar el suyo.
    final updated = await Database.pool.execute(
      Sql.named('''
        UPDATE platform_users
        SET password_hash = @hash, must_change_password = false, updated_at = now()
        WHERE id = @id AND password_hash = @current
      '''),
      parameters: {'id': userId, 'hash': newHash, 'current': storedHash},
    );
    return updated.affectedRows == 1;
  }
}
