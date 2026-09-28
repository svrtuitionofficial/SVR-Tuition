import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../components/announcements/announce_sheet.dart';
import '../../components/payments/receipt_sheet.dart';
import '../../components/payments/statement_reconcile_sheet.dart';
import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_debounced.dart';
import '../../hooks/use_layout.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/csv_export.dart';
import '../../lib/date_utils.dart' show formatRupees, monthNames;
import '../../lib/fee_summary.dart' show isAwaitingApproval;
import '../../lib/payment_status.dart';
import '../../lib/tuition_dues.dart';
import '../../lib/upi_payment.dart';
import '../../lib/whatsapp.dart';
import '../../models/payment.dart';
import '../../models/profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/family_notify.dart';
import 'payments/defaulters_view.dart';
import 'payments/dunning_card.dart';
import 'payments/fee_start_sheet.dart';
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

/// Port of `screens/admin/PaymentsScreen.tsx` (admin "Payments" tab; body only, the shell supplies the header).
class AdminPaymentsScreen extends HookConsumerWidget {
  const AdminPaymentsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);

    final data = useAsyncData<_Data>(
      () async {
        // ponytail: the dues ledger and "Total Collected" need every payment; a server-side dues summary (RPC)
        // would let this page. Until then: only the columns the views read, and active students straight from
        // profiles (admin RLS) instead of a Vercel round trip returning `*` for every student.
        // Paged 1000 at a time: PostgREST's max-rows cut the unpaged ledger off at 1000 payments.
        final results = await Future.wait<List<Map<String, dynamic>>>([
          fetchAllPages((from, to) => supabase.from('payments').select(adminPaymentColumns).order('created_at', ascending: false).order('id').range(from, to)),
          fetchAllPages(
            (from, to) => supabase
                .from('profiles')
                .select('id, email, full_name, role, is_active, phone, father_name, father_phone, mother_name, mother_phone, avatar_url, created_at')
                .eq('role', 'student')
                .eq('is_active', true)
                .order('created_at', ascending: false)
                .order('id')
                .range(from, to),
          ),
        ]);
        return _Data(payments: results[0].map(Payment.fromJson).toList(), students: results[1].map(Profile.fromJson).toList());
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
        return matchesSearch && matchesStatus && matchesMonth;
      }).toList();
    }, [d, studentMap, search, statusFilter.value, monthFilter.value]);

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

    final defaulters = useMemoized(() {
      final q = search.toLowerCase();
      return studentDuesList.where((item) {
        if (item.dues.totalDuePaise <= 0) return false;
        return q.isEmpty || (item.student.fullName ?? '').toLowerCase().contains(q) || item.student.email.toLowerCase().contains(q);
      }).toList();
    }, [studentDuesList, search]);

    final awaiting = useMemoized(() => payments.where(isAwaitingApproval).toList(), [d]);

    final filteredTotal = useMemoized(() => filtered.fold<int>(0, (acc, p) => acc + (isPaidLikePaymentStatus(rawStatus(p)) ? p.amount : 0)), [filtered]);

    // Every student / every payment ever recorded: page them so low-RAM phones don't mount thousands of rows.
    final ledger = useWindowed(filteredLedger);
    final records = useWindowed(filtered);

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
        await setPaymentVerification(p, newStatus);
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
      final upi = generateUPILink(PaymentDetails(amount: p.amount / 100, studentId: s.id, studentName: studentLabel(s), description: period, note: upiReference(studentId: s.id, month: p.month, year: p.year)), upiAccount);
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
      final one = dues.unpaidMonths.length == 1 ? dues.unpaidMonths.first : null;
      final upi = generateUPILink(
        PaymentDetails(amount: dues.totalDuePaise / 100, studentId: s.id, studentName: studentLabel(s), description: 'Tuition fee ($unpaidListStr)', note: upiReference(studentId: s.id, month: one?.month, year: one?.year)),
        upiAccount,
      );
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
      try {
        final result = await api<Map<String, dynamic>?>('/api/admin/payments/reminders', method: 'POST') ?? const {};
        if (result['skipped'] == true) {
          toast.info((result['reason'] as String?)?.isNotEmpty == true ? result['reason'] as String : 'No unpaid students found for reminders');
          return;
        }
        final sent = (result['sentEmails'] as num?)?.toInt() ?? 0;
        final marked = (result['remindersMarked'] as num?)?.toInt() ?? 0;
        final failed = (result['failedEmails'] as num?)?.toInt() ?? 0;
        if (sent <= 0) {
          final failures = result['failures'];
          final reason = failures is List && failures.isNotEmpty && failures.first is Map ? (failures.first as Map)['reason'] as String? : null;
          toast.error('No reminder emails were accepted by the mail server.${nz(reason) ? ' $reason' : ''}');
          return;
        }
        if (failed > 0) {
          toast.info('Reminder run partial: $sent accepted, $failed failed, $marked student(s) covered.');
          return;
        }
        toast.success('Reminder run complete: $sent email(s) sent for $marked unpaid record(s).');
      } catch (err) {
        toast.error(err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to send payment reminders');
      } finally {
        sendingReminders.value = false;
      }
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

    Future<void> openStatementMatch() => showStatementReconcileSheet(
          context,
          pending: awaiting,
          names: {
            for (final s in students) s.id: [studentLabel(s), if (nz(s.fatherName)) s.fatherName!, if (nz(s.motherName)) s.motherName!],
          },
          onApproved: data.refetch,
        );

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

    return AppScreen(
      refreshing: data.refreshing,
      onRefresh: data.refresh,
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
                  if (awaiting.isNotEmpty)
                    AppButton(title: 'Match bank statement (${awaiting.length})', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: openStatementMatch, icon: Icon(LucideIcons.landmark, size: 15, color: c.foreground)),
                  AppButton(title: 'Export CSV', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: handleExport, loading: exporting.value, icon: Icon(LucideIcons.fileSpreadsheet, size: 15, color: c.foreground)),
                  AppButton(title: 'Record', size: ButtonSize.sm, onPressed: () => openRecord(), icon: const Icon(LucideIcons.plus, size: 16, color: Palette.white)),
                ],
              ),
            ],
          ),
          if (data.loading && d == null)
            const LoadingState(label: 'Loading payment records...')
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
                  SegmentOption(value: 'defaulters', label: 'Defaulters', count: stats.studentsWithDues),
                  SegmentOption(value: 'records', label: 'All Transactions', count: filtered.length),
                ],
                scrollable: true,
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
            else if (viewMode.value == 'defaulters')
              FeeDefaultersView(
                items: defaulters,
                searchField: searchField,
                emailing: sendingReminders.value,
                onEmailAll: sendReminders,
                onOpen: (item) => context.push('/admin/students/${item.student.id}'),
                onRecord: (item) => openRecord(studentId: item.student.id),
                onRemind: remindStudentDuesOnWhatsApp,
                onCall: (item) async {
                  final phone = familyPhone(item.student);
                  if (phone == null) return;
                  if (!await launchUrl(Uri(scheme: 'tel', path: phone))) toast.error('Could not start a call on this device');
                },
                onNotify: (item) {
                  final alert = feesDueAlert(name: studentLabel(item.student), months: unpaidMonthsLabel(item.dues), total: formatRupees(item.dues.totalDuePaise));
                  showAnnounceSheet(
                    context,
                    recipients: familyRecipients([item.student.id]),
                    audienceLabel: familiesLabel(1, name: studentLabel(item.student)),
                    title: alert.title,
                    message: alert.message,
                    type: alert.type,
                    link: alert.link,
                  );
                },
                onNotifyAll: (list) {
                  final alert = feesDueAlert();
                  final to = familyRecipients(list.map((i) => i.student.id));
                  showAnnounceSheet(context, recipients: to, audienceLabel: familiesLabel(to.length), title: alert.title, message: alert.message, type: alert.type, link: alert.link);
                },
              )
            else ...[
              // Automated Fee Dunning Card
              DunningCard(dun: dun),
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
