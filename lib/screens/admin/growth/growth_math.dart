/// Growth analytics model + math over the `admin_growth` RPC (20261006_admin_control.sql). Pure: unit-tested in
/// test/growth_math_test.dart. Money in paise. "Active" = attended (present / late) at least once that month.
library;

import '../../../lib/date_utils.dart' show monthNames;
import '../../../lib/share.dart' show CsvFile, toCsv;

int _i(Object? v) => (v as num?)?.toInt() ?? 0;
List<Map<String, dynamic>> _rows(Object? v) => v is List ? [for (final r in v) if (r is Map) Map<String, dynamic>.from(r)] : const [];

class GrowthMonth {
  final String month; // YYYY-MM
  final int active, prevActive, churned, newStudents, revenue, payers;
  const GrowthMonth(this.month, {this.active = 0, this.prevActive = 0, this.churned = 0, this.newStudents = 0, this.revenue = 0, this.payers = 0});

  factory GrowthMonth.fromJson(Map<String, dynamic> j) => GrowthMonth(
        '${j['month']}',
        active: _i(j['active']),
        prevActive: _i(j['prev_active']),
        churned: _i(j['churned']),
        newStudents: _i(j['new_students']),
        revenue: _i(j['revenue']),
        payers: _i(j['payers']),
      );

  /// Share of last month's active students who did not attend this month; null when last month had nobody.
  double? get churnPct => prevActive == 0 ? null : churned * 100 / prevActive;
}

class Cohort {
  final String month; // join month YYYY-MM
  final int size;
  final List<int> active; // active[k] = students of this cohort active k months after joining
  const Cohort(this.month, this.size, this.active);

  factory Cohort.fromJson(Map<String, dynamic> j) => Cohort('${j['cohort']}', _i(j['size']), [for (final v in (j['active'] as List?) ?? const []) _i(v)]);

  double? retention(int k) => size == 0 || k >= active.length ? null : active[k] * 100 / size;
}

class BatchLtv {
  final String batchId, name;
  final bool isActive;
  final int students, total;
  const BatchLtv(this.batchId, this.name, this.isActive, this.students, this.total);
  int get average => students == 0 ? 0 : (total / students).round();
}

class BatchProfit {
  final String batchId, name;
  final int students, fees, payroll, expenses;
  const BatchProfit(this.batchId, this.name, this.students, this.fees, this.payroll, this.expenses);
  int get profit => fees - payroll - expenses;
  double? get margin => fees == 0 ? null : profit * 100 / fees;
}

class SeatFill {
  final String batchId, name;
  final int? capacity;
  final int active;
  final List<int> trend; // distinct attendees, last 6 months (oldest first)
  const SeatFill(this.batchId, this.name, this.capacity, this.active, this.trend);
  double? get fillPct => capacity == null || capacity == 0 ? null : active * 100 / capacity!;
}

class SourceLtv {
  final String source;
  final int students, total;
  const SourceLtv(this.source, this.students, this.total);
  int get average => students == 0 ? 0 : (total / students).round();
}

class GrowthData {
  final String from, to;
  final List<GrowthMonth> series;
  final List<Cohort> cohorts;
  final int payingStudents, ltvTotal;
  final List<BatchLtv> ltvByBatch;
  final List<SourceLtv>? ltvBySource;
  final List<BatchProfit> profit;
  final int unassignedFees;
  final List<SeatFill> seatFill;
  final int activeStudents, expectedMonthly, studentsWithFee;
  /// This month's fees of all active students from fee plans (20261006_fee_automation.sql); null = no fee plans.
  final int? planMonthly;
  final Map<String, int>? funnel;

  const GrowthData({
    this.from = '',
    this.to = '',
    this.series = const [],
    this.cohorts = const [],
    this.payingStudents = 0,
    this.ltvTotal = 0,
    this.ltvByBatch = const [],
    this.ltvBySource,
    this.profit = const [],
    this.unassignedFees = 0,
    this.seatFill = const [],
    this.activeStudents = 0,
    this.expectedMonthly = 0,
    this.studentsWithFee = 0,
    this.planMonthly,
    this.funnel,
  });

  factory GrowthData.fromJson(Map<String, dynamic> j) {
    final ltv = (j['ltv'] as Map?) ?? const {};
    final f = (j['forecast_inputs'] as Map?) ?? const {};
    final period = (j['period'] as Map?) ?? const {};
    return GrowthData(
      from: '${period['from'] ?? ''}',
      to: '${period['to'] ?? ''}',
      series: [for (final r in _rows(j['series'])) GrowthMonth.fromJson(r)],
      cohorts: [for (final r in _rows(j['cohorts'])) Cohort.fromJson(r)],
      payingStudents: _i(ltv['paying_students']),
      ltvTotal: _i(ltv['total']),
      ltvByBatch: [for (final r in _rows(ltv['by_batch'])) BatchLtv('${r['batch_id']}', '${r['name'] ?? 'Batch'}', r['is_active'] != false, _i(r['students']), _i(r['total']))],
      ltvBySource: j['ltv_by_source'] is List ? [for (final r in _rows(j['ltv_by_source'])) SourceLtv('${r['source']}', _i(r['students']), _i(r['total']))] : null,
      profit: [
        for (final r in _rows(j['profit'])) BatchProfit('${r['batch_id']}', '${r['name'] ?? 'Batch'}', _i(r['students']), _i(r['fees']), _i(r['payroll']), _i(r['expenses'])),
      ],
      unassignedFees: _i(j['unassigned_fees']),
      seatFill: [
        for (final r in _rows(j['seat_fill']))
          SeatFill('${r['batch_id']}', '${r['name'] ?? 'Batch'}', (r['capacity'] as num?)?.toInt(), _i(r['active']), [for (final v in (r['trend'] as List?) ?? const []) _i(v)]),
      ],
      activeStudents: _i(f['active_students']),
      expectedMonthly: _i(f['expected_monthly']),
      studentsWithFee: _i(f['students_with_fee']),
      planMonthly: (j['plan_monthly'] as num?)?.toInt(),
      funnel: j['funnel'] is Map ? {for (final e in (j['funnel'] as Map).entries) '${e.key}': _i(e.value)} : null,
    );
  }

