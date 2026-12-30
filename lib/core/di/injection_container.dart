import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';
import 'package:isar_community/isar.dart';
import 'package:path_provider/path_provider.dart';

import 'package:negocio_listo_pro/core/demo/demo_mode.dart';
import 'package:negocio_listo_pro/core/demo/demo_seeder.dart';
import 'package:negocio_listo_pro/core/network/api_client.dart';
import 'package:negocio_listo_pro/core/network/offline_http_client.dart';
import 'package:negocio_listo_pro/core/session/session_context.dart';
import 'package:negocio_listo_pro/core/sync/dispatchers/booking_sync_dispatcher.dart';
import 'package:negocio_listo_pro/core/sync/dispatchers/coupon_sync_dispatcher.dart';
import 'package:negocio_listo_pro/core/sync/dispatchers/customer_sync_dispatcher.dart';
import 'package:negocio_listo_pro/core/sync/dispatchers/transaction_sync_dispatcher.dart';
import 'package:negocio_listo_pro/core/sync/presentation/sync_bloc.dart';
import 'package:negocio_listo_pro/core/sync/pull_sync_service.dart';
import 'package:negocio_listo_pro/core/sync/sync_cursor_model.dart';
import 'package:negocio_listo_pro/core/sync/sync_operation_model.dart';
import 'package:negocio_listo_pro/core/sync/sync_repository.dart';
import 'package:negocio_listo_pro/core/sync/sync_service.dart';
import 'package:negocio_listo_pro/core/sync/sync_status.dart';
import 'package:negocio_listo_pro/features/auth/data/datasources/auth_local_datasource.dart';
import 'package:negocio_listo_pro/features/auth/data/datasources/auth_remote_datasource.dart';
import 'package:negocio_listo_pro/features/auth/data/models/credential_model.dart';
import 'package:negocio_listo_pro/features/auth/data/models/tenant_model.dart';
import 'package:negocio_listo_pro/features/auth/data/models/user_model.dart';
import 'package:negocio_listo_pro/features/auth/data/repositories/auth_repository_impl.dart';
import 'package:negocio_listo_pro/features/auth/domain/repositories/auth_repository.dart';
import 'package:negocio_listo_pro/features/auth/domain/usecases/get_current_session_usecase.dart';
import 'package:negocio_listo_pro/features/auth/domain/usecases/login_usecase.dart';
import 'package:negocio_listo_pro/features/auth/domain/usecases/logout_usecase.dart';
import 'package:negocio_listo_pro/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:negocio_listo_pro/features/bookings/data/datasources/booking_local_datasource.dart';
import 'package:negocio_listo_pro/features/bookings/data/datasources/booking_remote_datasource.dart';
import 'package:negocio_listo_pro/features/bookings/data/models/booking_model.dart';
import 'package:negocio_listo_pro/features/bookings/data/repositories/booking_repository_impl.dart';
import 'package:negocio_listo_pro/features/bookings/domain/repositories/booking_repository.dart';
import 'package:negocio_listo_pro/features/bookings/domain/usecases/add_booking_usecase.dart';
import 'package:negocio_listo_pro/features/bookings/domain/usecases/get_bookings_usecase.dart';
import 'package:negocio_listo_pro/features/bookings/domain/usecases/update_booking_status_usecase.dart';
import 'package:negocio_listo_pro/features/bookings/presentation/bloc/booking_bloc.dart';
import 'package:negocio_listo_pro/features/coupons/data/datasources/coupon_local_datasource.dart';
import 'package:negocio_listo_pro/features/coupons/data/datasources/coupon_remote_datasource.dart';
import 'package:negocio_listo_pro/features/coupons/data/models/coupon_model.dart';
import 'package:negocio_listo_pro/features/coupons/data/repositories/coupon_repository_impl.dart';
import 'package:negocio_listo_pro/features/coupons/domain/repositories/coupon_repository.dart';
import 'package:negocio_listo_pro/features/coupons/domain/usecases/create_coupon_usecase.dart';
import 'package:negocio_listo_pro/features/coupons/domain/usecases/get_coupons_usecase.dart';
import 'package:negocio_listo_pro/features/coupons/domain/usecases/redeem_coupon_usecase.dart';
import 'package:negocio_listo_pro/features/coupons/presentation/bloc/coupon_bloc.dart';
import 'package:negocio_listo_pro/features/dashboard/data/datasources/dashboard_local_datasource.dart';
import 'package:negocio_listo_pro/features/dashboard/data/datasources/dashboard_remote_datasource.dart';
import 'package:negocio_listo_pro/features/dashboard/data/models/transaction_model.dart';
import 'package:negocio_listo_pro/features/dashboard/data/repositories/dashboard_repository_impl.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/repositories/dashboard_repository.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/usecases/add_transaction_usecase.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/usecases/get_dashboard_metrics_usecase.dart';
import 'package:negocio_listo_pro/features/dashboard/presentation/bloc/dashboard_bloc.dart';
import 'package:negocio_listo_pro/features/loyalty/data/datasources/loyalty_local_datasource.dart';
import 'package:negocio_listo_pro/features/loyalty/data/datasources/customer_remote_datasource.dart';
import 'package:negocio_listo_pro/features/loyalty/data/models/customer_model.dart';
import 'package:negocio_listo_pro/features/loyalty/data/repositories/loyalty_repository_impl.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/repositories/loyalty_repository.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/add_customer_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/add_points_to_customer_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/get_customers_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/presentation/bloc/loyalty_bloc.dart';
import 'package:negocio_listo_pro/features/platform_admin/data/datasources/platform_remote_datasource.dart';
import 'package:negocio_listo_pro/features/platform_admin/data/repositories/platform_repository_impl.dart';
import 'package:negocio_listo_pro/features/platform_admin/domain/repositories/platform_repository.dart';
import 'package:negocio_listo_pro/features/platform_admin/presentation/bloc/platform_admin_bloc.dart';

