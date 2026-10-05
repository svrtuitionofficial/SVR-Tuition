import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/api.dart' show errorMessage;
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../lib/share.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../tutor/notify.dart';
import 'learning_data.dart';
import 'learning_logic.dart';
import 'mock_compose_screen.dart';
import 'mock_models.dart';
import 'mock_result_screen.dart';

enum _RowStatus { submitted, writing, notStarted }

/// Tutor view of one mock: per-student results with rank, live attempts, reminders, CSV, edit, delete.
class MockTutorDetailScreen extends HookConsumerWidget {
  final TutorMock mock;
  const MockTutorDetailScreen({super.key, required this.mock});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider);
    final role = ref.watch(roleProvider);
    final m = mock;
    final data = useAsyncData<List<TutorMockRow>>(
      () async => [for (final r in (await supabase.rpc('mock_tutor_results', params: {'p_quiz_id': m.id}) as List? ?? const [])) TutorMockRow.fromJson(Map<String, dynamic>.from(r as Map))],
      keys: [m.id],
    );
    final busy = useState(false);
    final rows = data.data ?? const <TutorMockRow>[];
    final now = DateTime.now();
    _RowStatus statusOf(TutorMockRow r) => r.submittedAt != null ? _RowStatus.submitted : r.startedAt != null ? _RowStatus.writing : _RowStatus.notStarted;
    final submittedScores = [for (final r in rows) if (r.submittedAt != null && r.score != null) r.score!];
    final notStarted = [for (final r in rows) if (statusOf(r) == _RowStatus.notStarted) r];
    final closed = mockWindow(now, m.opensAt, m.closesAt) == MockWindow.closed;

    Future<void> remind() async {
      if (notStarted.isEmpty) return;
      final ok = await confirm(context, 'Send a reminder to ${notStarted.length} student${notStarted.length == 1 ? '' : 's'} who haven\'t started?', title: 'Remind', confirmLabel: 'Send');
      if (!ok) return;
      busy.value = true;
      try {
        await notifyStudents([for (final r in notStarted) r.studentId], {
          'title': 'Mock test: ${m.title}',
          'message': '${m.questionCount} Qs · ${m.durationMinutes} min${m.closesAt == null ? '' : ' · closes ${mockWhen(m.closesAt)}'}',
          'type': 'test',
          'priority': 'high',
          'relatedId': m.id,
          'link': '/student/mock-tests',
        });
        toast.success('Reminded ${notStarted.length} student${notStarted.length == 1 ? '' : 's'}');
      } catch (e) {
        toast.error('Could not send reminders', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    Future<void> shareCsv() async {
      final csv = toCsv(
        ['Rank', 'Student', 'Score', 'Max', 'Correct', 'Wrong', 'Skipped', 'Status', 'Submitted'],
        [
          for (final r in rows)
            [
              r.submittedAt != null && r.score != null ? standingOf(r.score!, submittedScores)!.rank : '',
              r.name,
              r.score == null ? '' : fmtNum(r.score!),
              fmtNum(m.maxScore),
              r.correct ?? '',
              r.wrong ?? '',
              r.unattempted ?? '',
              switch (statusOf(r)) { _RowStatus.submitted => r.auto ? 'Auto-submitted' : 'Submitted', _RowStatus.writing => 'Writing', _RowStatus.notStarted => 'Not started' },
              mockWhen(r.submittedAt),
            ],
        ],
      );
      await shareTextFile(csv, '${m.title}-results.csv', 'text/csv');
    }

    Future<void> edit() async {
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => MockComposeScreen(editId: m.id)));
      if (saved == true && context.mounted) Navigator.of(context).pop();
    }

    Future<void> delete() async {
      final ok = await confirm(
        context,
        'Delete "${m.title}"${m.started > 0 ? ' and ${m.started} attempt${m.started == 1 ? '' : 's'}' : ''}? Marks already recorded stay in Results.',
        destructive: true,
        confirmLabel: 'Delete',
      );
      if (!ok) return;
      busy.value = true;
      try {
        await supabase.rpc('mock_delete_test', params: {'p_id': m.id});
        if (!context.mounted) return;
        toast.success('Mock test deleted');
        Navigator.of(context).pop();
      } catch (e) {
        if (context.mounted) toast.error('Could not delete', errorMessage(e));
      } finally {
        if (context.mounted) busy.value = false;
      }
    }

    final canDelete = role == UserRole.admin || m.createdBy == uid;
    final avg = submittedScores.isEmpty ? null : submittedScores.reduce((a, b) => a + b) / submittedScores.length;
    final top = submittedScores.isEmpty ? null : submittedScores.reduce((a, b) => a > b ? a : b);

    return Scaffold(
      backgroundColor: c.background,
      appBar: stackAppBar(context, ref, m.title, actions: [
        AppIconButton(label: 'Edit', onPressed: busy.value ? null : edit, icon: Icon(LucideIcons.squarePen, size: 20, color: c.foreground)),
        if (canDelete) AppIconButton(label: 'Delete', onPressed: busy.value ? null : delete, icon: Icon(LucideIcons.trash2, size: 20, color: c.destructive)),
      ]),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            AppText(
              '${m.batchName} · ${m.questionCount} Qs · ${m.durationMinutes} min · ${fmtNum(m.maxScore)} marks${m.negative > 0 ? ' · −${fmtNum(m.negative)} per wrong' : ''}${m.shuffle ? ' · shuffled' : ''}',
              variant: TextVariant.small,
              tone: TextTone.muted,
            ),
            AppText(
              m.opensAt == null && m.closesAt == null ? 'Open any time' : '${m.opensAt == null ? 'Open now' : 'Opens ${mockWhen(m.opensAt)}'}${m.closesAt == null ? '' : ' · closes ${mockWhen(m.closesAt)}'}',
              variant: TextVariant.small,
              tone: closed ? TextTone.muted : TextTone.primary,
            ),
            if (data.error != null && data.data == null)
              isMissingSchema(data.error) ? SetupNeededState(migration: kLearningMigration, feature: 'Mock tests', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch)
            else if (data.data == null)
              const SkeletonList(count: 5)
            else ...[
              StatGrid(children: [
                StatTile(label: 'Submitted', value: '${submittedScores.length}/${rows.length}', icon: Icon(LucideIcons.circleCheck, size: 18, color: Palette.emerald[600])),
                StatTile(label: 'Average', value: avg == null ? '—' : fmtNum(double.parse(avg.toStringAsFixed(1))), sub: 'of ${fmtNum(m.maxScore)}', icon: Icon(LucideIcons.users, size: 18, color: c.primary)),
                StatTile(label: 'Top score', value: top == null ? '—' : fmtNum(top), icon: Icon(LucideIcons.crown, size: 18, color: Palette.violet[600])),
              ]),
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(child: AppButton(title: 'CSV', variant: ButtonVariant.outline, onPressed: rows.isEmpty ? null : shareCsv, icon: Icon(LucideIcons.download, size: 16, color: c.foreground))),
                  Expanded(
                    child: AppButton(
                      title: 'Remind ${notStarted.isEmpty ? '' : notStarted.length}',
                      variant: ButtonVariant.outline,
                      onPressed: notStarted.isEmpty || closed || busy.value ? null : remind,
                      icon: Icon(LucideIcons.bellRing, size: 16, color: c.foreground),
                    ),
                  ),
                ],
              ),
              if (rows.isEmpty) const EmptyState(title: 'No students assigned'),
              for (final r in rows)
                ListRow(
                  key: ValueKey(r.studentId),
                  title: r.name,
                  subtitle: switch (statusOf(r)) {
                    _RowStatus.submitted => '${r.auto ? 'Auto-submitted' : 'Submitted'} ${mockWhen(r.submittedAt)} · ${r.correct ?? 0}✓ ${r.wrong ?? 0}✗ ${r.unattempted ?? 0} skipped',
                    _RowStatus.writing => 'Writing now · ends ${mockWhen(r.deadlineAt)}',
                    _RowStatus.notStarted => closed ? 'Did not attempt' : 'Not started',
                  },
                  left: SizedBox(
                    width: 36,
                    child: AppText(
                      r.submittedAt != null && r.score != null ? '#${standingOf(r.score!, submittedScores)!.rank}' : '–',
                      variant: TextVariant.label,
                      color: c.mutedForeground,
                    ),
                  ),
                  right: r.submittedAt != null && r.score != null
                      ? AppText('${fmtNum(r.score!)}/${fmtNum(m.maxScore)}', variant: TextVariant.subheading)
                      : AppBadge(label: statusOf(r) == _RowStatus.writing ? 'Writing' : 'Pending', tone: statusOf(r) == _RowStatus.writing ? BadgeTone.warning : BadgeTone.neutral),
                  onTap: r.submittedAt == null ? null : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MockResultScreen(quizId: m.id, studentId: r.studentId))),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
