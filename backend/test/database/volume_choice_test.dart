import 'package:test/test.dart';

import 'package:backend/src/database/volume_choice.dart';

void main() {
  VolumeInfo volume(
    String name, {
    String engine = 'podman',
    Map<String, String> labels = const {},
  }) => VolumeInfo(engine: engine, name: name, labels: labels);

  VolumeDecision decide(
    List<VolumeInfo> volumes, {
    String? create,
    List<String> engines = const ['podman'],
  }) => decideVolume(engines: engines, volumes: volumes, createName: create);

  String text(VolumeDecision d) => d.lines.join('\n');

  test('lee la salida de volume inspect', () {
    final info = VolumeInfo.fromInspect('docker', {
      'Name': 'otra_pgdata',
      'CreatedAt': '2026-01-01T00:00:00Z',
      'Labels': {'com.docker.compose.project': 'otra'},
    });
    expect(info.isCandidate, isTrue);
    expect(info.composeProject, 'otra');
    expect(
      VolumeInfo.fromInspect('docker', {'Name': 'x', 'Labels': null}).labels,
      isEmpty,
    );
  });

  test('candidatos: por etiqueta o por el final del nombre', () {
    expect(volume('nlp_pgdata').isCandidate, isTrue);
    expect(
      volume('x', labels: {'com.docker.compose.volume': 'pgdata'}).isCandidate,
      isTrue,
    );
    expect(
      volume('x', labels: {'io.podman.compose.volume': 'pgdata'}).isCandidate,
      isTrue,
    );
    expect(volume('otro_datos').isCandidate, isFalse);
    expect(volume('pgdata_copia').isCandidate, isFalse);
  });

  test('sin candidatos: indica --create y no nombra los demás', () {
    final result = decide([volume('ajeno_datos')]);
    expect(result.exitCode, 0);
    expect(result.create, isNull);
    expect(text(result), contains('--create'));
    expect(text(result), isNot(contains('ajeno_datos')));
  });

  test('uno: da la línea y pide confirmar, con su proyecto', () {
    final result = decide([
      volume('a_pgdata', labels: {'com.docker.compose.project': 'a'}),
      volume('ajeno_datos'),
    ]);
    expect(result.exitCode, 0);
    expect(result.create, isNull);
    expect(result.lines, contains('DATABASE_VOLUME=a_pgdata'));
    expect(text(result), contains('Confirme'));
    expect(text(result), contains('proyecto: a'));
    expect(text(result), isNot(contains('ajeno_datos')));
  });

  test('varios: los enumera y no elige', () {
    final result = decide([volume('a_pgdata'), volume('b_pgdata')]);
    expect(result.exitCode, isNot(0));
    expect(text(result), allOf(contains('a_pgdata'), contains('b_pgdata')));
    expect(result.lines.any((l) => l.startsWith('DATABASE_VOLUME=')), isFalse);
    expect(text(result), isNot(contains('más de un motor')));
  });

  test('en dos motores es ambiguo, aunque se llamen igual', () {
    final result = decide(
      [volume('a_pgdata'), volume('a_pgdata', engine: 'docker')],
      engines: ['docker', 'podman'],
    );
    expect(result.exitCode, isNot(0));
    expect(text(result), contains('--engine'));
  });

  test('crea solo sin candidatos y con el nombre libre', () {
    final created = decide([volume('ajeno_datos')], create: 'nuevo');
    expect(created.create, (engine: 'podman', name: 'nuevo'));
    expect(created.lines, contains('DATABASE_VOLUME=nuevo'));

    for (final refused in [
      decide([volume('a_pgdata')], create: 'nuevo'),
      decide([volume('nuevo')], create: 'nuevo'),
      decide([], create: 'nuevo', engines: ['docker', 'podman']),
    ]) {
      expect(refused.exitCode, isNot(0));
      expect(refused.create, isNull);
    }
  });
}
