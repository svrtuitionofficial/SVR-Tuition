import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart' hide AsyncData;
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/confirm.dart';
import '../../models/profile.dart' show UserRole;
import '../../shell/role_shell.dart' show stackAppBar;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import '../learning/learning_data.dart';
import '../learning/learning_logic.dart';
import '../learning/mock_attempt_screen.dart';
import '../learning/mock_compose_screen.dart';
import '../learning/mock_models.dart';
import '../learning/mock_result_screen.dart';
import '../learning/mock_tutor_detail_screen.dart';

/// S7 Mock Tests — /student/mock-tests (list + attempt + result) and /tutor/mock-tests (create, schedule, results).
class MockTestsScreen extends HookConsumerWidget {
  const MockTestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final role = ref.watch(roleProvider);
    final staff = role == UserRole.tutor || role == UserRole.admin;
    return staff ? const _TutorMocks() : const _StudentMocks();
  }
}

/// Re-evaluates statuses every 30 s while the list is open (live → closed, in progress → time up).
DateTime _useTicker() {
  final now = useState(DateTime.now());
  useEffect(() {
    final t = Timer.periodic(const Duration(seconds: 30), (_) => now.value = DateTime.now());
    return t.cancel;
  }, const []);
  return now.value;
}

// =====================================================================================================================
// Student
// =====================================================================================================================

class _StudentMocks extends HookConsumerWidget {
  const _StudentMocks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.read(toastProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final data = useAsyncData<List<StudentMock>>(
      () async => [for (final r in (await supabase.rpc('mock_student_list') as List? ?? const [])) StudentMock.fromJson(Map<String, dynamic>.from(r as Map))],
      cacheKey: 'mock-student-list:$uid',
      keys: [uid],
      encode: (l) => [for (final m in l) m.toJson()],
      decode: (j) => [for (final m in j as List) StudentMock.fromJson(Map<String, dynamic>.from(m as Map))],
    );
    final now = _useTicker();
    // Server clock skew from the last fetch, so a wrong phone clock can't show a test as open early.
    final skew = data.data?.firstOrNull?.serverNow?.difference(DateTime.now()) ?? Duration.zero;
    final serverNow = now.add(skew);

    Future<void> open(StudentMock m) async {
      final st = m.statusAt(serverNow);
      switch (st) {
        case StudentMockStatus.upcoming:
          toast.info('Not open yet', 'Opens ${mockWhen(m.opensAt)}');
          return;
        case StudentMockStatus.missed:
          toast.info('Window closed', 'This mock test closed ${mockWhen(m.closesAt)}.');
          return;
        case StudentMockStatus.submitted:
        case StudentMockStatus.timeUp:
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MockResultScreen(quizId: m.id)));
        case StudentMockStatus.live:
          final ok = await confirm(
            context,
            '${m.questionCount} questions · ${m.durationMinutes} min${m.negative > 0 ? ' · −${fmtNum(m.negative)} per wrong answer' : ''}.\n\nThe timer starts now and keeps running even if you close the app. Answers save automatically.',
            title: 'Start "${m.title}"?',
            confirmLabel: 'Start',
          );
          if (!ok || !context.mounted) return;
          await Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => MockAttemptScreen(quizId: m.id)));
        case StudentMockStatus.inProgress:
          await Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => MockAttemptScreen(quizId: m.id)));
      }
      if (context.mounted) await data.refetch();
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Mock Tests'),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Builder(builder: (_) {
          if (data.error != null && data.data == null) {
            return isMissingSchema(data.error)
                ? SetupNeededState(migration: kLearningMigration, feature: 'Mock tests', onRetry: data.refetch)
                : ErrorState(error: data.error, onRetry: data.refetch);
          }
          if (data.data == null) return const SkeletonList(count: 4);
          return StudentMockListView(mocks: data.data!, now: serverNow, onOpen: open);
        }),
      ),
    );
  }
}

