import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../auth/auth_provider.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/date_utils.dart' show formatDisplayDate, formatRupees, monthNames;
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payroll_data.dart';
import 'payroll_engine.dart' show hoursLabel;
import 'payslip_pdf.dart';

/// Tutor › My payslips: the signed-in tutor's approved / paid payslips (RLS shows nothing else), each as a PDF.
/// Route it for tutors (e.g. `/tutor/payslips`).
class MyPayslipsScreen extends HookConsumerWidget {
  const MyPayslipsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(userIdProvider);
    final name = ref.watch(profileProvider)?.displayName ?? 'Tutor';
    final data = useAsyncData(() => loadMyPayslips(uid!, name), keys: [uid], enabled: uid != null);

    Widget body;
    if (data.error != null && isMissingSchema(data.error)) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: SetupNeededState(migration: payrollMigration, feature: 'Payslips', onRetry: data.refetch));
    } else if (data.data == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: data.error != null ? ErrorState(error: data.error, onRetry: data.refetch) : const SkeletonList());
    } else {
      final list = data.data!;
      body = RefreshIndicator(
        onRefresh: data.refresh,
        child: ListView.builder(
          padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
          itemCount: list.isEmpty ? 1 : list.length,
          itemBuilder: (context, i) {
            if (list.isEmpty) {
              return EmptyState(
                title: 'No payslips yet',
                description: 'Your payslip appears here once the centre approves the month\'s payroll.',
                icon: Icon(LucideIcons.receipt, size: 26, color: c.mutedForeground),
              );
            }
            final p = list[i];
            final l = p.line;
            return Padding(
              padding: const EdgeInsets.only(bottom: Spacing.sm),
              child: ListRow(
                title: '${monthNames[p.run.month - 1]} ${p.run.year}',
                subtitle: '${l.classes} classes · ${hoursLabel(l.minutes)}${l.paid && l.paidOn != null ? ' · paid ${formatDisplayDate(l.paidOn)}' : ''}',
                left: Icon(LucideIcons.fileText, size: 20, color: c.mutedForeground),
                badge: AppBadge(label: l.paid ? 'Paid' : 'Approved', tone: l.paid ? BadgeTone.success : BadgeTone.info),
                right: AppText(formatRupees(l.net), variant: TextVariant.subheading),
                onTap: () => openPayslip(context, PayslipData(tutorName: name, month: p.run.month, year: p.run.year, runStatus: p.run.status, line: l)),
              ),
            );
          },
        ),
      );
    }
    return Scaffold(appBar: stackAppBar(context, ref, 'My payslips'), body: body);
  }
}
