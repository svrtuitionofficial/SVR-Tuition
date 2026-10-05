/// Tutor payroll calculation (pure: no Supabase, unit-tested in test/payroll_engine_test.dart).
///
/// Inputs for one month: the tutors' pay rules, the classes they took (one per (batch, date) attendance register they
/// marked), class durations (per-date `tuition_timings` override, else the batch's weekly schedule) and active
/// students per batch. Output: one [PayLine] per tutor with a payslip-ready breakdown and the base pay split across
/// batches (batch profitability). Money is integer paise.
library;

import 'dart:math' as math;

enum PayRuleType { perClass, perHour, fixedMonthly, perStudent }

const payRuleKeys = {
  PayRuleType.perClass: 'per_class',
  PayRuleType.perHour: 'per_hour',
  PayRuleType.fixedMonthly: 'fixed_monthly',
  PayRuleType.perStudent: 'per_student',
};

const payRuleLabels = {
  PayRuleType.perClass: 'Per class',
  PayRuleType.perHour: 'Per hour',
  PayRuleType.fixedMonthly: 'Fixed monthly',
  PayRuleType.perStudent: 'Per student (monthly)',
};

PayRuleType? payRuleTypeOf(Object? key) => payRuleKeys.entries.where((e) => e.value == key).firstOrNull?.key;

class PayRule {
  final String id;
  final String tutorId;
  final PayRuleType type;
  final int rate;
  final String? batchId;
  final String effectiveFrom; // yyyy-MM-dd
  final String? notes;
  const PayRule({required this.id, required this.tutorId, required this.type, required this.rate, this.batchId, required this.effectiveFrom, this.notes});

  static PayRule? fromJson(Map<String, dynamic> j) {
    final type = payRuleTypeOf(j['type']);
    if (type == null) return null;
    return PayRule(
      id: '${j['id']}',
      tutorId: '${j['tutor_id']}',
      type: type,
      rate: (j['rate'] as num?)?.toInt() ?? 0,
      batchId: j['batch_id'] as String?,
      effectiveFrom: '${j['effective_from'] ?? '2000-01-01'}',
      notes: j['notes'] as String?,
    );
  }
}

/// One class a tutor took: they marked the attendance register of [batchId] on [date].
class ClassDay {
  final String tutorId, batchId, date;
  final int present;
  const ClassDay(this.tutorId, this.batchId, this.date, [this.present = 0]);
}

enum AdjustmentKind { bonus, deduction, advance }

const adjustmentLabels = {AdjustmentKind.bonus: 'Bonus', AdjustmentKind.deduction: 'Deduction', AdjustmentKind.advance: 'Advance recovered'};

class PayAdjustment {
  final AdjustmentKind kind;
  final int amount; // paise, > 0
  final String reason;
  const PayAdjustment(this.kind, this.amount, this.reason);

  /// Bonuses add; deductions and advances already paid subtract.
  int get signed => kind == AdjustmentKind.bonus ? amount : -amount;

  Map<String, dynamic> toJson() => {'kind': kind.name, 'amount': amount, 'reason': reason};

  static PayAdjustment? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = AdjustmentKind.values.where((k) => k.name == j['kind']).firstOrNull;
    final amount = (j['amount'] as num?)?.toInt() ?? 0;
    if (kind == null || amount <= 0) return null;
    return PayAdjustment(kind, amount, '${j['reason'] ?? ''}');
  }
}

int adjustmentsTotal(Iterable<PayAdjustment> list) => list.fold(0, (s, a) => s + a.signed);

class PayItem {
  final String? batchId; // null = not tied to a batch (tutor's fixed monthly salary)
  final String batchName;
  final PayRuleType type;
  final int rate;
  final num qty; // classes / hours / students / 1
  final int amount;
  /// Hours came from the 60-minute default because the batch has no class time.
  final bool estimated;
  const PayItem({this.batchId, required this.batchName, required this.type, required this.rate, required this.qty, required this.amount, this.estimated = false});

