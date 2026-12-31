import 'dart:convert';
import 'dart:math';

/// La configuración de seguridad impide arrancar el servidor.
///
/// El mensaje nombra la variable y el motivo, nunca el valor recibido.
class InsecureConfigurationException implements Exception {
  const InsecureConfigurationException(this.message);

  final String message;

  @override
  String toString() => 'Configuración insegura: $message';
}

/// Reglas que debe cumplir el secreto que firma las sesiones.
///
/// Detecta descuidos (vacío, corto, de ejemplo, repetitivo). No puede medir si
/// el valor es aleatorio: hay que generarlo como indica `.env.example`.
class JwtSecretPolicy {
  JwtSecretPolicy._();

  static const variable = 'JWT_SECRET';

  /// HS256 exige una clave de al menos 256 bits (RFC 7518, sección 3.2).
  static const minimumBytes = 32;

  static const _minimumDistinctCharacters = 8;

  /// Variedad mínima por carácter, para que alargar el valor no la compense.
  /// Un valor hexadecimal aleatorio de 32 caracteres ronda los 3.5 bits.
  static const _minimumBitsPerCharacter = 2.5;

  /// Fragmentos propios de valores de ejemplo, ya sin separadores. El primer
  /// secreto de reserva del proyecto, que es público, contiene `changeme`.
  static const _placeholders = [
    'changeme',
    'changethis',
    'replaceme',
    'replacethis',
    'placeholder',
    'yoursecret',
    'yourjwtsecret',
    'supersecret',
    'devsecret',
    'jwtsecret',
    'secretkey',
    'password',
    'example',
    'ejemplo',
    'cambiame',
    'cambiar',
    'insecure',
  ];

  /// Devuelve [value] si es aceptable; si no, lanza
  /// [InsecureConfigurationException].
  static String validate(String? value) {
    final problem = _problemWith(value);
    if (problem == null) return value!;
    throw InsecureConfigurationException(
      '$variable $problem. Genere uno con `openssl rand -hex 32` '
      '(ver backend/README.md).',
    );
  }

  static String? _problemWith(String? value) {
    if (value == null) return 'no está definido';
    if (value.trim().isEmpty) return 'está vacío';
    if (value.trim() != value) return 'empieza o termina con espacios';

    final normalized = value.toLowerCase().replaceAll(RegExp(r'[\s_\-.]'), '');
    if (_placeholders.any(normalized.contains)) {
      return 'conserva un valor de ejemplo';
    }
    if (utf8.encode(value).length < minimumBytes) {
      return 'es demasiado corto (mínimo $minimumBytes bytes)';
    }
    if (value.runes.toSet().length < _minimumDistinctCharacters ||
        _bitsPerCharacter(value) < _minimumBitsPerCharacter ||
        _isRepetition(value)) {
      return 'es demasiado predecible';
    }
    return null;
  }

  /// Entropía de Shannon de la frecuencia de cada carácter.
  static double _bitsPerCharacter(String value) {
    final counts = <int, int>{};
    final characters = value.runes.toList();
    for (final character in characters) {
      counts[character] = (counts[character] ?? 0) + 1;
    }
    return counts.values.fold(0, (bits, count) {
      final share = count / characters.length;
      return bits - share * log(share) / ln2;
    });
  }

  /// `abcabcabc` aparece dentro de sí mismo duplicado antes del final.
  static bool _isRepetition(String value) =>
      (value + value).indexOf(value, 1) < value.length;
}
