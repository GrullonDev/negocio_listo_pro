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
    bool confirm = false,
    List<String> engines = const ['podman'],
  }) => decideVolume(
    engines: engines,
    volumes: volumes,
    createName: create,
    confirmNew: confirm,
  );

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

  test('sin volúmenes: lo dice e indica --create', () {
    final result = decide([]);
    expect(result.exitCode, 0);
    expect(result.create, isNull);
    expect(text(result), contains('No hay volúmenes'));
    expect(text(result), isNot(contains('--confirm-new')));
    expect(decide([], create: 'nuevo').create, isNotNull);
  });

  test('sin reconocidos: nombra los demás y avisa de que quedaría vacía', () {
    final result = decide([volume('ajeno_datos'), volume('otro')]);
    expect(result.exitCode, 0);
    expect(result.create, isNull);
    expect(text(result), isNot(contains('No hay volúmenes')));
    expect(
      text(result),
      allOf(
        contains('hay 2 más'),
        contains('ajeno_datos'),
        contains('VACÍA'),
        contains('podman ps -a'),
        contains('--confirm-new'),
      ),
    );
  });

  test('sin reconocidos: crear exige --confirm-new', () {
    final refused = decide([volume('ajeno_datos')], create: 'nuevo');
    expect(refused.exitCode, 2);
    expect(refused.create, isNull);
    expect(text(refused), contains('ajeno_datos'));

    final created = decide(
      [volume('ajeno_datos')],
      create: 'nuevo',
      confirm: true,
    );
    expect(created.create, (engine: 'podman', name: 'nuevo'));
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

  test('nunca crea con candidatos, nombre ocupado o dos motores', () {
    for (final refused in [
      decide([volume('a_pgdata')], create: 'nuevo', confirm: true),
      decide([volume('nuevo')], create: 'nuevo', confirm: true),
      decide([], create: 'nuevo', engines: ['docker', 'podman']),
    ]) {
      expect(refused.exitCode, isNot(0));
      expect(refused.create, isNull);
    }
  });
}
