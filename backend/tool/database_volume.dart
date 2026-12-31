import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:backend/src/database/volume_choice.dart';

const _usage = '''
Uso, desde backend/:

  dart run tool/database_volume.dart [--engine docker|podman]
  dart run tool/database_volume.dart --create [nombre] [--confirm-new]
      [--engine docker|podman]

--confirm-new: crear aunque haya volúmenes que no se reconocen.
Sin --create solo consulta. Nunca borra, renombra ni copia volúmenes.''';

const _defaultName = 'negocio_listo_pro_pgdata';
const _engines = ['docker', 'podman'];

Future<void> main(List<String> args) async {
  String? engine;
  String? createName;
  var confirmNew = false;
  for (var i = 0; i < args.length; i++) {
    final value = i + 1 < args.length && !args[i + 1].startsWith('-')
        ? args[i + 1]
        : null;
    if (args[i] == '--engine' && engine == null && _engines.contains(value)) {
      engine = value;
      i++;
    } else if (args[i] == '--create' && createName == null) {
      createName = value ?? _defaultName;
      if (value != null) i++;
    } else if (args[i] == '--confirm-new' && !confirmNew) {
      confirmNew = true;
    } else {
      return _fail(_usage, 64);
    }
  }
  if (confirmNew && createName == null) return _fail(_usage, 64);
  if (createName != null &&
      !RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_.-]+$').hasMatch(createName)) {
    return _fail('Nombre de volumen no válido.', 64);
  }

  try {
    final engines = engine != null
        ? [engine]
        : [
            for (final candidate in _engines)
              if (await _isInstalled(candidate)) candidate,
          ];
    if (engines.isEmpty) {
      return _fail('No se encontró docker ni podman.', 1);
    }

    final volumes = <VolumeInfo>[];
    for (final name in engines) {
      final names = const LineSplitter()
          .convert(await _run(name, ['volume', 'ls', '-q']))
          .where((line) => line.isNotEmpty)
          .toList();
      if (names.isEmpty) continue;
      final inspected = jsonDecode(
        await _run(name, ['volume', 'inspect', ...names]),
      ) as List<dynamic>;
      volumes.addAll([
        for (final item in inspected)
          VolumeInfo.fromInspect(name, item as Map<String, dynamic>),
      ]);
    }

    final decision = decideVolume(
      engines: engines,
      volumes: volumes,
      createName: createName,
      confirmNew: confirmNew,
    );
    final create = decision.create;
    if (create != null) {
      // Con la etiqueta de compose, para reconocerlo aunque cambie el nombre.
      try {
        await _run(create.engine, [
          'volume',
          'create',
          '--label',
          'com.docker.compose.volume=pgdata',
          '--label',
          'com.docker.compose.project=negocio_listo_pro',
          create.name,
        ]);
      } on _EngineException {
        // La orden pudo llegar al motor antes de fallar o agotar el tiempo.
        return _fail(
          'No se pudo confirmar la creación en ${create.engine}: el volumen '
          '${create.name} puede haberse creado. Repita la consulta, sin '
          '--create, antes de seguir.',
          1,
        );
      }
    }
    decision.lines.forEach(stdout.writeln);
    exitCode = decision.exitCode;
  } on _EngineException catch (error) {
    _fail(
      '${error.engine} no está disponible o no responde. Arránquelo, o use '
      '--engine para consultar solo el otro. No se sabe qué volúmenes hay: no '
      'se cambió nada.',
      1,
    );
  }
}

void _fail(String message, int code) {
  stderr.writeln(message);
  exitCode = code;
}

class _EngineException implements Exception {
  const _EngineException(this.engine);

  final String engine;
}

Future<bool> _isInstalled(String engine) async {
  try {
    await Process.run(engine, ['--version']);
    return true;
  } on ProcessException {
    return false;
  }
}

Future<String> _run(String engine, List<String> args) async {
  try {
    final result = await Process.run(
      engine,
      args,
      stdoutEncoding: utf8,
    ).timeout(const Duration(seconds: 30));
    if (result.exitCode != 0) throw _EngineException(engine);
    return result.stdout as String;
  } on ProcessException {
    throw _EngineException(engine);
  } on TimeoutException {
    throw _EngineException(engine);
  }
}
