import 'dart:io';
import 'dart:math';

import 'package:test/test.dart';

import 'package:backend/src/platform/platform_admin_policy.dart';

Matcher _rejects(String reason) => throwsA(
  isA<PlatformAdminException>().having(
    (e) => e.message,
    'message',
    contains(reason),
  ),
);

String _random(int length) {
  const characters = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  final random = Random.secure();
  return List.generate(
    length,
    (_) => characters[random.nextInt(characters.length)],
  ).join();
}

void main() {
  const email = 'operaciones@example.test';
  void validate(String? password) =>
      PlatformAdminPolicy.validatePassword(password, email: email);

  test('normaliza el correo y rechaza los no válidos', () {
    expect(
      PlatformAdminPolicy.normalizeEmail('  Ana@Example.TEST '),
      'ana@example.test',
    );
    for (final value in ["a.b+c_d-e'f@sub-1.x.test", '${'a' * 64}@x.test']) {
      expect(PlatformAdminPolicy.normalizeEmail(value), value);
    }
    for (final value in [null, '', '  ']) {
      expect(
        () => PlatformAdminPolicy.normalizeEmail(value),
        _rejects('Falta el correo'),
      );
    }
    for (final value in [
      'ana',
      'ana@',
      '@x.test',
      'a b@x.test',
      'a@x',
      'a@x..y',
      'a..b@x.test',
      '.a@x.test',
      'a.@x.test',
      'a@b/c.test',
      'a@-x.test',
      'a@x-.test',
      'a@x.test.',
      'a@b@x.test',
      'a\u0000b@x.test',
      '${'a' * 65}@x.test',
      'a@${'b' * 64}.test',
      'a@${'b.' * 130}test',
    ]) {
      expect(
        () => PlatformAdminPolicy.normalizeEmail(value),
        _rejects('no es válido'),
      );
    }
  });

  test('exige un nombre', () {
    expect(PlatformAdminPolicy.validateName(' Ana '), 'Ana');
    for (final value in [null, ' ', 'a\nb']) {
      expect(
        () => PlatformAdminPolicy.validateName(value),
        throwsA(isA<PlatformAdminException>()),
      );
    }
  });

  test('acepta contraseñas robustas sin modificarlas', () {
    for (final value in ['Ñandú 7 veloz, río', _random(12), _random(72)]) {
      expect(
        PlatformAdminPolicy.validatePassword(value, email: email) == value,
        isTrue,
      );
    }
  });

  final rejected = <String, (String?, String)>{
    'ausente': (null, 'vacía'),
    'vacía': ('', 'vacía'),
    'con espacios alrededor': (' k3Rw9zTq5LmX', 'espacios'),
    'con caracteres de control': ('k3Rw9z\u0000Tq5LmX', 'no admitidos'),
    'corta': ('k3Rw9zTq5Lm', 'al menos 12'),
    'que bcrypt recortaría': ('ñ' * 20 + _random(33), 'máximo de 72'),
    'de ejemplo': ('Change_Me_9zTq5L', 'adivinar'),
    'común': ('MiPassword2026!', 'adivinar'),
    'con el usuario del correo': ('Operaciones-9zTq', 'adivinar'),
    'poco variada': ('aabbccddeeaa', 'adivinar'),
    'repetida': ('k3Rw9zk3Rw9z', 'adivinar'),
  };
  for (final MapEntry(key: name, value: (value, reason)) in rejected.entries) {
    test('rechaza una contraseña $name sin mostrarla', () {
      expect(() => validate(value), _rejects(reason));
      try {
        validate(value);
      } on PlatformAdminException catch (error) {
        if (value != null && value.isNotEmpty) {
          expect('$error'.contains(value), isFalse);
        }
      }
    });
  }

  test('reconoce las contraseñas publicadas y solo esas', () {
    for (final value in ['admin123', 'change_me_in_dev']) {
      expect(PlatformAdminPolicy.isDisclosed(value), isTrue);
      expect(() => validate(value), throwsA(isA<PlatformAdminException>()));
    }
    expect(PlatformAdminPolicy.isDisclosed('admin124'), isFalse);
    expect(PlatformAdminPolicy.isDisclosed(_random(20)), isFalse);
  });

  test('el código que se ejecuta no contiene credenciales por defecto', () {
    final sources = [
      File('main.dart'),
      File('.env.example'),
      for (final directory in ['lib', 'routes', 'tool'])
        ...Directory(directory).listSync(recursive: true).whereType<File>(),
    ];
    expect(sources.length, greaterThan(20));
    for (final file in sources) {
      final text = file.readAsStringSync();
      for (final value in ['admin123', 'admin@admin']) {
        expect(text.contains(value), isFalse, reason: file.path);
      }
    }
  });
}
