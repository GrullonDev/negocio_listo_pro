import 'package:dartz/dartz.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:negocio_listo_pro/core/errors/failures.dart';
import 'package:negocio_listo_pro/core/theme/app_theme.dart';
import 'package:negocio_listo_pro/core/usecases/usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/entities/customer_loyalty_entity.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/add_customer_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/add_points_to_customer_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/domain/usecases/get_customers_usecase.dart';
import 'package:negocio_listo_pro/features/loyalty/presentation/bloc/loyalty_bloc.dart';
import 'package:negocio_listo_pro/features/loyalty/presentation/bloc/loyalty_event.dart';
import 'package:negocio_listo_pro/features/loyalty/presentation/pages/loyalty_page.dart';

class _Customers implements GetCustomersUseCase {
  @override
  Future<Either<Failure, List<CustomerLoyaltyEntity>>> call(
    NoParams params,
  ) async => Right([
    CustomerLoyaltyEntity(
      id: 'c1',
      name: 'Cliente Sintético de Nombre Muy Largo',
      phone: '809-555-0100',
      points: 1240,
      tier: LoyaltyTier.platinum,
      visitHistory: [DateTime(2026)],
    ),
  ]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Add implements AddCustomerUseCase {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _AddPoints implements AddPointsToCustomerUseCase {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const title = 'Escalafón de Niveles';

  setUpAll(() async {
    // Con la fuente real, los anchos son los que se ven en el teléfono.
    final loader = FontLoader('Inter');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/inter/Inter-$weight.ttf'));
    }
    await loader.load();
  });

  for (final width in [320.0, 360.0]) {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('sin desbordes a $width dp y texto x$scale', (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(width, 700);
        addTearDown(tester.view.reset);
        final bloc = LoyaltyBloc(
          getCustomersUseCase: _Customers(),
          addCustomerUseCase: _Add(),
          addPointsToCustomerUseCase: _AddPoints(),
        )..add(const LoadCustomers());
        addTearDown(bloc.close);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: Scaffold(
              body: BlocProvider.value(value: bloc, child: const LoyaltyPage()),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text(title),
          200,
          scrollable: find
              .byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              )
              .first,
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final paragraph = tester.renderObject<RenderParagraph>(
          find.text(title),
        );
        expect(paragraph.didExceedMaxLines, isFalse);
        final card = tester.getRect(
          find.ancestor(of: find.text(title), matching: find.byType(Card)),
        );
        expect(tester.getRect(find.text(title)).right, lessThan(card.right));
      });
    }
  }
}
