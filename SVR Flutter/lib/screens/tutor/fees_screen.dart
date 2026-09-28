import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/payments/statement_reconcile_sheet.dart';
import '../../components/students/student_quick_sheet.dart';
import '../../hooks/use_windowed.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../lib/confirm.dart';
import '../../lib/date_utils.dart' show formatRupees, getISTDateParts, getTodayIST, monthNames;
import '../../lib/device_tier.dart';
import '../../lib/file_validation.dart' show PickedFile;
import '../../lib/haptics.dart';
import '../../lib/images.dart';
import '../../lib/monitoring.dart';
import '../../lib/payment_status.dart';
import '../../lib/upload.dart';
import '../../lib/whatsapp.dart';
import '../../models/payment.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../../lib/fee_summary.dart';
import '../../lib/isolates.dart' show runHeavy;
import '../../lib/my_batches.dart';
import '../../lib/pool.dart';
import '../../lib/share.dart' show shareTextFile;
import '../admin/payments/proof_preview_sheet.dart' show showProofPreviewSheet;

typedef _Row = Map<String, dynamic>;

class _StudentLite {
  final String id;
  final String? fullName, phone, fatherPhone, motherPhone;
  final String email;
  const _StudentLite({required this.id, required this.fullName, required this.email, required this.phone, required this.fatherPhone, required this.motherPhone});
  factory _StudentLite.fromJson(_Row j) => _StudentLite(
        id: (j['id'] ?? '').toString(),
        fullName: j['full_name'] as String?,
        email: (j['email'] ?? '').toString(),
        phone: j['phone'] as String?,
        fatherPhone: j['father_phone'] as String?,
        motherPhone: j['mother_phone'] as String?,
      );
  _Row toJson() => {'id': id, 'full_name': fullName, 'email': email, 'phone': phone, 'father_phone': fatherPhone, 'mother_phone': motherPhone};
  String get displayName => (fullName ?? '').isNotEmpty ? fullName! : email;
  String? get contactPhone => _first([phone, fatherPhone, motherPhone]);
}

String? _first(List<String?> v) => v.where((s) => s != null && s.isNotEmpty).firstOrNull;

class _Data {
  final List<_StudentLite> students;
  final List<Payment> payments;
  /// false when the payments query failed (RLS policy missing / offline): every student would otherwise
  /// read as "Due" and the tutor would chase families who have already paid.
  final bool paymentsOk;
  const _Data({required this.students, required this.payments, this.paymentsOk = true});
}

/// Columns the fee screen, proof sheet and statement match read (no Stripe/waiver/reminder bookkeeping).
const feePaymentColumns =
    'id, student_id, amount, currency, status, payment_method, transaction_id, description, month, year, due_date, paid_at, paid_by, verified_by, verified_at, notes, proof_url, created_at, updated_at';

/// Payments page size: the month summary, paid badges and approval queue read the loaded rows, so the first page
/// stays as wide as the old single query (500); older years load on demand under "Fee entries".
const _paymentPage = 500;

/// Active enrollments across the tutor's batches. The roster and the payments query both start from it; running
/// at the same time they share one request.
Future<List<String>> _enrolledStudentIds(String uid) => sharedInflight('tutor-fee-ids:$uid', () async {
      final links = await tutorBatchLinkRows(uid);
      if (links.isEmpty) return const <String>[];
      final enrollments = await supabase.from('enrollments').select('student_id').inFilter('batch_id', links.map((l) => (l['batch_id'] ?? '').toString()).toList()).eq('is_active', true);
      return enrollments.map((e) => (e['student_id'] ?? '').toString()).toSet().toList();
    });

String _pad2(int n) => n.toString().padLeft(2, '0');

enum _Method { cash, gpay, upi }


