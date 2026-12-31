import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import 'package:backend/src/config/env.dart';
import 'package:backend/src/platform/platform_admin_policy.dart';
import 'package:backend/src/platform/platform_admin_provisioner.dart';

const _usage = '''
Uso, desde backend/:

  dart run tool/platform_admin.dart create --name <nombre> --email <correo>
  dart run tool/platform_admin.dart reset-password --email <correo>
  dart run tool/platform_admin.dart reset-password --id <identificador>

La contraseña se pide por teclado sin mostrarla. Si la entrada no es una
terminal, se lee de su primera línea. No se admite como argumento.''';

/// Combinaciones de opciones que admite cada orden.
const _options = {
  'create': [
    {'--name', '--email'},
  ],
  'reset-password': [
    {'--email'},
    {'--id'},
  ],
};

Future<void> main(List<String> args) async {
  final options = _parse(args);
  if (options == null) {
    stderr.writeln(_usage);
    exitCode = 64; // EX_USAGE
    return;
  }

  Connection? connection;
  try {
    final creating = args.first == 'create';
    final id = options['--id'];
    final email = creating
        ? PlatformAdminPolicy.normalizeEmail(options['--email'])
        : id == null
        ? PlatformAdminPolicy.lookupEmail(options['--email'])
        : null;
    if (creating) PlatformAdminPolicy.validateName(options['--name']);

    Env.load();
    final missing = Env.missingDatabaseTarget;
    if (missing.isNotEmpty) {
      stderr.writeln(
        'Falta ${missing.join(' y ')} en backend/.env o en el entorno. No se '
        'realizó la operación.',
      );
      exitCode = 78; // EX_CONFIG
      return;
    }
    stdout.writeln('Base: ${Env.databaseName} en ${Env.databaseHost}');
    final password = PlatformAdminPolicy.validatePassword(
      _readPassword(),
      email: email ?? '',
    );

    connection = await Connection.open(
      Endpoint(
        host: Env.databaseHost,
        port: Env.databasePort,
        database: Env.databaseName,
        username: Env.databaseUser,
        password: Env.databasePassword,
      ),
      settings: const ConnectionSettings(sslMode: SslMode.disable),
    );
    final provisioner = PlatformAdminProvisioner(connection);
    if (creating) {
      await provisioner.createFirst(
        name: options['--name'],
        email: email,
        password: password,
      );
      stdout.writeln('Administrador de plataforma creado.');
    } else {
      final active = await provisioner.resetPassword(
        id: id,
        email: email,
        password: password,
      );
      stdout.writeln(
        active
            ? 'Contraseña cambiada.'
            : 'Contraseña cambiada. La cuenta sigue desactivada.',
      );
    }
  } on PlatformAdminException catch (error) {
    stderr.writeln('No se realizó la operación. $error');
    exitCode = 1;
  } on Exception catch (error) {
    // Sin el detalle: podría incluir datos de la conexión o de la consulta.
    stderr.writeln(
      'No se realizó la operación (${error.runtimeType}). Compruebe la '
      'configuración de la base de datos y que esté en marcha y migrada.',
    );
    exitCode = 1;
  } finally {
    await connection?.close();
  }
}

/// Devuelve `null` si hay argumentos desconocidos, repetidos o incompletos.
Map<String, String>? _parse(List<String> args) {
  final allowed = args.isEmpty ? null : _options[args.first];
  if (allowed == null || args.length.isEven) return null;
  final options = <String, String>{};
  for (var i = 1; i < args.length; i += 2) {
    if (options.containsKey(args[i])) return null;
    if (args[i + 1].startsWith('--')) return null;
    options[args[i]] = args[i + 1];
  }
  final complete = allowed.any(
    (names) =>
        names.length == options.length && names.containsAll(options.keys),
  );
  return complete ? options : null;
}

String? _readPassword() {
  try {
    return _readPasswordLine();
  } on FormatException {
    throw const PlatformAdminException(
      'La contraseña no está codificada en UTF-8.',
    );
  }
}

String? _readPasswordLine() {
  if (!stdin.hasTerminal) return stdin.readLineSync(encoding: utf8);

  final echo = stdin.echoMode;
  String? ask(String label) {
    stdout.write(label);
    final value = stdin.readLineSync(encoding: utf8);
    stdout.writeln();
    return value;
  }

  try {
    stdin.echoMode = false;
    final password = ask('Contraseña nueva: ');
    if (ask('Repítala: ') != password) {
      throw const PlatformAdminException('Las contraseñas no coinciden.');
    }
    return password;
  } finally {
    stdin.echoMode = echo;
  }
}
