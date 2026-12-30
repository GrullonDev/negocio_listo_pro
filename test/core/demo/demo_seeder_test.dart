import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:isar_community/isar.dart';
import 'package:negocio_listo_pro/core/demo/demo_seeder.dart';
import 'package:negocio_listo_pro/features/bookings/data/models/booking_model.dart';
import 'package:negocio_listo_pro/features/coupons/data/models/coupon_model.dart';
import 'package:negocio_listo_pro/features/dashboard/data/models/transaction_model.dart';
import 'package:negocio_listo_pro/features/dashboard/domain/entities/transaction_entity.dart';
import 'package:negocio_listo_pro/features/loyalty/data/models/customer_model.dart';

void main() {
  test('el ensayo conserva las operaciones de la base de negocio', () async {
    await Isar.initializeIsarCore(download: true);
    final dir = Directory.systemTemp.createTempSync();
    addTearDown(() => dir.deleteSync(recursive: true));
    Future<Isar> open(String name) async {
      final db = await Isar.open(
        [
          TransactionModelSchema,
          BookingModelSchema,
          CouponModelSchema,
          CustomerModelSchema,
        ],
        directory: dir.path,
        name: name,
      );
      addTearDown(db.close);
      return db;
    }

    final business = await open(Isar.defaultName);
    final demo = await open(DemoSeeder.databaseName);
    final sale = TransactionModel()
      ..transactionId = 'business-sale'
      ..description = 'Venta'
      ..amount = 15
      ..type = TransactionType.income
      ..date = DateTime(2026);
    await business.writeTxn(() => business.transactionModels.put(sale));
    await DemoSeeder(business).run();
    await DemoSeeder(demo).run();
    final initialCount = await demo.transactionModels.count();
    await demo.writeTxn(
      () => demo.transactionModels.put(
        TransactionModel.fromEntity(sale.toEntity()),
      ),
    );
    await DemoSeeder(demo).run();
    expect(await demo.transactionModels.count(), initialCount + 1);
    expect(
      await demo.transactionModels
          .filter()
          .transactionIdEqualTo('business-sale')
          .count(),
      1,
    );
    expect(
      (await business.transactionModels.where().findAll()).single.transactionId,
      'business-sale',
    );
    expect(initialCount, DemoSeeder.enabled ? greaterThan(0) : 0);
  });
}
