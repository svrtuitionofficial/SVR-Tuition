import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/fee_engine.dart';
import 'package:svr_tuition/lib/tuition_dues.dart';

const _sid = '3f0e9a52-8c1b-4d7e-9a11-2b6c5d4e7f80';

FeePlan _plan(String batch, int rupees, int year, int month) => FeePlan(batchId: batch, monthlyFeePaise: rupees * 100, fromYm: ymOf(year, month));

void main() {
  group('FeeSchedule pricing', () {
    test('batch plans: latest effective plan, multi-batch sum, mid-month join cutoff', () {
      const rules = FeeRules(joinCutoffDay: 15);
      final s = FeeSchedule(
        rules: rules,
        plans: [_plan('maths', 1000, 2026, 1), _plan('maths', 1200, 2026, 6), _plan('science', 800, 2026, 1)],
        enrollments: [
          FeeEnrollment.fromJson({'batch_id': 'maths', 'enrolled_at': '2026-02-10T09:00:00'}, rules), // before cutoff → Feb
          FeeEnrollment.fromJson({'batch_id': 'science', 'enrolled_at': '2026-04-20T09:00:00'}, rules), // after cutoff → May
        ],
      );
      expect(s.feeFor(2026, 1, fallbackPaise: 99)!.basePaise, 0); // enrolled later → not billable
      expect(s.feeFor(2026, 2, fallbackPaise: 99)!.basePaise, 100000);
      expect(s.feeFor(2026, 4, fallbackPaise: 99)!.basePaise, 100000); // science joined 20 Apr → starts May
      expect(s.feeFor(2026, 5, fallbackPaise: 99)!.basePaise, 180000);
      expect(s.feeFor(2026, 6, fallbackPaise: 99)!.basePaise, 200000); // maths price change in June
      expect(s.feeFor(2025, 12, fallbackPaise: 99), isNull); // before any plan took effect → legacy fee
    });

    test('no plan and no override → null (legacy fee); override discount on the legacy fee', () {
      const s = FeeSchedule(enrollments: [FeeEnrollment(batchId: 'b', startYm: 0)]);
      expect(s.feeFor(2026, 3, fallbackPaise: 150000), isNull);
      final withDiscount = FeeSchedule(overrides: [FeeOverride(studentId: _sid, discountType: DiscountType.percent, discountValue: 10, label: 'Sibling', fromYm: ymOf(2026, 1))]);
      final b = withDiscount.feeFor(2026, 3, fallbackPaise: 150000)!;
      expect(b.fallbackBase, isTrue);
      expect(b.netPaise, 135000);
    });

    test('override precedence: custom fee beats plans; latest override wins; validity range', () {
      final s = FeeSchedule(
        plans: [_plan('b', 1500, 2026, 1)],
        enrollments: const [FeeEnrollment(batchId: 'b', startYm: 0)],
        overrides: [
          FeeOverride(studentId: _sid, discountType: DiscountType.percent, discountValue: 10, label: 'Sibling', fromYm: ymOf(2026, 1)),
          FeeOverride(studentId: _sid, customFeePaise: 120000, discountType: DiscountType.flat, discountValue: 20000, fromYm: ymOf(2026, 4), toYm: ymOf(2026, 5)),
        ],
      );
      final jan = s.feeFor(2026, 1, fallbackPaise: 1)!;
      expect((jan.basePaise, jan.discountPaise, jan.netPaise, jan.discountLabel), (150000, 15000, 135000, '10% Sibling'));
      final apr = s.feeFor(2026, 4, fallbackPaise: 1)!;
      expect((apr.basePaise, apr.discountPaise, apr.netPaise), (120000, 20000, 100000));
      expect(s.feeFor(2026, 6, fallbackPaise: 1)!.netPaise, 135000); // custom ended in May → sibling again
      expect(jan.formula, '₹1,500 − ₹150 10% Sibling');
    });

    test('flat discount never makes the fee negative; 100% = free', () {
      final o = FeeOverride(studentId: _sid, discountType: DiscountType.flat, discountValue: 999999, fromYm: 0);
      expect(o.discountOn(50000), 50000);
      final free = FeeOverride(studentId: _sid, discountType: DiscountType.percent, discountValue: 100, fromYm: 0);
      expect(free.discountOn(150000), 150000);
    });
  });

  group('late fee', () {
    test('flat, after due day + grace, recurring with cap', () {
      const s = FeeSchedule(rules: FeeRules(dueDay: 10, graceDays: 5, lateFeeType: LateFeeType.flat, lateFeeValue: 5000, lateFeeRecurring: true, lateFeeCapPaise: 12000));
      expect(s.lateFeeFor(2026, 9, 150000, DateTime(2026, 9, 15)), 0); // last grace day
      expect(s.lateFeeFor(2026, 9, 150000, DateTime(2026, 9, 16)), 5000);
      expect(s.lateFeeFor(2026, 9, 150000, DateTime(2026, 10, 15)), 5000);
      expect(s.lateFeeFor(2026, 9, 150000, DateTime(2026, 10, 16)), 10000);
      expect(s.lateFeeFor(2026, 9, 150000, DateTime(2026, 12, 20)), 12000); // capped
      expect(s.lateFeeFor(2026, 9, 0, DateTime(2027, 1, 1)), 0); // nothing due → no late fee
    });

    test('percent, one-time; grace crossing month end; no late fee rule', () {
      const pct = FeeSchedule(rules: FeeRules(dueDay: 28, graceDays: 5, lateFeeType: LateFeeType.percent, lateFeeValue: 10));
      expect(pct.lateFeeFor(2026, 2, 120000, DateTime(2026, 3, 5)), 0); // 28 Feb + 5 = 5 Mar
      expect(pct.lateFeeFor(2026, 2, 120000, DateTime(2026, 3, 6)), 12000);
      expect(pct.lateFeeFor(2026, 2, 120000, DateTime(2026, 8, 6)), 12000); // not recurring
      expect(const FeeSchedule().lateFeeFor(2026, 1, 100000, DateTime(2026, 12, 1)), 0);
    });

    test('rules describe themselves', () {
      expect(const FeeRules().describe(), 'Due on the 10th · no late fee');
      expect(
        const FeeRules(dueDay: 1, graceDays: 2, lateFeeType: LateFeeType.flat, lateFeeValue: 5000, lateFeeRecurring: true, lateFeeCapPaise: 20000).describe(),
        'Due on the 1st · ₹50 late fee after the 3rd, again every month, max ₹200',
      );
    });
  });

  group('computeStudentDues with a schedule', () {
    final now = DateTime(2026, 9, 20);
    final schedule = FeeSchedule(
      rules: const FeeRules(dueDay: 10, graceDays: 5, lateFeeType: LateFeeType.flat, lateFeeValue: 5000),
      plans: [_plan('b', 1500, 2026, 1)],
      enrollments: const [FeeEnrollment(batchId: 'b', startYm: 0)],
      overrides: [FeeOverride(studentId: _sid, discountType: DiscountType.percent, discountValue: 10, label: 'Sibling', fromYm: ymOf(2026, 1))],
    );

    test('discount, late fee lines, paid / waived / verifying / partial months', () {
      final payments = <Map<String, dynamic>>[
        {'month': 6, 'year': 2026, 'status': 'paid', 'amount': 135000},
        {'month': 7, 'year': 2026, 'status': 'paid', 'amount': 0, 'waived_at': '2026-07-01T00:00:00Z'},
        {'month': 8, 'year': 2026, 'status': 'paid', 'amount': 100000}, // part payment
        {'month': 9, 'year': 2026, 'status': 'pending', 'amount': 140000, 'transaction_id': '123456789012'},
      ];
      final d = computeStudentDues('2026-06-01T00:00:00Z', payments, 2026, schedule: schedule, now: now);
      expect(d.monthlyFeePaise, 135000);
      expect(d.months[4].status, MonthStatus.notEnrolled); // May, before created_at
      expect(d.months[5].status, MonthStatus.paid);
      expect(d.months[6].status, MonthStatus.exempt);
      final aug = d.months[7];
      expect(aug.status, MonthStatus.overdue);
      expect(aug.label, 'August (Balance Due)');
      expect(aug.breakdown!.lateFeePaise, 5000);
      expect(aug.breakdown!.alreadyPaidPaise, 100000);
      expect(aug.amountPaise, 135000 + 5000 - 100000);
      expect(d.months[8].status, MonthStatus.verifying); // submitted ≥ net fee
      expect(d.months[9].status, MonthStatus.upcoming);
      expect(d.months[9].amountPaise, 135000); // no late fee in advance
      expect(d.totalDuePaise, 40000);
    });

    test('current month: no late fee before the grace end, late fee after', () {
      final before = computeStudentDues('2026-01-01T00:00:00Z', const [], 2026, schedule: schedule, now: DateTime(2026, 9, 15));
      expect(before.months[8].status, MonthStatus.due);
      expect(before.months[8].amountPaise, 135000);
      final after = computeStudentDues('2026-01-01T00:00:00Z', const [], 2026, schedule: schedule, now: DateTime(2026, 9, 16));
      expect(after.months[8].amountPaise, 140000);
      expect(after.months[8].breakdown!.formula, '₹1,500 − ₹150 10% Sibling + ₹50 late fee');
    });

    test('free (custom fee 0) shows as exempt; batch starting later shows not enrolled', () {
      final free = FeeSchedule(overrides: [FeeOverride(studentId: _sid, customFeePaise: 0, fromYm: ymOf(2026, 9))], plans: [_plan('b', 1500, 2026, 1)], enrollments: const [FeeEnrollment(batchId: 'b', startYm: 0)]);
      final d = computeStudentDues('2026-01-01T00:00:00Z', const [], 2026, schedule: free, now: now);
      expect(d.months[8].status, MonthStatus.exempt);
      expect(d.months[8].label, 'September (No Fee)');
      expect(d.months[7].status, MonthStatus.overdue);
      final late = FeeSchedule(plans: [_plan('b', 1500, 2026, 1)], enrollments: [FeeEnrollment(batchId: 'b', startYm: ymOf(2026, 8))]);
      final d2 = computeStudentDues('2026-01-01T00:00:00Z', const [], 2026, schedule: late, now: now);
      expect(d2.months[6].status, MonthStatus.notEnrolled);
      expect(d2.months[7].status, MonthStatus.overdue);
      expect(d2.totalDuePaise, 300000);
    });

    test('legacy-priced months still get the late fee and keep "any paid row settles"', () {
      const legacy = FeeSchedule(rules: FeeRules(lateFeeType: LateFeeType.flat, lateFeeValue: 2000));
      final d = computeStudentDues('2026-08-01T00:00:00Z', [
        {'month': 8, 'year': 2026, 'status': 'paid', 'amount': 90000},
      ], 2026, schedule: legacy, now: now);
      expect(d.months[7].status, MonthStatus.paid);
      expect(d.months[8].amountPaise, 92000); // ₹900 inferred + ₹20 late
      expect(d.months[8].breakdown!.fallbackBase, isTrue);
    });

    test('without a schedule nothing changes (regression)', () {
      final d = computeStudentDues('2026-01-01T00:00:00Z', const [], 2026, now: now);
      expect(d.months[8].amountPaise, 100000);
      expect(d.months[8].breakdown, isNull);
    });
  });

  group('payment reference', () {
    test('stable 4-char code, per-month and bundle references', () {
      final code = studentFeeCode(_sid);
      expect(code, studentFeeCode(_sid.toUpperCase()));
      expect(code, matches(RegExp(r'^[A-HJKMNP-Z2-79]{4}$')));
      expect(feeReference(_sid, 9, 2026), 'SVR-$code-0926');
      expect(bundleReference(_sid, [(month: 9, year: 2026), (month: 7, year: 2026), (month: 8, year: 2026)]), 'SVR-$code-0726M3');
      expect(bundleReference(_sid, [(month: 9, year: 2026)]), 'SVR-$code-0926');
      expect(studentFeeCode('another-student'), isNot(code));
    });

    test('found in bank narrations even without hyphens', () {
      final code = studentFeeCode(_sid);
      final a = parseFeeReference('UPI/123456789012/SVR-$code-0926 Fee Sep/ravi@okaxis')!;
      expect((a.code, a.month, a.year, a.count), (code, 9, 2026, 1));
      final b = parseFeeReference('UPI-RAVI KUMAR-ravi@ybl-SVR${code}0726M3FEE')!;
      expect((b.month, b.year, b.count, b.normalized), (7, 2026, 3, 'SVR-$code-0726M3'));
      expect(parseFeeReference('NEFT SVR TUITION CENTRE'), isNull);
      expect(parseFeeReference('SVR-$code-1326'), isNull); // month 13
      expect(normalizeRef('svr-$code-0926'), 'SVR${code}0926');
    });
  });

  group('UTR', () {
    test('validation and extraction from pasted text', () {
      expect(isValidUtr('123456789012'), isTrue);
      expect(isValidUtr('12345678901'), isFalse);
      expect(isValidUtr('1234567890123'), isFalse);
      expect(extractUtr('UPI transaction ID: 6123 4567 8901'), '612345678901');
      expect(extractUtr('Paid ₹1,500 to SVR Tuition. UTR: 412345678901. A/c 123456789012345'), '412345678901');
      expect(extractUtr('A/c 123456789012345 only'), isNull); // longer runs are account numbers
      expect(extractUtr('ref 98765'), isNull);
    });

    test('UPI intent response', () {
      final r = parseUpiResponse('txnId=AXI123&responseCode=00&Status=SUCCESS&txnRef=SVR-ABCD-0926&ApprovalRefNo=612345678901')!;
      expect((r.status, r.utr, r.txnRef), ('SUCCESS', '612345678901', 'SVR-ABCD-0926'));
      expect(parseUpiResponse('Status=FAILURE&txnId=')!.utr, isNull);
      expect(parseUpiResponse('not a response'), isNull);
    });
  });

  test('override preview text', () {
    final o = FeeOverride(studentId: _sid, discountType: DiscountType.percent, discountValue: 10, label: 'Sibling', fromYm: 0);
    expect(overridePreview('Ravi', o, 150000), 'Ravi: ₹1,500 − 10% Sibling = ₹1,350/month');
    expect(overridePreview('Ravi', FeeOverride(studentId: _sid, customFeePaise: 120000, fromYm: 0), 150000), 'Ravi: Custom ₹1,200/month');
    expect(overridePreview('Ravi', o, null), 'Ravi: 10% Sibling off the monthly fee');
  });
}