class StudentMockListView extends ConsumerWidget {
  final List<StudentMock> mocks;
  final DateTime now;
  final ValueChanged<StudentMock> onOpen;
  const StudentMockListView({super.key, required this.mocks, required this.now, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    if (mocks.isEmpty) {
      return EmptyState(title: 'No mock tests yet', description: 'Your tutors\' scheduled mock tests will appear here.', icon: Icon(LucideIcons.timer, size: 26, color: c.mutedForeground));
    }
    int rank(StudentMockStatus s) => switch (s) {
          StudentMockStatus.inProgress => 0,
          StudentMockStatus.timeUp => 1,
          StudentMockStatus.live => 2,
          StudentMockStatus.upcoming => 3,
          StudentMockStatus.submitted => 4,
          StudentMockStatus.missed => 5,
        };
    final sorted = [...mocks]..sort((a, b) => rank(a.statusAt(now)).compareTo(rank(b.statusAt(now))));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [for (final m in sorted) _StudentMockCard(key: ValueKey(m.id), mock: m, status: m.statusAt(now), now: now, onTap: () => onOpen(m))],
    );
  }
}

class _StudentMockCard extends ConsumerWidget {
  final StudentMock mock;
  final StudentMockStatus status;
  final DateTime now;
  final VoidCallback onTap;
  const _StudentMockCard({super.key, required this.mock, required this.status, required this.now, required this.onTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final m = mock;
    final (String label, BadgeTone tone, String? detail) = switch (status) {
      StudentMockStatus.inProgress => ('In progress', BadgeTone.warning, '${formatCountdown(m.deadlineAt!.difference(now).inSeconds)} left — tap to resume'),
      StudentMockStatus.timeUp => ('Time up', BadgeTone.info, 'Tap to see your result'),
      StudentMockStatus.live => ('Open now', BadgeTone.success, m.closesAt == null ? 'No closing time' : 'Closes ${mockWhen(m.closesAt)}'),
      StudentMockStatus.upcoming => ('Upcoming', BadgeTone.neutral, 'Opens ${mockWhen(m.opensAt)}'),
      StudentMockStatus.submitted => ('Submitted', BadgeTone.primary, m.score == null ? null : 'Score ${fmtNum(m.score!)}/${fmtNum(m.maxScore)}'),
      StudentMockStatus.missed => ('Missed', BadgeTone.destructive, 'Closed ${mockWhen(m.closesAt)}'),
    };
    return AppCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(m.title, variant: TextVariant.subheading, maxLines: 2, overflow: TextOverflow.ellipsis),
                    AppText(m.batchName, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
              AppBadge(label: label, tone: tone),
            ],
          ),
          Wrap(
            spacing: Spacing.md,
            runSpacing: 4,
            children: [
              _Meta(icon: LucideIcons.listChecks, text: '${m.questionCount} Qs'),
              _Meta(icon: LucideIcons.timer, text: '${m.durationMinutes} min'),
              _Meta(icon: LucideIcons.target, text: '${fmtNum(m.maxScore)} marks'),
              if (m.negative > 0) _Meta(icon: LucideIcons.circleMinus, text: '−${fmtNum(m.negative)} per wrong'),
            ],
          ),
          if (detail != null) AppText(detail, variant: TextVariant.small, color: status == StudentMockStatus.inProgress ? Palette.amber[700] : c.mutedForeground),
        ],
      ),
    );
  }
}

class _Meta extends ConsumerWidget {
  final IconData icon;
  final String text;
  const _Meta({required this.icon, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [Icon(icon, size: 13, color: c.mutedForeground), AppText(text, variant: TextVariant.small, tone: TextTone.muted)],
    );
  }
}

// =====================================================================================================================
// Tutor / admin
// =====================================================================================================================

class _TutorMocks extends HookConsumerWidget {
  const _TutorMocks();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(userIdProvider) ?? '';
    final data = useAsyncData<List<TutorMock>>(
      () async => [for (final r in (await supabase.rpc('mock_tutor_list') as List? ?? const [])) TutorMock.fromJson(Map<String, dynamic>.from(r as Map))],
      cacheKey: 'mock-tutor-list:$uid',
      keys: [uid],
      encode: (l) => [for (final m in l) m.toJson()],
      decode: (j) => [for (final m in j as List) TutorMock.fromJson(Map<String, dynamic>.from(m as Map))],
    );
    final now = _useTicker();

