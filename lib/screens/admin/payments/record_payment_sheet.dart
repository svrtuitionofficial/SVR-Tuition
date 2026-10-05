import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/approvals.dart' show ApprovalType, approvalGate;
import '../../../lib/confirm.dart';
import '../../../lib/date_utils.dart' show formatDateIST, formatDisplayDateIST, formatRupees, monthNames;
import '../../../lib/payment_status.dart';
import '../../../lib/tuition_dues.dart' show isExemptPaymentRecord;
import '../../../models/payment.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'finance_math.dart' show maxEntryPaise, paiseToInput, parseRupeesToPaise;
import 'payments_common.dart';

/// "Record Payment" / "Update Payment" sheet. Resolves with the rows it created / updated / deleted (null = cancelled).
/// [payments] (the screen's rows) power the "already paid for this month" warning.
Future<PaymentChange?> showRecordPaymentSheet(
  BuildContext context, {
  required List<Profile> students,
  List<Payment> payments = const [],
  Payment? editing,
  String? studentId,
  int? month,
  int? year,
  int? amountPaise,
}) => showAppSheet<PaymentChange>(
  context,
  title: editing != null ? 'Update Payment' : 'Record Payment',
  subtitle: editing != null ? 'Update details for this payment record' : 'Add manual cash / offline / UPI payment for a student',
  scroll: false,
  builder: (_) =>
      _RecordSheet(students: students, payments: payments, editing: editing, studentId: studentId, month: month, year: year, amountPaise: amountPaise),
);

/// Methods the admin can pick. A stored value outside this list (e.g. 'phonepe', 'card') is kept as its own option.
const _methods = [('cash', 'Cash / In-person'), ('upi', 'UPI (any app)'), ('gpay', 'GPay'), ('bank', 'Bank transfer'), ('offline', 'Offline / Other')];

/// Methods that carry a bank reference (UTR / transaction id).
bool _isOnline(String m) => m != 'cash' && m != 'offline';

/// A connection that failed before the request left the phone (DNS / refused / unreachable). Only then is the
/// direct-to-database fallback safe: a timeout or a reset after sending may already have created the record.
bool notSentNetworkError(Object e) {
  if (e is ApiError || e is TimeoutException) return false;
  return RegExp(
    r'Failed host lookup|Connection refused|Network is unreachable|No route to host|No address associated',
    caseSensitive: false,
  ).hasMatch(e.toString());
}

class _RecordSheet extends HookConsumerWidget {
  final List<Profile> students;
  final List<Payment> payments;
  final Payment? editing;
  final String? studentId;
  final int? month;
  final int? year;
  final int? amountPaise;
  const _RecordSheet({required this.students, required this.payments, required this.editing, this.studentId, this.month, this.year, this.amountPaise});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final e = editing;
    final now = DateTime.now();
    final today = formatDateIST(now.toUtc().toIso8601String());

    // Seeds from the real record so an edit never rewrites what the admin did not touch.
    final origMethod = (e?.paymentMethod ?? '').trim().toLowerCase();
    final origPaidAt = e != null && nz(e.paidAt) ? formatDateIST(e.paidAt) : null;
    final fStudent = useState(e?.studentId ?? studentId ?? '');
    final fAmount = useState(e != null ? paiseToInput(e.amount) : (amountPaise != null ? paiseToInput(amountPaise!) : '1000'));
    final fMonth = useState(e != null ? (monthNameOf(e.month) != null ? '${e.month}' : '') : (month != null ? '$month' : '${now.month}'));
    final fYear = useState(e != null ? '${e.year ?? now.year}' : (year != null ? '$year' : '${now.year}'));
    final fStatus = useState(e != null ? (normalizePaymentStatus(rawStatus(e)) ?? 'paid') : 'paid');
    // A record with no method was written by the student/parent flow, whose backend default is UPI.
    final fMethod = useState(e != null ? (origMethod.isEmpty ? 'upi' : origMethod) : 'cash');
    final fPaidAt = useState(origPaidAt ?? today);
    final fTxn = useState(e?.transactionId ?? '');
    final fDesc = useState(e != null ? decodeHtml(e.description) : '');
    final errors = useState<Map<String, String>>(const {});
    final summary = useState<List<String>>(const []);
    final saving = useState(false);
    // One id per sheet open: the server returns the existing row for a repeated id, so "Record" can be tapped again
    // after a timeout without ever recording the fee twice.
    final clientRequestId = useMemoized(() => const Uuid().v4());