  /// Every month but the current (partial) one.
  List<GrowthMonth> get completeMonths => series.length <= 1 ? const [] : series.sublist(0, series.length - 1);

  GrowthMonth? get lastComplete => completeMonths.isEmpty ? null : completeMonths.last;

  int get averageLtv => payingStudents == 0 ? 0 : (ltvTotal / payingStudents).round();
}

/// Next [n] months' collections: active students × their fee-plan fee when fee plans exist ([planMonthly] > 0),
/// else the average of the last 3 complete months (fewer if that is all there is).
/// ponytail: flat projection; add seasonality once there is more than a year of data.
List<int> forecastRevenue(List<GrowthMonth> completeMonths, {int? planMonthly, int n = 3}) {
  if (planMonthly != null && planMonthly > 0) return List.filled(n, planMonthly);
  final recent = completeMonths.length <= 3 ? completeMonths : completeMonths.sublist(completeMonths.length - 3);
  if (recent.isEmpty) return List.filled(n, 0);
  final avg = (recent.fold<int>(0, (s, m) => s + m.revenue) / recent.length).round();
  return List.filled(n, avg);
}

/// Lead statuses in pipeline order (20261006_ops.sql); unknown ones go last.
const _funnelOrder = ['new', 'contacted', 'demo_scheduled', 'demo_done', 'joined', 'lost'];

/// Funnel stages in pipeline order with readable labels ("demo_done" → "Demo done").
List<(String, int)> funnelStages(Map<String, int> funnel) {
  int rank(String k) => _funnelOrder.contains(k) ? _funnelOrder.indexOf(k) : _funnelOrder.length;
  final keys = funnel.keys.toList()..sort((a, b) => rank(a) != rank(b) ? rank(a).compareTo(rank(b)) : a.compareTo(b));
  return [for (final k in keys) ('${k[0].toUpperCase()}${k.substring(1).replaceAll('_', ' ')}', funnel[k]!)];
}

/// The [n] months after [lastMonth] (YYYY-MM).
List<String> nextMonths(String lastMonth, [int n = 3]) {
  final y = int.tryParse(lastMonth.split('-').first) ?? DateTime.now().year;
  final m = int.tryParse(lastMonth.split('-').last) ?? DateTime.now().month;
  return [
    for (var k = 1; k <= n; k++)
      '${y + (m - 1 + k) ~/ 12}-${((m - 1 + k) % 12 + 1).toString().padLeft(2, '0')}',
  ];
}

/// "2026-09" → "Sep 26" (charts) / "September 2026" (long).
String monthLabel(String ym, {bool long = false}) {
  final p = ym.split('-');
  final m = int.tryParse(p.length > 1 ? p[1] : '') ?? 0;
  if (m < 1 || m > 12) return ym;
  return long ? '${monthNames[m - 1]} ${p[0]}' : '${monthNames[m - 1].substring(0, 3)} ${p[0].substring(2)}';
}

/// Average churn of the complete months that had active students before.
double? averageChurn(List<GrowthMonth> months) {
  final xs = [for (final m in months) ?m.churnPct];
  return xs.isEmpty ? null : xs.reduce((a, b) => a + b) / xs.length;
}

double _rupees(int paise) => paise / 100;

/// CSV export: one file per section (amounts in rupees).
List<CsvFile> growthCsv(GrowthData d) => [
      (
        name: 'growth-monthly.csv',
        content: toCsv(
          ['Month', 'Active students', 'Churned', 'Churn %', 'New students', 'Collections (Rs)', 'Paying students'],
          [for (final m in d.series) [m.month, m.active, m.churned, m.churnPct?.toStringAsFixed(1) ?? '', m.newStudents, _rupees(m.revenue), m.payers]],
        ),
      ),
      (
        name: 'growth-cohorts.csv',
        content: toCsv(
          ['Joined', 'Students', for (var k = 0; k < 12; k++) 'Month $k %'],
          [for (final c in d.cohorts) [c.month, c.size, for (var k = 0; k < 12; k++) c.retention(k)?.toStringAsFixed(0) ?? '']],
        ),
      ),
      (
        name: 'growth-batch-profit.csv',
        content: toCsv(
          ['Batch', 'Active students', 'Fees (Rs)', 'Payroll (Rs)', 'Expenses (Rs)', 'Profit (Rs)', 'Margin %'],
          [for (final p in d.profit) [p.name, p.students, _rupees(p.fees), _rupees(p.payroll), _rupees(p.expenses), _rupees(p.profit), p.margin?.toStringAsFixed(1) ?? '']],
        ),
      ),
      (
        name: 'growth-ltv.csv',
        content: toCsv(
          ['Batch', 'Students (ever)', 'Total paid (Rs)', 'Average LTV (Rs)'],
          [for (final b in d.ltvByBatch) [b.name, b.students, _rupees(b.total), _rupees(b.average)]],
        ),
      ),
      (
        name: 'growth-seat-fill.csv',
        content: toCsv(
          ['Batch', 'Capacity', 'Active students', 'Fill %'],
          [for (final s in d.seatFill) [s.name, s.capacity ?? '', s.active, s.fillPct?.toStringAsFixed(0) ?? '']],
        ),
      ),
    ];
