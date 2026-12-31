import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

String randomSecret() {
  final random = Random.secure();
  return List.generate(64, (_) => random.nextInt(16).toRadixString(16)).join();
}

String get _dart => '${File(Platform.resolvedExecutable).parent.path}'
    '${Platform.pathSeparator}${Platform.isWindows ? 'dart.exe' : 'dart'}';

/// Genera `build/` una vez, igual que en un despliegue.
Future<void> buildServer() async {
  final separator = Platform.isWindows ? ';' : ':';
  final path = Platform.environment['PATH'] ?? Platform.environment['Path'];
  final result = await Process.run(
    'dart_frog',
    ['build'],
    runInShell: true,
    environment: {'PATH': '${File(_dart).parent.path}$separator$path'},
  );
  if (result.exitCode != 0) {
    throw StateError('dart_frog build falló:\n${result.stdout}${result.stderr}');
  }
}

class ApiResponse {
  ApiResponse(this.status, this.headers, this.body);

  final int status;
  final HttpHeaders headers;
  final String body;

  Map<String, dynamic> get json => jsonDecode(body) as Map<String, dynamic>;
  Map<String, dynamic> get data => json['data'] as Map<String, dynamic>;
}

/// Cómo terminó un arranque que debía fallar.
class FailedStartup {
  FailedStartup(this.exitCode, this.output, {required this.acceptedConnection});

  final int exitCode;
  final String output;

  /// Si en algún momento el puerto llegó a aceptar conexiones.
  final bool acceptedConnection;
}

/// Proceso real del backend escuchando en loopback.
class TestServer {
  TestServer._(this._process, this.port, this._workingDirectory);

  final Process _process;
  final int port;
  final Directory _workingDirectory;
  final _client = HttpClient();
  final logs = StringBuffer();

  /// [dotEnv] se escribe como `.env` en el directorio de trabajo del proceso,
  /// que es temporal: así nunca lee el `.env` del desarrollador.
  static Future<TestServer> start(
    Map<String, String> environment, {
    String? dotEnv,
  }) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();

    final directory = Directory.systemTemp.createTempSync('nlp_api_test_');
    if (dotEnv != null) {
      File('${directory.path}/.env').writeAsStringSync(dotEnv);
    }
    final entrypoint = File('build/bin/server.dart').absolute.path;
    final process = await Process.start(
      _dart,
      [entrypoint],
      workingDirectory: directory.path,
      environment: {...environment, 'PORT': '$port'},
    );
    final server = TestServer._(process, port, directory);
    process.stdout.transform(utf8.decoder).listen(server.logs.write);
    process.stderr.transform(utf8.decoder).listen(server.logs.write);
    await server._waitForPort();
    return server;
  }

  /// Arranca un servidor cuya configuración debe rechazarse y espera a que el
  /// proceso termine, sondeando el puerto mientras vive.
  ///
  /// No hereda `JWT_SECRET`: solo cuenta el de [environment] o [dotEnv].
  static Future<FailedStartup> startExpectingFailure(
    Map<String, String> environment, {
    String? dotEnv,
  }) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();

    final directory = Directory.systemTemp.createTempSync('nlp_api_test_');
    try {
      if (dotEnv != null) {
        File('${directory.path}/.env').writeAsStringSync(dotEnv);
      }
      final process = await Process.start(
        _dart,
        [File('build/bin/server.dart').absolute.path],
        workingDirectory: directory.path,
        includeParentEnvironment: false,
        environment: {
          ...Map.of(Platform.environment)..remove('JWT_SECRET'),
          ...environment,
          'PORT': '$port',
        },
      );
      final output = StringBuffer();
      final drained = Future.wait([
        process.stdout.transform(utf8.decoder).forEach(output.write),
        process.stderr.transform(utf8.decoder).forEach(output.write),
      ]);

      int? code;
      final exited = process.exitCode.then((value) => code = value);
      var accepted = false;
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (code == null && !accepted && DateTime.now().isBefore(deadline)) {
        try {
          (await Socket.connect('127.0.0.1', port)).destroy();
          accepted = true;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      }
      if (code == null) process.kill();
      await exited;
      await drained;
      return FailedStartup(code!, '$output', acceptedConnection: accepted);
    } finally {
      directory.deleteSync(recursive: true);
    }
  }

  Future<void> _waitForPort() async {
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final socket = await Socket.connect('127.0.0.1', port);
        await socket.close();
        return;
      } on SocketException {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    await stop();
    throw StateError('El servidor no arrancó:\n$logs');
  }

  Future<ApiResponse> request(
    String method,
    String path, {
    Object? body,
    String? rawBody,
    String? token,
  }) async {
    final request = await _client.open(method, '127.0.0.1', port, path);
    if (token != null) {
      request.headers.set('Authorization', 'Bearer $token');
    }
    final payload = rawBody ?? (body == null ? null : jsonEncode(body));
    if (payload != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(payload));
    }
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    return ApiResponse(response.statusCode, response.headers, text);
  }

  Future<void> stop() async {
    _client.close(force: true);
    // En Windows `dart` lanza un proceso hijo: hay que cerrar el árbol.
    if (Platform.isWindows) {
      await Process.run('taskkill', ['/T', '/F', '/PID', '${_process.pid}']);
    } else {
      _process.kill();
    }
    await _process.exitCode;
    try {
      _workingDirectory.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows puede tardar en soltar el directorio; queda en %TEMP%.
    }
  }
}
