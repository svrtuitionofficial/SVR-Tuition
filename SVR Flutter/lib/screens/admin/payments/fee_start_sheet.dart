import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/date_utils.dart' show monthNames;
import '../../../lib/payment_status.dart';
import '../../../lib/tuition_dues.dart' show isExemptPaymentRecord;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// "Set Tuition Start Month" sheet. Resolves with the waiver rows it created (null when cancelled).
Future<PaymentChange?> showFeeStartSheet(BuildContext context, {required String studentId, required String studentName}) => showAppSheet<PaymentChange>(
  context,
  title: 'Set Tuition Start Month',
  subtitle: '$studentName · Exempt months before joining',
  scroll: false,
  builder: (_) => _FeeStartSheet(studentId: studentId),
);

class _FeeStartSheet extends HookConsumerWidget {
  final String studentId;
  const _FeeStartSheet({required this.studentId});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final now = DateTime.now();
    final feeStartMonth = useState('${now.month}');
    final feeStartYear = useState('${now.year}');
    final applying = useState(false);

    Future<void> apply() async {
      final startM = int.tryParse(feeStartMonth.value) ?? 0;
      final startY = int.tryParse(feeStartYear.value.trim()) ?? 0;
      // RN lets NaN through and inserts year=NaN rows; guard the trust boundary instead.
      if (startM < 1 || startM > 12 || startY < 2020 || startY > now.year + 1) {
        toast.error('Please enter a valid year (2020-${now.year + 1})');
        return;
      }
      applying.value = true;
      try {
        final adminUid = supabase.auth.currentUser?.id;
        // Read that year's rows fresh: the screen only holds recent years, and a stale list could double-waive.
        final studentPayments =
            (await supabase
                    .from('payments')
                    .select('month, amount, status, waived_at, waived_by, description, notes')
                    .eq('student_id', studentId)
                    .eq('year', startY))
                .map((r) => Map<String, dynamic>.from(r))
                .toList();
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final waivedRows = <Map<String, dynamic>>[];
        for (var m = 1; m < startM; m++) {
          // Only an already-settled month is left alone. Skipping every month that had ANY row meant a
          // failed (or still pending) month before the start month stayed overdue forever.
          if (studentPayments.any((p) => p['month'] == m && (isPaidLikePaymentStatus(p['status']) || isExemptPaymentRecord(p)))) continue;
          waivedRows.add({
            'student_id': studentId,
            'amount': 0,
            'currency': 'INR',
            'month': m,
            'year': startY,
            'status': 'paid',
            'payment_method': 'cash',
            'paid_at': nowIso,
            'waived_at': nowIso,
            'waived_by': adminUid,
            'description': 'Exempted - Student joined in ${monthNames[startM - 1]} $startY',
            'notes': 'Tuition start month adjustment by admin.',
          });
        }
        final inserted = waivedRows.isEmpty ? const <Map<String, dynamic>>[] : await supabase.from('payments').insert(waivedRows).select('id');
        toast.success(
          'Fee start set to ${monthNames[startM - 1]} $startY',
          waivedRows.isEmpty ? 'Earlier months were already settled.' : '${waivedRows.length} earlier month${waivedRows.length == 1 ? '' : 's'} exempted.',
        );
        if (context.mounted) Navigator.of(context).pop<PaymentChange>((upserted: [for (final r in inserted) '${r['id']}'], deleted: const []));
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to set fee start month'));
      } finally {
        if (context.mounted) applying.value = false;
      }
    }

    final m = (int.tryParse(feeStartMonth.value) ?? 1).clamp(1, 12);
    final y = feeStartYear.value.trim();
    final what = m == 1
        ? 'Nothing is exempted: fees start from January $y.'
        : '${m == 2 ? 'January' : 'January to ${monthNames[m - 2]}'} $y will be marked exempt. The student owes tuition from ${monthNames[m - 1]} $y.';

    return SheetForm(
      busy: applying.value,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: applying.value),
          ),
          Expanded(
            flex: 2,
            child: AppButton(title: applying.value ? 'Applying...' : 'Apply Start Month', onPressed: apply, loading: applying.value),
          ),
        ],
      ),
      children: [
        const AppText(
          'Select the month this student officially joined SVR Tuition. All prior months in this year will be automatically marked as Exempt / Not Enrolled (no dues calculated and no alert symbols shown).',
          tone: TextTone.muted,
        ),
        Row(
          spacing: Spacing.sm,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              flex: 2,
              child: AppSelect<String>(
                label: 'Student Joined Month *',
                value: feeStartMonth.value,
                options: [for (var i = 0; i < 12; i++) SelectOption(value: '${i + 1}', label: monthNames[i])],
                onChanged: (v) => feeStartMonth.value = v,
              ),
            ),
            Expanded(
              child: AppInput(label: 'Year *', keyboardType: TextInputType.number, value: feeStartYear.value, onChanged: (v) => feeStartYear.value = v),
            ),
          ],
        ),
        SummaryBox(
          color: isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : Palette.indigo[50]!,
          borderColor: Palette.indigo[200]!,
          children: [
            AppText('What this does:', variant: TextVariant.small, color: Palette.indigo[700], fontWeight: FontWeight.w700),
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: AppText(what, variant: TextVariant.caption, tone: TextTone.muted),
            ),
          ],
        ),
      ],
    );
  }
}
