import 'dart:async';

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
import '../../lib/csv_export.dart';
import '../../lib/date_utils.dart' show formatRupees, getTodayIST, monthNames;
import '../../lib/haptics.dart';
import '../../lib/isolates.dart';
import '../../lib/payment_status.dart';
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
  Map<String, dynamic> toJson() => {'payments': payments.map((p) => p.raw.isNotEmpty ? p.raw : p.toJson()).toList(), 'students': students.map((s) => s.toJson()).toList()};
}

// Top-level so the isolate closure captures only the rows.
Future<List<Payment>> _parsePayments(List<Map<String, dynamic>> rows) => runHeavy(() => rows.map(Payment.fromJson).toList(), size: rows.length * 400);

/// Every payment (paged 1000 at a time: PostgREST silently caps one response at 1000 rows), newest first.
/// The dues ledger needs each student's full history, so this stays a full read of the selected columns.
Future<List<Payment>> _fetchPayments() async =>
    _parsePayments(await fetchAllRows(() => supabase.from('payments').select(adminPaymentColumns).order('created_at', ascending: false).order('id')));

/// `?age=<bucket>` deep link from the Finance cockpit's overdue ageing (null without a router, e.g. in tests).
int? _ageParam(BuildContext context) {
  try {
    return int.tryParse(GoRouterState.of(context).uri.queryParameters['age'] ?? '');
  } catch (_) {
    return null;
  }
}

