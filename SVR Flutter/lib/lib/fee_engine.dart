/// Fee automation, pure logic: what a student owes for a month (batch plan → student override → late fee) and the
/// short payment reference ("SVR-K7Q2-0926") that rides in the UPI note so the bank statement can be matched.
/// No Flutter / Supabase imports: unit-tested in test/fee_engine_test.dart.
library;

import 'dart:math' as math;

import 'date_utils.dart' show monthNames, formatRupees;

/// A month as one comparable number: year * 12 + (month - 1).
int ymOf(int year, int month) => year * 12 + month - 1;
int ymYear(int ym) => ym ~/ 12;
int ymMonth(int ym) => ym % 12 + 1;

/// `2026-10-01` / `2026-10-15T…` → ym, or null.
int? ymOfDate(Object? v) {
  if (v is! String || v.length < 7) return null;
  final y = int.tryParse(v.substring(0, 4)), m = int.tryParse(v.substring(5, 7));
  return y == null || m == null || m < 1 || m > 12 ? null : ymOf(y, m);
}

/// `2026-10-01` for a ym (the DB stores months as their first day).
String ymToDate(int ym) => '${ymYear(ym)}-${ymMonth(ym).toString().padLeft(2, '0')}-01';

String ymLabel(int ym) => '${monthNames[ymMonth(ym) - 1]} ${ymYear(ym)}';

int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

enum LateFeeType { none, flat, percent }

enum DiscountType { none, percent, flat }

/// The single `fee_rules` row. Defaults match the migration (due on the 10th, 5 grace days, no late fee).
class FeeRules {
  final int dueDay;
  final int graceDays;
  final LateFeeType lateFeeType;

  /// Paise for [LateFeeType.flat], whole percent for [LateFeeType.percent].
  final int lateFeeValue;
  final bool lateFeeRecurring;

  /// Max late fee per fee month (paise); null = no cap.
  final int? lateFeeCapPaise;
  final int joinCutoffDay;
  final bool installmentsAllowed;

  const FeeRules({
    this.dueDay = 10,
    this.graceDays = 5,
    this.lateFeeType = LateFeeType.none,
    this.lateFeeValue = 0,
    this.lateFeeRecurring = false,
    this.lateFeeCapPaise,
    this.joinCutoffDay = 15,
    this.installmentsAllowed = false,
  });

  factory FeeRules.fromJson(Map<String, dynamic> j) => FeeRules(
        dueDay: (_int(j['due_day']) ?? 10).clamp(1, 28),
        graceDays: (_int(j['grace_days']) ?? 5).clamp(0, 27),
        lateFeeType: LateFeeType.values.firstWhere((t) => t.name == j['late_fee_type'], orElse: () => LateFeeType.none),
        lateFeeValue: math.max(0, _int(j['late_fee_value']) ?? 0),
        lateFeeRecurring: j['late_fee_recurring'] == true,
        lateFeeCapPaise: _int(j['late_fee_cap']),
        joinCutoffDay: (_int(j['join_cutoff_day']) ?? 15).clamp(1, 31),
        installmentsAllowed: j['installments_allowed'] == true,
      );

  Map<String, dynamic> toJson() => {
        'due_day': dueDay,
        'grace_days': graceDays,
        'late_fee_type': lateFeeType.name,
        'late_fee_value': lateFeeValue,
        'late_fee_recurring': lateFeeRecurring,
        'late_fee_cap': lateFeeCapPaise,
        'join_cutoff_day': joinCutoffDay,
        'installments_allowed': installmentsAllowed,
      };

  bool get hasLateFee => lateFeeType != LateFeeType.none && lateFeeValue > 0;

  /// "Due on the 10th · ₹50 late fee after the 15th, again every month, max ₹200"
  String describe() {
    final due = 'Due on the ${ordinal(dueDay)}';
    if (!hasLateFee) return '$due · no late fee';
    final what = lateFeeType == LateFeeType.flat ? formatRupees(lateFeeValue) : '$lateFeeValue%';
    final from = dueDay + graceDays;
    final after = from > 28 ? '$graceDays days after the due day' : 'after the ${ordinal(from)}';
    return [
      '$due · $what late fee $after',
      if (lateFeeRecurring) 'again every month',
      if ((lateFeeCapPaise ?? 0) > 0) 'max ${formatRupees(lateFeeCapPaise)}',
    ].join(', ');
  }
}

