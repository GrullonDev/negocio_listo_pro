import 'dart:io';

import 'package:http/http.dart' as http;

/// Cliente que nunca sale a la red: falla como si no hubiera conexión.
///
/// Lo usa la demostración, para que no pueda leer ni modificar un negocio real
/// con un token que ya estuviera guardado en el dispositivo.
class OfflineHttpClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      throw const SocketException('La demostración funciona sin conexión.');
}
