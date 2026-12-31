import 'package:daily_collection_app/models/erp_settings_model.dart';
import 'package:daily_collection_app/services/invoice_number_allocator.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final date = DateTime(2027, 1, 1);
  final series = InvoiceSeriesConfig.startingFrom('M262707334');
  test('two PCs starting on the same number claim distinct consecutive numbers', () async {
    final claims = <String>{};
    Future<String> save() => InvoiceNumberAllocator.allocate(
      series: series, date: date, usedNumbers: const [],
      tryClaim: (n) async { await Future<void>.delayed(Duration.zero); return claims.add(n); },
    );
    final numbers = await Future.wait([save(), save(), save(), save()]);
    expect(numbers.toSet(), {'M262707334','M262707335','M262707336','M262707337'});
  });
  test('permanent claims skip deleted, reserved and cancelled numbers after restored settings', () async {
    final claims = {'M262707334', 'M262707335', 'M262707336'};
    expect(await InvoiceNumberAllocator.allocate(series: series, date: date,
      usedNumbers: claims, tryClaim: (n) async => claims.add(n)), 'M262707337');
  });
  test('unrelated firm numbers do not change this series', () async {
    expect(await InvoiceNumberAllocator.allocate(series: series, date: date,
      usedNumbers: const ['P262799999'], tryClaim: (_) async => true), 'M262707334');
  });
  test('connection failure never issues an unclaimed fallback number', () async {
    await expectLater(InvoiceNumberAllocator.allocate(series: series, date: date,
      usedNumbers: const [], tryClaim: (_) async => throw StateError('offline')), throwsStateError);
  });
}