  String get qtyLabel => switch (type) {
        PayRuleType.perClass => '$qty ${qty == 1 ? 'class' : 'classes'}',
        PayRuleType.perHour => '${_hours(qty)} h${estimated ? ' (est.)' : ''}',
        PayRuleType.perStudent => '$qty ${qty == 1 ? 'student' : 'students'}',
        PayRuleType.fixedMonthly => 'Monthly',
      };

  Map<String, dynamic> toJson() => {
        'batch_id': batchId,
        'batch_name': batchName,
        'type': payRuleKeys[type],
        'rate': rate,
        'qty': qty,
        'amount': amount,
        if (estimated) 'estimated': true,
      };

  static PayItem? fromJson(Object? j) {
    if (j is! Map) return null;
    final type = payRuleTypeOf(j['type']);
    if (type == null) return null;
    return PayItem(
      batchId: j['batch_id'] as String?,
      batchName: '${j['batch_name'] ?? ''}',
      type: type,
      rate: (j['rate'] as num?)?.toInt() ?? 0,
      qty: (j['qty'] as num?) ?? 0,
      amount: (j['amount'] as num?)?.toInt() ?? 0,
      estimated: j['estimated'] == true,
    );
  }
}

String _hours(num h) => h == h.roundToDouble() ? '${h.toInt()}' : h.toStringAsFixed(1);

class PayLine {
  final String tutorId;
  final int classes;
  final int minutes;
  final int students;
  final List<PayItem> items;
  final Map<String, int> batchShare;
  final List<String> warnings;
  const PayLine({required this.tutorId, required this.classes, required this.minutes, required this.students, required this.items, required this.batchShare, this.warnings = const []});

  int get base => items.fold(0, (s, i) => s + i.amount);
}

/// Batch facts the engine needs: name and the weekly-schedule class length (null = no time set).
class PayBatch {
  final String id, name;
  final int? scheduleMinutes;
  const PayBatch(this.id, this.name, [this.scheduleMinutes]);
}

final _hhmm = RegExp(r'^(\d{1,2}):(\d{2})');

int? _toMinutes(String? t) {
  final m = _hhmm.firstMatch((t ?? '').trim());
  if (m == null) return null;
  return int.parse(m[1]!) * 60 + int.parse(m[2]!);
}

/// Length of `start`–`end` in minutes; null when either is missing or end is not after start.
int? spanMinutes(String? start, String? end) {
  final s = _toMinutes(start), e = _toMinutes(end);
  if (s == null || e == null || e <= s) return null;
  return e - s;
}

/// `batches.schedule` `{time: 'HH:mm-HH:mm'}` → class length in minutes.
int? scheduleMinutesOf(Object? schedule) {
  if (schedule is! Map) return null;
  final parts = RegExp(r'\d{1,2}:\d{2}').allMatches('${schedule['time'] ?? ''}').map((m) => m[0]).toList();
  return parts.length < 2 ? null : spanMinutes(parts[0], parts[1]);
}

const defaultClassMinutes = 60;

/// Minutes of one class: the batch's own `tuition_timings` row for that date (active morning + evening sessions),
/// else the weekly schedule, else [defaultClassMinutes] (estimated).
({int minutes, bool estimated}) classMinutes(Map<String, dynamic>? timing, int? scheduleMinutes) {
  if (timing != null && timing['is_holiday'] != true) {
    var total = 0;
    if (timing['morning_active'] != false) total += spanMinutes(timing['morning_start_time'] as String?, timing['morning_end_time'] as String?) ?? 0;
    if (timing['evening_active'] != false) total += spanMinutes(timing['evening_start_time'] as String?, timing['evening_end_time'] as String?) ?? 0;
    if (total > 0) return (minutes: total, estimated: false);
  }
  if (scheduleMinutes != null && scheduleMinutes > 0) return (minutes: scheduleMinutes, estimated: false);
  return (minutes: defaultClassMinutes, estimated: true);
}

