/// Reads and writes for the admin Finance screens. Fee income always comes from `payments`; the finance tables
/// (20260929_finance.sql) degrade to "not set up yet" instead of failing when that migration has not run.
library;

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException, PostgrestList, PostgrestTransformBuilder;

import '../../../core/supabase.dart';
import '../../../lib/finance.dart';

typedef FinancePeriod = ({PeriodKind kind, DateRange? custom});
typedef TutorOption = ({String id, String name});

/// The period the finance screens share while the app runs, so overview → expenses keeps the same range.
final financePeriod = ValueNotifier<FinancePeriod>((kind: PeriodKind.thisMonth, custom: null));

/// Bumped after every write so the overview refetches when the admin comes back to it.
final financeRevision = ValueNotifier<int>(0);

const setupNeededNotice = 'Expenses, other income and budgets start working once the finance migration (20260929_finance.sql) is applied. Fee income already comes from payments.';

/// Thrown by writes when the finance tables do not exist yet.
class FinanceSetupNeeded implements Exception {
  @override
  String toString() => 'Apply the finance migration first';
}

bool _missing(Object e) => e is PostgrestException && isMissingTableError(e.code, e.message);

Future<T> _write<T>(Future<T> Function() run) async {
  try {
    final out = await run();
    financeRevision.value++;
    return out;
  } catch (e) {
    if (_missing(e)) throw FinanceSetupNeeded();
    rethrow;
  }
}

// ponytail: pages of 1000 = Supabase's default max-rows; a project that lowers max-rows would stop after page one.
Future<PostgrestList> _paged(PostgrestTransformBuilder<PostgrestList> Function() query) async {
  const page = 1000;
  final out = <Map<String, dynamic>>[];
  for (var from = 0;; from += page) {
    final rows = await query().range(from, from + page - 1);
    out.addAll(rows);
    if (rows.length < page) return out;
  }
}

