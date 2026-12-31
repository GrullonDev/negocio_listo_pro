import 'dart:io';

import 'package:dart_frog/dart_frog.dart';

import 'package:backend/src/config/env.dart';
import 'package:backend/src/config/jwt_secret_policy.dart';

/// `EX_CONFIG` de sysexits.h: error de configuración.
const _configurationErrorExitCode = 78;

/// Punto de entrada usado por `dart_frog dev` y `dart_frog build`.
///
/// Escucha solo en loopback salvo que `BACKEND_HOST` diga otra cosa (un despliegue en
/// contenedor necesita `BACKEND_HOST=0.0.0.0`). El emulador Android llega igualmente
/// al loopback del equipo mediante `10.0.2.2`.
///
/// Si la configuración de seguridad no es válida, el proceso termina sin llegar
/// a abrir el puerto.
Future<HttpServer> run(Handler handler, InternetAddress ip, int port) async {
  Env.load();
  try {
    Env.validateServerSecurity();
  } on InsecureConfigurationException catch (error) {
    stderr.writeln('El servidor no arranca. $error');
    await stderr.flush();
    exit(_configurationErrorExitCode);
  }

  final retired = Env.retiredAdminVariables;
  if (retired.isNotEmpty) {
    stderr.writeln(
      'Aviso: ${retired.join(', ')} ya no se usan. Bórrelas de la '
      'configuración (ver backend/README.md).',
    );
  }

  final Object host =
      Platform.environment['BACKEND_HOST'] ?? InternetAddress.loopbackIPv4;
  return serve(handler, host, port);
}