/// The rule in force on [monthEnd] for [batchId]: the batch override if any, else the tutor's default rule.
PayRule? ruleFor(List<PayRule> rules, String tutorId, String? batchId, String monthEnd) {
  PayRule? pick(String? b) {
    PayRule? best;
    for (final r in rules) {
      if (r.tutorId != tutorId || r.batchId != b || r.effectiveFrom.compareTo(monthEnd) > 0) continue;
      if (best == null || r.effectiveFrom.compareTo(best.effectiveFrom) >= 0) best = r;
    }
    return best;
  }

  return (batchId == null ? null : pick(batchId)) ?? pick(null);
}

/// Splits [total] across [weights] keys proportionally with whole paise that add up exactly (largest remainder).
Map<String, int> splitByWeight(int total, Map<String, num> weights) {
  final keys = weights.keys.where((k) => weights[k]! > 0).toList()..sort();
  if (keys.isEmpty || total == 0) return {};
  final sum = keys.fold<num>(0, (s, k) => s + weights[k]!);
  final out = <String, int>{};
  final rema = <String, double>{};
  var used = 0;
  for (final k in keys) {
    final exact = total * weights[k]! / sum;
    out[k] = exact.floor();
    rema[k] = exact - exact.floor();
    used += out[k]!;
  }
  final order = [...keys]..sort((a, b) => rema[b]!.compareTo(rema[a]!));
  for (var i = 0; i < total - used; i++) {
    out[order[i % order.length]] = out[order[i % order.length]]! + 1;
  }
  return out;
}

String monthEndIso(int year, int month) {
  final last = DateTime.utc(year, month + 1, 0).day;
  return '$year-${month.toString().padLeft(2, '0')}-${last.toString().padLeft(2, '0')}';
}

