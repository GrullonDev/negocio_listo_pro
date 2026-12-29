import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';

import 'package:negocio_listo_pro/core/network/api_client.dart';
import 'package:negocio_listo_pro/core/session/session_context.dart';
import 'package:negocio_listo_pro/core/sync/sync_operation_model.dart';
import 'package:negocio_listo_pro/core/sync/sync_repository.dart';
import 'package:negocio_listo_pro/core/sync/sync_service.dart';
import 'package:negocio_listo_pro/core/sync/sync_status.dart';
import 'package:negocio_listo_pro/features/auth/data/datasources/auth_local_datasource.dart';
import 'package:negocio_listo_pro/features/auth/data/models/tenant_model.dart';
import 'package:negocio_listo_pro/features/auth/data/models/user_model.dart';
import 'package:negocio_listo_pro/features/auth/domain/entities/tenant_entity.dart';
import 'package:negocio_listo_pro/features/auth/domain/entities/user_entity.dart';
import 'package:negocio_listo_pro/features/bookings/data/datasources/booking_local_datasource.dart';
import 'package:negocio_listo_pro/features/bookings/data/models/booking_model.dart';
import 'package:negocio_listo_pro/features/bookings/data/repositories/booking_repository_impl.dart';
import 'package:negocio_listo_pro/features/bookings/domain/entities/booking_entity.dart';
import 'package:negocio_listo_pro/features/coupons/data/datasources/coupon_local_datasource.dart';
import 'package:negocio_listo_pro/features/coupons/data/models/coupon_model.dart';
import 'package:negocio_listo_pro/features/coupons/data/repositories/coupon_repository_impl.dart';
import 'package:negocio_listo_pro/features/coupons/domain/entities/coupon_entity.dart';
import 'package:negocio_listo_pro/features/dashboard/data/datasources/dashboard_local_datasource.dart';
import 'package:negocio_listo_pro/features/dashboard/data/models/transaction_model.dart';
import 'package:negocio_listo_pro/features/dashboard/data/repositories/dashboard_repository_impl.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/entities/transaction_entity.dart';
import 'package:negocio_listo_pro/features/loyalty/data/datasources/loyalty_local_datasource.dart';
import 'package:negocio_listo_pro/features/loyalty/data/models/customer_model.dart';
import 'package:negocio_listo_pro/features/loyalty/data/repositories/loyalty_repository_impl.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/entities/customer_loyalty_entity.dart';

/// Aislamiento entre negocios en un mismo dispositivo, con el código actual.
///
/// Las pruebas omitidas describen fugas confirmadas que NLP-004 debe cerrar;
/// `flutter test --run-skipped` las ejecuta. NLP-004 cambiará cómo se
/// construyen estos repositorios: las aserciones deben conservarse.
const _leak = 'Fuga conocida (R01/B11): los datos locales no se separan por '
    'negocio. NLP-004.';

UserEntity _user(String business) => UserEntity(
      id: 'user-$business',
      email: '$business@example.test',
      displayName: business,
      tenant: TenantEntity(
        id: 'tenant-$business',
        name: business,
        subscriptionPlan: 'free',
      ),
      authToken: 'local-user-$business',
    );

CouponEntity _coupon(String id, String code) => CouponEntity(
      id: id,
      code: code,
      discountType: DiscountType.percentage,
      value: 10,
      expirationDate: DateTime.now().add(const Duration(days: 1)),
      maxUses: 5,
      currentUses: 0,
      isActive: true,
    );