String ordinal(int n) {
  final s = (n % 100 >= 11 && n % 100 <= 13) ? 'th' : const {1: 'st', 2: 'nd', 3: 'rd'}[n % 10] ?? 'th';
  return '$n$s';
}

/// One `fee_plans` row: a batch's monthly fee from [fromYm] on (until a newer plan for the batch).
class FeePlan {
  final String? id;
  final String batchId;
  final int monthlyFeePaise;
  final int fromYm;
  final String? notes;
  const FeePlan({this.id, required this.batchId, required this.monthlyFeePaise, required this.fromYm, this.notes});

  factory FeePlan.fromJson(Map<String, dynamic> j) => FeePlan(
        id: j['id'] as String?,
        batchId: '${j['batch_id']}',
        monthlyFeePaise: _int(j['monthly_fee']) ?? 0,
        fromYm: ymOfDate(j['effective_from']) ?? 0,
        notes: j['notes'] as String?,
      );
}

/// One `student_fee_overrides` row.
class FeeOverride {
  final String? id;
  final String studentId;

  /// Replaces the batch plan total (0 = free).
  final int? customFeePaise;
  final DiscountType discountType;

  /// Whole percent for [DiscountType.percent], paise for [DiscountType.flat].
  final int discountValue;
  final String? label;
  final String? reason;
  final int fromYm;
  final int? toYm;

  const FeeOverride({
    this.id,
    required this.studentId,
    this.customFeePaise,
    this.discountType = DiscountType.none,
    this.discountValue = 0,
    this.label,
    this.reason,
    required this.fromYm,
    this.toYm,
  });

  factory FeeOverride.fromJson(Map<String, dynamic> j) => FeeOverride(
        id: j['id'] as String?,
        studentId: '${j['student_id']}',
        customFeePaise: _int(j['custom_fee']),
        discountType: DiscountType.values.firstWhere((t) => t.name == j['discount_type'], orElse: () => DiscountType.none),
        discountValue: math.max(0, _int(j['discount_value']) ?? 0),
        label: (j['label'] as String?)?.trim().isEmpty ?? true ? null : (j['label'] as String).trim(),
        reason: j['reason'] as String?,
        fromYm: ymOfDate(j['valid_from']) ?? 0,
        toYm: ymOfDate(j['valid_to']),
      );

  bool coversYm(int ym) => ym >= fromYm && (toYm == null || ym <= toYm!);

  int discountOn(int basePaise) => switch (discountType) {
        DiscountType.none => 0,
        DiscountType.percent => (basePaise * math.min(discountValue, 100) / 100).round(),
        DiscountType.flat => math.min(discountValue, basePaise),
      };

  /// "10% Sibling" / "₹200 off" / "Custom ₹1,200".
  String get discountText {
    final tag = label == null ? '' : ' $label';
    return switch (discountType) {
      DiscountType.none => '',
      DiscountType.percent => '$discountValue%$tag',
      DiscountType.flat => '${formatRupees(discountValue)}${tag.isEmpty ? ' off' : tag}',
    };
  }
}

/// An active enrollment, reduced to when its batch's fee starts.
class FeeEnrollment {
  final String batchId;

  /// First billable month: the join month, or the next one when the student joined after the cutoff day.
  final int startYm;
  const FeeEnrollment({required this.batchId, required this.startYm});

  /// From an `enrollments` row (`batch_id`, `enrolled_at`). Unknown join date = billable from the beginning.
  factory FeeEnrollment.fromJson(Map<String, dynamic> j, FeeRules rules) {
    final at = j['enrolled_at'] is String ? DateTime.tryParse(j['enrolled_at'] as String)?.toLocal() : null;
    final start = at == null ? 0 : ymOf(at.year, at.month) + (at.day > rules.joinCutoffDay ? 1 : 0);
    return FeeEnrollment(batchId: '${j['batch_id']}', startYm: start);
  }
}

/// What one month costs, line by line. [totalPaise] is what the family pays now.
class FeeBreakdown {
  final int basePaise;
  final int discountPaise;
  final String? discountLabel;
  final int lateFeePaise;