/// Port of `src/screens/tutor/FeesScreen.tsx`.
class TutorFeesScreen extends HookConsumerWidget {
  final String? studentId;
  const TutorFeesScreen({super.key, this.studentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final search = useState('');
    final openedFor = useRef<String?>(null);

    final studentsQ = useAsyncData<List<_StudentLite>>(
      () async {
        final ids = await _enrolledStudentIds(uid);
        if (ids.isEmpty) return const <_StudentLite>[];
        final rows = await supabase.from('profiles').select('id, full_name, email, phone, father_phone, mother_phone').inFilter('id', ids).eq('is_active', true).order('full_name');
        return rows.map(_StudentLite.fromJson).toList();
      },
      cacheKey: 'tutor-fees-students:$uid',
      keys: [uid],
      encode: (list) => [for (final s in list) s.toJson()],
      decode: (j) => [for (final m in (j as List).whereType<Map>()) _StudentLite.fromJson(Map<String, dynamic>.from(m))],
    );
    // All years, newest first, 500 at a time (tutors correct older entries too). Needs the tutor payments RLS
    // policy; until applied the student list still works, but paid/due is hidden rather than shown as all "Due".
    final paymentIds = useRef<List<String>?>(null);
    final paged = usePagedQuery<Payment>(
      (page) async {
        try {
          final ids = page.isFirst || paymentIds.value == null ? await _enrolledStudentIds(uid) : paymentIds.value!;
          paymentIds.value = ids;
          if (ids.isEmpty) return const <Payment>[];
          final rows = await supabase.from('payments').select(feePaymentColumns).inFilter('student_id', ids).order('created_at', ascending: false).range(page.from, page.to);
          return rows.map(Payment.fromJson).toList();
        } catch (e, st) {
          if (!isNetworkError(e)) captureException(e, stack: st);
          rethrow;
        }
      },
      cacheKey: 'tutor-fees-payments:$uid',
      keys: [uid],
      pageSize: _paymentPage,
      idOf: (p) => p.id,
      decodeItem: (j) => Payment.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (p) => p.toJson(),
    );
    final q = studentsQ;
    final data = useMemoized(
      // Wait for the first payments page too: painting the roster before it would flash every student as "Due".
      () => studentsQ.data == null || (paged.loading && paged.items.isEmpty) ? null : _Data(students: studentsQ.data!, payments: paged.items, paymentsOk: paged.error == null),
      [studentsQ.data, paged.items, paged.error, paged.loading],
    );
    final paymentsOk = data?.paymentsOk ?? true;
    Future<void> refetchAll() async {
      await Future.wait([studentsQ.refetch(), paged.refetch()]);
    }

    final now = getISTDateParts(DateTime.now());
    final curMonth = now.month, curYear = now.year;
    final paidThisMonth = useMemoized(() => (data?.payments ?? const <Payment>[]).where((p) => isPaidLikePaymentStatus(p.status.name) && p.month == curMonth && p.year == curYear).map((p) => p.studentId).toSet(), [data, curMonth, curYear]);
    final studentMap = useMemoized(() => {for (final s in data?.students ?? const <_StudentLite>[]) s.id: s}, [data]);
    final approvals = useMemoized(() => (data?.payments ?? const <Payment>[]).where(isAwaitingApproval).toList(), [data]);
    // Every entry of the tutor's students, any age, narrowed by the search box.
    final ledger = useMemoized(() {
      final s = search.value.toLowerCase().trim();
      return (data?.payments ?? const <Payment>[]).where((p) {
        if (isAwaitingApproval(p)) return false;
        if (s.isEmpty) return true;
        final st = studentMap[p.studentId];
        return st != null && ((st.fullName ?? '').toLowerCase().contains(s) || st.email.toLowerCase().contains(s));
      }).toList();
    }, [data, search.value, studentMap]);
    final ledgerRows = useWindowed(ledger);
    // Tutors edit any paid/pending entry of their own batch students (the backend enforces the same scope).
    // Deleting, and marking settled entries failed/refunded, stay with admin.
    bool canEdit(Payment p) => studentMap.containsKey(p.studentId) && (isPaidLikePaymentStatus(paymentStatusOf(p)) || isPendingPaymentStatus(paymentStatusOf(p)));

    final deciding = useState<String?>(null);
    Future<bool> decide(Payment p, String status) async {
      deciding.value = p.id;
      try {
        await api<Object?>('/api/payments/record', method: 'PATCH', body: {'paymentId': p.id, 'status': status});
        haptics.successPattern();
        toast.success(status == 'paid' ? 'Payment approved · marked paid' : 'Payment rejected');
        await paged.refetch();
        return true;
      } catch (err) {
        haptics.errorPattern();
        toast.error(err is ApiError && err.message.isNotEmpty ? err.message : 'Could not update the payment');
        return false;
      } finally {
        if (context.mounted) deciding.value = null;
      }
    }

    // Monthly summary: from the payments already loaded, stepping month by month.
    final summaryMonth = useState((year: curYear, month: curMonth));
    final summary = useMemoized(
      () => summarizeFeeMonth(data?.payments ?? const <Payment>[], studentMap.keys, summaryMonth.value.month, summaryMonth.value.year),
      [data, studentMap, summaryMonth.value],
    );
    void stepMonth(int delta) {
      final v = summaryMonth.value;
      final idx = v.year * 12 + (v.month - 1) + delta;
      if (idx > curYear * 12 + (curMonth - 1)) return;
      haptics.selection();
      summaryMonth.value = (year: idx ~/ 12, month: idx % 12 + 1);
    }

    // Approve all: one confirmation, at most 4 requests in flight, failures stay in the queue.
    final bulkBusy = useState(false);
    Future<void> approveAll() async {
      final batch = [...approvals];
      if (batch.isEmpty || bulkBusy.value) return;
      final total = batch.fold<int>(0, (sum, p) => sum + p.amount);
      if (!await confirm(context, 'Approve ${batch.length} payment${batch.length == 1 ? '' : 's'} (${formatRupees(total)}) and mark ${batch.length == 1 ? 'it' : 'them'} paid? Check the proofs first if you have not.', title: 'Approve all?', confirmLabel: 'Approve all')) return;
      bulkBusy.value = true;
      final results = await runPool(batch, 4, (p, _) => api<Object?>('/api/payments/record', method: 'PATCH', body: {'paymentId': p.id, 'status': 'paid'}));
      final failed = results.whereType<Rejected<Object?>>().length;
      if (!context.mounted) return;
      bulkBusy.value = false;
      if (failed == 0) {
        haptics.successPattern();
        toast.success('${batch.length} payment${batch.length == 1 ? '' : 's'} approved');
      } else {
        haptics.errorPattern();
        toast.error('${batch.length - failed} approved · $failed failed', 'The failed ones are still in the list. Try them one by one.');
      }
      await paged.refetch();
    }

    // Export: the full history (not just the loaded window), fetched in pages, scoped by RLS to this tutor's students.
    final exporting = useState(false);
    Future<void> exportCsv() async {
      final students = data?.students ?? const <_StudentLite>[];
      if (students.isEmpty || exporting.value) return;
      exporting.value = true;
      try {
        const page = 1000;
        final ids = students.map((s) => s.id).toList();
        final rows = <Payment>[];
        for (var from = 0;; from += page) {
          final chunk = await supabase.from('payments').select(feePaymentColumns).inFilter('student_id', ids).order('created_at', ascending: false).range(from, from + page - 1);
          rows.addAll(chunk.map(Payment.fromJson));
          if (chunk.length < page) break;
        }
        final csv = await runHeavy(() => feeLedgerCsv(rows, {for (final s in students) s.id: (name: s.displayName, email: s.email)}), size: rows.length * 120);
        await shareTextFile(csv, 'fee_ledger_${getTodayIST()}.csv', 'text/csv');
      } catch (err) {
        toast.error(errorMessage(err, 'Could not export the fee ledger'));
      } finally {
        if (context.mounted) exporting.value = false;
      }
    }

    Future<void> openStatementMatch() => showStatementReconcileSheet(
          context,
          pending: approvals,
          names: {for (final s in data?.students ?? const <_StudentLite>[]) s.id: [s.displayName]},
          onApproved: paged.refetch,
        );

    Future<void> review(Payment p) async {
      final name = studentMap[p.studentId]?.displayName ?? 'Student';
      if ((p.proofUrl ?? '').isNotEmpty) {
        await showProofPreviewSheet(context, url: p.proofUrl!, studentName: name, amount: p.amount, payment: p, verify: decide);
        return;
      }
      final utr = (p.transactionId ?? '').isNotEmpty ? ' (UTR ${p.transactionId})' : '';
      if (await confirm(context, '$name paid ${formatRupees(p.amount)} by ${paymentMethodLabel(p.paymentMethod)}$utr. Mark it as paid?', title: 'Approve payment?', confirmLabel: 'Approve')) {
        await decide(p, 'paid');
      }
    }

    final filtered = useMemoized(() {
      final s = search.value.toLowerCase().trim();
      final list = data?.students ?? const <_StudentLite>[];
      return s.isEmpty ? list : list.where((x) => (x.fullName ?? '').toLowerCase().contains(s) || x.email.toLowerCase().contains(s)).toList();
    }, [data, search.value]);

    void openSheet(_StudentLite s, Payment? editing) {
      haptics.lightClick();
      showAppSheet<void>(
        context,
        title: editing != null ? 'Edit Fee Entry' : 'Record Fee',
        subtitle: '${s.displayName == s.email ? 'Student' : s.displayName} · ${s.email}',
        scroll: false,
        builder: (_) => _RecordFeeSheet(student: s, editing: editing, onSaved: paged.refetch),
      );
    }

    void openFor(_StudentLite s) => openSheet(s, null);
    void openEdit(Payment p) {
      final s = studentMap[p.studentId];
      if (s == null) {
        toast.error('This student is no longer in your batches', 'Ask an admin to re-link them, or to edit the entry for you.');
        return;
      }
      openSheet(s, p);
    }

    // Deep link from chat/other screens: open the sheet for a given student once loaded.
    useEffect(() {
      final target = studentId != null ? studentMap[studentId] : null;
      if (target != null && openedFor.value != studentId) {
        openedFor.value = studentId;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) openFor(target);
        });
      }
      return null;
    }, [studentId, studentMap]);

    Future<void> remind(_StudentLite s) async {
      final ok = await openWhatsApp(s.contactPhone, 'Hi ${s.fullName ?? ''}, gentle reminder from SVR Tuition: the fee for ${monthNames[curMonth - 1]} $curYear is pending. Please pay by cash or GPay at the next class. Thank you!');
      if (!ok) toast.error('No phone number on this profile');
    }

    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final total = data?.students.length ?? 0;

    final header = Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(34, 197, 94, 0.2) : const Color.fromRGBO(22, 163, 74, 0.1), borderRadius: BorderRadius.circular(Radii.md)),
                child: Center(child: Icon(LucideIcons.indianRupee, size: 18, color: green)),
              ),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [AppText('Fee Collection', variant: TextVariant.title), AppText('Tap a student to record fees. Tap the avatar for a quick overview.', variant: TextVariant.caption, tone: TextTone.muted)],
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [
              Flexible(child: Row(mainAxisSize: MainAxisSize.min, spacing: Spacing.sm, children: [Icon(LucideIcons.users, size: 16, color: green), const Flexible(child: AppText('Students', variant: TextVariant.label, maxLines: 1))])),
              if (paymentsOk)
                AppBadge(label: '${paidThisMonth.length}/$total paid ${monthNames[curMonth - 1].substring(0, 3)}', tone: paidThisMonth.length == total && paidThisMonth.isNotEmpty ? BadgeTone.success : BadgeTone.neutral),
            ],
          ),
          if (!paymentsOk)
            Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
                border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!),
                borderRadius: BorderRadius.circular(Radii.md),
              ),
              child: Row(
                spacing: Spacing.sm,
                children: [
                  Icon(LucideIcons.triangleAlert, size: 16, color: Palette.amber[600]),
                  Expanded(child: AppText('Payment history could not be loaded, so paid/due status is hidden. Pull to refresh.', variant: TextVariant.small, color: isDark ? Palette.amber[400] : Palette.amber[700])),
                ],
              ),
            ),
          AppInput(
            placeholder: 'Search by name or email...',
            value: search.value,
            onChanged: (v) => search.value = v,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            right: search.value.isNotEmpty ? AppIconButton(label: 'Clear search', size: 32, onPressed: () => search.value = '', icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)) : null,
          ),
        ],
      ),
    );

    Widget item(_StudentLite s) {
      final paid = paidThisMonth.contains(s.id);
      return ListRow(
        title: (s.fullName ?? '').isNotEmpty ? s.fullName! : 'Student',
        subtitle: s.email,
        left: Semantics(
          button: true,
          label: 'Overview of ${(s.fullName ?? '').isNotEmpty ? s.fullName : 'student'}',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => showStudentQuickSheet(
              context,
              student: QuickStudent(id: s.id, fullName: s.fullName, email: s.email),
              onRecordFee: (qs) {
                final full = studentMap[qs.id];
                if (full != null) openFor(full);
              },
              onChat: (qs) => context.push(Uri(path: '/tutor/chat/${qs.id}', queryParameters: {if (qs.fullName != null) 'name': qs.fullName!, 'email': qs.email}).toString()),
            ),
            child: Avatar(name: (s.fullName ?? '').isNotEmpty ? s.fullName : 'Student', email: s.email, size: 40),
          ),
        ),
        // Unknown is not "Due": with no payment history there is no badge and no reminder button.
        badge: !paymentsOk
            ? null
            : paid
                ? AppBadge(label: 'Paid', tone: BadgeTone.success, icon: Icon(LucideIcons.circleCheck, size: 12, color: green))
                : const AppBadge(label: 'Due', tone: BadgeTone.warning),
        right: paymentsOk && !paid && toWhatsAppNumber(s.contactPhone) != null ? AppIconButton(label: 'Send WhatsApp reminder', size: 40, onPressed: () => remind(s), icon: Icon(LucideIcons.messageCircle, size: 18, color: green)) : null,
        chevron: false,
        onTap: () => openFor(s),
      );
    }

    final approvalsCard = approvals.isEmpty
        ? null
        : AppCard(
            margin: const EdgeInsets.only(bottom: Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(title: 'Awaiting approval (${approvals.length})', subtitle: 'Online payments count as paid only after you or admin approve them'),
                Padding(
                  padding: const EdgeInsets.only(bottom: Spacing.xs),
                  child: Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.xs,
                    children: [
                      if (approvals.length > 1)
                        AppButton(
                          title: 'Approve all (${approvals.length})',
                          size: ButtonSize.sm,
                          variant: ButtonVariant.outline,
                          loading: bulkBusy.value,
                          disabled: bulkBusy.value || deciding.value != null,
                          onPressed: approveAll,
                          icon: Icon(LucideIcons.checkCheck, size: 14, color: c.foreground),
                        ),
                      AppButton(
                        title: 'Match bank statement',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        disabled: bulkBusy.value || deciding.value != null,
                        onPressed: openStatementMatch,
                        icon: Icon(LucideIcons.landmark, size: 14, color: c.foreground),
                      ),
                    ],
                  ),
                ),
                for (var i = 0; i < approvals.length; i++)
                  FeeApprovalRow(
                    key: ValueKey('approve-${approvals[i].id}'),
                    payment: approvals[i],
                    studentName: studentMap[approvals[i].studentId]?.displayName,
                    busy: deciding.value == approvals[i].id,
                    last: i == approvals.length - 1,
                    onReview: () => review(approvals[i]),
                    onApprove: () => decide(approvals[i], 'paid'),
                    onReject: () async {
                      if (await confirm(context, 'The family will see this payment as rejected and the month as due again.', title: 'Reject payment?', confirmLabel: 'Reject', destructive: true)) {
                        await decide(approvals[i], 'failed');
                      }
                    },
                  ),
              ],
            ),
          );

    final footer = ledger.isEmpty
        ? null
        : AppCard(
            margin: const EdgeInsets.only(top: Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CardHeader(title: 'Fee entries', subtitle: search.value.trim().isEmpty ? 'All years · tap edit to correct an entry' : 'Matching "${search.value.trim()}"'),
                for (var i = 0; i < ledgerRows.visible.length; i++)
                  FeeLedgerRow(
                    key: ValueKey(ledgerRows.visible[i].id),
                    payment: ledgerRows.visible[i],
                    studentName: studentMap[ledgerRows.visible[i].studentId]?.fullName,
                    canEdit: canEdit(ledgerRows.visible[i]),
                    last: i == ledgerRows.visible.length - 1,
                    onEdit: () => openEdit(ledgerRows.visible[i]),
                  ),
                ShowMore(remaining: ledgerRows.remaining, pageSize: ledgerRows.pageSize, onTap: ledgerRows.showMore),
                // Everything loaded is shown: fetch the next (older) payments page.
                if (ledgerRows.remaining == 0) PagedFooter(data: paged, auto: false),
              ],
            ),
          );

    final empty = data == null && q.error == null
        ? const SkeletonList(count: 6)
        : q.error != null && data == null
            ? ErrorState(error: q.error, onRetry: refetchAll)
            : EmptyState(title: 'No students found', description: search.value.isNotEmpty ? 'Try a different search keyword' : 'No active students in your assigned batches.', icon: Icon(LucideIcons.users, size: 26, color: c.mutedForeground));

    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Fee Collection', actions: [
        if ((data?.students ?? const []).isNotEmpty)
          exporting.value
              ? const Padding(padding: EdgeInsets.all(Spacing.md), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2)))
              : IconButton(tooltip: 'Export fee ledger (CSV)', onPressed: exportCsv, icon: Icon(LucideIcons.download, size: 20, color: c.foreground)),
      ]),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: () => Future.wait([studentsQ.refresh(), paged.refresh()]),
          color: c.primary,
          backgroundColor: c.card,
          child: ListView.builder(
            padding: EdgeInsets.only(left: Spacing.lg, right: Spacing.lg, top: Spacing.lg, bottom: Spacing.xxl + safeBottom),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
            addAutomaticKeepAlives: false,
            itemCount: 1 + (filtered.isEmpty ? 1 : filtered.length) + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  header,
                  if (paymentsOk && data != null)
                    FeeMonthSummaryCard(
                      label: '${monthNames[summaryMonth.value.month - 1]} ${summaryMonth.value.year}',
                      summary: summary,
                      canGoForward: summaryMonth.value.year * 12 + summaryMonth.value.month < curYear * 12 + curMonth,
                      onPrev: () => stepMonth(-1),
                      onNext: () => stepMonth(1),
                    ),
                  ?approvalsCard,
                ]);
              }
              if (filtered.isEmpty) return i == 1 ? empty : (footer ?? const SizedBox.shrink());
              if (i <= filtered.length) return Padding(padding: const EdgeInsets.only(bottom: Spacing.sm), child: item(filtered[i - 1]));
              return footer ?? const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
  }
}

