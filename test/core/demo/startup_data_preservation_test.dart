import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'package:negocio_listo_pro/core/di/injection_container.dart';
import 'package:negocio_listo_pro/core/sync/sync_cursor_model.dart';
import 'package:negocio_listo_pro/core/sync/sync_operation_model.dart';
import 'package:negocio_listo_pro/core/sync/sync_status.dart';
import 'package:negocio_listo_pro/features/auth/data/models/credential_model.dart';
import 'package:negocio_listo_pro/features/auth/data/models/tenant_model.dart';
import 'package:negocio_listo_pro/features/auth/data/models/user_model.dart';
import 'package:negocio_listo_pro/features/bookings/data/models/booking_model.dart';
import 'package:negocio_listo_pro/features/bookings/domain/entities/booking_entity.dart';
import 'package:negocio_listo_pro/features/coupons/data/models/coupon_model.dart';
import 'package:negocio_listo_pro/features/coupons/domain/entities/coupon_entity.dart';
import 'package:negocio_listo_pro/features/dashboard/data/models/transaction_model.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/entities/transaction_entity.dart';
import 'package:negocio_listo_pro/features/loyalty/data/models/customer_model.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/entities/customer_loyalty_entity.dart';

/// Arranque completo de la app sobre un dispositivo que ya tiene datos de un
/// negocio con la sesión iniciada.
///
/// `DEMO_RESET` y `DEMO_SEED` se fijan al compilar, así que esta prueba debe
/// pasar también con cada combinación:
///
///     flutter test --dart-define=DEMO_RESET=true test/core/demo
///     flutter test --dart-define=DEMO_SEED=true test/core/demo
///
/// Solo usa un directorio temporal que se borra al terminar.
const _schemas = [
  UserModelSchema,
  CredentialModelSchema,
  TransactionModelSchema,
  BookingModelSchema,
  CustomerModelSchema,
  CouponModelSchema,
  SyncOperationModelSchema,
  SyncCursorModelSchema,
];

TenantModel _tenant() => TenantModel()
  ..tenantId = 'tenant-real'
  ..name = 'Negocio real'
  ..subscriptionPlan = 'free';

Future<void> _writeBusinessData(Isar isar) => isar.writeTxn(() async {
  final day = DateTime(2026, 5, 4, 10);
  await isar.credentialModels.put(
    CredentialModel()
      ..email = 'duena@example.test'
      ..passwordHash = 'hash-de-prueba'
      ..userId = 'user-real'
      ..displayName = 'Dueña'
      ..tenant = _tenant(),
  );
  await isar.userModels.put(
    UserModel()
      ..fixedSessionId = UserModel.sessionId
      ..userId = 'user-real'
      ..email = 'duena@example.test'
      ..displayName = 'Dueña'
      ..authToken = 'local-user-real'
      ..tenant = _tenant(),
  );
  await isar.transactionModels.putAll([
    for (var i = 0; i < 3; i++)
      TransactionModel()
        ..transactionId = 'real-tx-$i'
        ..description = 'Venta $i'
        ..amount = 100.5 + i
        ..type = TransactionType.income
        ..date = day,
  ]);
  await isar.bookingModels.put(
    BookingModel()
      ..bookingId = 'real-bk'
      ..clientName = 'Clienta'
      ..service = 'Corte'
      ..date = day
      ..status = BookingStatus.confirmed,
  );
  await isar.customerModels.put(
    CustomerModel()
      ..customerId = 'real-cu'
      ..name = 'Clienta'
      ..phone = '5550000'
      ..points = 340
      ..tier = LoyaltyTier.silver,
  );
  await isar.couponModels.put(
    CouponModel()
      ..couponId = 'real-cp'
      ..code = 'REAL10'
      ..discountType = DiscountType.percentage
      ..value = 10
      ..expirationDate = day
      ..maxUses = 5
      ..currentUses = 2
      ..isActive = true,
  );
  await isar.syncOperationModels.put(
    SyncOperationModel()
      ..operationId = 'real-op'
      ..tenantId = 'tenant-real'
      ..entityType = SyncEntityType.transaction
      ..entityId = 'real-tx-0'
      ..operationType = SyncOperationType.create
      ..payloadJson = '{"amount":100.5}'
      ..createdAt = day
      ..state = SyncOperationState.pending
      ..retryCount = 0,
  );
  await isar.syncCursorModels.put(
    SyncCursorModel()
      ..tenantId = 'tenant-real'
      ..entityType = SyncEntityType.transaction
      ..cursor = 'cursor-real'
      ..updatedAt = day,
  );
});

/// Copia de todas las colecciones, con sus ids internos.
Future<Map<String, List<Map<String, dynamic>>>> _snapshot(Isar isar) async => {
  'user': await isar.userModels.where().exportJson(),
  'credential': await isar.credentialModels.where().exportJson(),
  'transaction': await isar.transactionModels.where().exportJson(),
  'booking': await isar.bookingModels.where().exportJson(),
  'customer': await isar.customerModels.where().exportJson(),
  'coupon': await isar.couponModels.where().exportJson(),
  'syncOperation': await isar.syncOperationModels.where().exportJson(),
  'syncCursor': await isar.syncCursorModels.where().exportJson(),
};

void main() {
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;

  Future<Isar> openBusiness() => Isar.open(_schemas, directory: directory.path);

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

  test('dos arranques conservan todos los datos del negocio', () async {
    var business = await openBusiness();
    await _writeBusinessData(business);
    final before = await _snapshot(business);
    expect(before.values, everyElement(isNotEmpty));
    await business.close();

    for (var launch = 0; launch < 2; launch++) {
      await initDependencyInjection();
      await sl<Isar>().close();
      await sl.reset();
    }

    business = await openBusiness();
    final after = await _snapshot(business);
    // Las cuentas locales de demostración se siguen añadiendo al arrancar
    // (NLP-016): las que ya existían no cambian.
    expect(after.remove('credential'), containsAll(before['credential']!));
    before.remove('credential');
    expect(after, before);
  });

  test('una base de negocio vacía no recibe datos de ejemplo', () async {
    await initDependencyInjection();
    await sl<Isar>().close();

    final business = await openBusiness();
    expect(await business.transactionModels.count(), 0);
    expect(await business.bookingModels.count(), 0);
    expect(await business.customerModels.count(), 0);
    expect(await business.couponModels.count(), 0);
  });
}
