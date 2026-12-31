import 'dart:io';

import 'package:dartz/dartz.dart' hide State;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:negocio_listo_pro/core/branding/brand_config.dart';
import 'package:negocio_listo_pro/core/di/injection_container.dart';
import 'package:negocio_listo_pro/core/errors/failures.dart';
import 'package:negocio_listo_pro/core/theme/app_theme.dart';
import 'package:negocio_listo_pro/core/theme/responsive.dart';
import 'package:negocio_listo_pro/features/auth/domain/entities/tenant_entity.dart';
import 'package:negocio_listo_pro/features/auth/domain/entities/user_entity.dart';
import 'package:negocio_listo_pro/features/auth/presentation/pages/home_page.dart';
import 'package:negocio_listo_pro/features/bookings/domain/entities/booking_entity.dart';
import 'package:negocio_listo_pro/features/bookings/domain/repositories/booking_repository.dart';
import 'package:negocio_listo_pro/features/bookings/domain/usecases/add_booking_usecase.dart';
import 'package:negocio_listo_pro/features/bookings/domain/usecases/get_bookings_usecase.dart';
import 'package:negocio_listo_pro/features/bookings/domain/usecases/update_booking_status_usecase.dart';
import 'package:negocio_listo_pro/features/bookings/presentation/bloc/booking_bloc.dart';
import 'package:negocio_listo_pro/features/coupons/domain/entities/coupon_entity.dart';
import 'package:negocio_listo_pro/features/coupons/domain/repositories/coupon_repository.dart';
import 'package:negocio_listo_pro/features/coupons/domain/usecases/create_coupon_usecase.dart';
import 'package:negocio_listo_pro/features/coupons/domain/usecases/get_coupons_usecase.dart';
import 'package:negocio_listo_pro/features/coupons/domain/usecases/redeem_coupon_usecase.dart';
import 'package:negocio_listo_pro/features/coupons/presentation/bloc/coupon_bloc.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/entities/financial_metrics_entity.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/entities/transaction_entity.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/repositories/dashboard_repository.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/usecases/add_transaction_usecase.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/usecases/get_dashboard_metrics_usecase.dart';
import 'package:negocio_listo_pro/features/dashboard/presentation/bloc/dashboard_bloc.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/entities/customer_loyalty_entity.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/repositories/loyalty_repository.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/add_customer_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/add_points_to_customer_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/get_customers_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/presentation/bloc/loyalty_bloc.dart';

class _Dashboard implements DashboardRepository {
  @override
  Future<Either<Failure, FinancialMetricsEntity>> getMetrics() async =>
      const Right(
        FinancialMetricsEntity(
          totalIncome: 0,
          totalExpenses: 0,
          orderCount: 0,
          recentTransactions: [],
        ),
      );
  @override
  Future<Either<Failure, void>> addTransaction(TransactionEntity t) async =>
      const Right(null);
}

class _Bookings implements BookingRepository {
  @override
  Future<Either<Failure, List<BookingEntity>>> getBookings() async =>
      const Right([]);
  @override
  Future<Either<Failure, void>> addBooking(BookingEntity b) async =>
      const Right(null);
  @override
  Future<Either<Failure, void>> updateBookingStatus(
    String id,
    BookingStatus status,
  ) async => const Right(null);
}

class _Loyalty implements LoyaltyRepository {
  @override
  Future<Either<Failure, List<CustomerLoyaltyEntity>>> getCustomers() async =>
      const Right([]);
  @override
  Future<Either<Failure, void>> addCustomer(CustomerLoyaltyEntity c) async =>
      const Right(null);
  @override
  Future<Either<Failure, void>> addPoints(String id, int points) async =>
      const Right(null);
}

class _Coupons implements CouponRepository {
  @override
  Future<Either<Failure, List<CouponEntity>>> getCoupons() async =>
      const Right([]);
  @override
  Future<Either<Failure, void>> createCoupon(CouponEntity c) async =>
      const Right(null);
  @override
  Future<Either<Failure, CouponEntity>> redeemCoupon(String code) async =>
      const Left(CouponNotFoundFailure());
}

const _user = UserEntity(
  id: 'u',
  email: 'u@example.com',
  displayName: 'Prueba',
  tenant: TenantEntity(id: 't', name: 'Negocio', subscriptionPlan: 'free'),
  authToken: 'local-u',
);

void main() {
  setUpAll(() async {
    // Fuente real de la app: la fuente de prueba de Flutter mide distinto.
    final inter = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('assets/fonts/inter/Inter-$weight.ttf')
          .readAsBytesSync();
      inter.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await inter.load();

    final dashboard = _Dashboard();
    final bookings = _Bookings();
    final loyalty = _Loyalty();
    final coupons = _Coupons();
    sl.registerFactory(
      () => DashboardBloc(
        getDashboardMetricsUseCase: GetDashboardMetricsUseCase(dashboard),
        addTransactionUseCase: AddTransactionUseCase(dashboard),
      ),
    );
    sl.registerFactory(
      () => BookingBloc(
        getBookingsUseCase: GetBookingsUseCase(bookings),
        addBookingUseCase: AddBookingUseCase(bookings),
        updateBookingStatusUseCase: UpdateBookingStatusUseCase(bookings),
      ),
    );
    sl.registerFactory(
      () => LoyaltyBloc(
        getCustomersUseCase: GetCustomersUseCase(loyalty),
        addCustomerUseCase: AddCustomerUseCase(loyalty),
        addPointsToCustomerUseCase: AddPointsToCustomerUseCase(loyalty),
      ),
    );
    sl.registerFactory(
      () => CouponBloc(
        getCouponsUseCase: GetCouponsUseCase(coupons),
        createCouponUseCase: CreateCouponUseCase(coupons),
        redeemCouponUseCase: RedeemCouponUseCase(coupons),
      ),
    );
  });

  tearDownAll(sl.reset);

  for (final width in [320.0, 360.0, 411.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('inicio y navegación: ${width.toInt()} dp, texto x$scale', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        // Alto de sobra para que las listas construyan también las filas de abajo.
        tester.view.physicalSize = Size(width, 2400);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearAllTestValues);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.forBrand(BrandConfig.house),
            // Mismo límite de escalado que aplica `MyApp`.
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              return MediaQuery(
                data: mq.copyWith(
                  textScaler: mq.textScaler.clamp(
                    minScaleFactor: TextScaleLimits.min,
                    maxScaleFactor: TextScaleLimits.max,
                  ),
                ),
                child: child!,
              );
            },
            home: const HomePage(user: _user),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        for (final label in ['Dashboard', 'Citas', 'Clientes', 'Cupones']) {
          final text = find.descendant(
            of: find.byType(BottomAppBar),
            matching: find.text(label),
          );
          final paragraph = tester.renderObject<RenderParagraph>(
            find.descendant(of: text, matching: find.byType(RichText)),
          );
          final lineTops = paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: 0, extentOffset: label.length),
              )
              .map((box) => box.top)
              .toSet();
          expect(lineTops, hasLength(1), reason: '"$label" se parte en líneas');

          final item = tester.getRect(
            find.ancestor(of: text, matching: find.byType(InkWell)).first,
          );
          final rect = tester.getRect(text);
          expect(rect.left, greaterThanOrEqualTo(item.left - 0.5));
          expect(rect.right, lessThanOrEqualTo(item.right + 0.5));
          expect(rect.bottom, lessThanOrEqualTo(item.bottom + 0.5));
        }
      });
    }
  }
}