/// "Recently recorded by you" ledger line (public so it can be pumped in layout tests).
class FeeLedgerRow extends ConsumerWidget {
  final Payment payment;
  final String? studentName;
  final bool canEdit;
  final bool last;
  final VoidCallback onEdit;
  /// Admin-only removal; tutors correct entries by editing them.
  final VoidCallback? onUndo;
  const FeeLedgerRow({super.key, required this.payment, required this.studentName, required this.canEdit, required this.last, required this.onEdit, this.onUndo});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final green = ref.watch(isDarkProvider) ? Palette.green[400]! : Palette.green[600]!;
    final p = payment;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      decoration: last ? null : BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
      child: Row(
        spacing: Spacing.xs,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppText((studentName ?? '').isNotEmpty ? studentName! : 'Student', variant: TextVariant.label, maxLines: 1),
                AppText(
                  '${p.month != null && p.month != 0 ? '${monthNames[p.month! - 1]} ${p.year}' : '${p.year}'} · ${paymentMethodLabel(p.paymentMethod)}${isPaidLikePaymentStatus(paymentStatusOf(p)) ? '' : ' · ${formatPaymentStatusLabel(paymentStatusOf(p))}'}${(p.transactionId ?? '').isNotEmpty ? ' · ${p.transactionId}' : ''}${p.verifiedBy != null ? ' · Verified' : ''}',
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                ),
              ],
            ),
          ),
          AppText(formatRupees(p.amount), variant: TextVariant.subheading, color: green),
          if (canEdit) AppIconButton(label: 'Edit entry', size: 36, onPressed: onEdit, icon: Icon(LucideIcons.pencil, size: 15, color: c.foreground)),
          if (canEdit && onUndo != null) AppIconButton(label: 'Remove entry', size: 36, onPressed: onUndo, icon: Icon(LucideIcons.trash2, size: 15, color: c.destructive)),
        ],
      ),
    );
  }
}

