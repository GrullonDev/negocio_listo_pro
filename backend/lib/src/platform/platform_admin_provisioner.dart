import 'package:postgres/postgres.dart';

import 'package:backend/src/auth/password_service.dart';
import 'package:backend/src/platform/platform_admin_policy.dart';

/// Alta y recuperación de administradores de plataforma.
///
/// Solo lo usa `tool/platform_admin.dart`, ejecutado por quien opera el
/// servidor. El servidor nunca crea ni modifica administradores por su cuenta.
class PlatformAdminProvisioner {
  const PlatformAdminProvisioner(this._connection);

  final Connection _connection;

  /// Crea el primer administrador. Se niega si ya hay alguno, aunque esté
  /// desactivado: esa cuenta se recupera, no se reemplaza.
  Future<void> createFirst({
    required String? name,
    required String? email,
    required String? password,
  }) async {
    final validName = PlatformAdminPolicy.validateName(name);
    final validEmail = PlatformAdminPolicy.normalizeEmail(email);
    final hash = PasswordService.hash(
      PlatformAdminPolicy.validatePassword(password, email: validEmail),
    );

    await _connection.runTx((tx) async {
      // Dos altas simultáneas se ejecutan una detrás de otra.
      await tx.execute('LOCK TABLE platform_users IN SHARE ROW EXCLUSIVE MODE');
      final existing = await tx.execute('SELECT 1 FROM platform_users LIMIT 1');
      if (existing.isNotEmpty) {
        throw const PlatformAdminException(
          'Ya existe un administrador de plataforma. No se ha cambiado nada.',
        );
      }
      final created = await tx.execute(
        Sql.named('''
          INSERT INTO platform_users (name, email, password_hash, role)
          VALUES (@name, @email, @hash, 'super_admin')
          RETURNING id
        '''),
        parameters: {'name': validName, 'email': validEmail, 'hash': hash},
      );
      await _audit(tx, created.first[0]! as String, 'provision_platform_admin');
    });
  }

  /// Cambia la contraseña de la cuenta con ese [id] o, si es nulo, [email].
  ///
  /// No cambia si está activa, y lo devuelve: una cuenta desactivada recibe la
  /// contraseña nueva antes de que alguien decida reactivarla.
  Future<bool> resetPassword({
    String? id,
    String? email,
    required String? password,
  }) async {
    final column = id == null ? 'lower(btrim(email))' : 'id::text';
    final value = id == null
        ? PlatformAdminPolicy.lookupEmail(email)
        : id.trim().toLowerCase();

    return _connection.runTx((tx) async {
      final matches = await tx.execute(
        Sql.named('''
          SELECT id, is_active, email FROM platform_users
          WHERE $column = @value
          FOR UPDATE
        '''),
        parameters: {'value': value},
      );
      if (matches.isEmpty) {
        throw const PlatformAdminException(
          'No hay ningún administrador con esos datos.',
        );
      }
      if (matches.length > 1) {
        throw const PlatformAdminException(
          'Hay varios administradores con ese correo: indique --id. '
          'No se ha cambiado nada.',
        );
      }
      final [accountId as String, active as bool, storedEmail as String] =
          matches.first;
      final hash = PasswordService.hash(
        PlatformAdminPolicy.validatePassword(password, email: storedEmail),
      );
      await tx.execute(
        Sql.named('''
          UPDATE platform_users
          SET password_hash = @hash, must_change_password = false,
              updated_at = now()
          WHERE id = @id
        '''),
        parameters: {'id': accountId, 'hash': hash},
      );
      await _audit(tx, accountId, 'reset_platform_admin_password');
      return active;
    });
  }

  Future<void> _audit(TxSession tx, String adminId, String action) =>
      tx.execute(
        Sql.named('''
          INSERT INTO platform_audit_logs
            (actor_id, action, target_type, target_id, metadata)
          VALUES (@id, @action, 'platform_user', @target,
                  '{"source": "tool/platform_admin.dart"}'::jsonb)
        '''),
        parameters: {'id': adminId, 'action': action, 'target': adminId},
      );
}
