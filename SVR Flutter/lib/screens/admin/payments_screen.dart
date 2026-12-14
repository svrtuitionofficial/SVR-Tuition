import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgresChangeEvent, PostgresChangePayload;

import '../../components/payments/receipt_sheet.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/date_utils.dart' show formatDateIST, formatRupees, getTodayIST, monthNames;
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/payment_status.dart';
import '../../lib/receipt.dart' show receiptNumberFor;
import '../../lib/share.dart';
import '../../lib/tuition_dues.dart';
import '../../lib/upi_payment.dart';
import '../../lib/whatsapp.dart';
import '../../models/payment.dart';
import '../../models/profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'payments/dunning_card.dart';
import 'payments/fee_start_sheet.dart';
import 'payments/finance_math.dart';
import 'payments/ledger_row.dart';
import 'payments/payments_common.dart';
import 'payments/proof_preview_sheet.dart';
import 'payments/record_payment_sheet.dart';
import 'payments/record_row.dart';
import 'payments/upi_config_sheet.dart';

class _Data {
  final List<Payment> payments;

  /// Every student (active and inactive), so old payments of a student who left still show a name.
  final List<Profile> students;
  const _Data({required this.payments, required this.students});

  factory _Data.fromJson(Object? j) {
    final m = j as Map;
    return _Data(
      payments: ((m['payments'] as List?) ?? const []).map((e) => Payment.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      students: ((m['students'] as List?) ?? const []).map((e) => Profile.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
    );
  }
  // Raw payment rows keep legacy status strings ('confirmed') that the enum would fold away.
  Map<String, dynamic> toJson() => {
    'payments': payments.map((p) => p.raw.isNotEmpty ? p.raw : p.toJson()).toList(),
    'students': students.map((s) => s.toJson()).toList(),
  };
}

// Top-level so the isolate closure captures only the rows.
Future<List<Payment>> _parsePayments(List<Map<String, dynamic>> rows) => runHeavy(() => rows.map(Payment.fromJson).toList(), size: rows.length * 400);

/// Payments the screen works with, newest first (paged 1000 at a time: PostgREST caps one response at 1000 rows):
/// the previous and current fee year (the dues ledger spans both) plus every still-pending row of any year, so an
/// old unverified proof is never hidden. Years before that are history: the CSV export and Finance read them.
Future<List<Payment>> _fetchPayments(int year) async => _parsePayments(
  await fetchAllRows(
    () => supabase
        .from('payments')
        .select(adminPaymentColumns)
        .or('year.gte.${year - 1},year.is.null,status.eq.pending')
        .order('created_at', ascending: false)
        .order('id'),
  ),
);

/// Query parameter of the current route (null without a router, e.g. in tests).
String? _queryParam(BuildContext context, String key) {
  try {
    return GoRouterState.of(context).uri.queryParameters[key];
  } catch (_) {
    return null;
  }
}

Map<String, dynamic> _rawOf(Payment p) => p.raw.isNotEmpty ? p.raw : p.toJson();

/// A payment that has a real fee amount (not a ₹0 waiver).
bool _isRealPaid(Payment p) => isPaidLikePaymentStatus(rawStatus(p)) && p.amount > 0 && !isExemptPaymentRecord(_rawOf(p));

/// Awaiting the admin: a pending row the family backed with a screenshot or UTR, or a staff entry nobody verified.
bool _awaitingVerification(Payment p) {
  final st = rawStatus(p);
  if (isPendingPaymentStatus(st)) return nz(p.proofUrl) || nz(p.transactionId);
  return isPaidLikePaymentStatus(st) && nz(p.paidBy) && p.paidBy != p.studentId && !nz(p.verifiedBy) && !nz(p.waivedAt);
}

/// Port of `screens/admin/PaymentsScreen.tsx` (admin "Payments" tab; body only, the shell supplies the header).
class AdminPaymentsScreen extends HookConsumerWidget {
  const AdminPaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final now = DateTime.now();
    final year = now.year;

    final data = useAsyncData<_Data>(
      () async {
        final results = await Future.wait<Object?>([_fetchPayments(year), api<Map<String, dynamic>?>('/api/admin/users?role=student')]);
        final users = results[1] as Map<String, dynamic>?;
        if (users?['error'] != null) throw Exception(users!['error'].toString());
        return _Data(
          payments: results[0] as List<Payment>,
          students: ((users?['data'] as List?) ?? const []).map((e) => Profile.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
        );
      },
      cacheKey: 'admin-payments-data:v2',
      decode: _Data.fromJson,
      encode: (v) => v.toJson(),
    );

    // The field owns keystrokes; the ledger / records re-filter only after the typing pause.
    final searchCtl = useTextEditingController();
    final search = useDebouncedText(searchCtl);
    final layout = useLayout();
    final ledgerFilter = useState('all'); // all | dues | cleared
    final statusFilter = useState('all'); // records: all | paid | pending | failed | refunded | verify
    final monthFilter = useState('all'); // all | 'y-m'
    final viewMode = useState('ledger');
    final exporting = useState(false);
    final sendingReminders = useState(false);
    final ageFilter = useState<int?>(null);
    final newProofs = useState(0);
    final scrollCtl = useScrollController();
    final today = getTodayIST();
    final verifying = useState<String?>(null);
    final upiAccounts = useState<List<UpiAccount>>(defaultUpiAccounts);
    final upiState = useState('loading'); // loading | ok | missing | error

    useEffect(() {
      var active = true;
      () async {
        try {
          final row = await supabase.from('chat_settings').select('setting_value').eq('setting_key', upiConfigSettingKey).maybeSingle();
          final val = row?['setting_value'];
          final list = val is Map ? val['accounts'] : null;
          if (!active) return;
          if (list is List && list.isNotEmpty) {
            upiAccounts.value = list.map((a) => UpiAccount.fromJson(Map<String, dynamic>.from(a as Map))).toList();
            upiState.value = 'ok';
          } else {
            upiState.value = 'missing';
          }
        } catch (_) {
          if (active) upiState.value = 'error';
        }
      }();
      return () => active = false;
    }, const []);

    final dun = useDunning();

    // Global search (`?q=`) and the Finance cockpit's overdue ageing (`?age=`) deep links.
    final qParam = _queryParam(context, 'q');
    useEffect(() {
      if (qParam != null && qParam.trim().isNotEmpty && searchCtl.text != qParam) searchCtl.text = qParam.trim();
      return null;
    }, [qParam]);
    final ageParam = int.tryParse(_queryParam(context, 'age') ?? '');
    useEffect(() {
      if (ageParam != null && ageParam >= 0 && ageParam < ageBuckets.length) {
        viewMode.value = 'records';
        statusFilter.value = 'pending';
        ageFilter.value = ageParam;
      }
      return null;
    }, [ageParam]);
    // Finance cockpit tiles: `?status=verify|paid|pending|failed|refunded` (transactions) and `?ledger=dues`.
    final statusParam = _queryParam(context, 'status');
    final ledgerParam = _queryParam(context, 'ledger');
    useEffect(() {
      if (const {'verify', 'paid', 'pending', 'failed', 'refunded'}.contains(statusParam)) {
        viewMode.value = 'records';
        ageFilter.value = null;
        statusFilter.value = statusParam!;
      } else if (ledgerParam == 'dues' || ledgerParam == 'cleared') {
        viewMode.value = 'ledger';
        ledgerFilter.value = ledgerParam!;
      }
      return null;
    }, [statusParam, ledgerParam]);

    final latest = useRef(data);
    latest.value = data;

    /// Re-read just these rows and patch them into the list (no full-ledger refetch, no frozen buttons).
    Future<void> syncRows(Iterable<String> ids, {Iterable<String> deleted = const []}) async {
      final want = ids.toSet().toList();
      final gone = deleted.toSet();
      final rows = <Map<String, dynamic>>[];
      for (var i = 0; i < want.length; i += 200) {
        rows.addAll(await supabase.from('payments').select(adminPaymentColumns).inFilter('id', want.sublist(i, i + 200 > want.length ? want.length : i + 200)));
      }
      final fresh = {for (final r in rows) '${r['id']}': Payment.fromJson(r)};
      latest.value.setData((prev) {
        if (prev == null) return prev;
        final known = {for (final p in prev.payments) p.id};
        final added = [
          for (final p in fresh.values)
            if (!known.contains(p.id)) p,
        ]..sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
        return _Data(
          payments: [
            ...added,
            for (final p in prev.payments)
              if (!gone.contains(p.id)) fresh[p.id] ?? p,
          ],
          students: prev.students,
        );
      });
    }

    /// Patch one row locally right away (the server copy follows from [syncRows] / realtime).
    void patchLocal(Payment p, Map<String, dynamic> changes) => data.setData((prev) {
      if (prev == null) return prev;
      final next = Payment.fromJson({..._rawOf(p), ...changes});
      return _Data(payments: [for (final x in prev.payments) x.id == p.id ? next : x], students: prev.students);
    });

    Future<void> applyChange(PaymentChange? change) async {
      if (change == null) return;
      try {
        await syncRows(change.upserted, deleted: change.deleted);
      } catch (_) {
        unawaited(data.refresh());
      }
    }

    // Live proof queue: while mounted, payment changes re-read only the rows that changed (debounced), and a newly
    // uploaded pending proof raises the banner.
    useEffect(() {
      final changed = <String>{};
      final deleted = <String>{};
      Timer? flush;
      var alive = true;

      Future<void> apply() async {
        final ids = {...changed};
        final gone = {...deleted};
        changed.clear();
        deleted.clear();
        if (!alive) return;
        try {
          await syncRows(ids, deleted: gone);
        } catch (_) {
          // The next pull-to-refresh / resume refetch catches up.
        }
      }

      void onChange(PostgresChangePayload p) {
        if (p.eventType == PostgresChangeEvent.delete) {
          final id = p.oldRecord['id'];
          if (id != null) deleted.add('$id');
        } else {
          final rec = p.newRecord;
          final id = rec['id'];
          if (id == null) return;
          changed.add('$id');
          // A pending row that now carries a proof the screen has not seen yet = a new proof upload.
          final had = latest.value.data?.payments.where((x) => x.id == '$id').firstOrNull;
          if (isPendingPaymentStatus(rec['status']) && nz(rec['proof_url'] as String?) && !nz(had?.proofUrl)) {
            newProofs.value++;
            haptics.mediumClick();
          }
        }
        flush?.cancel();
        flush = Timer(const Duration(milliseconds: 600), apply);
      }

      final channel = supabase
          .channel('admin-payments-live')
          .onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'payments', callback: onChange)
          .subscribe();
      return () {
        alive = false;
        flush?.cancel();
        supabase.removeChannel(channel);
      };
    }, const []);

    final d = data.data;
    final payments = d?.payments ?? const <Payment>[];
    final allStudents = d?.students ?? const <Profile>[];
    final students = useMemoized(
      () => [
        for (final s in allStudents)
          if (s.isActive) s,
      ],
      [d],
    );
    final studentMap = useMemoized(() => {for (final s in allStudents) s.id: s}, [d]);

    final studentDuesList = useMemoized(() {
      // Bucket once (O(payments)) instead of scanning every payment per student (O(students × payments)).
      final byStudent = <String, List<Payment>>{};
      for (final p in payments) {
        (byStudent[p.studentId] ??= []).add(p);
      }
      return students.map((s) {
        final sPayments = byStudent[s.id] ?? const <Payment>[];
        return StudentDuesItem(student: s, payments: sPayments, dues: computeDuesAcrossYears(s.createdAt, sPayments.map(_rawOf).toList(), year));
      }).toList()..sort((a, b) => b.dues.totalDuePaise - a.dues.totalDuePaise);
    }, [d]);
    final duesByStudent = useMemoized(() => {for (final i in studentDuesList) i.student.id: i}, [studentDuesList]);

    final stats = useMemoized(() {
      final paid = payments.where(_isRealPaid);
      final thisMonthPaid = paid.where((p) => p.month == now.month && p.year == year).fold<int>(0, (s, p) => s + p.amount);
      final yearCollected = paid.where((p) => p.year == year).fold<int>(0, (s, p) => s + p.amount);
      final totalPendingDues = studentDuesList.fold<int>(0, (s, item) => s + item.dues.totalDuePaise);
      final studentsWithDues = studentDuesList.where((item) => item.dues.totalDuePaise > 0).length;
      final awaiting = payments.where(_awaitingVerification).toList();
      return (
        year: yearCollected,
        pending: totalPendingDues,
        month: thisMonthPaid,
        studentsWithDues: studentsWithDues,
        awaitingCount: awaiting.length,
        awaitingAmount: awaiting.fold<int>(0, (s, p) => s + p.amount),
      );
    }, [d, studentDuesList]);

    bool matchesQuery(Profile? s, String q, [Payment? p]) {
      if (q.isEmpty) return true;
      if (s != null) {
        if ((s.fullName ?? '').toLowerCase().contains(q) || s.email.toLowerCase().contains(q)) return true;
        final digits = q.replaceAll(RegExp(r'\D'), '');
        if (digits.length >= 4 && [s.phone, s.fatherPhone, s.motherPhone].any((ph) => (ph ?? '').replaceAll(RegExp(r'\D'), '').contains(digits))) return true;
      }
      if (p != null) {
        if ((p.transactionId ?? '').toLowerCase().contains(q) || (p.referenceId ?? '').toLowerCase().contains(q)) return true;
      }
      return false;
    }

    final filtered = useMemoized(() {
      final q = search.trim().toLowerCase();
      return payments.where((p) {
        final s = studentMap[p.studentId];
        final st = rawStatus(p);
        final matchesStatus = switch (statusFilter.value) {
          'all' => true,
          'verify' => _awaitingVerification(p),
          final f => normalizePaymentStatus(st) == f,
        };
        final matchesMonth = monthFilter.value == 'all' || '${p.year}-${p.month}' == monthFilter.value;
        final matchesAge = ageFilter.value == null || ageBucketOf(_rawOf(p), today) == ageFilter.value;
        return matchesStatus && matchesMonth && matchesAge && matchesQuery(s, q, p);
      }).toList();
    }, [d, studentMap, search, statusFilter.value, monthFilter.value, ageFilter.value]);

    // Who is overdue, by ageing bucket, from the rows already in memory (no extra download).
    final ageing = useMemoized(() => ageOverdue([for (final p in payments) _rawOf(p)], today), [d, today]);

    final filteredLedger = useMemoized(() {
      final q = search.trim().toLowerCase();
      return studentDuesList.where((item) {
        if (!matchesQuery(item.student, q) && !item.payments.any((p) => matchesQuery(null, q, p))) return false;
        return switch (ledgerFilter.value) {
          'dues' => item.dues.totalDuePaise > 0,
          'cleared' => item.dues.totalDuePaise == 0,
          _ => true,
        };
      }).toList();
    }, [studentDuesList, search, ledgerFilter.value]);

    final filteredTotal = useMemoized(() => filtered.fold<int>(0, (acc, p) => acc + (_isRealPaid(p) ? p.amount : 0)), [filtered]);

    // Every student / every payment: page them so low-RAM phones don't mount thousands of rows.
    final ledger = useWindowed(filteredLedger);
    final records = useWindowed(filtered);

    // Infinite scroll: mount the next window of rows as the end of the list nears (ShowMore stays as a fallback).
    final active = viewMode.value == 'ledger'
        ? (shown: ledger.visible.length, remaining: ledger.remaining, more: ledger.showMore)
        : (shown: records.visible.length, remaining: records.remaining, more: records.showMore);
    final activeRef = useRef(active);
    activeRef.value = active;
    useEffect(() {
      var requestedAt = -1;
      void onScroll() {
        final a = activeRef.value;
        if (a.remaining <= 0 || a.shown == requestedAt || !scrollCtl.hasClients || scrollCtl.position.extentAfter > 800) return;
        requestedAt = a.shown;
        a.more();
      }

      scrollCtl.addListener(onScroll);
      return () => scrollCtl.removeListener(onScroll);
    }, [scrollCtl]);

    String nameOf(Profile? s) => s != null && nz(s.fullName) ? s.fullName! : (s != null && s.email.isNotEmpty ? s.email : 'Student');

    /// The student's real monthly fee (latest non-zero paid amount), or null when they never paid one.
    int? feeOf(String studentId) {
      final item = duesByStudent[studentId];
      if (item == null || !item.payments.any(_isRealPaid)) return null;
      return item.dues.monthlyFeePaise;
    }

    Future<void> openRecord({String? studentId, int? month, int? year, int? amountPaise}) async {
      final change = await showRecordPaymentSheet(
        context,
        students: students,
        payments: payments,
        studentId: studentId,
        month: month,
        year: year,
        amountPaise: amountPaise,
      );
      await applyChange(change);
    }

    Future<void> openEdit(Payment p) async {
      final change = await showRecordPaymentSheet(context, students: allStudents, payments: payments, editing: p);
      await applyChange(change);
    }

    Future<bool> verify(Payment p, [String newStatus = 'paid']) async {
      if (verifying.value != null) return false;
      final s = studentMap[p.studentId];
      final period = feePeriodLabel(p.month, p.year);
      String? reason;
      if (newStatus == 'failed') {
        reason = await showRejectReasonSheet(context, studentName: nameOf(s), period: period);
        if (reason == null) return false;
      }
      verifying.value = p.id;
      final nowIso = DateTime.now().toUtc().toIso8601String();
      final adminUid = supabase.auth.currentUser?.id;
      try {
        if (newStatus == 'paid' && isPaidLikePaymentStatus(rawStatus(p))) {
          // A tutor / staff entry that is already paid only needs the admin's verification stamp; re-sending
          // status 'paid' to the API changes nothing, which left the "Verify" button doing nothing.
          await supabase.from('payments').update({'verified_by': adminUid, 'verified_at': nowIso, 'updated_at': nowIso}).eq('id', p.id);
          patchLocal(p, {'verified_by': adminUid, 'verified_at': nowIso});
        } else {
          try {
            // The server notifies the student + linked parents (with [reason] on a rejection).
            await api<dynamic>(
              '/api/payments/record',
              method: 'PATCH',
              body: {'paymentId': p.id, 'status': newStatus, 'reason': ?reason},
              timeout: const Duration(seconds: 75),
            );
          } catch (apiErr) {
            // Only an unreachable network justifies bypassing the API (a status change is idempotent). A 400/403/429
            // means the write was rejected; writing straight to Supabase would skip event logging.
            if (!isNetworkError(apiErr)) rethrow;
            final update = <String, dynamic>{'status': newStatus, 'updated_at': nowIso, 'verified_by': adminUid, 'verified_at': nowIso};
            if (newStatus == 'paid' && !nz(p.paidAt)) update['paid_at'] = nowIso;
            await supabase.from('payments').update(update).eq('id', p.id);
          }
          patchLocal(p, {'status': newStatus, 'verified_by': adminUid, 'verified_at': nowIso, if (newStatus == 'paid' && !nz(p.paidAt)) 'paid_at': nowIso});
        }
        haptics.successPattern();
        toast.success(
          newStatus == 'paid' ? 'Verified · $period marked paid' : 'Payment rejected',
          newStatus == 'paid' ? 'The family has been notified.' : 'The family has been told why.',
        );
        unawaited(syncRows([p.id]).catchError((_) {}));
        return true;
      } catch (err) {
        final msg = errorMessage(err, '');
        toast.error(msg.isNotEmpty ? msg : 'Failed to update payment verification');
        return false;
      } finally {
        if (context.mounted) verifying.value = null;
      }
    }

    // The reminders quote a UPI id the parent must pay into: the account configured on this screen. Until one is
    // saved the app default is used, and a banner says so (it used to fall back silently).
    final upiAccount = useMemoized(() => upiAccounts.value.where((a) => a.isDefault == true).firstOrNull ?? upiAccounts.value.firstOrNull, [upiAccounts.value]);
    final upiId = upiAccount?.upiId.isNotEmpty == true ? upiAccount!.upiId : UpiConfig.merchantId;
    final upiName = upiAccount?.merchantName.isNotEmpty == true ? upiAccount!.merchantName : UpiConfig.merchantName;

    Future<void> remindOnWhatsApp(Payment p, Profile s) async {
      final period = feePeriodLabel(p.month, p.year);
      // No upi:// link: WhatsApp does not make it tappable, so it only cluttered the message.
      final text =
          'Dear Parent, the SVR Tuition fee of ${formatRupees(p.amount)} for ${nz(s.fullName) ? s.fullName : 'your ward'} ($period) is pending.\n'
          'Pay with any UPI app (GPay / PhonePe / Paytm) to UPI ID: $upiId ($upiName) — amount ${formatRupees(p.amount)}.\n'
          'Or open the SVR Tuition app → Fee Status → Pay.\nThank you!';
      if (!await openWhatsApp(familyPhone(s), text)) toast.error('No phone number on this student profile');
    }

    Future<void> remindStudentDuesOnWhatsApp(StudentDuesItem item) async {
      final s = item.student;
      final dues = item.dues;
      final phone = familyPhone(s);
      if (phone == null) {
        toast.error('No phone number found on this student profile');
        return;
      }
      final unpaidListStr = dues.unpaidMonths.map((m) => '${m.monthName} ${m.year}').join(', ');
      final text =
          'Dear Parent, SVR Tuition fee for ${nz(s.fullName) ? s.fullName : 'your ward'} is pending for: $unpaidListStr (Total: ${formatRupees(dues.totalDuePaise)}).\n'
          'Pay with any UPI app (GPay / PhonePe / Paytm) to UPI ID: $upiId ($upiName) — amount ${formatRupees(dues.totalDuePaise)}.\n'
          'Or open the SVR Tuition app → Fee Status → Pay.\nThank you!';
      if (!await openWhatsApp(phone, text)) toast.error('Could not open WhatsApp on this device');
    }

    /// Exports exactly what is on screen: the filtered ledger (dues list) or the filtered transactions.
    Future<void> handleExport() async {
      if (exporting.value || d == null) return;
      exporting.value = true;
      try {
        final String csv;
        final String name;
        if (viewMode.value == 'ledger') {
          final rows = <List<String>>[
            ['Student', 'Email', 'Phone', 'Joined', 'Monthly fee (Rs)', 'Unpaid months', 'Months due', 'Total due (Rs)', 'Awaiting verification'],
            for (final i in filteredLedger)
              [
                studentLabel(i.student),
                i.student.email,
                familyPhone(i.student) ?? '',
                nz(i.student.createdAt) ? formatDateIST(i.student.createdAt) : '',
                paiseToInput(i.dues.monthlyFeePaise),
                i.dues.unpaidMonths.map((m) => '${m.shortMonthName} ${m.year}').join('; '),
                '${i.dues.unpaidMonths.length}',
                paiseToInput(i.dues.totalDuePaise),
                i.payments.any(_awaitingVerification) ? 'Yes' : 'No',
              ],
          ];
          csv = await runHeavy(() => csvTable(rows), size: rows.length * 120);
          name = 'svr-fee-dues-$today.csv';
        } else {
          final rows = <List<String>>[
            [
              'Student',
              'Email',
              'Phone',
              'Fee month',
              'Amount (Rs)',
              'Status',
              'Method',
              'UTR / Transaction ID',
              'Receipt / Reference',
              'Paid on',
              'Created',
              'Verified',
              'Description',
            ],
            for (final p in filtered)
              () {
                final s = studentMap[p.studentId];
                return [
                  s != null ? studentLabel(s) : 'Unknown student',
                  s?.email ?? '',
                  s != null ? familyPhone(s) ?? '' : '',
                  feePeriodLabel(p.month, p.year),
                  paiseToInput(p.amount),
                  formatPaymentStatusLabel(rawStatus(p)),
                  paymentMethodLabel(p.paymentMethod),
                  p.transactionId ?? '',
                  receiptNumberFor(id: p.id, referenceId: p.referenceId),
                  nz(p.paidAt) ? formatDateIST(p.paidAt) : '',
                  nz(p.createdAt) ? formatDateIST(p.createdAt) : '',
                  nz(p.verifiedAt) ? 'Yes' : 'No',
                  decodeHtml(p.description),
                ];
              }(),
          ];
          csv = await runHeavy(() => csvTable(rows), size: rows.length * 160);
          name = 'svr-payments-$today.csv';
        }
        // A dismissed share sheet is not a completed export.
        if (await shareTextFile(csv, name, 'text/csv')) {
          toast.success('Report ready', viewMode.value == 'ledger' ? '${filteredLedger.length} students' : '${filtered.length} payments');
        } else {
          toast.info('Export cancelled');
        }
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to export payment report'));
      } finally {
        if (context.mounted) exporting.value = false;
      }
    }

    Future<void> sendReminders() async {
      if (sendingReminders.value) return;
      sendingReminders.value = true;
      await sendReminderEmails(context, toast);
      if (context.mounted) sendingReminders.value = false;
    }

    void showReceipt(Payment p, Profile? s) => showReceiptSheet(
      context,
      ReceiptData(
        receiptNumber: receiptNumberFor(id: p.id, referenceId: p.referenceId),
        institutionName: 'SVR Tuition',
        studentName: nameOf(s),
        studentEmail: s?.email,
        payerName: 'Parent / Student',
        amountPaise: p.amount,
        currency: p.currency,
        paymentStatus: rawStatus(p),
        paymentMethod: nz(p.paymentMethod) ? p.paymentMethod : 'upi',
        transactionId: p.transactionId,
        description: p.description,
        month: p.month,
        year: p.year,
        createdAt: p.createdAt ?? '',
        paidAt: p.paidAt,
      ),
    );

    void openProof(Payment p) =>
        showProofPreviewSheet(context, payment: p, studentName: nameOf(studentMap[p.studentId]), expectedPaise: feeOf(p.studentId), verify: verify);

    Future<void> openUpi() async {
      final saved = await showUpiConfigSheet(context, accounts: upiAccounts.value);
      if (saved != null) {
        upiAccounts.value = saved;
        upiState.value = 'ok';
      }
    }

    Future<void> openFeeStart(Profile s) async {
      final change = await showFeeStartSheet(context, studentId: s.id, studentName: studentLabel(s));
      await applyChange(change);
    }

    void showRecords({String status = 'all', String month = 'all'}) {
      haptics.selection();
      ageFilter.value = null;
      statusFilter.value = status;
      monthFilter.value = month;
      viewMode.value = 'records';
    }

    final thisMonthKey = '$year-${now.month}';
    final monthOpts = <SelectOption<String>>[
      const SelectOption(value: 'all', label: 'All months'),
      // Newest first: this month back to January of last year (the window this screen holds).
      for (var k = year * 12 + now.month - 1; k >= (year - 1) * 12; k--)
        SelectOption(value: '${k ~/ 12}-${k % 12 + 1}', label: '${monthNames[k % 12]} ${k ~/ 12}${k == year * 12 + now.month - 1 ? ' (this month)' : ''}'),
    ];

    Widget tile({
      required IconData icon,
      required Color tint,
      required String label,
      required String value,
      String? caption,
      Color? borderColor,
      VoidCallback? onTap,
    }) => Semantics(
      button: onTap != null,
      label: '$label $value',
      child: Tap(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: borderColor ?? c.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                children: [
                  Icon(icon, size: 18, color: tint),
                  const Spacer(),
                  if (onTap != null) Icon(LucideIcons.chevronRight, size: 14, color: c.mutedForeground),
                ],
              ),
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: AppText(value, variant: TextVariant.heading, color: tint, maxLines: 1),
              ),
              if (caption != null) AppText(caption, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
            ],
          ),
        ),
      ),
    );

    final searchField = AppInput(
      placeholder: 'Search name, phone, email or UTR...',
      controller: searchCtl,
      left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
    );
    final hasDues = stats.pending > 0;
    final tiles = [
      tile(
        icon: LucideIcons.clock,
        tint: hasDues ? Palette.red[600]! : Palette.emerald[600]!,
        label: 'Outstanding dues',
        value: formatRupees(stats.pending),
        borderColor: hasDues ? Palette.red[300] : null,
        caption: '${stats.studentsWithDues} student${stats.studentsWithDues == 1 ? '' : 's'} · $year & ${year - 1}',
        onTap: () {
          haptics.selection();
          ledgerFilter.value = 'dues';
          viewMode.value = 'ledger';
        },
      ),
      tile(
        icon: LucideIcons.badgeCheck,
        tint: stats.awaitingCount > 0 ? Palette.amber[600]! : Palette.emerald[600]!,
        label: 'Awaiting verification',
        value: '${stats.awaitingCount}',
        borderColor: stats.awaitingCount > 0 ? Palette.amber[300] : null,
        caption: stats.awaitingCount > 0 ? '${formatRupees(stats.awaitingAmount)} to check' : 'All verified',
        onTap: () => showRecords(status: 'verify'),
      ),
      tile(
        icon: LucideIcons.calendar,
        tint: Palette.blue[600]!,
        label: 'Paid this month',
        value: formatRupees(stats.month),
        caption: monthNames[now.month - 1],
        onTap: () => showRecords(status: 'paid', month: thisMonthKey),
      ),
      tile(
        icon: LucideIcons.indianRupee,
        tint: Palette.green[600]!,
        label: 'Collected in $year',
        value: formatRupees(stats.year),
        caption: 'Fee months of $year',
        onTap: () => showRecords(status: 'paid'),
      ),
    ];

    void reviewNewProofs() {
      haptics.lightClick();
      newProofs.value = 0;
      showRecords(status: 'pending');
    }

    final filtersActive = search.isNotEmpty || statusFilter.value != 'all' || monthFilter.value != 'all' || ageFilter.value != null;
    void clearFilters() {
      searchCtl.clear();
      statusFilter.value = 'all';
      monthFilter.value = 'all';
      ageFilter.value = null;
      ledgerFilter.value = 'all';
    }

    Widget ledgerChip(String label, String value, Color color) =>
        AppChip(label: label, selected: ledgerFilter.value == value, color: color, onTap: () => ledgerFilter.value = value);

    return AppScreen(
      refreshing: data.refreshing,
      onRefresh: data.refresh,
      controller: scrollCtl,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText('Payment Management', variant: TextVariant.title),
                        AppText('Collect, verify and track monthly fees', variant: TextVariant.caption, tone: TextTone.muted),
                      ],
                    ),
                  ),
                  AppIconButton(
                    label: 'Send reminder emails',
                    size: 40,
                    variant: ButtonVariant.outline,
                    onPressed: sendingReminders.value ? null : sendReminders,
                    icon: Icon(LucideIcons.sendHorizontal, size: 18, color: sendingReminders.value ? c.mutedForeground : c.foreground),
                  ),
                ],
              ),
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  AppButton(
                    title: 'Record',
                    size: ButtonSize.sm,
                    onPressed: d == null ? null : () => openRecord(),
                    icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white),
                  ),
                  AppButton(
                    title: 'UPI & QR',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: openUpi,
                    icon: Icon(LucideIcons.qrCode, size: 15, color: c.foreground),
                  ),
                  AppButton(
                    title: 'Export CSV',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: d == null || exporting.value ? null : handleExport,
                    loading: exporting.value,
                    icon: Icon(LucideIcons.fileSpreadsheet, size: 15, color: c.foreground),
                  ),
                  // v4 fee automation: match bank credits to UPI submissions, and per-batch / per-student fees.
                  AppButton(
                    title: 'Reconcile bank',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: () => context.push('/admin/reconcile'),
                    icon: Icon(LucideIcons.landmark, size: 15, color: c.foreground),
                  ),
                  AppButton(
                    title: 'Fee plans',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.outline,
                    onPressed: () => context.push('/admin/fee-plans'),
                    icon: Icon(LucideIcons.percent, size: 15, color: c.foreground),
                  ),
                ],
              ),
            ],
          ),
          if (upiState.value == 'missing' || upiState.value == 'error')
            SummaryBox(
              color: Palette.amber[500]!.withValues(alpha: 0.1),
              borderColor: Palette.amber[500]!.withValues(alpha: 0.45),
              children: [
                Row(
                  spacing: Spacing.sm,
                  children: [
                    Icon(LucideIcons.triangleAlert, size: 16, color: Palette.amber[700]),
                    Expanded(
                      child: AppText(
                        upiState.value == 'error' ? 'Could not load your UPI settings' : 'Your UPI ID is not set up',
                        variant: TextVariant.label,
                        fontWeight: FontWeight.w700,
                        color: c.foreground,
                        maxLines: 2,
                      ),
                    ),
                    AppButton(title: 'Set up', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: openUpi),
                  ],
                ),
                AppText('Reminders and QR codes use the app default ($upiId) until you save yours.', variant: TextVariant.caption, tone: TextTone.muted),
              ],
            ),
          if (newProofs.value > 0) NewProofBanner(count: newProofs.value, onReview: reviewNewProofs, onDismiss: () => newProofs.value = 0),
          if (data.loading && d == null)
            const SkeletonPayments()
          else if (data.error != null && d == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else ...[
            // Metric tiles: 2 × 2, stacked on 320 dp phones where two rupee figures cannot share a row.
            if (layout.tileColumns == 1)
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: tiles)
            else
              for (var i = 0; i < tiles.length; i += 2)
                SizedBox(
                  height: math.max(118.0, MediaQuery.textScalerOf(context).scale(86.0) + 32.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      Expanded(child: tiles[i]),
                      Expanded(child: tiles[i + 1]),
                    ],
                  ),
                ),
            // View Mode Switcher
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
              child: Segmented<String>(
                value: viewMode.value,
                onChanged: (v) => viewMode.value = v,
                options: [
                  SegmentOption(value: 'ledger', label: 'Student Dues Ledger', count: stats.studentsWithDues),
                  SegmentOption(value: 'records', label: 'All Transactions', count: filtered.length),
                ],
              ),
            ),
            if (viewMode.value == 'ledger')
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardHeader(
                      title: 'Student Dues Ledger (${filteredLedger.length})',
                      subtitle: 'Outstanding for ${year - 1}–$year: ${formatRupees(stats.pending)} · tap an unpaid month to record it',
                    ),
                    searchField,
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                      child: Wrap(
                        spacing: Spacing.xs,
                        runSpacing: Spacing.xs,
                        children: [
                          ledgerChip('All (${studentDuesList.length})', 'all', Palette.blue[600]!),
                          ledgerChip('With dues (${stats.studentsWithDues})', 'dues', Palette.red[600]!),
                          ledgerChip('Cleared (${studentDuesList.length - stats.studentsWithDues})', 'cleared', Palette.green[600]!),
                        ],
                      ),
                    ),
                    if (filteredLedger.isEmpty)
                      students.isEmpty
                          ? const EmptyState(title: 'No active students yet', description: 'Students appear here once they sign up and are approved.')
                          : EmptyState(
                              title: 'No students found',
                              description: 'No students match the current search or filter.',
                              action: clearFilters,
                              actionLabel: 'Clear filters',
                            )
                    else
                      for (var i = 0; i < ledger.visible.length; i++)
                        LedgerRow(
                          key: ValueKey(ledger.visible[i].student.id),
                          item: ledger.visible[i],
                          isLast: i == ledger.visible.length - 1,
                          onRecord: (studentId, month, year, amountPaise) =>
                              openRecord(studentId: studentId, month: month, year: year, amountPaise: amountPaise),
                          onReviewProof: (p, _) => openProof(p),
                          onSetStartMonth: () => openFeeStart(ledger.visible[i].student),
                          onRemind: () => remindStudentDuesOnWhatsApp(ledger.visible[i]),
                        ),
                    ShowMore(remaining: ledger.remaining, pageSize: ledger.pageSize, onTap: ledger.showMore),
                  ],
                ),
              )
            else ...[
              // Automated Fee Dunning Card
              DunningCard(
                dun: dun,
                ageing: ageing,
                nameOf: (id) => studentMap[id] != null ? studentLabel(studentMap[id]!) : 'Student',
                onOpenBucket: (b) {
                  haptics.selection();
                  statusFilter.value = 'pending';
                  ageFilter.value = b;
                },
              ),
              // Search & Filters
              searchField,
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: AppSelect<String>(
                      value: statusFilter.value,
                      onChanged: (v) => statusFilter.value = v,
                      options: const [
                        SelectOption(value: 'all', label: 'All status'),
                        SelectOption(value: 'verify', label: 'Awaiting verification'),
                        SelectOption(value: 'paid', label: 'Paid'),
                        SelectOption(value: 'pending', label: 'Pending'),
                        SelectOption(value: 'failed', label: 'Failed / rejected'),
                        SelectOption(value: 'refunded', label: 'Refunded'),
                      ],
                    ),
                  ),
                  Expanded(
                    child: AppSelect<String>(value: monthFilter.value, onChanged: (v) => monthFilter.value = v, options: monthOpts),
                  ),
                ],
              ),
              if (ageFilter.value != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppChip(
                    label: 'Overdue ${ageBuckets[ageFilter.value!].label} ✕',
                    selected: true,
                    icon: LucideIcons.hourglass,
                    onTap: () => ageFilter.value = null,
                  ),
                ),
              // Payment Records List
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardHeader(title: 'Payment Records (${filtered.length})', subtitle: 'Collected in view: ${formatRupees(filteredTotal)}'),
                    if (filtered.isEmpty)
                      filtersActive
                          ? EmptyState(
                              title: 'No payments match',
                              description: 'Try another month or status, or clear the search.',
                              action: clearFilters,
                              actionLabel: 'Clear filters',
                            )
                          : EmptyState(
                              title: 'No payments recorded yet',
                              description: 'Record a cash or UPI fee to get started.',
                              action: students.isEmpty ? null : () => openRecord(),
                              actionLabel: 'Record payment',
                            )
                    else
                      for (var i = 0; i < records.visible.length; i++)
                        () {
                          final p = records.visible[i];
                          final s = studentMap[p.studentId];
                          return RecordRow(
                            key: ValueKey(p.id),
                            payment: p,
                            student: s,
                            isLast: i == records.visible.length - 1,
                            verifyingId: verifying.value,
                            onEdit: () => openEdit(p),
                            onPreview: () => openProof(p),
                            onReceipt: () => showReceipt(p, s),
                            onVerify: (status) => verify(p, status),
                            onWhatsApp: () {
                              if (s != null) remindOnWhatsApp(p, s);
                            },
                          );
                        }(),
                    ShowMore(remaining: records.remaining, pageSize: records.pageSize, onTap: records.showMore),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Toast-lite banner for proofs that arrived over realtime while the screen was open.
class NewProofBanner extends ConsumerWidget {
  final int count;
  final VoidCallback onReview;
  final VoidCallback onDismiss;
  const NewProofBanner({super.key, required this.count, required this.onReview, required this.onDismiss});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final blue = Palette.blue[600]!;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(Spacing.md, Spacing.xs, Spacing.xs, Spacing.xs),
        decoration: BoxDecoration(
          color: blue.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(Radii.lg),
          border: Border.all(color: blue.withValues(alpha: 0.4)),
        ),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Icon(LucideIcons.imageUp, size: 18, color: blue),
            Expanded(
              child: AppText(
                count == 1 ? 'New payment proof' : '$count new payment proofs',
                variant: TextVariant.label,
                fontWeight: FontWeight.w700,
                color: c.foreground,
                maxLines: 2,
              ),
            ),
            AppButton(title: 'Review', size: ButtonSize.sm, onPressed: onReview),
            AppIconButton(
              label: 'Dismiss',
              size: kTouchTarget,
              variant: ButtonVariant.ghost,
              onPressed: onDismiss,
              icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground),
            ),
          ],
        ),
      ),
    );
  }
}
