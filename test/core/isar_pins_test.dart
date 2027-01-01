import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Isar fijado en la misma versión que el código generado', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    String pin(String package) {
      final match = RegExp(
        '^  $package: (.+)\$',
        multiLine: true,
      ).firstMatch(pubspec);
      expect(match, isNotNull, reason: package);
      return match!.group(1)!.trim();
    }

    final version = pin('isar_community');
    expect(version, matches(r'^\d+\.\d+\.\d+$'), reason: 'sin rango');
    expect(pin('isar_community_flutter_libs'), version);
    expect(pin('isar_community_generator'), version);

    final generated = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.g.dart'));
    var collections = 0;
    for (final file in generated) {
      for (final match in RegExp(
        r"version: '([^']+)'",
      ).allMatches(file.readAsStringSync())) {
        collections++;
        expect(match.group(1), version, reason: file.path);
      }
    }
    expect(collections, greaterThan(0));
  });
}
