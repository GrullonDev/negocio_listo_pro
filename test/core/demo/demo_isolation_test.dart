import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'package:negocio_listo_pro/core/demo/demo_mode.dart';
import 'package:negocio_listo_pro/core/demo/demo_seeder.dart';
import 'package:negocio_listo_pro/core/di/injection_container.dart';
import 'package:negocio_listo_pro/core/network/api_client.dart';
import 'package:negocio_listo_pro/features/bookings/data/models/booking_model.dart';
import 'package:negocio_listo_pro/features/coupons/data/models/coupon_model.dart';
import 'package:negocio_listo_pro/features/dashboard/data/models/transaction_model.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/entities/transaction_entity.dart';
import 'package:negocio_listo_pro/features/loyalty/data/models/customer_model.dart';
import 'package:negocio_listo_pro/features/platform_admin/data/datasources/platform_remote_datasource.dart';

/// Selección de base y reinicio de la demostración, sobre bases desechables en
/// un directorio temporal.
DemoMode _mode({bool seed = false, bool reset = false, bool release = false}) =>
    DemoMode.resolve(seed: seed, reset: reset, release: release);

TransactionModel _sale(String id) => TransactionModel()
  ..transactionId = id
  ..description = 'Venta'
  ..amount = 50
  ..type = TransactionType.income
  ..date = DateTime(2026, 5, 4);

/// Anota cada petición que intenta salir y la rechaza.
class _RecordingHttpClient extends Fake implements HttpClient {
  _RecordingHttpClient(this.requests);

  final List<Uri> requests;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    requests.add(url);
    throw const SocketException('prueba');
  }
}