    void clearError(String k) {
      if (errors.value.containsKey(k)) errors.value = {...errors.value}..remove(k);
    }

    final methodOptions = [
      for (final (v, l) in _methods) SelectOption(value: v, label: l),
      if (origMethod.isNotEmpty && !_methods.any((m) => m.$1 == origMethod)) SelectOption(value: origMethod, label: paymentMethodLabel(origMethod)),
    ];
    final methodChanged = e == null || fMethod.value != (origMethod.isEmpty ? 'upi' : origMethod);
    final online = _isOnline(fMethod.value);

    // Same student + fee month already settled / awaiting verification (not counting the row being edited).
    final selMonth = int.tryParse(fMonth.value);
    final selYear = int.tryParse(fYear.value.trim());
    final clash = fStudent.value.isEmpty || selMonth == null || selYear == null
        ? null
        : payments.where((p) => p.id != e?.id && p.studentId == fStudent.value && p.month == selMonth && p.year == selYear).where((p) {
            final st = rawStatus(p);
            return isPaidLikePaymentStatus(st) || isPendingPaymentStatus(st);
          }).firstOrNull;

    Future<void> submit() async {
      final errs = <String, String>{};
      final s = <String>[];
      final paise = parseRupeesToPaise(fAmount.value);
      final yr = int.tryParse(fYear.value.trim());
      final txn = fTxn.value.trim();
      if (fStudent.value.isEmpty) {
        errs['studentId'] = 'Please select a student';
        s.add('Student is required');
      }
      if (paise == null || paise <= 0 || paise > maxEntryPaise) {
        errs['amount'] = 'Enter an amount like 1500 or 1500.50';
        s.add('Valid amount is required');
      }
      if (yr == null || yr < 2020 || yr > now.year + 1) {
        errs['year'] = 'Enter a year from 2020 to ${now.year + 1}';
        s.add('Please enter a valid year');
      }
      // A new UPI / GPay entry needs its UTR so it can be matched with the bank statement. Old UPI rows submitted
      // with only a screenshot can still be edited without one.
      if ((fMethod.value == 'upi' || fMethod.value == 'gpay') && methodChanged && txn.isEmpty) {
        errs['transactionId'] = 'UTR / transaction ID is required for UPI payments';
        s.add('UPI transaction ID (UTR) is required');
      }
      errors.value = errs;
      summary.value = s;
      if (s.isNotEmpty) return;
      if (e != null && fStatus.value == 'refunded' && normalizePaymentStatus(rawStatus(e)) != 'refunded') {
        final studentName = students.where((x) => x.id == e.studentId).firstOrNull?.displayName ?? 'Student';
        if (!await approvalGate(context, ref,
            type: ApprovalType.refund,
            summary: 'Refund ${formatRupees(e.amount)} to $studentName',
            amountPaise: e.amount,
            payload: {'payment_id': e.id, 'student_name': studentName})) {
          return;
        }
        if (!context.mounted) return;
      }
      final m = fMonth.value.isNotEmpty ? int.tryParse(fMonth.value) : null;
      final description = fDesc.value.trim().isNotEmpty ? fDesc.value.trim() : 'Fee payment for ${monthNameOf(m) != null ? '${monthNameOf(m)} ' : ''}$yr';
      // Re-sending an unchanged status makes the backend restamp paid_at / verified_*, and re-sending method /
      // UTR / date would overwrite them: send only what the admin actually changed.
      final statusChanged = e == null || fStatus.value != normalizePaymentStatus(rawStatus(e));
      final txnChanged = e == null ? txn.isNotEmpty : txn != (e.transactionId ?? '').trim();
      final paidAtChanged = fStatus.value == 'paid' && fPaidAt.value.isNotEmpty && (e == null || fPaidAt.value != (origPaidAt ?? today));

      final body = <String, dynamic>{
        'paymentId': ?e?.id,
        if (e == null) 'clientRequestId': clientRequestId,
        'studentId': fStudent.value,
        'amount': paise,
        'month': m,
        'year': yr,
        'description': description,
        if (statusChanged) 'status': fStatus.value,
        if (methodChanged) 'paymentMethod': fMethod.value,
        if (txnChanged) 'transactionId': txn.isEmpty ? null : txn,
        // The API only accepts YYYY-MM-DD; a full ISO timestamp made it silently drop the admin's backdate.
        if (paidAtChanged) 'paidAt': fPaidAt.value,
      };

      saving.value = true;
      try {
        String? id = e?.id;
        try {
          final res = await api<Map<String, dynamic>?>(
            '/api/payments/record',
            method: e != null ? 'PATCH' : 'POST',
            body: body,
            timeout: const Duration(seconds: 75),
          );
          final p = res?['payment'];
          if (p is Map && p['id'] != null) id = '${p['id']}';
        } catch (apiErr) {
          // Only a request that provably never reached the server may be written straight to Supabase. A timeout
          // or a 4xx/5xx may already have saved it (or was a real rejection): retrying here duplicated payments.
          if (!notSentNetworkError(apiErr)) rethrow;
          id = await _directWrite(e, body);
        }
        toast.success(e != null ? 'Payment updated successfully' : 'Payment recorded successfully');
        if (context.mounted) Navigator.of(context).pop<PaymentChange>((upserted: [?id], deleted: const []));
      } catch (err) {
        final timedOut = isNetworkError(err) && err is! ApiError;
        final msg = errorMessage(err, '');
        toast.error(
          timedOut ? 'No answer from the server' : (msg.isNotEmpty ? msg : (e != null ? 'Failed to update payment record' : 'Failed to create payment record')),
          timedOut
              ? (e == null
                    ? 'It may already be saved. Tapping Record again is safe — it will not create a duplicate.'
                    : 'It may already be saved. Tap Update again to retry.')
              : null,
        );
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Future<void> waiveMonth() async {
      final m = int.tryParse(fMonth.value) ?? 0;
      final y = int.tryParse(fYear.value.trim()) ?? 0;
      if (fStudent.value.isEmpty || monthNameOf(m) == null || y < 2020) {
        toast.error('Please select student, month, and year');
        return;
      }
      final label = '${monthNames[m - 1]} $y';
      if (!await confirm(
        context,
        'Waive the fee for $label? A ₹0 "exempt" record is created and the month no longer shows as due.',
        title: 'Waive month',
        confirmLabel: 'Waive',
      )) {
        return;
      }
      if (!context.mounted) return;
      final studentName = students.where((x) => x.id == fStudent.value).firstOrNull?.displayName ?? 'Student';
      // Owner controls: waivers above the owner's threshold go to Admin › Approvals instead.
      if (!await approvalGate(context, ref,
          type: ApprovalType.feeWaiver,
          summary: 'Waive $label fee for $studentName',
          amountPaise: parseRupeesToPaise(fAmount.value),
          payload: {'student_id': fStudent.value, 'student_name': studentName, 'month': m, 'year': y})) {
        return;
      }
      if (!context.mounted) return;
      saving.value = true;
      try {
        final adminUid = supabase.auth.currentUser?.id;
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final row = await supabase
            .from('payments')
            .insert({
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
              'description': 'Fee Waived / Exempted for $label',
              'notes': 'Exempted by admin. No fee due.',
            })
            .select('id')
            .single();
        toast.success('Marked $label as Exempt / Waived');
        if (context.mounted) Navigator.of(context).pop<PaymentChange>((upserted: ['${row['id']}'], deleted: const []));
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to waive fee for this month'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    Future<void> deletePayment(Payment p) async {
      final s = students.where((x) => x.id == p.studentId).firstOrNull;
      final who = s != null && nz(s.fullName) ? s.fullName! : 'this student';
      if (!await confirm(
        context,
        'Delete the ${formatRupees(p.amount)} fee record for $who (${feePeriodLabel(p.month, p.year)})? This cannot be undone.',
        destructive: true,
        confirmLabel: 'Delete Record',
      )) {
        return;
      }
      saving.value = true;
      try {
        await api<dynamic>('/api/payments/record?paymentId=${Uri.encodeComponent(p.id)}', method: 'DELETE', timeout: const Duration(seconds: 75));
        toast.success('Payment record deleted');
        if (context.mounted) Navigator.of(context).pop<PaymentChange>((upserted: const [], deleted: [p.id]));
      } catch (err) {
        toast.error(err is ApiError && err.message.isNotEmpty ? err.message : 'Failed to delete payment record');
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final canWaive = e == null && fStudent.value.isNotEmpty && fMonth.value.isNotEmpty && fYear.value.isNotEmpty && clash == null;
    // Up to four buttons: one row normally, stacked on 320 dp phones / large text where "Record Payment" would clip.
    final stack = useLayout().isSmall || MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final actions = <Widget>[
      if (e != null)
        AppButton(
          title: 'Delete',
          variant: ButtonVariant.destructive,
          onPressed: () => deletePayment(e),
          disabled: saving.value,
          icon: const Icon(LucideIcons.trash2, size: 15, color: Palette.white),
        ),
      AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
      if (canWaive) AppButton(title: 'Waive / Exempt', variant: ButtonVariant.outline, onPressed: waiveMonth, disabled: saving.value),
      AppButton(
        title: saving.value ? (e != null ? 'Updating...' : 'Recording...') : (e != null ? 'Update Payment' : 'Record Payment'),
        onPressed: saving.value ? null : submit,
        loading: saving.value,
      ),
    ];
    final flexes = [if (e != null) 0, 10, if (canWaive) 10, 12];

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
          searchable: true,
          value: fStudent.value.isEmpty ? null : fStudent.value,
          options: [
            for (final s in students)
              SelectOption(value: s.id, label: studentLabel(s), description: [if (s.email.isNotEmpty) s.email, ?familyPhone(s)].join(' · ')),
          ],
          onChanged: (v) {
            fStudent.value = v;
            clearError('studentId');
          },
          disabled: e != null,
          error: errors.value['studentId'],
        ),
        if (clash != null)
          SummaryBox(
            color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50]!,
            borderColor: isDark ? const Color.fromRGBO(245, 158, 11, 0.4) : Palette.amber[200]!,
            children: [
              Row(
                spacing: Spacing.xs,
                children: [
                  Icon(LucideIcons.triangleAlert, size: 15, color: Palette.amber[700]),
                  Expanded(
                    child: AppText(
                      isPendingPaymentStatus(rawStatus(clash))
                          ? '${feePeriodLabel(clash.month, clash.year)} is awaiting verification'
                          : isExemptPaymentRecord(clash.raw.isNotEmpty ? clash.raw : clash.toJson())
                          ? '${feePeriodLabel(clash.month, clash.year)} is already waived'
                          : '${feePeriodLabel(clash.month, clash.year)} is already paid',
                      variant: TextVariant.label,
                      fontWeight: FontWeight.w700,
                      color: Palette.amber[800],
                    ),
                  ),
                ],
              ),
              AppText(
                '${formatRupees(clash.amount)} · ${paymentMethodLabel(clash.paymentMethod)}${nz(clash.paidAt) ? ' · ${formatDisplayDateIST(clash.paidAt)}' : ''}. '
                '${isPendingPaymentStatus(rawStatus(clash)) ? 'Verify that entry instead of recording a new one.' : 'Saving creates a second entry for the same month.'}',
                variant: TextVariant.caption,
                tone: TextTone.muted,
              ),
            ],
          ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: Spacing.xs,
          children: [
            AppInput(
              label: 'Amount (₹) *',
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              value: fAmount.value,
              error: errors.value['amount'],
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
        Row(
          spacing: Spacing.sm,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: AppSelect<String>(
                label: 'Status *',
                value: fStatus.value,
                options: const [
                  SelectOption(value: 'paid', label: 'Paid'),
                  SelectOption(value: 'pending', label: 'Pending'),
                  SelectOption(value: 'failed', label: 'Failed'),
                  SelectOption(value: 'refunded', label: 'Refunded'),
                ],
                onChanged: (v) => fStatus.value = v,
              ),
            ),
            Expanded(
              child: AppSelect<String>(
                label: 'Method *',
                value: fMethod.value,
                options: methodOptions,
                onChanged: (v) {
                  fMethod.value = v;
                  clearError('transactionId');
                },
              ),
            ),
          ],
        ),
        if (fStatus.value == 'paid')
          DateField(label: 'Date received (backdate if paid earlier)', value: fPaidAt.value, onChanged: (v) => fPaidAt.value = v, maximumDate: DateTime.now()),
        if (online)
          AppInput(
            label: fMethod.value == 'upi' || fMethod.value == 'gpay' ? 'Transaction ID / UTR *' : 'Reference / UTR (optional)',
            placeholder: 'e.g. 12-digit UPI reference',
            value: fTxn.value,
            onChanged: (v) {
              fTxn.value = v;
              clearError('transactionId');
            },
            textCapitalization: TextCapitalization.characters,
            error: errors.value['transactionId'],
          )
        else if (e != null && nz(e.transactionId))
          AppText('Saved reference ${e.transactionId} is kept.', variant: TextVariant.caption, tone: TextTone.muted),
        AppInput(label: 'Description (optional)', placeholder: 'e.g. September Tuition Fee', value: fDesc.value, onChanged: (v) => fDesc.value = v),
      ],
    );
  }
}

/// API unreachable before sending: write the same change straight to `payments` (RLS: admin). Mirrors the API body,
/// so it never touches a field the admin did not change. Returns the row id.
Future<String?> _directWrite(Payment? e, Map<String, dynamic> body) async {
  final adminUid = supabase.auth.currentUser?.id;
  final nowIso = DateTime.now().toUtc().toIso8601String();
  final paidAt = body['paidAt'] is String ? DateTime.parse('${body['paidAt']}T12:00:00+05:30').toUtc().toIso8601String() : null;
  final row = <String, dynamic>{
    'student_id': body['studentId'],
    'amount': body['amount'],
    'month': body['month'],
    'year': body['year'],
    'description': body['description'],
    'updated_at': nowIso,
    if (body.containsKey('status')) 'status': body['status'],
    if (body.containsKey('paymentMethod')) 'payment_method': body['paymentMethod'],
    if (body.containsKey('transactionId')) 'transaction_id': body['transactionId'],
    'paid_at': ?paidAt,
  };
  final becomesPaid = body['status'] == 'paid' && (e == null || !isPaidLikePaymentStatus(rawStatus(e)));
  if (becomesPaid) {
    row['paid_at'] ??= e?.paidAt ?? nowIso;
    row['verified_by'] = adminUid;
    row['verified_at'] = nowIso;
  }
  if (e != null) {
    await supabase.from('payments').update(row).eq('id', e.id);
    return e.id;
  }
  row
    ..['currency'] = 'INR'
    ..['paid_by'] = adminUid
    ..['created_at'] = nowIso
    // Same idempotency key the API stores, so a later retry through the API finds this row instead of re-inserting.
    ..['reference_id'] = body['clientRequestId'];
  final inserted = await supabase.from('payments').insert(row).select('id').single();
  return '${inserted['id']}';
}
