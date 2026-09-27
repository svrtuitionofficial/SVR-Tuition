import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/date_utils.dart' show monthNames;
import '../../../lib/payment_status.dart';
import '../../../lib/tuition_dues.dart' show isExemptPaymentRecord;
import '../../../models/payment.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// "Set Tuition Start Month" sheet. Resolves `true` after prior months were exempted.
Future<bool?> showFeeStartSheet(BuildContext context, {required String studentId, required String studentName, required int currentYear, required List<Payment> payments}) => showAppSheet<bool>(
  context,
  title: 'Set Tuition Start Month',
  subtitle: '$studentName · Exempt months before joining',
  scroll: false,
  builder: (_) => _FeeStartSheet(studentId: studentId, currentYear: currentYear, payments: payments),
);

class _FeeStartSheet extends HookConsumerWidget {
  final String studentId;
  final int currentYear;
  final List<Payment> payments;
  const _FeeStartSheet({required this.studentId, required this.currentYear, required this.payments});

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
      if (startM < 1 || startM > 12 || startY < 2020 || startY > 2030) {
        toast.error('Please enter a valid year (2020-2030)');
        return;
      }
      applying.value = true;
      try {
        final adminUid = supabase.auth.currentUser?.id;
        final studentPayments = payments.where((p) => p.studentId == studentId && p.year == startY).toList();
        final nowIso = DateTime.now().toUtc().toIso8601String();
        final waivedRows = <Map<String, dynamic>>[];
        for (var m = 1; m < startM; m++) {
          // Only an already-settled month is left alone. Skipping every month that had ANY row meant a
          // failed (or still pending) month before the start month stayed overdue forever.
          if (studentPayments.any((p) => p.month == m && (isPaidLikePaymentStatus(p.raw['status']) || isExemptPaymentRecord(p.raw)))) continue;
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
        if (waivedRows.isNotEmpty) await supabase.from('payments').insert(waivedRows);
        toast.success('Fee start set to ${monthNames[startM - 1]} $startY. Prior months exempted!');
        if (context.mounted) Navigator.of(context).pop(true);
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to set fee start month'));
      } finally {
        applying.value = false;
      }
    }

    final m = (int.tryParse(feeStartMonth.value) ?? 1).clamp(1, 12);
    final through = m - 1 > 0 ? monthNames[m - 2] : 'None';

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
              child: AppText(
                'Months 1 through $through will be exempted for ${feeStartYear.value}. The student will only owe tuition starting from ${monthNames[m - 1]} ${feeStartYear.value}.',
                variant: TextVariant.caption,
                tone: TextTone.muted,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
