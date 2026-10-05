import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/date_utils.dart';
import '../../lib/haptics.dart';
import '../../models/models.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'notify.dart';

typedef RosterEntry = ({String id, String name});

/// Roster entries with no submission row for the homework, roster order kept.
List<RosterEntry> notSubmitted(List<RosterEntry> roster, Iterable<String> submittedIds) {
  final done = submittedIds.toSet();
  return [for (final s in roster) if (!done.contains(s.id)) s];
}

/// "Not submitted" follow-up: exact list (read on open), one-tap reminder to all of them (+ linked parents).
class HomeworkFollowUpSheet extends HookConsumerWidget {
  final Homework homework;
  final List<RosterEntry> roster;
  const HomeworkFollowUpSheet({super.key, required this.homework, required this.roster});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final includeParents = useState(true);
    final sending = useState(false);

    final pending = useAsyncData<List<RosterEntry>>(
      () async {
        final subs = await supabase.from('homework_submissions').select('student_id').eq('homework_id', homework.id);
        return notSubmitted(roster, subs.map((s) => (s['student_id'] ?? '').toString()));
      },
      keys: [homework.id],
      refetchOnFocus: false,
    );
    final list = pending.data ?? const <RosterEntry>[];

    Future<void> remindAll() async {
      if (list.isEmpty || sending.value) return;
      sending.value = true;
      final due = homework.dueDate == null || homework.dueDate!.length < 10 ? null : formatDisplayDate(homework.dueDate!.substring(0, 10));
      try {
        final reached = await notifyStudents(
          [for (final s in list) s.id],
          {
            'title': 'Homework reminder: ${homework.title}',
            'message': 'Please submit "${homework.title}"${due != null ? ' (due $due)' : ''}.',
            'type': 'homework',
            'priority': 'high',
            'relatedId': homework.id,
          },
          includeParents: includeParents.value,
        );
        haptics.successPattern();
        toast.success('Reminder sent', '${list.length} student${list.length == 1 ? '' : 's'}${includeParents.value ? ' + parents' : ''} · $reached notified');
        if (context.mounted) Navigator.of(context).pop();
      } catch (e) {
        toast.error('Could not send reminder', errorMessage(e));
      } finally {
        if (context.mounted) sending.value = false;
      }
    }

    return PopScope(
      canPop: !sending.value,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: pending.loading && pending.data == null
                ? const SkeletonList(count: 3)
                : pending.error != null && pending.data == null
                    ? ErrorState(error: pending.error, onRetry: pending.refetch)
                    : list.isEmpty
                        ? const EmptyState(title: 'Everyone has submitted')
                        : ListView.builder(
                            shrinkWrap: true,
                            itemCount: list.length,
                            addAutomaticKeepAlives: false,
                            itemBuilder: (_, i) => Container(
                              key: ValueKey(list[i].id),
                              padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
                              child: Row(
                                spacing: Spacing.sm,
                                children: [
                                  Icon(LucideIcons.userX, size: 16, color: c.mutedForeground),
                                  Expanded(child: AppText(list[i].name, variant: TextVariant.label, maxLines: 1)),
                                ],
                              ),
                            ),
                          ),
          ),
          if (list.isNotEmpty) ...[
            MergeSemantics(
              child: Row(
                children: [
                  const Expanded(child: AppText('Also notify linked parents', variant: TextVariant.label)),
                  Switch.adaptive(value: includeParents.value, onChanged: sending.value ? null : (v) => includeParents.value = v),
                ],
              ),
            ),
            AppButton(
              title: sending.value ? 'Sending…' : 'Remind all ${list.length}',
              onPressed: remindAll,
              loading: sending.value,
              disabled: sending.value,
              icon: const Icon(LucideIcons.bellRing, size: 16, color: Palette.white),
              fullWidth: true,
            ),
          ],
        ],
      ),
    );
  }
}
