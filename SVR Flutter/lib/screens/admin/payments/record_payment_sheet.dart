import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatRupees, monthNames;
import '../../../lib/payment_status.dart';
import '../../../models/payment.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// "Record Payment" / "Update Payment" sheet. Resolves `true` when a record was created, updated, waived or deleted.
///
/// [tutor]: opened by a tutor for a student of their own batch. `/api/payments/record` lets a tutor record and
/// edit (paid / pending) but not delete, waive or mark failed / refunded, so those controls are left out.
Future<bool?> showRecordPaymentSheet(
  BuildContext context, {
  required List<Profile> students,
  Payment? editing,
  String? studentId,
  int? month,
  int? year,
  int? amountPaise,
  bool tutor = false,
}) => showAppSheet<bool>(
  context,
  title: editing != null ? 'Update Payment' : 'Record Payment',
  subtitle: editing != null ? 'Update details for this payment record' : 'Add manual cash / offline / UPI payment for a student',
  scroll: false,
  builder: (_) => _RecordSheet(students: students, editing: editing, studentId: studentId, month: month, year: year, amountPaise: amountPaise, tutor: tutor),
);

class _RecordSheet extends HookConsumerWidget {
  final List<Profile> students;
  final Payment? editing;
  final String? studentId;
  final int? month;
  final int? year;
  final int? amountPaise;
  final bool tutor;
  const _RecordSheet({required this.students, required this.editing, this.studentId, this.month, this.year, this.amountPaise, this.tutor = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final e = editing;
    final now = DateTime.now();

    // RN emptyForm(defaults) / openEdit(p)
    final fStudent = useState(e?.studentId ?? studentId ?? '');
    final fAmount = useState(e != null ? _num(e.amount / 100) : (amountPaise != null ? _num(amountPaise! / 100) : '1000'));
    final fMonth = useState(e != null ? (e.month != null ? '${e.month}' : '') : (month != null ? '$month' : '${now.month}'));
    final fYear = useState(e != null ? '${e.year ?? now.year}' : (year != null ? '$year' : '${now.year}'));
    final fStatus = useState(e != null ? (normalizePaymentStatus(rawStatus(e)) ?? 'paid') : 'paid');
    final fMethod = useState(e != null ? (e.paymentMethod == 'gpay' ? 'gpay' : 'cash') : 'cash');
    final fPaidAt = useState(e?.paidAt != null && DateTime.tryParse(e!.paidAt!) != null ? formatDateISO(DateTime.parse(e.paidAt!).toLocal()) : formatDateISO(now));
    final fTxn = useState(e?.transactionId ?? '');
    final fDesc = useState(e != null ? decodeHtml(e.description) : '');
    final errors = useState<Map<String, String>>(const {});
    final summary = useState<List<String>>(const []);
    final saving = useState(false);

    void clearError(String k) {
      if (errors.value.containsKey(k)) errors.value = {...errors.value}..remove(k);
    }

    Future<void> submit() async {
      final errs = <String, String>{};
      final s = <String>[];
      final amount = int.tryParse(fAmount.value.trim());
      final yr = int.tryParse(fYear.value.trim());
      if (fStudent.value.isEmpty) {
        errs['studentId'] = 'Please select a student';
        s.add('Student is required');
      }
      if (!(amount != null && amount > 0)) {
        errs['amount'] = 'Please enter a valid amount';
        s.add('Valid amount is required');
      }
      if (!(yr != null && yr >= 2020 && yr <= 2030)) {
        errs['year'] = 'Please enter a valid year (2020-2030)';
        s.add('Please enter a valid year (2020-2030)');
      }
      if (fMethod.value == 'gpay' && fTxn.value.trim().isEmpty) {
        errs['transactionId'] = 'Transaction ID is required for GPay payments';
        s.add('GPay transaction ID is required');
      }
      errors.value = errs;
      summary.value = s;
      if (s.isNotEmpty) return;
      saving.value = true;
      final m = fMonth.value.isNotEmpty ? int.tryParse(fMonth.value) : null;
      // The API only accepts YYYY-MM-DD; a full ISO timestamp made it silently drop the admin's backdate.
      final paidAtDate = fStatus.value == 'paid' && fPaidAt.value.isNotEmpty ? fPaidAt.value : null;
      final paidAtISO = paidAtDate != null ? DateTime.parse('${paidAtDate}T12:00:00Z').toIso8601String() : null;
      final description = fDesc.value.trim().isNotEmpty ? fDesc.value.trim() : 'Fee payment for ${m != null ? '${monthNames[m - 1]} ' : ''}$yr';
      final txn = fMethod.value == 'gpay' ? fTxn.value.trim() : null;
      // Re-sending an unchanged status makes the backend restamp paid_at / verified_*, so fixing a typo
      // moved the payment date to today. Send it only when the admin actually changed it.
      final statusChanged = e == null || fStatus.value != normalizePaymentStatus(rawStatus(e));

      try {
        try {
          await api<dynamic>(
            '/api/payments/record',
            method: e != null ? 'PATCH' : 'POST',
            body: {
              'paymentId': e?.id,
              'studentId': fStudent.value,
              'amount': amount! * 100,
              'month': m,
              'year': yr,
              if (statusChanged) 'status': fStatus.value,
              'paymentMethod': fMethod.value,
              'paidAt': paidAtDate,
              'transactionId': txn,
              'description': description,
            },
          );
        } catch (apiErr) {
          // Only an unreachable network justifies bypassing the API. A 400/403/429 means the write was
          // rejected; writing straight to Supabase would skip event logging and tell the admin nothing.
          // A tutor has no direct write path at all (RLS): offline, the save simply fails with a message.
          if (tutor || !isNetworkError(apiErr)) rethrow;
          final adminUid = supabase.auth.currentUser?.id;
          final nowIso = DateTime.now().toUtc().toIso8601String();
          final row = <String, dynamic>{
            'student_id': fStudent.value,
            'amount': amount! * 100,
            'currency': 'INR',
            'month': m,
            'year': yr,
            'status': fStatus.value,
            'payment_method': fMethod.value,
            'transaction_id': txn,
            'description': description,
            'updated_at': nowIso,
          };
          if (fStatus.value == 'paid') {
            row['paid_at'] = paidAtISO ?? nowIso;
            row['paid_by'] = adminUid;
            row['verified_by'] = adminUid;
            row['verified_at'] = nowIso;
          }
          if (e != null) {
            await supabase.from('payments').update(row).eq('id', e.id);
          } else {
            await supabase.from('payments').insert(row);
          }
        }
        toast.success(e != null ? 'Payment updated successfully' : 'Payment recorded successfully');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        final msg = errorMessage(err, '');
        toast.error(msg.isNotEmpty ? msg : (e != null ? 'Failed to update payment record' : 'Failed to create payment record'));
      } finally {
        saving.value = false;
      }
    }

    Future<void> waiveMonth() async {
      if (fStudent.value.isEmpty || fMonth.value.isEmpty || fYear.value.isEmpty) {
        toast.error('Please select student, month, and year');
        return;
      }
      final m = int.tryParse(fMonth.value) ?? 0;
      final y = int.tryParse(fYear.value) ?? 0;
      if (!await confirm(context, 'Waive the fee for $m/$y? A zero-amount paid record is created and the month no longer shows as due.', title: 'Waive month', confirmLabel: 'Waive')) return;
      saving.value = true;
      try {
        final adminUid = supabase.auth.currentUser?.id;
        final nowIso = DateTime.now().toUtc().toIso8601String();
        await supabase.from('payments').insert({
          'student_id': fStudent.value,
          'amount': 0,
          'currency': 'INR',
          'month': m,
          'year': y,
          'status': 'paid',
          'payment_method': 'cash',
          'paid_at': nowIso,
          'waived_at': nowIso,
          'waived_by': adminUid,
          'description': 'Fee Waived / Exempted for ${monthNames[m - 1]} $y',
          'notes': 'Exempted by admin. No fee due.',
        });
        toast.success('Marked ${monthNames[m - 1]} $y as Exempt / Waived!');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to waive fee for this month'));
      } finally {
        saving.value = false;
      }
    }

    Future<void> deletePayment(Payment p) async {
      final s = students.where((x) => x.id == p.studentId).firstOrNull;
      final who = s != null && nz(s.fullName) ? s.fullName! : 'this student';
      if (!await confirm(context, 'Are you sure you want to delete the ${formatRupees(p.amount)} fee record for $who? This action cannot be undone.', destructive: true, confirmLabel: 'Delete Record')) {
        return;
      }
      try {
        await api<dynamic>('/api/payments/record?paymentId=${Uri.encodeComponent(p.id)}', method: 'DELETE');
        toast.success('Payment record deleted');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error(err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to delete payment record');
      }
    }

    final canWaive = !tutor && e == null && fStudent.value.isNotEmpty && fMonth.value.isNotEmpty && fYear.value.isNotEmpty;
    // Up to four buttons: one row normally, stacked on 320 dp phones / large text where "Record Payment" would clip.
    final stack = useLayout().isSmall || MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final actions = <Widget>[
      if (e != null && !tutor)
        AppButton(
          title: 'Delete',
          variant: ButtonVariant.destructive,
          onPressed: () => deletePayment(e),
          disabled: saving.value,
          icon: const Icon(LucideIcons.trash2, size: 15, color: Palette.white),
        ),
      AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
      if (canWaive) AppButton(title: 'Waive / Exempt', variant: ButtonVariant.outline, onPressed: waiveMonth, disabled: saving.value),
      AppButton(title: saving.value ? (e != null ? 'Updating...' : 'Recording...') : (e != null ? 'Update Payment' : 'Record Payment'), onPressed: submit, loading: saving.value),
    ];
    final flexes = [if (e != null && !tutor) 0, 10, if (canWaive) 10, 12];

    return SheetForm(
      busy: saving.value,
      footer: stack
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: actions)
          : Row(
              spacing: Spacing.sm,
              children: [for (var i = 0; i < actions.length; i++) flexes[i] == 0 ? actions[i] : Expanded(flex: flexes[i], child: actions[i])],
            ),
      children: [
        if (summary.value.isNotEmpty)
          SummaryBox(
            color: isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : Palette.red[50]!,
            borderColor: isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : Palette.red[100]!,
            children: [
              const AppText('Please fix the following errors:', variant: TextVariant.label, tone: TextTone.destructive),
              for (final msg in summary.value) AppText('• $msg', variant: TextVariant.small, tone: TextTone.destructive),
            ],
          ),
        AppSelect<String>(
          label: 'Student *',
          placeholder: 'Select a student',
          value: fStudent.value.isEmpty ? null : fStudent.value,
          options: [for (final s in students) SelectOption(value: s.id, label: studentLabel(s))],
          onChanged: (v) {
            fStudent.value = v;
            clearError('studentId');
          },
          disabled: e != null,
        ),
        if (errors.value['studentId'] != null) AppText(errors.value['studentId']!, variant: TextVariant.small, tone: TextTone.destructive),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            AppInput(
              label: 'Amount (₹) *',
              keyboardType: TextInputType.number,
              value: fAmount.value,
              onChanged: (v) {
                fAmount.value = v;
                clearError('amount');
              },
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  for (final amt in presetAmounts)
                    PresetChip(
                      label: '₹$amt',
                      selected: fAmount.value == '$amt',
                      onTap: () {
                        fAmount.value = '$amt';
                        clearError('amount');
                      },
                      surface: c.surface,
                      border: c.border,
                      foreground: c.foreground,
                    ),
                ],
              ),
            ),
          ],
        ),
        if (errors.value['amount'] != null) AppText(errors.value['amount']!, variant: TextVariant.small, tone: TextTone.destructive),
        Row(
          spacing: Spacing.sm,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppSelect<String>(
                label: 'Month *',
                value: fMonth.value,
                options: [
                  const SelectOption(value: '', label: 'Select month'),
                  for (var i = 0; i < 12; i++) SelectOption(value: '${i + 1}', label: monthNames[i]),
                ],
                onChanged: (v) {
                  fMonth.value = v;
                  clearError('month');
                },
              ),
            ),
            Expanded(
              child: AppInput(
                label: 'Year *',
                keyboardType: TextInputType.number,
                value: fYear.value,
                onChanged: (v) {
                  fYear.value = v;
                  clearError('year');
                },
                error: errors.value['year'],
              ),
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            const AppText('Quick Select Month:', variant: TextVariant.caption, tone: TextTone.muted),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Wrap(
                spacing: Spacing.xs,
                runSpacing: Spacing.xs,
                children: [
                  for (var idx = 0; idx < 12; idx++)
                    PresetChip(
                      label: monthNames[idx].substring(0, 3),
                      selected: fMonth.value == '${idx + 1}',
                      weight: fMonth.value == '${idx + 1}' ? FontWeight.w700 : FontWeight.w500,
                      onTap: () {
                        fMonth.value = '${idx + 1}';
                        clearError('month');
                      },
                      surface: c.surface,
                      border: c.border,
                      foreground: c.foreground,
                    ),
                ],
              ),
            ),
          ],
        ),
        DateField(
          label: 'Date Received (Set backdate if paid earlier)',
          value: fPaidAt.value,
          onChanged: (v) {
            fPaidAt.value = v;
            clearError('paidAtDate');
          },
          maximumDate: DateTime.now(),
        ),
        Row(
          spacing: Spacing.sm,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppSelect<String>(
                label: 'Status *',
                value: fStatus.value,
                options: [
                  const SelectOption(value: 'paid', label: 'Paid'),
                  const SelectOption(value: 'pending', label: 'Pending'),
                  // A tutor may not set these; an entry that already has one keeps showing it.
                  if (!tutor || fStatus.value == 'failed') const SelectOption(value: 'failed', label: 'Failed'),
                  if (!tutor || fStatus.value == 'refunded') const SelectOption(value: 'refunded', label: 'Refunded'),
                ],
                onChanged: (v) {
                  fStatus.value = v;
                  clearError('status');
                },
              ),
            ),
            Expanded(
              child: AppSelect<String>(
                label: 'Method *',
                value: fMethod.value,
                options: const [
                  SelectOption(value: 'cash', label: 'Cash / In-Person'),
                  SelectOption(value: 'gpay', label: 'UPI / GPay'),
                ],
                onChanged: (v) {
                  fMethod.value = v;
                  clearError('paymentMethod');
                },
              ),
            ),
          ],
        ),
        if (fMethod.value == 'gpay')
          AppInput(
            label: 'Transaction ID / UTR *',
            placeholder: 'Enter 12-digit UTR',
            value: fTxn.value,
            onChanged: (v) {
              fTxn.value = v;
              clearError('transactionId');
            },
            textCapitalization: TextCapitalization.characters,
            error: errors.value['transactionId'],
          ),
        AppInput(
          label: 'Description (optional)',
          placeholder: 'e.g. September Tuition Fee',
          value: fDesc.value,
          onChanged: (v) {
            fDesc.value = v;
            clearError('description');
          },
        ),
      ],
    );
  }
}

/// JS `String(p.amount / 100)`: integers print without `.0`.
String _num(double v) => v == v.truncateToDouble() ? v.toInt().toString() : v.toString();
