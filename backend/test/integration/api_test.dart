import 'dart:convert';
import 'dart:io';

import 'package:dart_jsonwebtoken/dart_jsonwebtoken.dart';
import 'package:dotenv/dotenv.dart';
import 'package:postgres/postgres.dart';
import 'package:test/test.dart';

import 'package:backend/src/auth/password_service.dart';
import 'package:backend/src/database/migrator.dart';
import 'package:backend/src/platform/platform_admin_provisioner.dart';

import 'support/test_database.dart';
import 'support/test_server.dart';

void main() {
  late TestDatabase database;
  late TestServer server;
  late Map<String, String> environment;
  final jwtSecret = randomSecret();
  final adminPassword = randomSecret();
  final ownerPassword = randomSecret();

  setUpAll(() async {
    await buildServer();
    database = TestDatabase.reserve();
    await database.create();
    final connection = await database.connect();
    await Migrator(
      directory: Directory('migrations'),
      includeDemoData: true,
    ).run(connection);
    await PlatformAdminProvisioner(connection).createFirst(
      name: 'Operaciones',
      email: 'ops@example.test',
      password: adminPassword,
    );
    await connection.close();
    environment = {...database.environment, 'JWT_SECRET': jwtSecret};
    server = await TestServer.start(environment);
  });

  tearDownAll(() async {
    await server.stop();
    await database.drop();
  });

  var sequence = 0;
  Future<Map<String, dynamic>> register({String? email}) async {
    final response = await server.request(
      'POST',
      '/api/v1/auth/register-business',
      body: {
        'business_name': 'Negocio de prueba',
        'currency_code': 'GTQ',
        'owner_name': 'Dueño',
        'email': email ?? 'owner${sequence++}@example.test',
        'password': ownerPassword,
      },
    );
    expect(response.status, 201, reason: response.body);
    return response.data;
  }

  Map<String, Object> sale({Object amount = 25, String type = 'income'}) => {
        'description': 'Venta',
        'amount': amount,
        'type': type,
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
      };

  group('disponibilidad', () {
    test('GET /health responde ok', () async {
      final response = await server.request('GET', '/health');
      expect(response.status, 200);
      expect(response.data['status'], 'ok');
    });

    test('ruta inexistente responde 404', () async {
      expect((await server.request('GET', '/no-existe')).status, 404);
    });

    test('solo escucha en loopback', () async {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      final addresses = interfaces.expand((i) => i.addresses);
      expect(addresses, isNotEmpty, reason: 'sin interfaz de red que probar');
      for (final address in addresses) {
        await expectLater(
          Socket.connect(
            address,
            server.port,
            timeout: const Duration(seconds: 2),
          ),
          throwsA(isA<SocketException>()),
          reason: address.address,
        );
      }
    });
  });

  group('sesión y datos básicos', () {
    test('registro, login y /me', () async {
      final created = await register(email: 'flujo@example.test');
      final login = await server.request(
        'POST',
        '/api/v1/auth/login',
        body: {'email': 'flujo@example.test', 'password': ownerPassword},
      );
      expect(login.status, 200);
      final me = await server.request(
        'GET',
        '/api/v1/auth/me',
        token: login.data['access_token'] as String,
      );
      expect(me.status, 200);
      expect(me.body, contains((created['tenant'] as Map)['id'] as String));
    });

    test('la cuenta demo de la migración puede entrar', () async {
      final login = await server.request(
        'POST',
        '/api/v1/auth/login',
        body: {'email': 'demo@negociolisto.pro', 'password': 'demo1234'},
      );
      expect(login.status, 200, reason: login.body);
    });

    test('un negocio no ve los movimientos de otro', () async {
      final a = (await register())['access_token'] as String;
      final b = (await register())['access_token'] as String;
      final created = await server.request(
        'POST',
        '/api/v1/transactions',
        token: a,
        body: sale(),
      );
      expect(created.status, 201, reason: created.body);
      final listA =
          await server.request('GET', '/api/v1/transactions', token: a);
      final listB =
          await server.request('GET', '/api/v1/transactions', token: b);
      expect(listA.json['data'], hasLength(1));
      expect(listB.json['data'], isEmpty);
    });
  });

  group('peticiones inválidas', () {
    test('método no permitido', () async {
      expect(
        (await server.request('GET', '/api/v1/auth/login')).status,
        405,
      );
    });

    for (final entry in {
      'cuerpo vacío': '',
      'JSON mal formado': '{"email":',
      'JSON que no es objeto': '[1]',
      'falta un campo': '{"email":"a@example.test"}',
    }.entries) {
      test('${entry.key} responde 400', () async {
        final response = await server.request(
          'POST',
          '/api/v1/auth/login',
          rawBody: entry.value,
        );
        expect(response.status, 400, reason: response.body);
        expect(response.json['ok'], isFalse);
      });
    }
  });

  group('acceso no autorizado', () {
    test('sin token o con token inválido', () async {
      for (final token in [null, 'no-es-un-jwt']) {
        final response = await server.request(
          'GET',
          '/api/v1/transactions',
          token: token,
        );
        expect(response.status, 401);
      }
    });

    test('credenciales erróneas', () async {
      final response = await server.request(
        'POST',
        '/api/v1/auth/login',
        body: {'email': 'demo@negociolisto.pro', 'password': 'incorrecta'},
      );
      expect(response.status, 401);
    });

    test('el token de refresco no sirve como acceso', () async {
      final refresh = (await register())['refresh_token'] as String;
      final response = await server.request(
        'GET',
        '/api/v1/transactions',
        token: refresh,
      );
      expect(response.status, 401);
    });

    test('un token de negocio no entra al panel de plataforma', () async {
      final token = (await register())['access_token'] as String;
      final response = await server.request(
        'GET',
        '/api/v1/platform/me',
        token: token,
      );
      expect(response.status, 401);
    });
  });

  group('firma de las sesiones', () {
    late Map<String, dynamic> claims;

    setUpAll(() async {
      final token = (await register())['access_token'] as String;
      claims = JWT.verify(token, SecretKey(jwtSecret)).payload
          as Map<String, dynamic>;
    });

    Map<String, dynamic> tenantClaims() =>
        {for (final key in ['sub', 'tid', 'role']) key: claims[key]};
    Map<String, dynamic> platformClaims() =>
        {'sub': claims['sub'], 'role': 'super_admin', 'scope': 'platform'};

    String sign(
      Map<String, dynamic> payload,
      String secret, {
      Duration expiresIn = const Duration(minutes: 5),
    }) =>
        JWT(payload, issuer: 'negociolisto-backend')
            .sign(SecretKey(secret), expiresIn: expiresIn);

    Future<int> tenantStatus(String token) async =>
        (await server.request('GET', '/api/v1/transactions', token: token))
            .status;
    Future<int> platformStatus(String token) async =>
        (await server.request('GET', '/api/v1/platform/brands', token: token))
            .status;

    test('acepta tokens firmados con el secreto configurado', () async {
      expect(await tenantStatus(sign(tenantClaims(), jwtSecret)), 200);
      expect(await platformStatus(sign(platformClaims(), jwtSecret)), 200);
    });

    test('el login de plataforma emite tokens con ese secreto', () async {
      final login = await server.request(
        'POST',
        '/api/v1/platform/auth/login',
        body: {'email': 'ops@example.test', 'password': adminPassword},
      );
      expect(login.status, 200);
      final token = login.data['access_token'] as String;
      expect(JWT.tryVerify(token, SecretKey(jwtSecret)) != null, isTrue);
      expect(await platformStatus(token), 200);
      expect(await tenantStatus(token), 401);
    });

    test('rechaza los mismos datos firmados con otro secreto', () async {
      final example = DotEnv(quiet: true)..load(['.env.example']);
      for (final secret in [
        randomSecret(),
        'dev-secret-change-me',
        example['JWT_SECRET']!,
      ]) {
        expect(await tenantStatus(sign(tenantClaims(), secret)), 401);
        expect(await platformStatus(sign(platformClaims(), secret)), 401);
      }
    });

    test('rechaza tokens alterados, sin firma o caducados', () async {
      final parts = sign(tenantClaims(), jwtSecret).split('.');
      String encode(Object value) =>
          base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
      final otherTenant = encode({
        ...tenantClaims(),
        'tid': '00000000-0000-0000-0000-000000000001',
      });
      final unsigned = encode({'alg': 'none', 'typ': 'JWT'});

      expect(await tenantStatus('${parts[0]}.$otherTenant.${parts[2]}'), 401);
      expect(await tenantStatus('${parts[0]}.${parts[1]}.'), 401);
      expect(await tenantStatus('$unsigned.${parts[1]}.'), 401);
      expect(
        await tenantStatus(
          sign(
            tenantClaims(),
            jwtSecret,
            expiresIn: const Duration(minutes: -1),
          ),
        ),
        401,
      );
    });
  });

  test('los secretos no aparecen en los registros', () async {
    await register();
    expect(
      server.logs.toString().contains('/api/v1/auth/register-business'),
      isTrue,
    );
    for (final secret in [
      database.password,
      jwtSecret,
      adminPassword,
      ownerPassword,
    ]) {
      expect(server.logs.toString().contains(secret), isFalse);
    }
  });

  group('arranque con un secreto JWT no válido', () {
    final weak = randomSecret().substring(0, 20);
    final example = DotEnv(quiet: true)..load(['.env.example']);
    final cases = <String, ({String? env, String? dotEnv, String reason})>{
      'ausente': (env: null, dotEnv: null, reason: 'no está definido'),
      'vacío': (env: '', dotEnv: null, reason: 'está vacío'),
      'el antiguo valor de reserva': (
        env: 'dev-secret-change-me',
        dotEnv: null,
        reason: 'valor de ejemplo',
      ),
      'el valor de .env.example': (
        env: null,
        dotEnv: example['JWT_SECRET'],
        reason: 'valor de ejemplo',
      ),
      'corto': (env: weak, dotEnv: null, reason: 'demasiado corto'),
      'repetitivo': (env: 'ab' * 32, dotEnv: null, reason: 'predecible'),
      'vacío en el entorno aunque .env tenga uno válido': (
        env: '',
        dotEnv: randomSecret(),
        reason: 'está vacío',
      ),
    };
    for (final MapEntry(key: name, value: scenario) in cases.entries) {
      test('$name: termina sin abrir el puerto', () async {
        final base = Map.of(environment)..remove('JWT_SECRET');
        final result = await TestServer.startExpectingFailure(
          {
            ...base,
            if (scenario.env != null) 'JWT_SECRET': scenario.env!,
          },
          dotEnv: scenario.dotEnv == null
              ? null
              : 'JWT_SECRET=${scenario.dotEnv}\n',
        );
        expect(result.acceptedConnection, isFalse);
        // Sin volcar la salida: si algo falla, podría contener el secreto.
        expect(result.exitCode, 78);
        expect(result.output.contains('JWT_SECRET'), isTrue);
        expect(result.output.contains(scenario.reason), isTrue);
        for (final value in [scenario.env, scenario.dotEnv]) {
          if (value == null || value.isEmpty) continue;
          expect(result.output.contains(value), isFalse);
        }
      });
    }
  });

  group('arranque', () {
    test('el secreto JWT del entorno tiene prioridad sobre .env', () async {
      final fromFile = randomSecret();
      final other = await TestServer.start(
        environment,
        dotEnv: 'JWT_SECRET=$fromFile\n',
      );
      addTearDown(other.stop);
      final login = await other.request(
        'POST',
        '/api/v1/auth/login',
        body: {'email': 'demo@negociolisto.pro', 'password': 'demo1234'},
      );
      final token = login.data['access_token'] as String;
      expect(JWT.tryVerify(token, SecretKey(jwtSecret)), isNotNull);
      expect(JWT.tryVerify(token, SecretKey(fromFile)), isNull);
    });

    test('el entorno real tiene prioridad sobre .env', () async {
      final other = await TestServer.start(
        environment,
        dotEnv: 'DATABASE_NAME=base_que_no_existe\n',
      );
      addTearDown(other.stop);
      expect((await other.request('GET', '/health')).status, 200);
    });

    test('se recupera si la base no estaba lista al arrancar', () async {
      final late = TestDatabase.reserve();
      final other = await TestServer.start({
        ...environment,
        ...late.environment,
      });
      addTearDown(late.drop);
      addTearDown(other.stop);
      expect((await other.request('GET', '/health')).status, 500);
      await late.create();
      final connection = await late.connect();
      await Migrator(directory: Directory('migrations')).run(connection);
      await connection.close();
      expect((await other.request('GET', '/health')).status, 200);
      // /health no consulta la base: hace falta una petición que sí lo haga.
      final login = await other.request(
        'POST',
        '/api/v1/auth/login',
        body: {'email': 'nadie@example.test', 'password': 'x'},
      );
      expect(login.status, 401, reason: login.body);
    });
  });

  group('administradores de plataforma', () {
    const published = 'admin123';
    const retired = {
      'BOOTSTRAP_SUPER_ADMIN': 'true',
      'SUPER_ADMIN_NAME': 'Global Administrator',
      'SUPER_ADMIN_EMAIL': 'admin@admin.com',
      'SUPER_ADMIN_PASSWORD': published,
    };
    late TestDatabase own;
    late Connection db;

    setUp(() async {
      own = TestDatabase.reserve();
      await own.create();
      db = await own.connect();
      await Migrator(directory: Directory('migrations')).run(db);
    });

    tearDown(() async {
      await db.close();
      await own.drop();
    });

    Future<TestServer> startOwn([Map<String, String> extra = const {}]) async {
      final other = await TestServer.start({
        ...environment,
        ...own.environment,
        ...extra,
      });
      addTearDown(other.stop);
      return other;
    }

    Future<ApiResponse> login(
      TestServer on,
      String password, {
      String email = 'admin@admin.com',
    }) =>
        on.request(
          'POST',
          '/api/v1/platform/auth/login',
          body: {'email': email, 'password': password},
        );

    Future<void> insert(String password, {bool active = true}) => db.execute(
          Sql.named('''
            INSERT INTO platform_users (name, email, password_hash, is_active)
            VALUES ('Previa', 'admin@admin.com', @hash, @active)
          '''),
          parameters: {
            'hash': PasswordService.hash(password),
            'active': active,
          },
        );

    Future<List<List<Object?>>> admins() async =>
        (await db.execute('SELECT * FROM platform_users'))
            .map((row) => row.toList())
            .toList();

    for (final MapEntry(key: name, value: extra) in {
      'sin variables': const <String, String>{},
      'con las variables retiradas': retired,
    }.entries) {
      test('una instalación nueva no crea ninguno $name', () async {
        final other = await startOwn(extra);
        expect((await login(other, published)).status, 401);
        expect(await admins(), isEmpty);
        final logs = '${other.logs}';
        expect(logs.contains(published), isFalse);
        expect(logs.contains('SUPER_ADMIN_PASSWORD'), extra.isNotEmpty);
      });
    }

    test('no recrea cuentas borradas ni reactiva desactivadas', () async {
      await insert(randomSecret(), active: false);
      final before = await admins();
      final first = await startOwn(retired);
      expect((await login(first, published)).status, 401);
      expect(await admins(), before);

      await db.execute('DELETE FROM platform_users');
      final second = await startOwn(retired);
      expect((await login(second, published)).status, 401);
      expect(await admins(), isEmpty);
    });

    test('conserva una cuenta anterior aunque su clave sea corta', () async {
      final short = randomSecret().substring(0, 8);
      await insert(short);
      final before = await admins();
      final other = await startOwn(retired);
      expect((await login(other, short)).status, 200);
      expect(await admins(), before);
    });

    for (final password in [published, 'change_me_in_dev']) {
      test('una clave publicada exige recuperar la cuenta', () async {
        await insert(password);
        final before = await admins();
        final other = await startOwn();
        final refused = await login(other, password);
        final wrong = await login(other, randomSecret());
        expect(refused.status, 401);
        expect(refused.body, wrong.body);
        expect(await admins(), before);
        expect('${other.logs}'.contains('reset-password'), isTrue);
        expect('${other.logs}'.contains(password), isFalse);

        final fresh = randomSecret();
        await PlatformAdminProvisioner(db)
            .resetPassword(email: 'admin@admin.com', password: fresh);
        expect((await login(other, fresh)).status, 200);
        expect((await login(other, password)).status, 401);
        expect('${other.logs}'.contains(fresh), isFalse);
      });
    }

    // Ejecuta la corrección del correo tal como está escrita en el README.
    for (final unusable in ['', '  ', 'ADMIN@admin.com']) {
      test('se recupera el acceso con el correo "$unusable"', () async {
        final sibling = randomSecret();
        await insert(sibling);
        final id = (await db.execute(
          Sql.named('''
            INSERT INTO platform_users (name, email, password_hash)
            VALUES ('Antigua', @email, @hash) RETURNING id
          '''),
          parameters: {
            'email': unusable,
            'hash': PasswordService.hash(published),
          },
        ))
            .single[0]! as String;
        final fresh = randomSecret();
        await PlatformAdminProvisioner(db)
            .resetPassword(id: id, password: fresh);

        final statement = RegExp(
          r'```sql\s+(UPDATE platform_users\s+SET email[^;]+);',
        ).firstMatch(File('README.md').readAsStringSync())!.group(1)!;
        Future<int> assign(String email) async => (await db.execute(
              statement
                  .replaceAll('<id>', id)
                  .replaceAll('nuevo@empresa.com', email),
            ))
                .affectedRows;
        for (final taken in ['admin@admin.com', ' Admin@Admin.COM ']) {
          expect(await assign(taken), 0);
        }
        expect(await assign(' Nuevo@Example.TEST '), 1);

        final stored = await db.execute(
          Sql.named('SELECT email FROM platform_users WHERE id = @id'),
          parameters: {'id': id},
        );
        expect(stored.single[0], 'nuevo@example.test');

        final other = await startOwn();
        final recovered =
            await login(other, fresh, email: 'nuevo@example.test');
        expect(recovered.status, 200);
        expect((recovered.data['user'] as Map)['id'], id);
        expect((await login(other, sibling)).status, 200);
      });
    }

    test('el cambio de contraseña aplica los mismos requisitos', () async {
      final current = randomSecret();
      final fresh = randomSecret();
      await insert(current);
      final other = await startOwn();
      final token =
          (await login(other, current)).data['access_token'] as String;
      Future<ApiResponse> change(String from, String to) => other.request(
            'PATCH',
            '/api/v1/platform/me/password',
            token: token,
            body: {'current_password': from, 'new_password': to},
          );

      final before = await admins();
      for (final weak in [published, 'corta', current]) {
        final response = await change(current, weak);
        expect(response.status, 400);
        expect(response.body.contains(weak), isFalse);
      }
      expect((await change(randomSecret(), fresh)).status, 401);
      expect(await admins(), before);

      expect((await change(current, fresh)).status, 200);
      expect((await login(other, current)).status, 401);
      expect((await login(other, fresh)).status, 200);
      for (final secret in [current, fresh]) {
        expect('${other.logs}'.contains(secret), isFalse);
      }
    });

    test('una sesión anterior no sustituye una clave publicada', () async {
      final current = randomSecret();
      await insert(current);
      final other = await startOwn();
      final token =
          (await login(other, current)).data['access_token'] as String;
      for (final disclosed in [published, 'change_me_in_dev']) {
        await db.execute(
          Sql.named('UPDATE platform_users SET password_hash = @hash'),
          parameters: {'hash': PasswordService.hash(disclosed)},
        );
        final before = await admins();
        Future<ApiResponse> change(String from) => other.request(
              'PATCH',
              '/api/v1/platform/me/password',
              token: token,
              body: {
                'current_password': from,
                'new_password': randomSecret(),
              },
            );
        final refused = await change(disclosed);
        expect(refused.status, 401);
        expect(refused.body, (await change(randomSecret())).body);
        expect(await admins(), before);
        expect('${other.logs}'.contains(disclosed), isFalse);
      }
      expect('${other.logs}'.contains('reset-password'), isTrue);
    });

    test('un cambio en curso no pisa una recuperación', () async {
      final current = randomSecret();
      final recovered = PasswordService.hash(randomSecret());
      await insert(current);
      final other = await startOwn();
      final token =
          (await login(other, current)).data['access_token'] as String;

      // La recuperación retiene la fila hasta que el cambio la espera.
      late Future<ApiResponse> change;
      final observer = await own.connect();
      addTearDown(observer.close);
      await db.runTx((tx) async {
        await tx.execute(
          Sql.named('UPDATE platform_users SET password_hash = @hash'),
          parameters: {'hash': recovered},
        );
        change = other.request(
          'PATCH',
          '/api/v1/platform/me/password',
          token: token,
          body: {
            'current_password': current,
            'new_password': randomSecret(),
          },
        );
        final deadline = DateTime.now().add(const Duration(seconds: 20));
        while (true) {
          final waiting = await observer.execute(
            'SELECT 1 FROM pg_stat_activity WHERE datname = '
            "current_database() AND wait_event_type = 'Lock'",
          );
          if (waiting.isNotEmpty) break;
          if (DateTime.now().isAfter(deadline)) fail('El cambio no esperó.');
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      expect((await change).status, 401);
      final stored = await db.execute(
        'SELECT password_hash FROM platform_users',
      );
      expect(stored.single[0] == recovered, isTrue);
    });

    test('sin una sesión de plataforma no se ejecuta ninguna operación',
        () async {
      final tenantToken = (await register())['access_token'] as String;
      const id = '00000000-0000-0000-0000-000000000001';
      for (final (method, path) in [
        ('GET', 'me'),
        ('PATCH', 'me/password'),
        ('GET', 'dashboard'),
        ('GET', 'audit-logs'),
        ('GET', 'brands'),
        ('POST', 'brands'),
        ('PATCH', 'brands/$id'),
        ('GET', 'tenants'),
        ('POST', 'tenants'),
        ('GET', 'tenants/$id'),
        ('PATCH', 'tenants/$id'),
        ('GET', 'tenants/$id/users'),
        ('POST', 'tenants/$id/users'),
        ('PATCH', 'tenants/$id/users/$id'),
      ]) {
        for (final token in [null, tenantToken]) {
          final response = await server.request(
            method,
            '/api/v1/platform/$path',
            token: token,
            body: method == 'GET' ? null : <String, Object>{},
          );
          expect(response.status, 401, reason: '$method $path');
        }
      }
    });
  });

  group('aislamiento entre negocios', () {
    late String a;
    late String b;
    late String customerOfA;
    late String bookingOfA;
    const couponOfA = 'SOLO-A';

    Map<String, Object> booking({String? customerId}) => {
          'client_name': 'Cliente',
          'service': 'Servicio',
          'start_at': DateTime.now().toUtc().toIso8601String(),
          if (customerId != null) 'customer_id': customerId,
        };

    Map<String, Object> coupon(String code) => {
          'code': code,
          'discount_type': 'percentage',
          'value': 10,
          'max_uses': 5,
          'expiration_date': DateTime.now()
              .add(const Duration(days: 1))
              .toUtc()
              .toIso8601String(),
        };

    Future<ApiResponse> post(String token, String path, Object body) =>
        server.request('POST', path, token: token, body: body);

    Future<List<dynamic>> list(String token, String path) async =>
        (await server.request('GET', path, token: token)).json['data']
            as List<dynamic>;

    setUpAll(() async {
      a = (await register())['access_token'] as String;
      b = (await register())['access_token'] as String;
      final customer =
          await post(a, '/api/v1/customers', {'name': 'Cliente de A'});
      customerOfA = customer.data['id'] as String;
      final created = await post(a, '/api/v1/bookings', booking());
      bookingOfA = created.data['id'] as String;
      expect(
        (await post(a, '/api/v1/coupons', coupon(couponOfA))).status,
        201,
      );
    });

    test('B no lista clientes, citas ni cupones de A', () async {
      for (final path in [
        '/api/v1/customers',
        '/api/v1/bookings',
        '/api/v1/coupons',
      ]) {
        expect(await list(a, path), isNotEmpty, reason: path);
        expect(await list(b, path), isEmpty, reason: path);
      }
    });

    test('B no puede leer ni modificar registros de A por su id', () async {
      final read = await server.request(
        'GET',
        '/api/v1/customers/$customerOfA',
        token: b,
      );
      final points = await post(
        b,
        '/api/v1/customers/$customerOfA/points',
        {'points': 50, 'reason': 'x'},
      );
      final status = await server.request(
        'PATCH',
        '/api/v1/bookings/$bookingOfA',
        token: b,
        body: {'status': 'cancelled'},
      );
      final redeem = await post(b, '/api/v1/coupons/redeem', {
        'code': couponOfA,
        'idempotency_key': 'b-${randomSecret()}',
      });
      expect(
        [read.status, points.status, status.status, redeem.status],
        [404, 404, 404, 404],
      );
    });

    test('el tenant_id enviado por el cliente se ignora', () async {
      final victim = (await register());
      final attacker = (await register())['access_token'] as String;
      final victimId = (victim['tenant'] as Map)['id'] as String;
      final created = await post(attacker, '/api/v1/transactions', {
        ...sale(),
        'tenant_id': victimId,
      });
      expect(created.status, 201, reason: created.body);
      expect(
        await list(victim['access_token'] as String, '/api/v1/transactions'),
        isEmpty,
      );
    });

    test(
      'una cita no acepta el cliente de otro negocio',
      () async {
        final response = await post(
          b,
          '/api/v1/bookings',
          booking(customerId: customerOfA),
        );
        expect(response.status, anyOf(400, 404), reason: response.body);
      },
      skip: 'Defecto conocido (R07): hoy responde 201. NLP-004/005.',
    );

    test(
      'un canje no acepta el cliente de otro negocio',
      () async {
        await post(b, '/api/v1/coupons', coupon('DE-B'));
        final response = await post(b, '/api/v1/coupons/redeem', {
          'code': 'DE-B',
          'idempotency_key': 'b-${randomSecret()}',
          'customer_id': customerOfA,
        });
        expect(response.status, anyOf(400, 404), reason: response.body);
      },
      skip: 'Defecto conocido (R07): hoy responde 200. NLP-004/005.',
    );

    test(
      'la clave de canje de A no revela nada a B',
      () async {
        final key = 'k-${randomSecret()}';
        final first = await post(a, '/api/v1/coupons/redeem', {
          'code': couponOfA,
          'idempotency_key': key,
        });
        expect(first.status, 200, reason: first.body);
        final response = await post(b, '/api/v1/coupons/redeem', {
          'code': couponOfA,
          'idempotency_key': key,
        });
        expect(response.status, 404, reason: 'respondió ${response.status}');
      },
      skip: 'Defecto conocido (R13): la clave se busca sin filtrar por '
          'negocio y devuelve el cupón ajeno. NLP-004.',
    );

    test(
      'la clave de un movimiento de A no descarta el de B',
      () async {
        final key = '11111111-2222-4333-8444-555555555555';
        final body = {...sale(), 'idempotency_key': key};
        expect((await post(a, '/api/v1/transactions', body)).status, 201);
        final before = (await list(b, '/api/v1/transactions')).length;
        await post(b, '/api/v1/transactions', body);
        expect(await list(b, '/api/v1/transactions'), hasLength(before + 1));
      },
      skip: 'Defecto conocido (R14): la clave es el id global; el movimiento '
          'de B se pierde con respuesta 201. NLP-004/006.',
    );
  });

  group('defectos conocidos', () {
    test(
      'tipo de movimiento inválido responde 400',
      () async {
        final token = (await register())['access_token'] as String;
        final response = await server.request(
          'POST',
          '/api/v1/transactions',
          token: token,
          body: sale(type: 'otro'),
        );
        expect(response.status, 400);
      },
      skip: 'Hoy responde 500: la ruta no valida antes de la base.',
    );

    test(
      'un monto negativo se rechaza',
      () async {
        final token = (await register())['access_token'] as String;
        final response = await server.request(
          'POST',
          '/api/v1/transactions',
          token: token,
          body: sale(amount: -25),
        );
        expect(response.status, 400);
      },
      skip: 'Defecto conocido (R11): hoy se acepta. NLP-009.',
    );

    test(
      'un correo ya registrado responde 409',
      () async {
        await register(email: 'repetido@example.test');
        final second = await server.request(
          'POST',
          '/api/v1/auth/register-business',
          body: {
            'business_name': 'Otro',
            'owner_name': 'Otro',
            'email': 'repetido@example.test',
            'password': ownerPassword,
          },
        );
        expect(second.status, 409);
      },
      skip: 'Defecto conocido (R05): el correo solo es único por negocio.',
    );

    test(
      'un negocio suspendido no puede entrar',
      () async {
        final created = await register(email: 'suspendido@example.test');
        final connection = await database.connect();
        await connection.execute(
          Sql.named("UPDATE tenants SET status = 'suspended' WHERE id = @id"),
          parameters: {'id': (created['tenant'] as Map)['id']},
        );
        await connection.close();
        final login = await server.request(
          'POST',
          '/api/v1/auth/login',
          body: {
            'email': 'suspendido@example.test',
            'password': ownerPassword,
          },
        );
        expect(login.status, isNot(200));
      },
      skip: 'Defecto conocido (R04). NLP-005.',
    );

    test(
      'la descarga de sincronización responde 200',
      () async {
        final token = (await register())['access_token'] as String;
        final response = await server.request(
          'GET',
          '/api/v1/sync/changes?entity_type=transaction',
          token: token,
        );
        expect(response.status, 200, reason: response.body);
      },
      skip: 'Defecto conocido (B04). NLP-006.',
    );
  });
}