/// Month-by-month collection summary: collected, awaiting approval, students still due.
class FeeMonthSummaryCard extends ConsumerWidget {
  final String label;
  final FeeMonthSummary summary;
  final bool canGoForward;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  const FeeMonthSummaryCard({super.key, required this.label, required this.summary, required this.canGoForward, required this.onPrev, required this.onNext});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final green = isDark ? Palette.green[400]! : Palette.green[600]!;
    final amber = isDark ? Palette.amber[400]! : Palette.amber[600]!;
    final red = isDark ? Palette.red[400]! : Palette.red[500]!;
    final s = summary;
    return AppCard(
      margin: const EdgeInsets.only(bottom: Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            children: [
              AppIconButton(label: 'Previous month', size: 36, onPressed: onPrev, icon: Icon(LucideIcons.chevronLeft, size: 18, color: c.foreground)),
              Expanded(child: AppText(label, variant: TextVariant.label, fontWeight: FontWeight.w800, textAlign: TextAlign.center, maxLines: 1)),
              AppIconButton(label: 'Next month', size: 36, onPressed: canGoForward ? onNext : null, icon: Icon(LucideIcons.chevronRight, size: 18, color: canGoForward ? c.foreground : c.mutedForeground)),
            ],
          ),
          StatGrid(
            gap: Spacing.sm,
            children: [
              StatTile(label: 'Collected', value: formatRupees(s.collectedPaise), sub: '${s.collectedCount} payment${s.collectedCount == 1 ? '' : 's'}', color: green, icon: Icon(LucideIcons.circleCheck, size: 18, color: green)),
              StatTile(label: 'Awaiting approval', value: formatRupees(s.awaitingPaise), sub: '${s.awaitingCount} to review', color: amber, icon: Icon(LucideIcons.clock, size: 18, color: amber)),
              StatTile(label: 'Still due', value: '${s.dueStudents}', sub: 'student${s.dueStudents == 1 ? '' : 's'}', color: red, icon: Icon(LucideIcons.circleAlert, size: 18, color: red)),
            ],
          ),
        ],
      ),
    );
  }
}

