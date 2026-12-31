import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'package:negocio_listo_pro/core/demo/demo_mode.dart';
import 'package:negocio_listo_pro/core/demo/demo_seeder.dart';
import 'package:negocio_listo_pro/core/di/injection_container.dart';
import 'package:negocio_listo_pro/features/auth/data/models/credential_model.dart';
import 'package:negocio_listo_pro/features/bookings/data/models/booking_model.dart';
import 'package:negocio_listo_pro/features/coupons/data/models/coupon_model.dart';
import 'package:negocio_listo_pro/features/dashboard/data/models/transaction_model.dart';
import 'package:negocio_listo_pro/features/loyalty/data/models/customer_model.dart';

/// Hace que varias siembras coincidan sin depender de tiempos.
///
/// Nadie empieza su escritura número n hasta que todos han llegado a la suya:
/// lo que se haya leído fuera de la transacción ya está leído, y por todos.
class _Rendezvous {
  _Rendezvous(this.parties);

  final int parties;
  final _arrived = <int, int>{};
  final _open = <int, Completer<void>>{};

  Future<void> arrive(int round) {
    final open = _open.putIfAbsent(round, Completer<void>.new);
    final arrived = _arrived[round] = (_arrived[round] ?? 0) + 1;
    if (arrived == parties) open.complete();
    return open.future;
  }
}

/// La base real, con una cita previa a cada transacción de escritura.
class _MeetingIsar extends Fake implements Isar {
  _MeetingIsar(this._isar, this._rendezvous);

  final Isar _isar;
  final _Rendezvous _rendezvous;
  var _writes = 0;

  @override
  String get name => _isar.name;

  @override
  IsarCollection<T> collection<T>() => _isar.collection<T>();

  @override
  Future<T> writeTxn<T>(
    Future<T> Function() callback, {
    bool silent = false,
  }) async {
    await _rendezvous.arrive(_writes++);
    return _isar.writeTxn(callback, silent: silent);
  }
}

void main() {
  late Directory directory;

  setUpAll(() => Isar.initializeIsarCore(download: true));

  setUp(() {
    directory = Directory.systemTemp.createTempSync('nlp018_concurrent_');
  });

  tearDown(() async {
    for (final name in Isar.instanceNames.toList()) {
      await Isar.getInstance(name)?.close();
    }
    directory.deleteSync(recursive: true);
  });

  /// Ejecuta [count] veces [seeding] a la vez. Falla con el primer error.
  Future<void> overlap(
    Isar isar,
    int count,
    Future<void> Function(Isar isar) seeding,
  ) {
    final rendezvous = _Rendezvous(count);
    return Future.wait([
      for (var i = 0; i < count; i++) seeding(_MeetingIsar(isar, rendezvous)),
    ], eagerError: true);
  }

  /// Cantidades que dejan [launches] siembras simultáneas en una base vacía.
  Future<List<int>> seed({required int launches, required bool reset}) async {
    final isar = await Isar.open(
      [
        TransactionModelSchema,
        BookingModelSchema,
        CustomerModelSchema,
        CouponModelSchema,
      ],
      directory: directory.createTempSync().path,
      name: DemoMode.demoDatabaseName,
    );
    final now = DateTime(2026, 5, 4);
    await overlap(
      isar,
      launches,
      (isar) => DemoSeeder(isar, now: now).run(reset: reset),
    );
    final counts = [
      await isar.transactionModels.count(),
      await isar.bookingModels.count(),
      await isar.customerModels.count(),
      await isar.couponModels.count(),
    ];
    await isar.close();
    return counts;
  }

  for (final reset in [false, true]) {
    test(
      'siembras simultáneas no fallan ni duplican (reset: $reset)',
      () async {
        final once = await seed(launches: 1, reset: reset);
        expect(once, everyElement(greaterThan(0)));
        expect(await seed(launches: 2, reset: reset), once);
        expect(await seed(launches: 5, reset: reset), once);
      },
    );
  }

  test('las cuentas simultáneas no fallan ni se duplican', () async {
    final isar = await Isar.open(
      [CredentialModelSchema],
      directory: directory.path,
      name: DemoMode.demoDatabaseName,
    );
    await overlap(isar, 3, seedDemoCredentials);
    final users = await isar.credentialModels
        .where()
        .userIdProperty()
        .findAll();
    expect(users, unorderedEquals(['user-demo', 'user-test']));
  });
}
