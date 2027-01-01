import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:daily_collection_app/models/collection_model.dart';
import 'package:daily_collection_app/models/erp_billing_models.dart';
import 'package:daily_collection_app/models/pending_bill_model.dart';
import 'package:daily_collection_app/models/cash_handover_model.dart';
import 'package:daily_collection_app/models/vehicle_collection_model.dart';
import 'package:daily_collection_app/models/user_model.dart';
import 'package:daily_collection_app/providers/collection_provider.dart';
import 'package:daily_collection_app/services/supabase_service.dart';
import 'package:daily_collection_app/services/vehicle_team_report_service.dart';

final day = DateTime(2027, 1, 1);
UserModel person(String id, {UserRole role = UserRole.driver}) =>
    UserModel(id: id, phone: id, name: id, role: role, password: 'test');
PendingBillModel bill(String id) => PendingBillModel(
  id: id,
  businessName: 'Purva Enterprises',
  shopId: id,
  shopName: id,
  billNumber: id,
  totalAmount: 1000,
  routeId: 'route',
  routeName: 'Route',
  invoiceDate: day,
  deliveryDate: day,
);
CollectionModel receipt(
  String id,
  String staff,
  double amount, {
  PaymentMode mode = PaymentMode.cash,
}) => CollectionModel(
  id: id,
  businessName: 'Purva Enterprises',
  shopId: staff,
  shopName: staff,
  routeId: 'route',
  routeName: 'Route',
  billNumber: staff,
  billAmount: 1000,
  collectedAmount: amount,
  paymentMode: mode,
  salesmanName: staff,
  collectedAt: day,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CollectionProvider p;
  setUp(() async {
    SupabaseService.forceTestOffline = true;
    SharedPreferences.setMockInitialValues({
      'app_sample_data_initialized_v1': true,
      'forced_clean_transactions_v5': true,
    });
    p = CollectionProvider(autoInitialize: false);
    await p.initialize();
  });
  tearDown(() {
    p.dispose();
    SupabaseService.forceTestOffline = null;
  });
  Future<void> team() async {
    await p.addPendingBill(bill('A'));
    await p.addPendingBill(bill('B'));
    await p.dispatchBillsToDriver(
      bills: [bill('A'), bill('B')],
      driver: person('A'),
      secondDriver: person('B'),
      vehicleNo: 'MH 14 1000',
      dispatchDate: day,
    );
  }

  Future<void> collect(
    String id,
    double amount, {
    PaymentMode mode = PaymentMode.cash,
  }) async {
    p.setCurrentUser(person(id));
    await p.addCollection(
      receipt('$id-${mode.name}', id, amount, mode: mode),
      syncPendingBill: false,
      sendAutoWhatsApp: false,
    );
  }

  test(
    'both drivers see same bills and completion, unrelated driver sees none; legacy dispatch roundtrips',
    () async {
      await team();
      for (final id in ['A', 'B']) {
        expect(p.getDispatchedBillsForDriver(person(id)).length, 2);
        expect(p.getDispatchedShopsForDriver(person(id)).length, 2);
      }
      expect(p.getDispatchedBillsForDriver(person('C')), isEmpty);
      final d = DeliveryDispatchModel.fromJson(
        p.getDispatchForBill('A')!.toJson(),
      );
      expect(d.includesDriver('B'), isTrue);
      expect(d.copyWith(status: 'delivered_pending').secondDriverId, 'B');
      final legacy = d.toJson()
        ..remove('secondDriverId')
        ..remove('secondDriverName');
      expect(DeliveryDispatchModel.fromJson(legacy).secondDriverId, '');
      await p.markDeliveryPending(bill: bill('A'), driver: person('B'));
      expect(p.getDispatchedBillsForDriver(person('A')).map((b) => b.id), [
        'B',
      ]);
      expect(p.getDispatchedBillsForDriver(person('B')).map((b) => b.id), [
        'B',
      ]);
    },
  );
  test('rejects same person twice and a team without a vehicle', () async {
    await expectLater(
      p.dispatchBillsToDriver(
        bills: [bill('A')],
        driver: person('A'),
        secondDriver: person('A'),
        vehicleNo: 'V',
      ),
      throwsStateError,
    );
    await expectLater(
      p.dispatchBillsToDriver(
        bills: [bill('A')],
        driver: person('A'),
        secondDriver: person('B'),
      ),
      throwsStateError,
    );
  });
  test(
    'receipt vehicle survives cloud JSON and reassignment without moving historical cash',
    () async {
      await team();
      await collect('B', 600);
      final c = p.vehicleReceipts(day, 'MH141000').single;
      expect(c.collectorId, 'B');
      expect(c.vehicleNo, 'MH 14 1000');
      final remote = c.toSupabaseJson();
      expect(remote.containsKey('vehicleNo'), isFalse);
      final restored = CollectionModel.fromJson(remote);
      expect(restored.vehicleNo, c.vehicleNo);
      expect(restored.collectorId, 'B');
      p.setCurrentUser(person('Office', role: UserRole.office));
      await p.dispatchBillsToDriver(
        bills: [bill('B')],
        driver: person('B'),
        vehicleNo: 'Other vehicle',
        dispatchDate: day,
      );
      expect(p.vehicleReceipts(day, 'MH141000').single.id, c.id);
    },
  );
  test(
    'reports merge once by vehicle, cash excludes UPI, explicit half split and inclusive date totals persist',
    () async {
      await team();
      await collect('A', 1000);
      await collect('B', 500);
      await collect('B', 300, mode: PaymentMode.upi);
      for (final id in ['A', 'B']) {
        p.setCurrentUser(person(id));
        await p.submitVehicleReport(
          date: day,
          vehicle: 'MH141000',
          countedCash: id == 'A' ? 900 : 400,
        );
      }
      // Repeated submission updates one report.
      await p.submitVehicleReport(
        date: day,
        vehicle: 'MH141000',
        countedCash: 400,
      );
      expect(p.vehicleReports(day, 'MH141000').length, 2);
      expect(
        p
            .vehicleReports(day, 'MH141000')
            .fold<double>(0, (s, h) => s + h.totalExpected),
        1500,
      );
      final snapshot = VehicleTeamReportService.cashSnapshot(
        p.vehicleReceipts(day, 'MH141000'),
      );
      await expectLater(
        p.confirmVehicleCash(
          date: day,
          vehicle: 'MH141000',
          actualCash: 1300,
          responsibleIds: {'A', 'B'},
          reviewedCashSnapshot: snapshot,
        ),
        throwsStateError,
      );
      p.setCurrentUser(person('Admin', role: UserRole.superAdmin));
      await expectLater(
        p.confirmVehicleCash(
          date: day,
          vehicle: 'MH141000',
          actualCash: 1300,
          responsibleIds: {},
          reviewedCashSnapshot: snapshot,
        ),
        throwsStateError,
      );
      await p.confirmVehicleCash(
        date: day,
        vehicle: 'MH141000',
        actualCash: 1300,
        responsibleIds: {'A', 'B'},
        reviewedCashSnapshot: snapshot,
      );
      expect(p.vehicleSettlement(day, 'MH141000')!.shortageSharesPaise, {
        'A': 10000,
        'B': 10000,
      });
      await p.confirmVehicleCash(
        date: day,
        vehicle: 'MH141000',
        actualCash: 1400,
        responsibleIds: {'A', 'B'},
        reviewedCashSnapshot: snapshot,
      );
      expect(p.shortagesForPerson('A', day, day).length, 1);
      expect(
        p.shortagesForPerson('A', day, day).single.shortageSharesPaise['A'],
        5000,
      );
      expect(
        p.shortagesForPerson(
          'A',
          day.add(const Duration(days: 1)),
          day.add(const Duration(days: 2)),
        ),
        isEmpty,
      );
      final restarted = CollectionProvider(autoInitialize: false);
      await restarted.initialize();
      expect(restarted.vehicleSettlement(day, 'MH141000')!.actualCash, 1400);
      expect(
        restarted
            .shortagesForPerson('B', day, day)
            .single
            .shortageSharesPaise['B'],
        5000,
      );
      restarted.dispose();
    },
  );
  test(
    'stale receipt snapshot blocks charges; report must be resubmitted after new cash',
    () async {
      await team();
      await collect('A', 1000);
      await collect('B', 500);
      for (final id in ['A', 'B']) {
        p.setCurrentUser(person(id));
        await p.submitVehicleReport(
          date: day,
          vehicle: 'MH141000',
          countedCash: 500,
        );
      }
      final old = VehicleTeamReportService.cashSnapshot(
        p.vehicleReceipts(day, 'MH141000'),
      );
      await collect('B', 700);
      p.setCurrentUser(person('Admin', role: UserRole.superAdmin));
      await expectLater(
        p.confirmVehicleCash(
          date: day,
          vehicle: 'MH141000',
          actualCash: 1000,
          responsibleIds: {'A', 'B'},
          reviewedCashSnapshot: old,
        ),
        throwsStateError,
      );
      await expectLater(
        p.confirmVehicleCash(
          date: day,
          vehicle: 'MH141000',
          actualCash: 1000,
          responsibleIds: {'A', 'B'},
          reviewedCashSnapshot: VehicleTeamReportService.cashSnapshot(
            p.vehicleReceipts(day, 'MH141000'),
          ),
        ),
        throwsStateError,
      );
      expect(p.vehicleSettlement(day, 'MH141000'), isNull);
    },
  );
  test(
    'missing teammate report, outsider selection, one-person charge and surplus',
    () async {
      await team();
      await collect('A', 1000);
      await p.submitVehicleReport(
        date: day,
        vehicle: 'MH141000',
        countedCash: 800,
      );
      final snapshot = VehicleTeamReportService.cashSnapshot(
        p.vehicleReceipts(day, 'MH141000'),
      );
      p.setCurrentUser(person('Admin', role: UserRole.superAdmin));
      await expectLater(
        p.confirmVehicleCash(
          date: day,
          vehicle: 'MH141000',
          actualCash: 800,
          responsibleIds: {'A'},
          reviewedCashSnapshot: snapshot,
        ),
        throwsStateError,
      );
      p.setCurrentUser(person('B'));
      await p.submitVehicleReport(
        date: day,
        vehicle: 'MH141000',
        countedCash: 0,
      );
      p.setCurrentUser(person('Admin', role: UserRole.superAdmin));
      await expectLater(
        p.confirmVehicleCash(
          date: day,
          vehicle: 'MH141000',
          actualCash: 800,
          responsibleIds: {'C'},
          reviewedCashSnapshot: snapshot,
        ),
        throwsStateError,
      );
      await p.confirmVehicleCash(
        date: day,
        vehicle: 'MH141000',
        actualCash: 800,
        responsibleIds: {'A'},
        reviewedCashSnapshot: snapshot,
      );
      expect(p.vehicleSettlement(day, 'MH141000')!.shortageSharesPaise, {
        'A': 20000,
      });
      await p.confirmVehicleCash(
        date: day,
        vehicle: 'MH141000',
        actualCash: 1100,
        responsibleIds: {},
        reviewedCashSnapshot: snapshot,
      );
      expect(p.shortagesForPerson('A', day, day), isEmpty);
    },
  );
  test(
    'vehicle handover cannot be replaced or duplicated through personal report',
    () async {
      await team();
      await collect('A', 1000);
      await p.submitVehicleReport(
        date: day,
        vehicle: 'MH141000',
        countedCash: 900,
      );
      final h = p.vehicleReports(day, 'MH141000').single;
      for (final id in [h.id, 'other-id']) {
        await expectLater(
          p.saveCashHandover(
            CashHandoverModel(
              id: id,
              date: day,
              businessName: 'All',
              salesmanName: 'A',
              totalCounted: 900,
              totalExpected: 1000,
              variance: -100,
            ),
          ),
          throwsStateError,
        );
      }
      expect(p.vehicleReports(day, 'MH141000').single.collectorId, 'A');
    },
  );
  test(
    'second driver can collect dispatched bills outside static routes, receipt counted once',
    () async {
      final first = bill('A');
      final second = first.copyWith(id: 'A2', billNumber: 'A2');
      await p.addPendingBill(first);
      await p.addPendingBill(second);
      await p.dispatchBillsToDriver(
        bills: [first, second],
        driver: person('A'),
        secondDriver: person('B'),
        vehicleNo: 'V',
        dispatchDate: day,
      );
      p.setCurrentUser(person('B').copyWith(assignedRouteIds: ['other-route']));
      await p.recordPaymentForBills(
        allocations: {'A': 500, 'A2': 500},
        amount: 1000,
        paymentMode: PaymentMode.cash,
        collectionDate: day,
        receiptId: 'combined',
      );
      final receipts = p.vehicleReceipts(day, 'V');
      expect(receipts.length, 1);
      expect(receipts.single.billAllocations.length, 2);
      expect(
        VehicleTeamReportService.totalPaise(
          VehicleTeamReportService.cashSnapshot(receipts),
        ),
        100000,
      );
      final unrelated = first.copyWith(id: 'X', billNumber: 'X');
      await p.addPendingBill(unrelated);
      await expectLater(
        p.recordPaymentForBills(
          allocations: {'X': 100},
          amount: 100,
          paymentMode: PaymentMode.cash,
          collectionDate: day,
          receiptId: 'unassigned',
        ),
        throwsStateError,
      );
    },
  );
  test('UPI, bank and cheques never create cash shortage', () async {
    await team();
    for (final mode in [
      PaymentMode.upi,
      PaymentMode.netBanking,
      PaymentMode.cheque,
    ]) {
      await collect('B', 500, mode: mode);
    }
    for (final id in ['A', 'B']) {
      p.setCurrentUser(person(id));
      await p.submitVehicleReport(
        date: day,
        vehicle: 'MH141000',
        countedCash: 0,
      );
    }
    final snapshot = VehicleTeamReportService.cashSnapshot(
      p.vehicleReceipts(day, 'MH141000'),
    );
    expect(snapshot, isEmpty);
    p.setCurrentUser(person('Admin', role: UserRole.superAdmin));
    await p.confirmVehicleCash(
      date: day,
      vehicle: 'MH141000',
      actualCash: 0,
      responsibleIds: {},
      reviewedCashSnapshot: snapshot,
    );
    expect(p.vehicleSettlement(day, 'MH141000')!.shortageSharesPaise, isEmpty);
    expect(p.shortagesForPerson('B', day, day), isEmpty);
  });
  test(
    'paise split is exact, surplus charges nobody, legacy handovers/slips still deserialize',
    () {
      expect(VehicleTeamReportService.splitShortage(101, ['B', 'A', 'A']), {
        'A': 51,
        'B': 50,
      });
      expect(VehicleTeamReportService.splitShortage(-100, []), isEmpty);
      final h = CashHandoverModel.fromJson({
        'id': 'old',
        'date': day.toIso8601String(),
      });
      expect(h.vehicleNo, '');
      final v = VehicleCollectionModel.fromJson({
        'id': 'old',
        'date': day.toIso8601String(),
      });
      expect(v.isTeamSettlement, false);
    },
  );
}