  /// Already paid / submitted for this month (installments): subtracted from [totalPaise].
  final int alreadyPaidPaise;

  /// The base came from the legacy rule (no batch plan and no custom fee).
  final bool fallbackBase;
  const FeeBreakdown({
    required this.basePaise,
    this.discountPaise = 0,
    this.discountLabel,
    this.lateFeePaise = 0,
    this.alreadyPaidPaise = 0,
    this.fallbackBase = false,
  });

  int get netPaise => math.max(0, basePaise - discountPaise);
  int get totalPaise => math.max(0, netPaise + lateFeePaise - alreadyPaidPaise);

  FeeBreakdown copyWith({int? lateFeePaise, int? alreadyPaidPaise}) => FeeBreakdown(
        basePaise: basePaise,
        discountPaise: discountPaise,
        discountLabel: discountLabel,
        lateFeePaise: lateFeePaise ?? this.lateFeePaise,
        alreadyPaidPaise: alreadyPaidPaise ?? this.alreadyPaidPaise,
        fallbackBase: fallbackBase,
      );

  /// True when there is more to show than a single amount.
  bool get hasDetail => discountPaise > 0 || lateFeePaise > 0 || alreadyPaidPaise > 0;

  /// "₹1,500 − ₹150 Sibling + ₹50 late fee" (no total).
  String get formula => [
        formatRupees(basePaise),
        if (discountPaise > 0) '− ${formatRupees(discountPaise)}${discountLabel == null ? ' discount' : ' $discountLabel'}',
        if (lateFeePaise > 0) '+ ${formatRupees(lateFeePaise)} late fee',
        if (alreadyPaidPaise > 0) '− ${formatRupees(alreadyPaidPaise)} paid',
      ].join(' ');
}

/// Everything the dues engine needs to price a student's months. Built per student.
class FeeSchedule {
  final FeeRules rules;
  final List<FeePlan> plans;
  final List<FeeOverride> overrides;
  final List<FeeEnrollment> enrollments;
  const FeeSchedule({this.rules = const FeeRules(), this.plans = const [], this.overrides = const [], this.enrollments = const []});

  /// Batch plan in force for [batchId] in [ym] (latest `fromYm <= ym`).
  FeePlan? planFor(String batchId, int ym) {
    FeePlan? best;
    for (final p in plans) {
      if (p.batchId == batchId && p.fromYm <= ym && (best == null || p.fromYm > best.fromYm)) best = p;
    }
    return best;
  }

  /// Override in force in [ym] (the one that started latest wins).
  FeeOverride? overrideFor(int ym) {
    FeeOverride? best;
    for (final o in overrides) {
      if (o.coversYm(ym) && (best == null || o.fromYm > best.fromYm)) best = o;
    }
    return best;
  }

  /// Sum of the plans of every batch the student is billable in for [ym]; null when none of their batches has a
  /// plan yet (→ the legacy fee). 0 = enrolled only in batches that start later (not billable this month).
  int? planTotal(int ym) {
    var any = false;
    var sum = 0;
    for (final e in enrollments) {
      final plan = planFor(e.batchId, ym);
      if (plan == null) continue;
      any = true;
      if (e.startYm <= ym) sum += plan.monthlyFeePaise;
    }
    return any ? sum : null;
  }

  /// Price of [year]/[month] before late fees: override custom fee > batch plans > [fallbackPaise] (legacy), then the
  /// override's discount. Null when neither a plan nor an override applies (caller keeps the legacy behaviour).
  FeeBreakdown? feeFor(int year, int month, {required int fallbackPaise}) {
    final ym = ymOf(year, month);
    final o = overrideFor(ym);
    final planBase = planTotal(ym);
    if (o == null && planBase == null) return null;
    final custom = o?.customFeePaise;
    final base = custom ?? planBase ?? fallbackPaise;
    final discount = o == null ? 0 : o.discountOn(base);
    return FeeBreakdown(
      basePaise: base,
      discountPaise: discount,
      discountLabel: o == null || discount == 0 ? null : o.discountText,
      fallbackBase: custom == null && planBase == null,
    );
  }