    Future<void> create() async {
      final created = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const MockComposeScreen()));
      if (created == true && context.mounted) await data.refetch();
    }

    Future<void> open(TutorMock m) async {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MockTutorDetailScreen(mock: m)));
      if (context.mounted) await data.refetch();
    }

    final missing = data.error != null && data.data == null && isMissingSchema(data.error);
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Mock Tests', actions: [
        if (!missing) AppIconButton(label: 'New mock test', onPressed: create, icon: Icon(LucideIcons.plus, size: 22, color: c.foreground)),
      ]),
      body: AppScreen(
        onRefresh: data.refresh,
        refreshing: data.refreshing,
        child: Builder(builder: (_) {
          if (data.error != null && data.data == null) {
            return missing ? SetupNeededState(migration: kLearningMigration, feature: 'Mock tests', onRetry: data.refetch) : ErrorState(error: data.error, onRetry: data.refetch);
          }
          if (data.data == null) return const SkeletonList(count: 4);
          return TutorMockListView(mocks: data.data!, now: now, onOpen: open, onCreate: create);
        }),
      ),
    );
  }
}

class TutorMockListView extends ConsumerWidget {
  final List<TutorMock> mocks;
  final DateTime now;
  final ValueChanged<TutorMock> onOpen;
  final VoidCallback onCreate;
  const TutorMockListView({super.key, required this.mocks, required this.now, required this.onOpen, required this.onCreate});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        AppButton(title: 'New mock test', onPressed: onCreate, icon: const Icon(LucideIcons.plus, size: 18, color: Palette.white), fullWidth: true),
        if (mocks.isEmpty)
          EmptyState(
            title: 'No mock tests yet',
            description: 'Build a timed, sectioned test with negative marking from your question bank, a pasted paper or AI papers.',
            icon: Icon(LucideIcons.timer, size: 26, color: c.mutedForeground),
          ),
        for (final m in mocks)
          AppCard(
            key: ValueKey(m.id),
            onTap: () => onOpen(m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: Spacing.sm,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          AppText(m.title, variant: TextVariant.subheading, maxLines: 2, overflow: TextOverflow.ellipsis),
                          AppText('${m.batchName} · ${m.questionCount} Qs · ${m.durationMinutes} min${m.negative > 0 ? ' · −${fmtNum(m.negative)}' : ''}', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    switch (mockWindow(now, m.opensAt, m.closesAt)) {
                      MockWindow.upcoming => const AppBadge(label: 'Scheduled', tone: BadgeTone.neutral),
                      MockWindow.live => const AppBadge(label: 'Live', tone: BadgeTone.success),
                      MockWindow.closed => const AppBadge(label: 'Closed', tone: BadgeTone.primary),
                    },
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    AppBadge(label: '${m.submitted}/${m.assigned} submitted', tone: BadgeTone.neutral, icon: Icon(LucideIcons.users, size: 11, color: c.mutedForeground)),
                    if (m.started > m.submitted) AppBadge(label: '${m.started - m.submitted} writing', tone: BadgeTone.warning),
                    if (m.avgScore != null) AppBadge(label: 'Avg ${fmtNum(double.parse(m.avgScore!.toStringAsFixed(1)))}', tone: BadgeTone.info),
                    if (m.topScore != null) AppBadge(label: 'Top ${fmtNum(m.topScore!)}/${fmtNum(m.maxScore)}', tone: BadgeTone.success),
                  ],
                ),
                AppText(
                  m.opensAt == null && m.closesAt == null
                      ? 'Open any time'
                      : '${m.opensAt == null ? 'Open now' : 'Opens ${mockWhen(m.opensAt)}'}${m.closesAt == null ? '' : ' · closes ${mockWhen(m.closesAt)}'}',
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
