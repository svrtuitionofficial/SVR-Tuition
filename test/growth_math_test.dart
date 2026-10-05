import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/approvals.dart';
import 'package:svr_tuition/screens/admin/growth/growth_math.dart';

const _json = {
  'period': {'from': '2026-10-01', 'to': '2026-10-06'},
  'series': [
    {'month': '2026-07', 'active': 0, 'prev_active': 0, 'churned': 0, 'new_students': 2, 'revenue': 0, 'payers': 0},
    {'month': '2026-08', 'active': 10, 'prev_active': 0, 'churned': 0, 'new_students': 3, 'revenue': 300000, 'payers': 3},
    {'month': '2026-09', 'active': 8, 'prev_active': 10, 'churned': 2, 'new_students': 0, 'revenue': 600000, 'payers': 6},
    {'month': '2026-10', 'active': 4, 'prev_active': 8, 'churned': 5, 'new_students': 1, 'revenue': 100000, 'payers': 1},
  ],
  'cohorts': [
    {'cohort': '2026-08', 'size': 4, 'active': [4, 3, 1]},
  ],
  'ltv': {
    'paying_students': 3,
    'total': 1000000,
    'by_batch': [
      {'batch_id': 'b1', 'name': 'Algebra', 'is_active': true, 'students': 4, 'total': 900000},
    ],
  },
  'profit': [
    {'batch_id': 'b1', 'name': 'Algebra', 'students': 4, 'fees': 500000, 'payroll': 300000, 'expenses': 50000},
  ],
  'seat_fill': [
    {'batch_id': 'b1', 'name': 'Algebra', 'capacity': 8, 'active': 6, 'trend': [0, 0, 0, 4, 6, 6]},
  ],
  'forecast_inputs': {'active_students': 9, 'expected_monthly': 900000, 'students_with_fee': 6},
  'funnel': {'new': 4, 'converted': 1},
  'ltv_by_source': null,
};

void main() {
  final d = GrowthData.fromJson(_json);

  test('parses the RPC payload', () {
    expect(d.series.length, 4);
    expect(d.completeMonths.map((m) => m.month), ['2026-07', '2026-08', '2026-09']);
    expect(d.lastComplete!.month, '2026-09');
    expect(d.averageLtv, 333333);
    expect(d.ltvByBatch.single.average, 225000);
    expect(d.funnel, {'new': 4, 'converted': 1});
    expect(d.ltvBySource, isNull);
  });

  test('churn %, retention, profit, seat fill', () {
    expect(d.series[1].churnPct, isNull); // nobody active the month before
    expect(d.series[2].churnPct, 20);
    expect(averageChurn(d.completeMonths), 20);
    expect(d.cohorts.single.retention(1), 75);
    expect(d.cohorts.single.retention(5), isNull);
    expect(d.profit.single.profit, 150000);
    expect(d.profit.single.margin, 30);
    expect(d.seatFill.single.fillPct, 75);
  });

  test('forecast = average of the last 3 complete months; months roll over the year', () {
    expect(forecastRevenue(d.completeMonths), [300000, 300000, 300000]);
    expect(forecastRevenue(const []), [0, 0, 0]);
    expect(forecastRevenue(d.completeMonths, planMonthly: 270000), [270000, 270000, 270000]);
    expect(forecastRevenue(d.completeMonths, planMonthly: 0), [300000, 300000, 300000]);
    expect(funnelStages({'lost': 1, 'demo_done': 2, 'new': 4, 'weird': 1}), [('New', 4), ('Demo done', 2), ('Lost', 1), ('Weird', 1)]);
    expect(nextMonths('2026-11'), ['2026-12', '2027-01', '2027-02']);
    expect(monthLabel('2026-09'), 'Sep 26');
    expect(monthLabel('2026-09', long: true), 'September 2026');
  });

  test('csv export has one file per section with rupee amounts', () {
    final files = growthCsv(d);
    expect(files.map((f) => f.name), contains('growth-batch-profit.csv'));
    final profit = files.firstWhere((f) => f.name == 'growth-batch-profit.csv').content;
    expect(profit.split('\n')[1], 'Algebra,4,5000,3000,500,1500,30.0');
  });

  test('approval rules mirror the SQL rule', () {
    final rules = parseApprovalRules({
      'fee_waiver': {'required': true, 'threshold': 100000},
      'delete_student': {'required': true, 'threshold': 0},
    });
    expect(ruleNeedsApproval(rules, ApprovalType.feeWaiver, 99999, isOwner: false), isFalse);
    expect(ruleNeedsApproval(rules, ApprovalType.feeWaiver, 100000, isOwner: false), isTrue);
    expect(ruleNeedsApproval(rules, ApprovalType.feeWaiver, 500000, isOwner: true), isFalse);
    expect(ruleNeedsApproval(rules, ApprovalType.refund, 500000, isOwner: false), isFalse);
    expect(ruleNeedsApproval(rules, ApprovalType.deleteStudent, null, isOwner: false), isTrue);
    expect(approvalRulesJson(rules)['fee_waiver'], {'required': true, 'threshold': 100000});
    expect(approvalTypeOf('payroll_payment'), ApprovalType.payrollPayment);
    expect(approvalTypeOf('weird'), ApprovalType.other);
    final lines = describeApprovalPayload(ApprovalType.feeWaiver, {'student_name': 'Ravi', 'month': 9, 'year': 2026});
    expect(lines, [('Student', 'Ravi'), ('Month', 'September 2026')]);
  });
}