  /// Late fee owed on [today] for an unpaid [netPaise] fee of [year]/[month]. Applies once the due day + grace days
  /// have passed; recurring rules add it again at each further month, up to the cap.
  int lateFeeFor(int year, int month, int netPaise, DateTime today) {
    if (!rules.hasLateFee || netPaise <= 0) return 0;
    final lastDay = DateTime(year, month + 1, 0).day;
    final due = DateTime(year, month, math.min(rules.dueDay, lastDay));
    final graceEnd = due.add(Duration(days: rules.graceDays));
    final d = DateTime(today.year, today.month, today.day);
    if (!d.isAfter(graceEnd)) return 0;
    var times = 1;
    if (rules.lateFeeRecurring) {
      final monthsPast = (d.year * 12 + d.month) - (graceEnd.year * 12 + graceEnd.month) - (d.day <= graceEnd.day ? 1 : 0);
      times = 1 + math.max(0, monthsPast);
    }
    final per = rules.lateFeeType == LateFeeType.flat ? rules.lateFeeValue : (netPaise * rules.lateFeeValue / 100).round();
    final total = per * times;
    final cap = rules.lateFeeCapPaise;
    return cap != null && cap > 0 ? math.min(total, cap) : total;
  }
}

/// Builds a student's schedule from the raw rows the app loads (and caches):
/// `{'rules': {...}, 'plans': [...], 'overrides': [...], 'enrollments': [...]}`. Null raw = fee automation not set
/// up (the dues engine then keeps its legacy rule).
FeeSchedule? feeScheduleFromRaw(Map<String, dynamic>? raw) {
  if (raw == null) return null;
  List<Map<String, dynamic>> rows(String k) => [for (final r in (raw[k] as List?) ?? const []) if (r is Map) r.cast<String, dynamic>()];
  final rules = raw['rules'] is Map ? FeeRules.fromJson((raw['rules'] as Map).cast<String, dynamic>()) : const FeeRules();
  return FeeSchedule(
    rules: rules,
    plans: rows('plans').map(FeePlan.fromJson).toList(),
    overrides: rows('overrides').map(FeeOverride.fromJson).toList(),
    enrollments: [for (final e in rows('enrollments')) if (e['is_active'] != false) FeeEnrollment.fromJson(e, rules)],
  );
}

/// "Ravi: ₹1,500 − 10% Sibling = ₹1,350/month" for the override list and the add-override preview.
String overridePreview(String name, FeeOverride o, int? planBasePaise) {
  final custom = o.customFeePaise;
  final base = custom ?? planBasePaise;
  if (base == null) {
    final d = o.discountText;
    return '$name: ${d.isEmpty ? 'no change' : '$d off the monthly fee'}';
  }
  final discount = o.discountOn(base);
  final net = math.max(0, base - discount);
  final head = custom != null ? 'Custom ${formatRupees(custom)}' : formatRupees(base);
  return discount > 0 ? '$name: $head − ${o.discountText} = ${formatRupees(net)}/month' : '$name: $head/month';
}

// --------------------------------------------------------------------------------------- payment reference

/// Crockford-style alphabet without look-alikes (no I, L, O, 0, 1, 8): survives being read aloud or retyped.
const _codeAlphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ2345679';