final GetIt sl = GetIt.instance;

Future<void> initDependencyInjection({
  DemoMode demoMode = DemoMode.current,
}) async {
  final appDir = await getApplicationDocumentsDirectory();
  final isar = await Isar.open([
    UserModelSchema,
    CredentialModelSchema,
    TransactionModelSchema,
    BookingModelSchema,
    CustomerModelSchema,
    CouponModelSchema,
    SyncOperationModelSchema,
    SyncCursorModelSchema,
  ], directory: appDir.path, name: demoMode.databaseName);
  sl.registerSingleton<Isar>(isar);

  await seedDemoCredentials(isar);
  if (demoMode.enabled) {
    await DemoSeeder(isar).run(reset: demoMode.reset);
  }

  // Core services
  sl.registerSingleton<SessionContext>(SessionContext());
  // La demostración no usa la red ni los tokens del negocio.
  final httpClient = demoMode.enabled ? OfflineHttpClient() : null;
  sl.registerLazySingleton<ApiClient>(
    () => ApiClient(
      client: httpClient,
      tokenPrefix: demoMode.enabled ? 'demo_' : '',
    ),
  );
  sl.registerLazySingleton<SyncRepository>(() => SyncRepository(sl()));
  sl.registerLazySingleton<SyncService>(() {
    final service = SyncService(syncRepository: sl(), apiClient: sl());
    service.registerDispatcher(
      SyncEntityType.transaction,
      (op) => transactionSyncDispatcher(op, sl()),
    );
    service.registerDispatcher(
      SyncEntityType.booking,
      (op) => bookingSyncDispatcher(op, sl()),
    );
    service.registerDispatcher(
      SyncEntityType.customer,
      (op) => customerSyncDispatcher(op, sl()),
    );
    service.registerDispatcher(
      SyncEntityType.coupon,
      (op) => couponSyncDispatcher(op, sl()),
    );
    return service;
  });
  sl.registerLazySingleton<PullSyncService>(
    () => PullSyncService(apiClient: sl(), isar: sl()),
  );
  sl.registerFactory<SyncBloc>(
    () => SyncBloc(
      syncService: sl(),
      pullSyncService: sl(),
      sessionContext: sl(),
      syncRepository: sl(),
    ),
  );

  // Auth
  sl.registerLazySingleton<AuthLocalDataSource>(
    () => AuthLocalDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<AuthRemoteDataSource>(
    () => AuthRemoteDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<AuthRepository>(
    () => AuthRepositoryImpl(localDataSource: sl()),
  );
  sl.registerLazySingleton(() => LoginUseCase(sl()));
  sl.registerLazySingleton(() => GetCurrentSessionUseCase(sl()));
  sl.registerLazySingleton(() => LogoutUseCase(sl()));
  sl.registerFactory(
    () => AuthBloc(
      loginUseCase: sl(),
      getCurrentSessionUseCase: sl(),
      logoutUseCase: sl(),
    ),
  );

  // Dashboard / Transactions
  sl.registerLazySingleton<DashboardLocalDataSource>(
    () => DashboardLocalDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<DashboardRemoteDataSource>(
    () => DashboardRemoteDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<DashboardRepository>(
    () => DashboardRepositoryImpl(
      localDataSource: sl(),
      syncRepository: sl(),
      syncService: sl(),
      sessionContext: sl(),
    ),
  );
  sl.registerLazySingleton(() => GetDashboardMetricsUseCase(sl()));
  sl.registerLazySingleton(() => AddTransactionUseCase(sl()));
  sl.registerFactory(
    () => DashboardBloc(
      getDashboardMetricsUseCase: sl(),
      addTransactionUseCase: sl(),
    ),
  );

  // Bookings
  sl.registerLazySingleton<BookingLocalDataSource>(
    () => BookingLocalDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<BookingRemoteDataSource>(
    () => BookingRemoteDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<BookingRepository>(
    () => BookingRepositoryImpl(
      localDataSource: sl(),
      syncRepository: sl(),
      syncService: sl(),
      sessionContext: sl(),
    ),
  );
  sl.registerLazySingleton(() => GetBookingsUseCase(sl()));
  sl.registerLazySingleton(() => AddBookingUseCase(sl()));
  sl.registerLazySingleton(() => UpdateBookingStatusUseCase(sl()));
  sl.registerFactory(
    () => BookingBloc(
      getBookingsUseCase: sl(),
      addBookingUseCase: sl(),
      updateBookingStatusUseCase: sl(),
    ),
  );

  // Loyalty / Customers
  sl.registerLazySingleton<LoyaltyLocalDataSource>(
    () => LoyaltyLocalDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<CustomerRemoteDataSource>(
    () => CustomerRemoteDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<LoyaltyRepository>(
    () => LoyaltyRepositoryImpl(
      localDataSource: sl(),
      syncRepository: sl(),
      syncService: sl(),
      sessionContext: sl(),
    ),
  );
  sl.registerLazySingleton(() => GetCustomersUseCase(sl()));
  sl.registerLazySingleton(() => AddCustomerUseCase(sl()));
  sl.registerLazySingleton(() => AddPointsToCustomerUseCase(sl()));
  sl.registerFactory(
    () => LoyaltyBloc(
      getCustomersUseCase: sl(),
      addCustomerUseCase: sl(),
      addPointsToCustomerUseCase: sl(),
    ),
  );

  // Coupons
  sl.registerLazySingleton<CouponLocalDataSource>(
    () => CouponLocalDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<CouponRemoteDataSource>(
    () => CouponRemoteDataSourceImpl(sl()),
  );
  sl.registerLazySingleton<CouponRepository>(
    () => CouponRepositoryImpl(
      localDataSource: sl(),
      syncRepository: sl(),
      syncService: sl(),
      sessionContext: sl(),
    ),
  );
  sl.registerLazySingleton(() => GetCouponsUseCase(sl()));
  sl.registerLazySingleton(() => CreateCouponUseCase(sl()));
  sl.registerLazySingleton(() => RedeemCouponUseCase(sl()));
  sl.registerFactory(
    () => CouponBloc(
      getCouponsUseCase: sl(),
      createCouponUseCase: sl(),
      redeemCouponUseCase: sl(),
    ),
  );

  // Platform Admin
  sl.registerLazySingleton<PlatformRemoteDataSource>(
    () => PlatformRemoteDataSource(client: httpClient),
  );
  sl.registerLazySingleton<PlatformRepository>(
    () => PlatformRepositoryImpl(remoteDataSource: sl()),
  );
  sl.registerFactory(
    () => PlatformAdminBloc(repository: sl()),
  );
}

@visibleForTesting
Future<void> seedDemoCredentials(Isar isar) async {
  await _seedCredentialIfAbsent(
    isar,
    email: 'demo@negociolisto.pro',
    password: 'demo1234',
    userId: 'user-demo',
    displayName: 'Usuario Demo',
    tenantId: 'tenant-demo',
    tenantName: 'Negocio Demo',
  );
  await _seedCredentialIfAbsent(
    isar,
    email: 'test',
    password: 'test',
    userId: 'user-test',
    displayName: 'Usuario de Prueba',
    tenantId: 'tenant-test',
    tenantName: 'Negocio de Prueba',
  );
}

Future<void> _seedCredentialIfAbsent(
  Isar isar, {
  required String email,
  required String password,
  required String userId,
  required String displayName,
  required String tenantId,
  required String tenantName,
}) async {
  final tenant = TenantModel()
    ..tenantId = tenantId
    ..name = tenantName
    ..subscriptionPlan = 'free';

  final credential = CredentialModel()
    ..email = email
    ..passwordHash = hashPassword(password)
    ..userId = userId
    ..displayName = displayName
    ..tenant = tenant;

  // Dentro de la transacción: dos arranques simultáneos no la crean dos veces.
  await isar.writeTxn(() async {
    final existing = await isar.credentialModels
        .filter()
        .emailEqualTo(email, caseSensitive: false)
        .findFirst();
    if (existing != null) return;
    await isar.credentialModels.put(credential);
  });
}
