/// Volumen tal como lo describe `volume inspect`.
class VolumeInfo {
  const VolumeInfo({
    required this.engine,
    required this.name,
    this.created = '',
    this.labels = const {},
  });

  factory VolumeInfo.fromInspect(String engine, Map<String, dynamic> json) =>
      VolumeInfo(
        engine: engine,
        name: json['Name'] as String,
        created: json['CreatedAt'] as String? ?? '',
        labels: {
          for (final MapEntry(:key, :value)
              in (json['Labels'] as Map<String, dynamic>? ?? const {}).entries)
            key: '$value',
        },
      );

  final String engine;
  final String name;
  final String created;
  final Map<String, String> labels;

  String? get composeProject =>
      labels['com.docker.compose.project'] ??
      labels['io.podman.compose.project'];

  /// Si puede contener la base de PostgreSQL de un proyecto compose.
  bool get isCandidate =>
      name.endsWith('_pgdata') ||
      labels['com.docker.compose.volume'] == 'pgdata' ||
      labels['io.podman.compose.volume'] == 'pgdata';
}

/// Resultado de decidir sobre los volúmenes encontrados.
class VolumeDecision {
  const VolumeDecision(this.exitCode, this.lines, {this.create});

  final int exitCode;
  final List<String> lines;

  /// Volumen que hay que crear; `null` si no se crea nada.
  final ({String engine, String name})? create;
}

/// Decide sobre [volumes], que son **todos** los volúmenes de cada motor
/// consultado ([engines]). Nunca elige entre varios candidatos.
///
/// [createName] es `null` para solo consultar.
VolumeDecision decideVolume({
  required List<String> engines,
  required List<VolumeInfo> volumes,
  String? createName,
}) {
  final candidates = volumes.where((v) => v.isCandidate).toList();
  final listing = [
    for (final v in candidates)
      '  ${v.name}  motor: ${v.engine}  creado: '
          '${v.created.isEmpty ? '?' : v.created}  proyecto: '
          '${v.composeProject ?? '(sin etiqueta)'}',
  ];

  if (createName != null) {
    if (candidates.isNotEmpty) {
      return VolumeDecision(2, [
        'No se creó nada: ya hay volúmenes que podrían tener sus datos.',
        ...listing,
      ]);
    }
    if (volumes.any((v) => v.name == createName)) {
      return VolumeDecision(2, [
        'No se creó nada: ya existe un volumen llamado $createName.',
      ]);
    }
    if (engines.length != 1) {
      return const VolumeDecision(2, [
        'No se creó nada: indique el motor con --engine docker|podman.',
      ]);
    }
    return VolumeDecision(
      0,
      [
        'Volumen creado en ${engines.single}. Añada a backend/.env:',
        'DATABASE_VOLUME=$createName',
      ],
      create: (engine: engines.single, name: createName),
    );
  }

  if (candidates.isEmpty) {
    return VolumeDecision(0, [
      'No hay volúmenes de PostgreSQL en ${engines.join(' ni en ')}.',
      'Si es una instalación nueva, créelo con:',
      '  dart run tool/database_volume.dart --create',
    ]);
  }
  if (candidates.length == 1) {
    final only = candidates.single;
    return VolumeDecision(0, [
      'Un volumen encontrado:',
      ...listing,
      'Confirme que es el de este proyecto y, si lo es, añada a backend/.env:',
      'DATABASE_VOLUME=${only.name}',
    ]);
  }
  final severalEngines = candidates.map((v) => v.engine).toSet().length > 1;
  return VolumeDecision(2, [
    'Hay varios volúmenes posibles. No se elige ninguno:',
    ...listing,
    if (severalEngines)
      'Hay volúmenes en más de un motor: repita con --engine docker|podman.',
    'Identifique el suyo (docs/DEVELOPMENT_SETUP.md) y escriba en backend/.env '
        'la línea DATABASE_VOLUME=<nombre>.',
  ]);
}
