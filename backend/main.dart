import 'dart:io';

import 'package:backend/src/config/env.dart';
import 'package:dart_frog/dart_frog.dart';

/// Punto de entrada usado por `dart_frog dev` y `dart_frog build`.
///
/// Escucha solo en loopback salvo que `BACKEND_HOST` diga otra cosa (un despliegue en
/// contenedor necesita `BACKEND_HOST=0.0.0.0`). El emulador Android llega igualmente
/// al loopback del equipo mediante `10.0.2.2`.
Future<HttpServer> run(Handler handler, InternetAddress ip, int port) {
  Env.loadServerConfig();
  final Object host =
      Platform.environment['BACKEND_HOST'] ?? InternetAddress.loopbackIPv4;
  return serve(handler, host, port);
}