/// [kind] rows dated inside [r], newest first; null while the table does not exist.
Future<List<FinanceEntry>?> fetchEntries(EntryKind kind, DateRange r) async {
  try {
    final rows = await _paged(
      () => supabase.from(kind.table).select(kind.columns).gte(kind.dateColumn, r.start).lte(kind.dateColumn, r.end).order('id'),
    );
    return [for (final row in rows) FinanceEntry.fromJson(kind, row)]..sort((a, b) => b.date != a.date ? b.date.compareTo(a.date) : (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
  } catch (e) {
    if (_missing(e)) return null;
    rethrow;
  }
}

/// Monthly limit per category; null while the table does not exist.
Future<Map<String, int>?> fetchBudgets() async {
  try {
    final rows = await supabase.from('expense_budgets').select('category, monthly_limit');
    return {for (final r in rows) r['category'] as String: (r['monthly_limit'] as num).toInt()};
  } catch (e) {
    if (_missing(e)) return null;
    rethrow;
  }
}

/// Every tutor (inactive ones too, so an old salary row still shows who was paid), by name.
Future<List<TutorOption>> fetchTutors() async {
  final rows = await supabase.from('profiles').select('id, full_name, email').eq('role', 'tutor').order('full_name', ascending: true);
  return [
    for (final r in rows) (id: r['id'] as String, name: ((r['full_name'] as String?)?.trim().isNotEmpty ?? false) ? (r['full_name'] as String).trim() : (r['email'] as String? ?? 'Tutor')),
  ];
}

List<TutorOption> decodeTutors(Object? j) => [for (final m in j as List) (id: (m as Map)['id'] as String, name: m['name'] as String)];
Object encodeTutors(List<TutorOption> t) => [for (final x in t) {'id': x.id, 'name': x.name}];

/// Everything the overview paints: fees + finance rows for the fetch window, budgets and pending fee submissions.
class FinanceData {
  final List<FeeIncome> fees;
  final List<FinanceEntry> entries;
  final Map<String, int> budgets;
  /// Student id → name for the fee rows above.
  final Map<String, String> names;
  final int pendingAmount, pendingCount;
  /// The finance migration has not run: only fee income is real.
  final bool setupNeeded;

  const FinanceData({this.fees = const [], this.entries = const [], this.budgets = const {}, this.names = const {}, this.pendingAmount = 0, this.pendingCount = 0, this.setupNeeded = false});

  factory FinanceData.fromJson(Object? json) {
    final j = Map<String, dynamic>.from(json as Map);
    return FinanceData(
      fees: [for (final m in j['fees'] as List) FeeIncome.fromJson(Map<String, dynamic>.from(m as Map))],
      entries: [
        for (final m in j['entries'] as List)
          FinanceEntry.fromJson((m as Map)['kind'] == 'income' ? EntryKind.income : EntryKind.expense, Map<String, dynamic>.from(m)),
      ],
      budgets: Map<String, int>.from(j['budgets'] as Map),
      names: Map<String, String>.from(j['names'] as Map),
      pendingAmount: (j['pendingAmount'] as num).toInt(),
      pendingCount: (j['pendingCount'] as num).toInt(),
      setupNeeded: j['setupNeeded'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'fees': [for (final f in fees) f.toJson()],
        'entries': [for (final e in entries) {...e.toJson(), 'kind': e.kind.name}],
        'budgets': budgets,
        'names': names,
        'pendingAmount': pendingAmount,
        'pendingCount': pendingCount,
        'setupNeeded': setupNeeded,
      };
}

/// Paid fees are dated by `paid_at` (else `created_at`) in IST, exactly like [FeeIncome.fromPayment].
Future<FinanceData> fetchFinance(DateRange window) async {
  final (from, to) = istUtcBounds(window);
  final results = await Future.wait<Object?>([
    _paged(
      () => supabase
          .from('payments')
          .select('id, student_id, amount, status, payment_method, paid_at, created_at')
          .inFilter('status', ['paid', 'confirmed'])
          .or('and(paid_at.gte."$from",paid_at.lt."$to"),and(paid_at.is.null,created_at.gte."$from",created_at.lt."$to")')
          .order('id'),
    ),
    _paged(() => supabase.from('payments').select('amount').eq('status', 'pending').order('id')),
    fetchEntries(EntryKind.expense, window),
    fetchEntries(EntryKind.income, window),
    fetchBudgets(),
  ]);
  final fees = [for (final p in results[0] as PostgrestList) ?FeeIncome.fromPayment(p)];
  final pending = results[1] as PostgrestList;
  final expenses = results[2] as List<FinanceEntry>?, income = results[3] as List<FinanceEntry>?, budgets = results[4] as Map<String, int>?;

  final ids = {for (final f in fees) f.studentId}..remove('');
  final names = <String, String>{};
  // ponytail: 150 ids per request keeps the `in.(…)` URL short; one request covers a typical month.
  final idList = ids.toList();
  for (var i = 0; i < idList.length; i += 150) {
    final rows = await supabase.from('profiles').select('id, full_name, email').inFilter('id', idList.sublist(i, i + 150 > idList.length ? idList.length : i + 150));
    for (final r in rows) {
      final n = (r['full_name'] as String?)?.trim();
      names[r['id'] as String] = n != null && n.isNotEmpty ? n : (r['email'] as String? ?? 'Student');
    }
  }

  return FinanceData(
    fees: fees,
    entries: [...?expenses, ...?income],
    budgets: budgets ?? const {},
    names: names,
    pendingAmount: pending.fold<int>(0, (s, r) => s + ((r['amount'] as num?)?.toInt() ?? 0)),
    pendingCount: pending.length,
    setupNeeded: expenses == null || income == null || budgets == null,
  );
}

/// Inserts (empty id) or updates [e]; [receiptUrl] replaces the stored receipt for expenses.
Future<void> saveEntry(FinanceEntry e, {String? receiptUrl}) => _write(() async {
      final row = {...e.toRow(), if (e.isExpense) 'receipt_url': receiptUrl};
      if (e.id.isEmpty) {
        await supabase.from(e.kind.table).insert(row);
      } else {
        await supabase.from(e.kind.table).update(row).eq('id', e.id);
      }
    });

Future<void> insertEntries(List<FinanceEntry> rows) => _write(() async {
      if (rows.isEmpty) return;
      await supabase.from(rows.first.kind.table).insert([for (final r in rows) r.toRow()]);
    });

Future<void> deleteEntry(FinanceEntry e) => _write(() async {
      await supabase.from(e.kind.table).delete().eq('id', e.id);
    });

/// Upserts every category with a limit and clears the ones set to null.
Future<void> saveBudgets(Map<String, int?> limits) => _write(() async {
      final set = [for (final MapEntry(:key, :value) in limits.entries) if (value != null) {'category': key, 'monthly_limit': value}];
      final cleared = [for (final MapEntry(:key, :value) in limits.entries) if (value == null) key];
      if (set.isNotEmpty) await supabase.from('expense_budgets').upsert(set);
      if (cleared.isNotEmpty) await supabase.from('expense_budgets').delete().inFilter('category', cleared);
    });