/// One pending online payment in the tutor's approval queue.
class FeeApprovalRow extends ConsumerWidget {
  final Payment payment;
  final String? studentName;
  final bool busy;
  final bool last;
  final VoidCallback onReview;
  final VoidCallback onApprove;
  final VoidCallback onReject;
  const FeeApprovalRow({super.key, required this.payment, required this.studentName, required this.busy, required this.last, required this.onReview, required this.onApprove, required this.onReject});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final p = payment;
    final hasProof = (p.proofUrl ?? '').isNotEmpty;
    final period = p.month != null && p.month != 0 ? '${monthNames[p.month! - 1]} ${p.year}' : '${p.year}';
    final utr = (p.transactionId ?? '').isNotEmpty ? ' · UTR ${p.transactionId}' : '';
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      decoration: last ? null : BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppText((studentName ?? '').isNotEmpty ? studentName! : 'Student', variant: TextVariant.label, maxLines: 1),
                    AppText('$period · ${paymentMethodLabel(p.paymentMethod)}$utr', variant: TextVariant.small, tone: TextTone.muted),
                  ],
                ),
              ),
              AppText(formatRupees(p.amount), variant: TextVariant.subheading),
            ],
          ),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.xs,
            children: [
              AppButton(title: hasProof ? 'View proof' : 'Review', size: ButtonSize.sm, variant: ButtonVariant.outline, disabled: busy, onPressed: onReview, icon: Icon(hasProof ? LucideIcons.image : LucideIcons.eye, size: 14, color: c.foreground)),
              AppButton(title: 'Reject', size: ButtonSize.sm, variant: ButtonVariant.ghost, disabled: busy, onPressed: onReject),
              AppButton(title: 'Approve', size: ButtonSize.sm, loading: busy, disabled: busy, onPressed: onApprove, color: Palette.green[600], icon: const Icon(LucideIcons.badgeCheck, size: 14, color: Palette.white)),
            ],
          ),
        ],
      ),
    );
  }
}