/// One line per tutor who has a rule or took a class this month.
///  * per_class: classes × rate · per_hour: hours × rate · per_student: active students × rate (monthly, for every
///    batch the tutor teaches or is assigned to) · fixed_monthly: rate once (per batch when it is a batch override).
///  * A tutor's default fixed salary covers all their batches; a batch override replaces the default for that batch.
///  * ponytail: the rule in force on the last day of the month applies to the whole month (no mid-month proration).
List<PayLine> computePayroll({
  required int year,
  required int month,
  required List<PayRule> rules,
  required List<ClassDay> classDays,
  required Map<String, PayBatch> batches,
  Map<String, List<String>> tutorBatches = const {},
  Map<String, int> activeStudents = const {},
  /// `tuition_timings` rows keyed `batchId|yyyy-MM-dd`.
  Map<String, Map<String, dynamic>> timings = const {},
  /// Limit to these tutors (e.g. active tutors + anyone who took a class); null = everyone in rules / classes.
  Set<String>? tutorIds,
}) {
  final monthEnd = monthEndIso(year, month);
  final monthStart = '${monthEnd.substring(0, 8)}01';
  final days = classDays.where((d) => d.date.compareTo(monthStart) >= 0 && d.date.compareTo(monthEnd) <= 0).toList();
  final tutors = <String>{
    for (final r in rules)
      if (r.effectiveFrom.compareTo(monthEnd) <= 0) r.tutorId,
    for (final d in days) d.tutorId,
  };
  if (tutorIds != null) tutors.retainWhere((t) => tutorIds.contains(t) || days.any((d) => d.tutorId == t));

  String nameOf(String id) => batches[id]?.name ?? 'Batch';
  final lines = <PayLine>[];
  for (final tutor in tutors) {
    final mine = days.where((d) => d.tutorId == tutor).toList();
    final classesBy = <String, int>{};
    final minutesBy = <String, int>{};
    final estimatedBy = <String>{};
    final seen = <String>{};
    for (final d in mine) {
      if (!seen.add('${d.batchId}|${d.date}')) continue; // one register = one class
      classesBy[d.batchId] = (classesBy[d.batchId] ?? 0) + 1;
      final m = classMinutes(timings['${d.batchId}|${d.date}'], batches[d.batchId]?.scheduleMinutes);
      minutesBy[d.batchId] = (minutesBy[d.batchId] ?? 0) + m.minutes;
      if (m.estimated) estimatedBy.add(d.batchId);
    }
    final assigned = tutorBatches[tutor] ?? const <String>[];
    final allBatches = {...classesBy.keys, ...assigned}.toList()..sort((a, b) => nameOf(a).compareTo(nameOf(b)));
    final fallback = ruleFor(rules, tutor, null, monthEnd);
    final items = <PayItem>[];
    final warnings = <String>[];
    for (final b in allBatches) {
      final rule = ruleFor(rules, tutor, b, monthEnd);
      final classes = classesBy[b] ?? 0;
      if (rule == null) {
        if (classes > 0) warnings.add('No pay rule for ${nameOf(b)} ($classes ${classes == 1 ? 'class' : 'classes'} unpaid)');
        continue;
      }
      final isOverride = rule.batchId == b;
      switch (rule.type) {
        case PayRuleType.perClass:
          if (classes > 0) items.add(PayItem(batchId: b, batchName: nameOf(b), type: rule.type, rate: rule.rate, qty: classes, amount: classes * rule.rate));
        case PayRuleType.perHour:
          final minutes = minutesBy[b] ?? 0;
          if (minutes > 0) {
            items.add(PayItem(
              batchId: b,
              batchName: nameOf(b),
              type: rule.type,
              rate: rule.rate,
              qty: (minutes / 60 * 100).round() / 100,
              amount: (minutes * rule.rate / 60).round(),
              estimated: estimatedBy.contains(b),
            ));
          }
        case PayRuleType.perStudent:
          final students = activeStudents[b] ?? 0;
          if (students > 0) items.add(PayItem(batchId: b, batchName: nameOf(b), type: rule.type, rate: rule.rate, qty: students, amount: students * rule.rate));
        case PayRuleType.fixedMonthly:
          if (isOverride) items.add(PayItem(batchId: b, batchName: nameOf(b), type: rule.type, rate: rule.rate, qty: 1, amount: rule.rate));
      }
      if (estimatedBy.contains(b) && rule.type == PayRuleType.perHour) warnings.add('${nameOf(b)} has no class time set; counted ${defaultClassMinutes ~/ 60} h per class');
    }
    if (fallback != null && fallback.type == PayRuleType.fixedMonthly) {
      items.insert(0, PayItem(batchName: 'Monthly salary', type: PayRuleType.fixedMonthly, rate: fallback.rate, qty: 1, amount: fallback.rate));
    }
    if (items.isEmpty && mine.isEmpty) continue;

    // Base pay per batch: batch items as they are; the unbatched salary split by classes taken (else evenly over
    // the assigned batches).
    final share = <String, int>{};
    for (final i in items.where((i) => i.batchId != null)) {
      share[i.batchId!] = (share[i.batchId!] ?? 0) + i.amount;
    }
    final unbatched = items.where((i) => i.batchId == null).fold(0, (s, i) => s + i.amount);
    if (unbatched > 0) {
      final weights = classesBy.isNotEmpty ? {for (final e in classesBy.entries) e.key: e.value} : {for (final b in assigned) b: 1};
      final split = splitByWeight(unbatched, weights);
      if (split.isEmpty) {
        share['_unassigned'] = unbatched;
      } else {
        for (final e in split.entries) {
          share[e.key] = (share[e.key] ?? 0) + e.value;
        }
      }
    }

    lines.add(PayLine(
      tutorId: tutor,
      classes: classesBy.values.fold(0, (s, v) => s + v),
      minutes: minutesBy.values.fold(0, (s, v) => s + v),
      students: allBatches.fold(0, (s, b) => s + (activeStudents[b] ?? 0)),
      items: items,
      batchShare: share,
      warnings: warnings,
    ));
  }
  return lines;
}

/// Hours label for minutes ("12.5 h").
String hoursLabel(int minutes) => '${_hours(math.max(0, minutes) / 60)} h';
