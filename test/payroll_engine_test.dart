import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/admin/payroll/payroll_engine.dart';

PayRule rule(String tutor, PayRuleType type, int rate, {String? batch, String from = '2026-01-01'}) =>
    PayRule(id: '$tutor-$type-$batch-$from', tutorId: tutor, type: type, rate: rate, batchId: batch, effectiveFrom: from);

const batches = {
  'b1': PayBatch('b1', 'Algebra', 90),
  'b2': PayBatch('b2', 'Biology'),
};

void main() {
  test('per class counts one class per register and ignores other months', () {
    final lines = computePayroll(year: 2026, month: 9, rules: [rule('t', PayRuleType.perClass, 50000)], batches: batches, classDays: const [
      ClassDay('t', 'b1', '2026-09-01'),
      ClassDay('t', 'b1', '2026-09-01'), // same register twice
      ClassDay('t', 'b1', '2026-09-03'),
      ClassDay('t', 'b1', '2026-10-01'),
    ]);
    expect(lines.single.classes, 2);
    expect(lines.single.base, 100000);
    expect(lines.single.batchShare, {'b1': 100000});
  });

  test('per hour uses the date override, then the schedule, then the 60 min estimate', () {
    final lines = computePayroll(
      year: 2026,
      month: 9,
      rules: [rule('t', PayRuleType.perHour, 60000)],
      batches: batches,
      classDays: const [ClassDay('t', 'b1', '2026-09-01'), ClassDay('t', 'b1', '2026-09-02'), ClassDay('t', 'b2', '2026-09-02')],
      timings: {
        'b1|2026-09-01': {'morning_active': true, 'morning_start_time': '06:00', 'morning_end_time': '08:00', 'evening_active': false, 'evening_start_time': '17:00', 'evening_end_time': '18:00'},
      },
    );
    final l = lines.single;
    // b1: 120 (override) + 90 (schedule) = 210 min; b2: 60 min estimated.
    expect(l.minutes, 270);
    expect(l.items.firstWhere((i) => i.batchId == 'b1').amount, 210000);
    final b2 = l.items.firstWhere((i) => i.batchId == 'b2');
    expect(b2.estimated, isTrue);
    expect(b2.amount, 60000);
    expect(l.warnings, isNotEmpty);
  });

  test('batch override beats the default; default fixed salary is split by classes', () {
    final lines = computePayroll(
      year: 2026,
      month: 9,
      rules: [
        rule('t', PayRuleType.fixedMonthly, 1000000),
        rule('t', PayRuleType.perStudent, 20000, batch: 'b2'),
      ],
      batches: batches,
      tutorBatches: const {'t': ['b1', 'b2']},
      activeStudents: const {'b1': 10, 'b2': 5},
      classDays: const [ClassDay('t', 'b1', '2026-09-01'), ClassDay('t', 'b1', '2026-09-02'), ClassDay('t', 'b2', '2026-09-03')],
    );
    final l = lines.single;
    expect(l.base, 1000000 + 5 * 20000);
    expect(l.items.first.batchId, isNull); // monthly salary first
    // 10,00,000 split 2:1 by classes (whole paise, exact total) + b2's per-student pay.
    expect(l.batchShare['b1']! + l.batchShare['b2']!, l.base);
    expect(l.batchShare['b1'], 666667);
    expect(l.batchShare['b2'], 333333 + 100000);
  });

  test('the newest rule on or before month end wins; future rules are ignored', () {
    final rules = [
      rule('t', PayRuleType.perClass, 40000, from: '2026-01-01'),
      rule('t', PayRuleType.perClass, 45000, from: '2026-09-15'),
      rule('t', PayRuleType.perClass, 99999, from: '2026-10-01'),
    ];
    expect(ruleFor(rules, 't', 'b1', monthEndIso(2026, 9))!.rate, 45000);
    expect(ruleFor(rules, 't', 'b1', monthEndIso(2026, 8))!.rate, 40000);
    expect(ruleFor(rules, 'x', null, monthEndIso(2026, 9)), isNull);
  });

  test('classes without any rule are flagged, tutors with nothing are skipped', () {
    final lines = computePayroll(year: 2026, month: 2, rules: const [], batches: batches, classDays: const [ClassDay('t', 'b1', '2026-02-10')]);
    expect(lines.single.base, 0);
    expect(lines.single.warnings.single, contains('No pay rule'));
    expect(computePayroll(year: 2026, month: 2, rules: const [], batches: batches, classDays: const []), isEmpty);
  });

  test('adjustments: bonus adds, deduction and advance subtract; bad rows are dropped', () {
    final list = [
      const PayAdjustment(AdjustmentKind.bonus, 50000, 'Diwali'),
      const PayAdjustment(AdjustmentKind.deduction, 20000, 'Late'),
      const PayAdjustment(AdjustmentKind.advance, 100000, 'Advance on 5th'),
    ];
    expect(adjustmentsTotal(list), -70000);
    expect(PayAdjustment.fromJson({'kind': 'bonus', 'amount': 0}), isNull);
    expect(PayAdjustment.fromJson({'kind': 'gift', 'amount': 10}), isNull);
    expect(PayAdjustment.fromJson(list.first.toJson())!.signed, 50000);
  });

  test('helpers: spans, schedule length, exact split', () {
    expect(spanMinutes('16:00', '17:30'), 90);
    expect(spanMinutes('17:30', '16:00'), isNull);
    expect(scheduleMinutesOf({'days': ['monday'], 'time': '7:00-8:15'}), 75);
    expect(scheduleMinutesOf({'time': '16:00'}), isNull);
    expect(splitByWeight(100, {'a': 1, 'b': 1, 'c': 1}).values.reduce((a, b) => a + b), 100);
    expect(monthEndIso(2028, 2), '2028-02-29');
    expect(PayItem.fromJson(const PayItem(batchName: 'x', type: PayRuleType.perHour, rate: 1, qty: 1.5, amount: 2).toJson())!.qtyLabel, '1.5 h');
  });
}