class _RecordFeeSheet extends HookConsumerWidget {
  final _StudentLite student;
  final Payment? editing;
  final Future<void> Function() onSaved;
  const _RecordFeeSheet({required this.student, required this.editing, required this.onSaved});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final e = editing;
    final amount = useState(e != null ? '${(e.amount / 100).round()}' : '');
    // An edited entry keeps its own method: a student's UPI submission must not silently become "Cash".
    final method = useState(switch ((e?.paymentMethod ?? '').toLowerCase()) {
      'gpay' => _Method.gpay,
      'cash' => _Method.cash,
      _ when e != null => _Method.upi,
      _ => _Method.cash,
    });
    final date = useState(e != null ? ((e.paidAt ?? e.createdAt ?? '').length >= 10 ? (e.paidAt ?? e.createdAt!).substring(0, 10) : getTodayIST()) : getTodayIST());
    // The fee period is its own field. Deriving it from the received date filed a September fee collected on
    // 2 Oct as October, and the dashboard kept showing September unpaid.
    final forMonth = useState(e != null && e.month != null && e.month != 0 ? '${e.year}-${_pad2(e.month!)}' : date.value.substring(0, 7));
    final monthTouched = useRef(e != null);
    useEffect(() {
      if (!monthTouched.value && date.value.length >= 7) forMonth.value = date.value.substring(0, 7);
      return null;
    }, [date.value]);
    final monthOptions = useMemoized(() {
      final p = getISTDateParts(DateTime.now());
      final keys = <String, String>{};
      for (var i = 1; i >= -10; i--) {
        final d = DateTime(p.year, p.month + i);
        keys['${d.year}-${_pad2(d.month)}'] = '${monthNames[d.month - 1]} ${d.year}';
      }
      return keys;
    }, const []);
    final transactionId = useState(e?.transactionId ?? '');
    final proof = useState<PickedFile?>(null);
    final note = useState(e?.description ?? '');
    final saving = useState(false);

