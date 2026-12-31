import 'dart:convert';

import 'package:backend/src/auth/password_service.dart';

/// Los datos o el estado no permiten la operación sobre un administrador.
///
/// El mensaje indica el motivo, nunca el valor recibido.
class PlatformAdminException implements Exception {
  const PlatformAdminException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Requisitos de los datos de un administrador de plataforma.
class PlatformAdminPolicy {
  PlatformAdminPolicy._();

  static const minimumPasswordLength = 12;

  /// bcrypt ignora lo que pase de 72 bytes.
  static const maximumPasswordBytes = 72;

  static const _minimumDistinctCharacters = 6;

  /// Partes separadas por un solo punto y dominio con al menos dos etiquetas.
  static final _email = RegExp(
    r"^[a-z0-9!#$%&'*+/=?^_`{|}~-]+(\.[a-z0-9!#$%&'*+/=?^_`{|}~-]+)*"
    r'@([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+'
    r'[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$',
  );
  static final _controlCharacters = RegExp(r'[\x00-\x1f\x7f]');
  static final _separators = RegExp(r'[\s_\-.]');

  /// Fragmentos de contraseñas de ejemplo o muy comunes, sin separadores.
  static const _commonFragments = [
    'changeme',
    'changethis',
    'cambiame',
    'password',
    'contraseña',
    'contrasena',
    'placeholder',
    'example',
    'ejemplo',
    'administrador',
    'superadmin',
    'admin1',
    '123456',
    'qwerty',
  ];

  /// Contraseñas que este proyecto publicó como valor por defecto o de
  /// ejemplo. Se guardan solo sus hashes, para reconocerlas al entrar.
  static const _disclosedPasswordHashes = [
    r'$2b$10$HXQfaFWB0jBQjfVHJmoga.4RgrPz4mV66c.CL.aX2NGN7LmCcZaAO',
    r'$2b$10$Op9VD8uoXo3T6vnLSrmlteePe.gKDK3D6./fMKj/5JN/bo1jMX2Nq',
  ];

  /// Correo con el que se busca una cuenta existente. No exige formato: el alta
  /// automática anterior no lo comprobaba y esas cuentas deben recuperarse.
  static String lookupEmail(String? value) {
    final email = (value ?? '').trim().toLowerCase();
    if (email.isEmpty) throw const PlatformAdminException('Falta el correo.');
    return email;
  }

  /// Correo de una cuenta nueva.
  static String normalizeEmail(String? value) {
    final email = lookupEmail(value);
    if (email.length > 254 ||
        email.indexOf('@') > 64 ||
        !_email.hasMatch(email)) {
      throw const PlatformAdminException('El correo no es válido.');
    }
    return email;
  }

  static String validateName(String? value) {
    final name = (value ?? '').trim();
    if (name.isEmpty) throw const PlatformAdminException('Falta el nombre.');
    if (name.length > 100 || _controlCharacters.hasMatch(name)) {
      throw const PlatformAdminException('El nombre no es válido.');
    }
    return name;
  }

  /// Devuelve [value] si es aceptable para la cuenta [email].
  static String validatePassword(String? value, {required String email}) {
    final problem = _passwordProblem(value, email);
    if (problem == null) return value!;
    throw PlatformAdminException('La contraseña $problem.');
  }

  static String? _passwordProblem(String? value, String email) {
    if (value == null || value.isEmpty) return 'está vacía';
    if (value.trim() != value) return 'empieza o termina con espacios';
    if (_controlCharacters.hasMatch(value)) {
      return 'contiene caracteres no admitidos';
    }
    if (value.runes.length < minimumPasswordLength) {
      return 'debe tener al menos $minimumPasswordLength caracteres';
    }
    if (utf8.encode(value).length > maximumPasswordBytes) {
      return 'supera el máximo de $maximumPasswordBytes bytes';
    }

    final lower = value.toLowerCase();
    final normalized = lower.replaceAll(_separators, '');
    final user = email.toLowerCase().split('@').first;
    if (_commonFragments.any(normalized.contains) ||
        (user.length >= 4 && lower.contains(user)) ||
        value.runes.toSet().length < _minimumDistinctCharacters ||
        (value + value).indexOf(value, 1) < value.length) {
      return 'es demasiado fácil de adivinar';
    }
    return null;
  }

  /// Si [password] es una de las que publicó este proyecto.
  ///
  /// Ninguna cumple la política: con una contraseña válida no se calcula nada.
  /// Si no, se comparan todas, para que el tiempo no indique cuál coincide.
  static bool isDisclosed(String password) {
    if (_passwordProblem(password, '') == null) return false;
    var found = false;
    for (final hash in _disclosedPasswordHashes) {
      if (PasswordService.verify(password, hash)) found = true;
    }
    return found;
  }
}
