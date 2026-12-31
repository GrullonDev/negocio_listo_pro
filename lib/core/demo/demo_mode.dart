import 'package:flutter/foundation.dart';
import 'package:isar_community/isar.dart';

/// Decide qué base local abre la app: la del negocio o la de demostración.
///
/// Se controla al compilar:
/// * sin opciones: base del negocio, sin datos de ejemplo.
/// * `DEMO_SEED=true`: base de demostración, sembrada si está vacía.
/// * `DEMO_RESET=true`: base de demostración, con sus movimientos, citas,
///   clientes y cupones repuestos en cada arranque.
///
/// Con cualquiera de las dos la app no usa la red. Las compilaciones release
/// ignoran ambas.
class DemoMode {
  const DemoMode.resolve({
    required bool seed,
    required bool reset,
    required bool release,
  }) : enabled = !release && (seed || reset),
       reset = !release && reset;

  static const current = DemoMode.resolve(
    seed: bool.fromEnvironment('DEMO_SEED'),
    reset: bool.fromEnvironment('DEMO_RESET'),
    release: kReleaseMode,
  );

  /// Base desechable. Nunca contiene datos de un negocio.
  static const demoDatabaseName = 'negocio_demo';

  final bool enabled;
  final bool reset;

  /// La base del negocio conserva el nombre que ya tenía en los dispositivos.
  String get databaseName => enabled ? demoDatabaseName : Isar.defaultName;
}