void main() {
  group('DemoMode', () {
    test('sin opciones usa la base del negocio', () {
      expect(_mode().enabled, isFalse);
      expect(_mode().databaseName, Isar.defaultName);
    });

    test('cualquier opción de demostración usa la base separada', () {
      expect(DemoMode.demoDatabaseName, isNot(Isar.defaultName));
      for (final mode in [
        _mode(seed: true),
        _mode(reset: true),
        _mode(seed: true, reset: true),
      ]) {
        expect(mode.databaseName, DemoMode.demoDatabaseName);
      }
      expect(_mode(seed: true).reset, isFalse);
    });

    test('current refleja las opciones de esta compilación', () {
      const seed = bool.fromEnvironment('DEMO_SEED');
      const reset = bool.fromEnvironment('DEMO_RESET');
      expect(DemoMode.current.enabled, !kReleaseMode && (seed || reset));
      expect(DemoMode.current.reset, !kReleaseMode && reset);
    });

    test('release ignora todas las opciones', () {
      for (final seed in [false, true]) {
        for (final reset in [false, true]) {
          final mode = _mode(seed: seed, reset: reset, release: true);
          expect(mode.enabled, isFalse);
          expect(mode.reset, isFalse);
          expect(mode.databaseName, Isar.defaultName);
        }
      }
    });
  });

  group('sobre bases reales', () {
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    late Directory directory;

    Future<Set<String>> transactionsIn(String name) async {
      final isar = await Isar.open(
        [TransactionModelSchema],
        directory: directory.path,
        name: name,
      );
      final ids = await isar.transactionModels
          .where()
          .transactionIdProperty()
          .findAll();
      await isar.close();
      return ids.toSet();
    }

    /// Arranca la app, añade una venta y la cierra.
    Future<void> launch(DemoMode mode, {String? thenSell}) async {
      await initDependencyInjection(demoMode: mode);
      final isar = sl<Isar>();
      if (thenSell != null) {
        await isar.writeTxn(() => isar.transactionModels.put(_sale(thenSell)));
      }
      await isar.close();
      await sl.reset();
    }

    setUpAll(() async {
      // Antes del binding de pruebas, que bloquea la descarga.
      await Isar.initializeIsarCore(download: true);
      TestWidgetsFlutterBinding.ensureInitialized();
    });

    setUp(() {
      directory = Directory.systemTemp.createTempSync('nlp018_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, (_) async => directory.path);
    });

    tearDown(() async {
      for (final name in Isar.instanceNames.toList()) {
        await Isar.getInstance(name)?.close();
      }
      await sl.reset();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(pathProvider, null);
      directory.deleteSync(recursive: true);
    });

    test('reiniciar la demo solo borra la base de demostración', () async {
      await launch(_mode(), thenSell: 'negocio');

      await launch(_mode(reset: true), thenSell: 'ensayo');
      expect(
        await transactionsIn(DemoMode.demoDatabaseName),
        containsAll(['demo-tx-0', 'ensayo']),
      );

      await launch(_mode(reset: true));
      final demo = await transactionsIn(DemoMode.demoDatabaseName);
      expect(demo, contains('demo-tx-0'));
      expect(demo, isNot(contains('ensayo')));

      expect(await transactionsIn(Isar.defaultName), {'negocio'});
    });

    test('DEMO_SEED conserva lo añadido durante la demo', () async {
      await launch(_mode(seed: true), thenSell: 'en-vivo');
      await launch(_mode(seed: true));
      expect(
        await transactionsIn(DemoMode.demoDatabaseName),
        containsAll(['demo-tx-0', 'en-vivo']),
      );
    });

    test('repetir el arranque de la demo no duplica los datos', () async {
      Future<List<int>> launchAndCount(DemoMode mode, {String? sell}) async {
        await initDependencyInjection(demoMode: mode);
        final isar = sl<Isar>();
        if (sell != null) {
          await isar.writeTxn(() => isar.transactionModels.put(_sale(sell)));
        }
        final counts = [
          await isar.transactionModels.count(),
          await isar.bookingModels.count(),
          await isar.customerModels.count(),
          await isar.couponModels.count(),
        ];
        await isar.close();
        await sl.reset();
        return counts;
      }

      final seeded = await launchAndCount(_mode(seed: true));
      expect(seeded, everyElement(greaterThan(0)));
      expect(await launchAndCount(_mode(seed: true)), seeded);

      final [transactions, ...others] = seeded;
      final withSale = [transactions + 1, ...others];
      expect(await launchAndCount(_mode(seed: true), sell: 'v'), withSale);
      expect(await launchAndCount(_mode(seed: true)), withSale);

      for (var i = 0; i < 2; i++) {
        expect(await launchAndCount(_mode(reset: true)), seeded);
      }
    });

    test('release con DEMO_RESET abre el negocio intacto', () async {
      await launch(_mode(), thenSell: 'negocio');
      final release = _mode(seed: true, reset: true, release: true);
      await launch(release);
      await launch(release);

      expect(await transactionsIn(Isar.defaultName), {'negocio'});
      expect(
        File('${directory.path}/${DemoMode.demoDatabaseName}.isar')
            .existsSync(),
        isFalse,
      );
    });

    test('la demo no usa la red aunque haya un token de negocio', () async {
      FlutterSecureStorage.setMockInitialValues({'access_token': 'negocio'});
      final requests = <Uri>[];
      await HttpOverrides.runZoned(() async {
        await initDependencyInjection(demoMode: _mode(seed: true));
        final api = sl<ApiClient>();
        expect((await api.get('/x')).isOffline, isTrue);
        expect((await api.post('/x', body: {})).isOffline, isTrue);
        expect((await api.patch('/x', body: {})).isOffline, isTrue);
        await expectLater(
          sl<PlatformRemoteDataSource>().login('a@example.test', 'x'),
          throwsA(isA<SocketException>()),
        );
        expect(requests, isEmpty);

        expect(await api.accessToken, isNull);
        await api.saveTokens(accessToken: 'demo', refreshToken: 'demo');
        await api.clearTokens();

        // Control: sin demostración, la misma llamada sí sale.
        await sl<Isar>().close();
        await sl.reset();
        await initDependencyInjection(demoMode: _mode());
        expect(await sl<ApiClient>().accessToken, 'negocio');
        await sl<ApiClient>().get('/x');
        expect(requests, hasLength(1));
      }, createHttpClient: (_) => _RecordingHttpClient(requests));
    });

    test('el sembrador rechaza cualquier base que no sea la demo', () async {
      for (final name in [Isar.defaultName, 't_negocio']) {
        final isar = await Isar.open(
          [TransactionModelSchema],
          directory: directory.path,
          name: name,
        );
        await isar.writeTxn(() => isar.transactionModels.put(_sale('real')));
        for (final reset in [false, true]) {
          await expectLater(
            DemoSeeder(isar).run(reset: reset),
            throwsStateError,
          );
        }
        await isar.close();
        expect(await transactionsIn(name), {'real'});
      }
    });
  });
}