void main() {
  late Directory directory;
  late Isar isar;
  late SessionContext session;
  late DashboardRepositoryImpl finances;
  late BookingRepositoryImpl bookings;
  late LoyaltyRepositoryImpl loyalty;
  late CouponRepositoryImpl coupons;
  late SyncRepository queue;

  Future<Isar> open() => Isar.open(
        [
          UserModelSchema,
          TransactionModelSchema,
          BookingModelSchema,
          CustomerModelSchema,
          CouponModelSchema,
          SyncOperationModelSchema,
        ],
        directory: directory.path,
        name: 'isolation',
      );

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('nlp_isolation_');
    isar = await open();
    session = SessionContext();
    queue = SyncRepository(isar);
    final sync = SyncService(syncRepository: queue, apiClient: ApiClient());
    finances = DashboardRepositoryImpl(
      localDataSource: DashboardLocalDataSourceImpl(isar),
      syncRepository: queue,
      syncService: sync,
      sessionContext: session,
    );
    bookings = BookingRepositoryImpl(
      localDataSource: BookingLocalDataSourceImpl(isar),
      syncRepository: queue,
      syncService: sync,
      sessionContext: session,
    );
    loyalty = LoyaltyRepositoryImpl(
      localDataSource: LoyaltyLocalDataSourceImpl(isar),
      syncRepository: queue,
      syncService: sync,
      sessionContext: session,
    );
    coupons = CouponRepositoryImpl(
      localDataSource: CouponLocalDataSourceImpl(isar),
      syncRepository: queue,
      syncService: sync,
      sessionContext: session,
    );
  });

  tearDown(() async {
    if (isar.isOpen) await isar.close(deleteFromDisk: true);
    directory.deleteSync(recursive: true);
  });

  /// El negocio A registra datos sin conexión.
  Future<void> seedBusinessA() async {
    session.setUser(_user('a'));
    final now = DateTime.now();
    final results = [
      await finances.addTransaction(
        TransactionEntity(
          id: 'tx-a',
          description: 'Venta de A',
          amount: 100,
          type: TransactionType.income,
          date: now,
        ),
      ),
      await bookings.addBooking(
        BookingEntity(
          id: 'bk-a',
          clientName: 'Cliente de A',
          service: 'Servicio',
          date: now,
          status: BookingStatus.pending,
        ),
      ),
      await loyalty.addCustomer(
        const CustomerLoyaltyEntity(
          id: 'cu-a',
          name: 'Cliente de A',
          phone: '5555-0000',
          points: 10,
          tier: LoyaltyTier.bronze,
          visitHistory: [],
        ),
      ),
      await coupons.createCoupon(_coupon('cp-a', 'PROMO')),
    ];
    expect(results.every((r) => r.isRight()), isTrue);
  }

  Future<List<int>> visibleCounts() async => [
        (await finances.getMetrics()).fold((_) => -1, (m) => m.orderCount),
        (await bookings.getBookings()).fold((_) => -1, (l) => l.length),
        (await loyalty.getCustomers()).fold((_) => -1, (l) => l.length),
        (await coupons.getCoupons()).fold((_) => -1, (l) => l.length),
      ];

  test('al volver a A, sus datos siguen ahí', () async {
    await seedBusinessA();
    session
      ..clear()
      ..setUser(_user('b'))
      ..clear()
      ..setUser(_user('a'));
    expect(await visibleCounts(), [1, 1, 1, 1]);
  });

  test('tras reiniciar se restaura el negocio de la sesión guardada', () async {
    await AuthLocalDataSourceImpl(isar).cacheSession(
      UserModel.fromEntity(_user('a'))..tenant = TenantModel.fromEntity(
          _user('a').tenant,
        ),
    );
    await isar.close();
    isar = await open();
    final cached = await AuthLocalDataSourceImpl(isar).getCachedSession();
    expect(cached.tenant.tenantId, 'tenant-a');
  });

  test(
    'B no ve movimientos, citas, clientes ni cupones de A',
    () async {
      await seedBusinessA();
      session
        ..clear()
        ..setUser(_user('b'));
      expect(await visibleCounts(), [0, 0, 0, 0]);
    },
    skip: _leak,
  );

  test(
    'B no puede sumar puntos al cliente de A',
    () async {
      await seedBusinessA();
      session.setUser(_user('b'));
      expect((await loyalty.addPoints('cu-a', 50)).isLeft(), isTrue);
    },
    skip: _leak,
  );

  test(
    'B puede usar un código de cupón que A ya usa',
    () async {
      await seedBusinessA();
      session.setUser(_user('b'));
      final result = await coupons.createCoupon(_coupon('cp-b', 'PROMO'));
      expect(result.isRight(), isTrue);
    },
    skip: _leak,
  );

  test(
    'la cola pendiente de B no contiene operaciones de A',
    () async {
      for (final business in ['a', 'b']) {
        await queue.enqueue(
          tenantId: 'tenant-$business',
          entityType: SyncEntityType.transaction,
          entityId: 'tx-$business',
          operationType: SyncOperationType.create,
          payload: {},
        );
      }
      // `getPending` es lo que se envía con el token de la sesión activa.
      final pending = await queue.getPending();
      expect(pending.map((op) => op.tenantId).toSet(), {'tenant-b'});
    },
    skip: _leak,
  );
}
