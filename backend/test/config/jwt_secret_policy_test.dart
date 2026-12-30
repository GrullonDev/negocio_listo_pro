import 'dart:io';
import 'dart:math';

import 'package:dotenv/dotenv.dart';
import 'package:test/test.dart';

import 'package:backend/src/config/jwt_secret_policy.dart';

String _hex(int length) {
  final random = Random.secure();
  return List.generate(
    length,
    (_) => random.nextInt(16).toRadixString(16),
  ).join();
}

Matcher _rejects(String reason) => throwsA(
  isA<InsecureConfigurationException>()
      .having((e) => e.message, 'message', contains(reason))
      .having((e) => e.message, 'message', contains('JWT_SECRET')),
);

void main() {
  test('acepta secretos aleatorios y los devuelve sin modificar', () {
    // 48 caracteres es lo que genera la guía de Windows.
    for (final length in [32, 48, 64, 128]) {
      for (var i = 0; i < 200; i++) {
        final secret = _hex(length);
        expect(JwtSecretPolicy.validate(secret) == secret, isTrue);
      }
    }
    const base64 = 'q7Zt+0fXw/3LrYb9KpVn2sHjD5mGcTeA8uRiWoNxB1k=';
    expect(JwtSecretPolicy.validate(base64), base64);
  });

  test('rechaza un secreto ausente, vacío o con espacios alrededor', () {
    expect(() => JwtSecretPolicy.validate(null), _rejects('no está definido'));
    expect(() => JwtSecretPolicy.validate(''), _rejects('vacío'));
    expect(() => JwtSecretPolicy.validate(' ' * 40), _rejects('vacío'));
    expect(
      () => JwtSecretPolicy.validate('${_hex(64)} '),
      _rejects('espacios'),
    );
  });

  test('el límite es de 32 bytes', () {
    expect(
      () => JwtSecretPolicy.validate(_hex(31)),
      _rejects('demasiado corto'),
    );
    expect(() => JwtSecretPolicy.validate(_hex(32)), returnsNormally);
  });

  test('rechaza valores de ejemplo aunque sean largos', () {
    for (final value in [
      'dev-secret-change-me',
      'change_me_use_a_random_64_char_string',
      'CHANGE-ME-${'x7Kq'}-please-this-is-long-enough-0123',
      'your-jwt-secret-goes-here-0123456789',
      'super_secret_key_for_my_application_1',
      'cambiar.este.valor.antes.de.publicar.01',
    ]) {
      expect(
        () => JwtSecretPolicy.validate(value),
        _rejects('valor de ejemplo'),
        reason: value,
      );
    }
  });

  test('rechaza el valor publicado en .env.example', () {
    final example = DotEnv(quiet: true)..load(['.env.example']);
    expect(File('.env.example').existsSync(), isTrue);
    expect(example['JWT_SECRET'], isNotNull);
    expect(
      () => JwtSecretPolicy.validate(example['JWT_SECRET']),
      _rejects('valor de ejemplo'),
    );
  });

  test('rechaza valores largos pero predecibles', () {
    for (final value in [
      'a' * 64,
      '01' * 32,
      'abcdefghij' * 5,
      '${'a' * 57}bcdefgh',
      '${'a' * 2000}bcdefgh',
      '000000111111222222333333444444555555',
      // Tres emojis sin patrón: ocupan más, pero siguen siendo tres.
      List.generate(400, (i) => ['😀', '🚀', '🧩'][i * i % 7 % 3]).join() +
          '🚀',
      // Dos caracteres sin patrón: alargarlo no lo hace aceptable.
      List.generate(400, (i) => i * i % 7 < 3 ? 'a' : 'b').join() + 'b',
    ]) {
      expect(
        () => JwtSecretPolicy.validate(value),
        _rejects('predecible'),
        reason: value,
      );
    }
  });

  test('el error nunca incluye el valor recibido', () {
    for (final value in [_hex(20), 'changeme-${_hex(40)}', ' ${_hex(64)}']) {
      try {
        JwtSecretPolicy.validate(value);
        fail('debía rechazarse');
      } on InsecureConfigurationException catch (error) {
        // Sin comparar textos: un fallo mostraría el valor.
        expect('$error'.contains(value.trim()), isFalse);
      }
    }
  });
}