    void close() {
      if (!saving.value) Navigator.of(context).pop();
    }

    Future<void> attachProof(ImageSourceKind source) async {
      try {
        final file = await pickImage(source, context);
        if (file != null) proof.value = file;
      } catch (err) {
        toast.error(errorMessage(err, 'Could not pick image'));
      }
    }

    Future<void> submit() async {
      final rupees = int.tryParse(amount.value.trim());
      if (rupees == null || rupees <= 0) {
        toast.error('Enter a valid amount in rupees');
        return;
      }
      if (method.value != _Method.cash && transactionId.value.trim().isEmpty && proof.value == null && (e?.proofUrl ?? '').isEmpty) {
        toast.error('For GPay, enter the transaction ID or attach the screenshot');
        return;
      }
      final parts = forMonth.value.split('-').map(int.tryParse).toList();
      final y = parts.elementAtOrNull(0) ?? 0, m = parts.elementAtOrNull(1) ?? 0;
      saving.value = true;
      try {
        String? proofUrl = e?.proofUrl;
        final online = method.value != _Method.cash;
        if (online && proof.value != null) proofUrl = (await uploadFile(proof.value!, UploadEntityType.paymentProof, subPath: student.id)).url;
        if (!online) proofUrl = null;
        final txn = transactionId.value.trim().toUpperCase();
        final body = {
          'paymentId': e?.id,
          'studentId': student.id,
          'amount': rupees * 100,
          'month': m,
          'year': y,
          // New cash/offline collections are paid on entry. Edits leave the status alone: approving a pending
          // submission is its own action, and re-sending "paid" would read as one.
          if (e == null) 'status': 'paid',
          'paymentMethod': method.value.name,
          'paidAt': date.value,
          'proofUrl': proofUrl,
          'transactionId': online ? (txn.isEmpty ? null : txn) : null,
          'description': note.value.trim().isNotEmpty ? note.value.trim() : 'Fee collected (${paymentMethodLabel(method.value.name)}) for ${m >= 1 && m <= 12 ? monthNames[m - 1] : ''} $y',
        };
        await api<Object?>('/api/payments/record', method: e != null ? 'PATCH' : 'POST', body: body);
        haptics.successPattern();
        toast.success('${formatRupees(rupees * 100)} ${e != null ? 'updated' : 'recorded'} for ${student.displayName}');
        if (context.mounted) Navigator.of(context).pop();
        await onSaved();
      } catch (err) {
        if (err is UploadCancelledError) return;
        toast.error(err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to save payment. Check connection and try again.');
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        AppInput(label: 'Amount (₹)', required: true, keyboardType: TextInputType.number, value: amount.value, onChanged: (v) => amount.value = v, placeholder: 'e.g. 1500', autofocus: e == null, left: Icon(LucideIcons.indianRupee, size: 18, color: c.mutedForeground)),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            const AppText('Payment Method', variant: TextVariant.label),
            Segmented<_Method>(value: method.value, onChanged: (v) => method.value = v, options: [
                const SegmentOption(value: _Method.cash, label: 'Cash'),
                const SegmentOption(value: _Method.gpay, label: 'GPay'),
                if (method.value == _Method.upi || (e != null && !{'cash', 'gpay'}.contains((e.paymentMethod ?? '').toLowerCase()))) const SegmentOption(value: _Method.upi, label: 'UPI'),
              ]),
          ],
        ),
        DateField(label: 'Date Received', required: true, value: date.value, onChanged: (v) => date.value = v, maximumDate: DateTime.now()),
        AppSelect<String>(
          label: 'For month',
          required: true,
          value: forMonth.value,
          options: [
            if (!monthOptions.containsKey(forMonth.value)) SelectOption(value: forMonth.value, label: forMonth.value),
            for (final o in monthOptions.entries) SelectOption(value: o.key, label: o.value),
          ],
          onChanged: (v) {
            monthTouched.value = true;
            forMonth.value = v;
          },
          hint: 'Which month this fee covers, not when it was handed over.',
        ),
        if (method.value != _Method.cash) ...[
          AppInput(label: 'GPay Transaction ID', value: transactionId.value, onChanged: (v) => transactionId.value = v, textCapitalization: TextCapitalization.characters, placeholder: 'UPI ref / UTR', hint: 'Optional if screenshot attached', left: Icon(LucideIcons.smartphone, size: 18, color: c.mutedForeground)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              const AppText('Screenshot (optional)', variant: TextVariant.label),
              if (proof.value != null)
                Container(
                  padding: const EdgeInsets.all(Spacing.sm),
                  decoration: BoxDecoration(border: Border.all(color: c.inputBorder), borderRadius: BorderRadius.circular(Radii.md)),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      ClipRRect(borderRadius: BorderRadius.circular(Radii.sm), child: Image.file(File(proof.value!.uri), width: 56, height: 56, fit: BoxFit.cover, cacheWidth: cacheWidthFor(context, 56))),
                      Expanded(child: AppText(proof.value!.name, variant: TextVariant.small, maxLines: 2)),
                      AppIconButton(label: 'Remove screenshot', size: 36, onPressed: () => proof.value = null, icon: Icon(LucideIcons.x, size: 16, color: c.foreground)),
                    ],
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 6,
                  children: [
                    if ((e?.proofUrl ?? '').isNotEmpty) const AppText('Existing screenshot kept unless you attach a new one.', variant: TextVariant.small, tone: TextTone.muted),
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Expanded(child: AppButton(title: 'Take Photo', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => attachProof(ImageSourceKind.camera), icon: Icon(LucideIcons.camera, size: 16, color: c.foreground))),
                        Expanded(child: AppButton(title: 'Choose Image', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => attachProof(ImageSourceKind.library))),
                      ],
                    ),
                  ],
                ),
            ],
          ),
        ] else
          Container(
            padding: const EdgeInsets.all(Spacing.sm),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.md)),
            child: Row(spacing: Spacing.sm, children: [
              Icon(LucideIcons.banknote, size: 16, color: c.mutedForeground),
              const Expanded(child: AppText('Cash received in hand. It shows as paid (Cash) for the family right away.', variant: TextVariant.small, tone: TextTone.muted)),
            ]),
          ),
        AppInput(label: 'Note', value: note.value, onChanged: (v) => note.value = v, placeholder: 'Optional (e.g. partial fee, late fee)', multiline: true),
      ],
    );

    return PopScope(
      canPop: !saving.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(child: SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: body)),
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md),
            child: Row(
              spacing: Spacing.md,
              children: [
                Expanded(child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: close, disabled: saving.value)),
                Expanded(child: AppButton(title: saving.value ? 'Saving...' : e != null ? 'Update' : 'Save Payment', onPressed: submit, loading: saving.value)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