/// Short stable code for a student ("K7Q2"): FNV-1a of the id, base-30, 4 chars (~810k values).
/// Collisions are possible across a large roster; the matcher treats a code shared by two students as ambiguous.
String studentFeeCode(String studentId) {
  var h = 0x811c9dc5;
  for (final c in studentId.toLowerCase().codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  final n = _codeAlphabet.length;
  final buf = StringBuffer();
  for (var i = 0; i < 4; i++) {
    buf.write(_codeAlphabet[h % n]);
    h ~/= n;
  }
  return buf.toString();
}

String _mmyy(int month, int year) => '${month.toString().padLeft(2, '0')}${(year % 100).toString().padLeft(2, '0')}';

/// Reference of one student-month: "SVR-K7Q2-0926". Stored as payments.reference_id.
String feeReference(String studentId, int month, int year) => 'SVR-${studentFeeCode(studentId)}-${_mmyy(month, year)}';

/// Reference for one UPI transfer covering [months] (sorted inside): the single month's reference, or the earliest
/// month + "M" + count ("SVR-K7Q2-0726M3"). Stored as payments.bundle_ref on every row it covers.
String bundleReference(String studentId, List<({int month, int year})> months) {
  final sorted = [...months]..sort((a, b) => ymOf(a.year, a.month) - ymOf(b.year, b.month));
  final first = sorted.first;
  final ref = feeReference(studentId, first.month, first.year);
  return sorted.length == 1 ? ref : '${ref}M${math.min(sorted.length, 99)}';
}

/// A reference found in free text (bank narration, UPI note). [count] is 1 for a single month.
typedef ParsedFeeRef = ({String code, int month, int year, int count, String normalized});

/// Finds our reference in [text] even when the bank stripped the hyphens or spaced it out ("SVRK7Q20926").
ParsedFeeRef? parseFeeReference(String? text) {
  if (text == null || text.isEmpty) return null;
  final flat = text.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
  for (final m in RegExp(r'SVR([A-Z2-9]{4})(\d{2})(\d{2})(?:M(\d{1,2}))?').allMatches(flat)) {
    final code = m[1]!;
    if (code.split('').any((ch) => !_codeAlphabet.contains(ch))) continue;
    final month = int.parse(m[2]!), yy = int.parse(m[3]!);
    if (month < 1 || month > 12) continue;
    final count = m[4] == null ? 1 : int.parse(m[4]!);
    if (count < 1) continue;
    final year = 2000 + yy;
    final normalized = 'SVR-$code-${m[2]}${m[3]}${count > 1 ? 'M$count' : ''}';
    return (code: code, month: month, year: year, count: count, normalized: normalized);
  }
  return null;
}

/// Same reference regardless of hyphens / case ("svr-k7q2-0926" == "SVRK7Q20926").
String normalizeRef(String? s) => (s ?? '').toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

// --------------------------------------------------------------------------------------- UTR

/// A UPI UTR / IMPS RRN: exactly 12 digits.
bool isValidUtr(String s) => RegExp(r'^\d{12}$').hasMatch(s.trim());

/// The 12-digit UTR inside pasted text (a UPI app's "copy details", an SMS, a typed value with spaces), or null.
/// A run of digits longer than 12 (account numbers) is ignored; "UTR"/"RRN"/"Ref" labelled numbers win.
String? extractUtr(String? text) {
  if (text == null) return null;
  // "6123 4567 8901" as UPI apps display it; hyphens are left alone (bank narrations use them as separators).
  final t = text.replaceAll(RegExp(r'(?<=\d) (?=\d)'), '');
  final labelled = RegExp(r'(?:UTR|RRN|UPI\s*Ref(?:erence)?(?:\s*No)?|Ref(?:erence)?\s*No|Transaction\s*ID|Txn\s*ID)[^0-9]{0,12}(\d{12})(?!\d)', caseSensitive: false).firstMatch(t);
  if (labelled != null) return labelled[1];
  final any = RegExp(r'(?<!\d)(\d{12})(?!\d)').firstMatch(t);
  return any?[1];
}

/// What a UPI app hands back after an intent payment (`txnId=..&responseCode=..&Status=SUCCESS&txnRef=..&ApprovalRefNo=..`).
typedef UpiResponse = ({String status, String? utr, String? txnRef});

/// Parses a UPI intent response string; null when it is not one. `ApprovalRefNo` (or a 12-digit `txnId`) is the UTR.
UpiResponse? parseUpiResponse(String? raw) {
  if (raw == null || !raw.contains('=')) return null;
  final map = <String, String>{};
  for (final part in raw.split('&')) {
    final i = part.indexOf('=');
    if (i <= 0) continue;
    map[part.substring(0, i).trim().toLowerCase()] = Uri.decodeComponent(part.substring(i + 1).trim());
  }
  final status = map['status'];
  if (status == null) return null;
  final approval = map['approvalrefno'];
  final txnId = map['txnid'];
  final utr = approval != null && isValidUtr(approval) ? approval : (txnId != null && isValidUtr(txnId) ? txnId : null);
  return (status: status.toUpperCase(), utr: utr, txnRef: map['txnref']);
}