/// Port of `screens/admin/PaymentsScreen.tsx` (admin "Payments" tab; body only, the shell supplies the header).
class AdminPaymentsScreen extends HookConsumerWidget {
  const AdminPaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);

    final data = useAsyncData<_Data>(
      () async {
        final results = await Future.wait<Object?>([
          _fetchPayments(),
          api<Map<String, dynamic>?>('/api/admin/users?role=student'),
        ]);
        final users = results[1] as Map<String, dynamic>?;
        if (users?['error'] != null) throw Exception(users!['error'].toString());
        return _Data(
          payments: results[0] as List<Payment>,
          students: ((users?['data'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)).where((s) => s['is_active'] == true).map(Profile.fromJson).toList(),
        );
      },
      cacheKey: 'admin-payments-data',
      decode: _Data.fromJson,
      encode: (v) => v.toJson(),
    );

    // The field owns keystrokes; the ledger / records re-filter only after the typing pause.
    final searchCtl = useTextEditingController();
    final search = useDebouncedText(searchCtl);
    final layout = useLayout();
    final statusFilter = useState('all');
    final monthFilter = useState('all');
    final viewMode = useState('ledger');
    final exporting = useState(false);
    final sendingReminders = useState(false);
    final ageFilter = useState<int?>(null);
    final newProofs = useState(0);
    final scrollCtl = useScrollController();
    final today = getTodayIST();
    final verifying = useState<String?>(null);
    final upiAccounts = useState<List<UpiAccount>>(defaultUpiAccounts);

    useEffect(() {
      var active = true;
      () async {
        try {
          final row = await supabase.from('chat_settings').select('setting_value').eq('setting_key', upiConfigSettingKey).maybeSingle();
          final val = row?['setting_value'];
          final list = val is Map ? val['accounts'] : null;
          if (active && list is List && list.isNotEmpty) {
            upiAccounts.value = list.map((a) => UpiAccount.fromJson(Map<String, dynamic>.from(a as Map))).toList();
          }
        } catch (_) {
          // fallback
        }
      }();
      return () => active = false;
    }, const []);

    final dun = useDunning();

    // Finance -> "Overdue 31-60 days": open the transactions list on that ageing bucket.
    final ageParam = _ageParam(context);
    useEffect(() {
      if (ageParam != null && ageParam >= 0 && ageParam < ageBuckets.length) {
        viewMode.value = 'records';
        statusFilter.value = 'pending';
        ageFilter.value = ageParam;
      }
      return null;
    }, [ageParam]);

    // Live proof queue: while mounted, payment changes re-read only the rows that changed (debounced), and a newly
    // uploaded pending proof raises the banner. No full-ledger refetch.
    final latest = useRef(data);
    latest.value = data;
    useEffect(() {
      final changed = <String>{};
      final deleted = <String>{};
      Timer? flush;
      var alive = true;

      Future<void> apply() async {
        final ids = changed.toList();
        final gone = {...deleted};
        changed.clear();
        deleted.clear();
        try {
          final rows = <Map<String, dynamic>>[];
          for (var i = 0; i < ids.length; i += 200) {
            rows.addAll(await supabase.from('payments').select(adminPaymentColumns).inFilter('id', ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200)));
          }
          if (!alive) return;
          final fresh = {for (final r in rows) '${r['id']}': Payment.fromJson(r)};
          latest.value.setData((prev) {
            if (prev == null) return prev;
            final known = {for (final p in prev.payments) p.id};
            final added = [for (final p in fresh.values) if (!known.contains(p.id)) p]..sort((a, b) => (b.createdAt ?? '').compareTo(a.createdAt ?? ''));
            return _Data(
              payments: [...added, for (final p in prev.payments) if (!gone.contains(p.id)) fresh[p.id] ?? p],
              students: prev.students,
            );
          });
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

      final channel = supabase.channel('admin-payments-live').onPostgresChanges(event: PostgresChangeEvent.all, schema: 'public', table: 'payments', callback: onChange).subscribe();
      return () {
        alive = false;
        flush?.cancel();
        supabase.removeChannel(channel);
      };
    }, const []);

    final d = data.data;
    final payments = d?.payments ?? const <Payment>[];
    final students = d?.students ?? const <Profile>[];
    final studentMap = useMemoized(() => {for (final s in students) s.id: s}, [d]);
    final now = DateTime.now();
    final currentMonthNum = now.month;

    final studentDuesList = useMemoized(() {
      // Bucket once (O(payments)) instead of scanning every payment per student (O(students × payments)).
      final byStudent = <String, List<Payment>>{};
      for (final p in payments) {
        (byStudent[p.studentId] ??= []).add(p);
      }
      return students.map((s) {
        final sPayments = byStudent[s.id] ?? const <Payment>[];
        return StudentDuesItem(student: s, payments: sPayments, dues: computeStudentDues(s.createdAt, sPayments.map((p) => p.raw).toList(), now.year));
      }).toList()
        ..sort((a, b) => b.dues.totalDuePaise - a.dues.totalDuePaise);
    }, [d]);

    final stats = useMemoized(() {
      final thisMonthPaid = payments.where((p) => isPaidLikePaymentStatus(rawStatus(p)) && p.month == now.month && p.year == now.year).fold<int>(0, (s, p) => s + p.amount);
      final totalCollected = payments.where((p) => isPaidLikePaymentStatus(rawStatus(p))).fold<int>(0, (s, p) => s + p.amount);
      final totalPendingDues = studentDuesList.fold<int>(0, (s, item) => s + item.dues.totalDuePaise);
      final studentsWithDues = studentDuesList.where((item) => item.dues.totalDuePaise > 0).length;
      return (total: totalCollected, pending: totalPendingDues, month: thisMonthPaid, studentsWithDues: studentsWithDues);
    }, [d, studentDuesList]);

    final filtered = useMemoized(() {
      final q = search.toLowerCase();
      return payments.where((p) {
        final s = studentMap[p.studentId];
        if (s == null) return false;
        final matchesSearch = q.isEmpty || (s.fullName ?? '').toLowerCase().contains(q) || s.email.toLowerCase().contains(q);
        final matchesStatus = statusFilter.value == 'all' || normalizePaymentStatus(rawStatus(p)) == statusFilter.value;
        final matchesMonth = monthFilter.value == 'all'
            ? true
            : monthFilter.value == 'current'
                ? p.month == currentMonthNum && p.year == now.year
                : '${p.month}' == monthFilter.value;
        final matchesAge = ageFilter.value == null || ageBucketOf(p.raw.isNotEmpty ? p.raw : p.toJson(), today) == ageFilter.value;
        return matchesSearch && matchesStatus && matchesMonth && matchesAge;
      }).toList();
    }, [d, studentMap, search, statusFilter.value, monthFilter.value, ageFilter.value]);

    // Who is overdue, by ageing bucket, from the rows already in memory (no extra download).
    final ageing = useMemoized(() => ageOverdue([for (final p in payments) if (studentMap.containsKey(p.studentId)) p.raw.isNotEmpty ? p.raw : p.toJson()], today), [d, studentMap, today]);

    final filteredLedger = useMemoized(() {
      final q = search.toLowerCase();
      return studentDuesList.where((item) {
        final name = (item.student.fullName ?? '').toLowerCase();
        final email = item.student.email.toLowerCase();
        final matchesSearch = q.isEmpty || name.contains(q) || email.contains(q);
        if (statusFilter.value == 'all') return matchesSearch;
        if (statusFilter.value == 'pending') return matchesSearch && item.dues.totalDuePaise > 0;
        if (statusFilter.value == 'paid') return matchesSearch && item.dues.totalDuePaise == 0;
        return matchesSearch;
      }).toList();
    }, [studentDuesList, search, statusFilter.value]);

    final filteredTotal = useMemoized(() => filtered.fold<int>(0, (acc, p) => acc + (isPaidLikePaymentStatus(rawStatus(p)) ? p.amount : 0)), [filtered]);

    // Every student / every payment ever recorded: page them so low-RAM phones don't mount thousands of rows.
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

    Future<void> openRecord({String? studentId, int? month, int? year, int? amountPaise}) async {
      final changed = await showRecordPaymentSheet(context, students: students, studentId: studentId, month: month, year: year, amountPaise: amountPaise);
      if (changed == true) await data.refetch();
    }

    Future<void> openEdit(Payment p) async {
      final changed = await showRecordPaymentSheet(context, students: students, editing: p);
      if (changed == true) await data.refetch();
    }

    Future<bool> verify(Payment p, [String newStatus = 'paid']) async {
      verifying.value = p.id;
      try {
        try {
          await api<dynamic>('/api/payments/record', method: 'PATCH', body: {'paymentId': p.id, 'status': newStatus});
        } catch (apiErr) {
          // Only an unreachable network justifies bypassing the API. A 400/403/429 means the write was
          // rejected; writing straight to Supabase would skip event logging and tell the admin nothing.
          if (!isNetworkError(apiErr)) rethrow;
          final adminUid = supabase.auth.currentUser?.id;
          final nowIso = DateTime.now().toUtc().toIso8601String();
          final update = <String, dynamic>{'status': newStatus, 'updated_at': nowIso};
          if (newStatus == 'paid') {
            update['verified_by'] = adminUid;
            update['verified_at'] = nowIso;
            if (!nz(p.paidAt)) update['paid_at'] = nowIso;
          }
          await supabase.from('payments').update(update).eq('id', p.id);
        }
        toast.success(newStatus == 'paid' ? 'Payment verified & marked paid!' : 'Payment marked as failed/rejected');
        await data.refetch();
        return true;
      } catch (err) {
        final msg = errorMessage(err, '');
        toast.error(msg.isNotEmpty ? msg : 'Failed to update payment verification');
        return false;
      } finally {
        verifying.value = null;
      }
    }

    // The reminders quote a UPI id the parent must pay into: use the account the admin configured on this
    // very screen, not the hard-coded fallback.
    final upiAccount = useMemoized(
      () => upiAccounts.value.where((a) => a.isDefault == true).firstOrNull ?? upiAccounts.value.firstOrNull,
      [upiAccounts.value],
    );
    final upiId = upiAccount?.upiId.isNotEmpty == true ? upiAccount!.upiId : UpiConfig.merchantId;
    final upiName = upiAccount?.merchantName.isNotEmpty == true ? upiAccount!.merchantName : UpiConfig.merchantName;

    Future<void> remindOnWhatsApp(Payment p, Profile s) async {
      final period = p.month != null ? '${monthNames[p.month! - 1]} ${p.year}' : '${p.year ?? 'this term'}';
      final upi = generateUPILink(PaymentDetails(amount: p.amount / 100, studentId: s.id, studentName: studentLabel(s), description: period), upiAccount);
      final text =
          'Dear Parent, the SVR Tuition fee of ${formatRupees(p.amount)} for ${nz(s.fullName) ? s.fullName : 'your ward'} ($period) is pending. Pay instantly with any UPI app to $upiId ($upiName), or open the SVR Tuition app → Fee Status → Pay.\n$upi\nThank you!';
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
      final upi = generateUPILink(PaymentDetails(amount: dues.totalDuePaise / 100, studentId: s.id, studentName: studentLabel(s), description: 'Tuition fee ($unpaidListStr)'), upiAccount);
      final text =
          'Dear Parent, SVR Tuition fee for ${nz(s.fullName) ? s.fullName : 'your ward'} is pending for: $unpaidListStr (Total: ${formatRupees(dues.totalDuePaise)}).\nPay instantly with any UPI app (GPay/PhonePe/Paytm) to $upiId ($upiName) or tap:\n$upi\nOr open SVR Tuition app → Fee Status → Pay.\nThank you!';
      if (!await openWhatsApp(phone, text)) toast.error('Could not open WhatsApp on this device');
    }

    Future<void> handleExport() async {
      exporting.value = true;
      try {
        int? month, year;
        if (monthFilter.value == 'current') {
          month = currentMonthNum;
          year = now.year;
        } else if (monthFilter.value != 'all') {
          month = int.tryParse(monthFilter.value);
          year = now.year;
        }
        // A dismissed share sheet is not a completed export.
        final shared = await exportData(ExportType.payments, ExportOptions(status: statusFilter.value != 'all' ? statusFilter.value : null, month: month, year: year));
        if (shared) {
          toast.success('Payment report ready for share / download');
        } else {
          toast.info('Payment report export cancelled');
        }
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to export payment report'));
      } finally {
        exporting.value = false;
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
            receiptNumber: 'SVR-${p.id.substring(0, p.id.length < 8 ? p.id.length : 8).toUpperCase()}',
            institutionName: 'SVR Tuition',
            studentName: s != null && nz(s.fullName) ? s.fullName! : (s != null && s.email.isNotEmpty ? s.email : 'Student'),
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

    void openProof({required String url, required String studentName, required int amount, required Payment payment}) =>
        showProofPreviewSheet(context, url: url, studentName: studentName, amount: amount, payment: payment, verify: verify);

    Future<void> openUpi() async {
      final saved = await showUpiConfigSheet(context, accounts: upiAccounts.value);
      if (saved != null) upiAccounts.value = saved;
    }

    Future<void> openFeeStart(Profile s) async {
      final applied = await showFeeStartSheet(context, studentId: s.id, studentName: studentLabel(s), currentYear: now.year, payments: payments);
      if (applied == true) await data.refetch();
    }

    final monthOpts = <SelectOption<String>>[
      const SelectOption(value: 'all', label: 'All Months'),
      SelectOption(value: 'current', label: 'Current Month (${monthNames[now.month - 1]})'),
      for (var i = 0; i < 12; i++) SelectOption(value: '${i + 1}', label: monthNames[i]),
    ];

    Widget tile({required Widget icon, required String label, required String value, required Color valueColor, Color? borderColor, String? caption}) => Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: borderColor ?? c.cardBorder)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              icon,
              AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 2),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppText(value, variant: TextVariant.heading, color: valueColor, maxLines: 1)),
              if (caption != null) AppText(caption, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
            ],
          ),
        );

    Widget filterChip(String label, String value, Color active) => Tap(
          onTap: () => statusFilter.value = value,
          scale: 0.94,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(color: statusFilter.value == value ? active : c.muted, borderRadius: BorderRadius.circular(Radii.full)),
            child: AppText(label, variant: TextVariant.small, fontWeight: FontWeight.w700, color: statusFilter.value == value ? Palette.white : c.foreground),
          ),
        );

    final searchField = AppInput(
      placeholder: 'Search student name or email...',
      controller: searchCtl,
      left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
    );
    final tiles = [
      tile(icon: Icon(LucideIcons.indianRupee, size: 18, color: Palette.green[600]), label: 'Total Collected', value: formatRupees(stats.total), valueColor: Palette.green[600]!),
      tile(
        icon: Icon(LucideIcons.clock, size: 18, color: stats.pending > 0 ? Palette.red[500] : Palette.emerald[600]),
        label: 'Outstanding Dues',
        value: formatRupees(stats.pending),
        valueColor: stats.pending > 0 ? Palette.red[600]! : Palette.emerald[600]!,
        borderColor: stats.pending > 0 ? Palette.red[500] : null,
        caption: '${stats.studentsWithDues} student${stats.studentsWithDues == 1 ? '' : 's'} with back-dues',
      ),
      tile(icon: Icon(LucideIcons.calendar, size: 18, color: Palette.blue[600]), label: 'This Month Paid', value: formatRupees(stats.month), valueColor: Palette.blue[600]!),
    ];

    void reviewNewProofs() {
      haptics.lightClick();
      newProofs.value = 0;
      ageFilter.value = null;
      statusFilter.value = 'pending';
      viewMode.value = 'records';
    }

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
                        AppText('Track collections, record cash/UPI, and audit receipts', variant: TextVariant.caption, tone: TextTone.muted),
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
                  AppButton(title: 'UPI & QR', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: openUpi, icon: Icon(LucideIcons.qrCode, size: 15, color: c.foreground)),
                  AppButton(title: 'Export CSV', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: handleExport, loading: exporting.value, icon: Icon(LucideIcons.fileSpreadsheet, size: 15, color: c.foreground)),
                  AppButton(title: 'Record', size: ButtonSize.sm, onPressed: () => openRecord(), icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white)),
                ],
              ),
            ],
          ),
          if (newProofs.value > 0) NewProofBanner(count: newProofs.value, onReview: reviewNewProofs, onDismiss: () => newProofs.value = 0),
          if (data.loading && d == null)
            const SkeletonPayments()
          else if (data.error != null && d == null)
            ErrorState(error: data.error, onRetry: data.refetch)
          else ...[
            // Metrics Tiles: three across, stacked on 320 dp phones where three 80 px tiles cannot hold a rupee figure.
            if (layout.tileColumns == 1)
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: tiles)
            else
              Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.sm, children: [for (final t in tiles) Expanded(child: t)]),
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
                      subtitle: 'Total Outstanding Back-Dues: ${formatRupees(stats.pending)} • Tap any unpaid month chip to record fee',
                    ),
                    searchField,
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
                      child: Wrap(
                        spacing: Spacing.xs + 6,
                        runSpacing: Spacing.xs,
                        children: [
                          filterChip('All Students (${studentDuesList.length})', 'all', Palette.blue[600]!),
                          filterChip('With Dues (${stats.studentsWithDues})', 'pending', Palette.red[600]!),
                          filterChip('Cleared (${studentDuesList.length - stats.studentsWithDues})', 'paid', Palette.green[600]!),
                        ],
                      ),
                    ),
                    if (filteredLedger.isEmpty)
                      const EmptyState(title: 'No students found', description: 'No students match the current search or status filter.')
                    else
                      for (var i = 0; i < ledger.visible.length; i++)
                        LedgerRow(
                          key: ValueKey(ledger.visible[i].student.id),
                          item: ledger.visible[i],
                          isLast: i == ledger.visible.length - 1,
                          onRecord: (studentId, month, year, amountPaise) => openRecord(studentId: studentId, month: month, year: year, amountPaise: amountPaise),
                          onReviewProof: (p, studentName) => openProof(url: p.proofUrl ?? '', studentName: studentName, amount: p.amount, payment: p),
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
                        SelectOption(value: 'all', label: 'All Status'),
                        SelectOption(value: 'paid', label: 'Paid'),
                        SelectOption(value: 'pending', label: 'Pending'),
                        SelectOption(value: 'failed', label: 'Failed'),
                        SelectOption(value: 'refunded', label: 'Refunded'),
                      ],
                    ),
                  ),
                  Expanded(child: AppSelect<String>(value: monthFilter.value, onChanged: (v) => monthFilter.value = v, options: monthOpts)),
                ],
              ),
              if (ageFilter.value != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppChip(label: 'Overdue ${ageBuckets[ageFilter.value!].label} ✕', selected: true, icon: LucideIcons.hourglass, onTap: () => ageFilter.value = null),
                ),
              // Payment Records List
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    CardHeader(
                      title: 'Payment Records (${filtered.length})',
                      subtitle: 'Total Collected in View: ${formatRupees(filteredTotal)} · Filter by month or status',
                    ),
                    if (filtered.isEmpty)
                      const EmptyState(title: 'No payment records found', description: 'Try clearing filters or search to view records.')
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
                            onPreview: () => openProof(url: p.proofUrl!, studentName: s != null && nz(s.fullName) ? s.fullName! : 'Student', amount: p.amount, payment: p),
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
        decoration: BoxDecoration(color: blue.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: blue.withValues(alpha: 0.4))),
        child: Row(
          spacing: Spacing.sm,
          children: [
            Icon(LucideIcons.imageUp, size: 18, color: blue),
            Expanded(child: AppText(count == 1 ? 'New payment proof' : '$count new payment proofs', variant: TextVariant.label, fontWeight: FontWeight.w700, color: c.foreground, maxLines: 2)),
            AppButton(title: 'Review', size: ButtonSize.sm, onPressed: onReview),
            AppIconButton(label: 'Dismiss', size: kTouchTarget, variant: ButtonVariant.ghost, onPressed: onDismiss, icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
          ],
        ),
      ),
    );
  }
}
