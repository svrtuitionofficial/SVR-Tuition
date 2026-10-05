/// Admin "Fee Plans" (route /admin/fee-plans): monthly fee per batch (effective from a month), per-student custom fees
/// and concessions, and the due-day / late-fee rules. Families' dues use: student override > batch plans > the old
/// "last paid amount" rule, then the late fee after the due day + grace days (lib/lib/fee_engine.dart).
library;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../lib/fee_engine.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../ui/ui.dart';
import '../components/paged_select.dart' show selectAll;
import 'fee_plans_sheets.dart';
import 'fee_plans_view.dart';

const feeMigration = '20261006_fee_automation.sql';

class FeePlansScreen extends HookConsumerWidget {
  const FeePlansScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final d = useAsyncData<FeeAdminData>(loadFeeAdmin, keys: const []);
    // Students + all active enrollments for the add-concession picker: loaded once, on first use.
    final picker = useRef<({List<FeeStudent> students, Map<String, List<FeeEnrollment>> enrollments})?>(null);
    final loadingPicker = useState(false);

    Future<void> openBatch(FeeBatch b) async {
      final data = d.data;
      if (data == null) return;
      final saved = await showBatchPlanSheet(context, batch: b, plans: [for (final p in data.plans) if (p.batchId == b.id) p]);
      if (saved == true) d.refetch();
    }

    Future<void> openOverride([FeeOverride? editing]) async {
      final data = d.data;
      if (data == null || loadingPicker.value) return;
      if (picker.value == null) {
        loadingPicker.value = true;
        try {
          final students = await selectAll((from, to) => supabase.from('profiles').select('id, full_name, email').eq('role', 'student').eq('is_active', true).order('full_name').order('id').range(from, to));
          final enrollRows = await selectAll((from, to) => supabase.from('enrollments').select('student_id, batch_id, enrolled_at').eq('is_active', true).order('id').range(from, to));
          final byStudent = <String, List<FeeEnrollment>>{};
          for (final r in enrollRows) {
            (byStudent['${r['student_id']}'] ??= []).add(FeeEnrollment.fromJson(r, data.rules));
          }
          picker.value = (students: [for (final s in students) FeeStudent('${s['id']}', '${s['full_name'] ?? s['email'] ?? 'Student'}')], enrollments: byStudent);
        } catch (e) {
          toast.error(errorMessage(e, 'Could not load students'));
          return;
        } finally {
          if (context.mounted) loadingPicker.value = false;
        }
      }
      if (!context.mounted) return;
      final p = picker.value!;
      final saved = await showOverrideSheet(
        context,
        students: p.students,
        planBaseOf: (sid, ym) => FeeSchedule(plans: data.plans, enrollments: p.enrollments[sid] ?? data.enrollments[sid] ?? const []).planTotal(ym),
        editing: editing,
        studentName: editing == null ? null : data.names[editing.studentId],
      );
      if (saved == true) d.refetch();
    }

    Future<bool> saveRules(FeeRules r) async {
      try {
        await supabase.from('fee_rules').upsert({'id': true, ...r.toJson(), 'updated_by': supabase.auth.currentUser?.id}, onConflict: 'id');
        toast.success('Fee rules saved', r.describe());
        d.refetch();
        return true;
      } catch (e) {
        toast.error(errorMessage(e, 'Could not save the rules'));
        return false;
      }
    }

    final missing = d.error != null && isMissingSchema(d.error);
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Fee Plans'),
      body: AppScreen(
        onRefresh: d.refresh,
        refreshing: d.refreshing,
        child: missing
            ? SetupNeededState(migration: feeMigration, feature: 'Fee plans', onRetry: d.refetch)
            : d.data == null
                ? (d.error != null ? ErrorState(error: d.error, onRetry: d.refetch) : const SkeletonList(count: 4, lines: 2))
                : FeePlansBody(data: d.data!, onBatch: openBatch, onOverride: openOverride, onSaveRules: saveRules, loadingPicker: loadingPicker.value),
      ),
    );
  }
}
