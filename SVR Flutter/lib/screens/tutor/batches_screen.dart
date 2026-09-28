import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/announcements/announce_sheet.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../lib/churn_risk.dart';
import '../../models/batch.dart';
import '../../navigation/router.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

typedef _Row = Map<String, dynamic>;

class BatchWithCount {
  final Batch batch;
  final int studentCount;
  final List<String> studentIds;
  const BatchWithCount({required this.batch, required this.studentCount, required this.studentIds});
  Map<String, dynamic> toJson() => {...batch.toJson(), 'student_count': studentCount, 'student_ids': studentIds};
  factory BatchWithCount.fromJson(Map<String, dynamic> j) => BatchWithCount(
        batch: Batch.fromJson(j),
        studentCount: (j['student_count'] as num?)?.toInt() ?? 0,
        studentIds: ((j['student_ids'] as List?) ?? const []).map((e) => e.toString()).toList(),
      );
}

class RiskRow {
  final StudentRisk risk;
  final String name;
  const RiskRow(this.risk, this.name);
  Map<String, dynamic> toJson() => {'studentId': risk.studentId, 'flags': risk.flags.map((f) => f.name).toList(), 'reasons': risk.reasons, 'name': name};
  factory RiskRow.fromJson(Map<String, dynamic> j) => RiskRow(
        StudentRisk(
          studentId: (j['studentId'] ?? '').toString(),
          flags: ((j['flags'] as List?) ?? const []).map((f) => RiskFlag.values.where((v) => v.name == f).firstOrNull).whereType<RiskFlag>().toList(),
          reasons: ((j['reasons'] as List?) ?? const []).map((e) => e.toString()).toList(),
        ),
        (j['name'] ?? 'Student').toString(),
      );
}

String _scheduleLabel(Object? schedule) {
  final s = schedule is Map ? schedule : const {};
  final days = (s['days'] is List ? s['days'] as List : const []).map((d) {
    final str = d.toString();
    return str.isEmpty ? str : str[0].toUpperCase() + str.substring(1);
  }).join(', ');
  final time = s['time'];
  return '${days.isNotEmpty ? days : 'Days TBD'} • ${time is String && time.isNotEmpty ? time : 'Time TBD'}';
}

/// Port of `src/screens/tutor/BatchesScreen.tsx`.
class TutorBatchesScreen extends HookConsumerWidget {
  const TutorBatchesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));

    final q = useAsyncData<List<BatchWithCount>>(
      () async {
        final links = await supabase.from('batch_tutors').select('batch_id, is_primary').eq('tutor_id', uid);
        final ids = links.map((l) => (l['batch_id'] ?? '').toString()).toList();
        if (ids.isEmpty) return <BatchWithCount>[];
        final results = await Future.wait<List<_Row>>([
          supabase.from('batches').select('id, name, subject, description, schedule, is_active').inFilter('id', ids).order('name'),
          supabase.from('enrollments').select('batch_id, student_id').inFilter('batch_id', ids).eq('is_active', true).catchError((_) => <_Row>[]),
        ]);
        final batches = results[0], enr = results[1];
        final roster = <String, List<String>>{};
        for (final e in enr) {
          (roster[(e['batch_id'] ?? '').toString()] ??= []).add((e['student_id'] ?? '').toString());
        }
        return [for (final b in batches) BatchWithCount(batch: Batch.fromJson(b), studentCount: roster[b['id']]?.length ?? 0, studentIds: roster[b['id']] ?? const [])];
      },
      cacheKey: 'tutor-batches:$uid',
      keys: [uid],
      encode: (list) => list.map((b) => b.toJson()).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => BatchWithCount.fromJson(Map<String, dynamic>.from(m))).toList(),
    );
    final data = q.data;

    // Dropout radar for this tutor's students; loads after the roster so batch cards paint first.
    final allIds = useMemoized(() => (data ?? const <BatchWithCount>[]).expand((b) => b.studentIds).toSet().toList()..sort(), [data]);
    final risk = useAsyncData<List<RiskRow>>(
      () async {
        final risks = await loadChurnRisk(allIds);
        final ids = risks.map((r) => r.studentId).toList();
        final profs = ids.isNotEmpty ? await supabase.from('profiles').select('id, full_name, email').inFilter('id', ids).catchError((_) => <_Row>[]) : const <_Row>[];
        final names = {for (final p in profs) (p['id'] ?? '').toString(): ((p['full_name'] as String?)?.isNotEmpty == true ? p['full_name'] as String : (p['email'] ?? '').toString())};
        return [for (final r in risks) RiskRow(r, names[r.studentId] ?? 'Student')];
      },
      cacheKey: 'tutor-risk:$uid',
      keys: [allIds.join(',')],
      enabled: allIds.isNotEmpty,
      // Six-plus reads over 6 weeks of data: refresh on open, pull-to-refresh or a roster change, not every app resume.
      refetchOnFocus: false,
      encode: (list) => list.map((r) => r.toJson()).toList(),
      decode: (j) => (j as List).whereType<Map>().map((m) => RiskRow.fromJson(Map<String, dynamic>.from(m))).toList(),
    );

    // Risk rows per batch, computed once per data change (not a list scan per card per build).
    final atRiskByBatch = useMemoized(() {
      final risks = risk.data ?? const <RiskRow>[];
      if (risks.isEmpty) return const <String, List<RiskRow>>{};
      return {
        for (final item in data ?? const <BatchWithCount>[])
          item.batch.id: () {
            final ids = item.studentIds.toSet();
            return [for (final r in risks) if (ids.contains(r.risk.studentId)) r];
          }(),
      };
    }, [data, risk.data]);

    return Scaffold(
      appBar: stackAppBar(context, ref, 'My Batches'),
      body: AppScreen(
        onRefresh: () async {
          await q.refresh();
          await risk.refresh();
        },
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [AppText('My Batches', variant: TextVariant.title), AppText('Batches assigned to you for teaching', variant: TextVariant.caption, tone: TextTone.muted)]),
            if (data != null && data.isNotEmpty)
              Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [
                  AppButton(title: 'My Students', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => context.push('/tutor/students'), icon: Icon(LucideIcons.users, size: 16, color: c.foreground)),
                  AppButton(title: 'Announcements', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => context.push('/tutor/announcements'), icon: Icon(LucideIcons.bellRing, size: 16, color: c.foreground)),
                ],
              ),
            if (q.loading && data == null)
              const SkeletonList(count: 3)
            else if (q.error != null && data == null)
              ErrorState(error: q.error, onRetry: q.refetch)
            else if (data == null || data.isEmpty)
              EmptyState(
                title: 'No batches assigned yet',
                description: 'Contact admin to get assigned to batches',
                icon: Icon(LucideIcons.calendar, size: 26, color: c.mutedForeground),
                action: () => context.pushShared('contact'),
                actionLabel: 'Contact admin',
              )
            else
              for (final item in data)
                TutorBatchCard(
                  key: ValueKey(item.batch.id),
                  item: item,
                  atRisk: atRiskByBatch[item.batch.id] ?? const [],
                  onAttendance: () => context.push(Uri(path: '/tutor/attendance', queryParameters: {'batchId': item.batch.id}).toString()),
                  // Students and their linked parents' email; the sheet validates, sends and reports.
                  onMessage: () => showAnnounceSheet(context, recipients: ['batch:${item.batch.id}'], audienceLabel: item.batch.name, title: 'Announcement: ${item.batch.name}', type: 'class'),
                  onStudents: () => context.push(Uri(path: '/tutor/students', queryParameters: {'batchId': item.batch.id}).toString()),
                  onRegister: () => context.push(Uri(path: '/tutor/attendance-register', queryParameters: {'batchId': item.batch.id}).toString()),
                  onChat: (r) => context.push(Uri(path: '/tutor/chat/${r.risk.studentId}', queryParameters: {'name': r.name}).toString()),
                ),
          ],
        ),
      ),
    );
  }
}

/// One batch card with its dropout-radar block (public so it can be pumped in layout tests).
class TutorBatchCard extends ConsumerWidget {
  final BatchWithCount item;
  final List<RiskRow> atRisk;
  final VoidCallback onAttendance;
  final VoidCallback onMessage;
  final ValueChanged<RiskRow> onChat;
  /// Roster of this batch in My Students, and its monthly attendance register.
  final VoidCallback? onStudents;
  final VoidCallback? onRegister;
  const TutorBatchCard({super.key, required this.item, required this.atRisk, required this.onAttendance, required this.onMessage, required this.onChat, this.onStudents, this.onRegister});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final b = item.batch;
    Widget row(List<Widget> children, {double top = 4}) => Padding(padding: EdgeInsets.only(top: top), child: Row(spacing: Spacing.sm, children: children));
    return RepaintBoundary(
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              spacing: Spacing.sm,
              children: [
                Expanded(child: AppText(b.name, variant: TextVariant.heading, maxLines: 1)),
                // Attendance only loads active batches; without this badge the disabled buttons look broken.
                if (!b.isActive) const AppBadge(label: 'Inactive', tone: BadgeTone.neutral),
              ],
            ),
            AppText(b.subject, variant: TextVariant.caption, tone: TextTone.primary),
            if ((b.description ?? '').isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: AppText(b.description!, variant: TextVariant.caption, tone: TextTone.muted)),
            row([Icon(LucideIcons.users, size: 16, color: c.mutedForeground), Flexible(child: AppText('${item.studentCount} students', variant: TextVariant.caption))], top: Spacing.md),
            row([Icon(LucideIcons.calendar, size: 16, color: c.mutedForeground), Expanded(child: AppText(_scheduleLabel(b.schedule), variant: TextVariant.caption))]),
            if (atRisk.isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: Spacing.md),
                padding: const EdgeInsets.all(Spacing.sm),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : Palette.amber[50],
                  border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!),
                  borderRadius: BorderRadius.circular(Radii.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 4,
                  children: [
                    Row(spacing: Spacing.sm, children: [
                      Icon(LucideIcons.triangleAlert, size: 14, color: Palette.amber[600]),
                      Expanded(child: AppText('${atRisk.length} student${atRisk.length == 1 ? '' : 's'} may need mentoring', variant: TextVariant.label, color: isDark ? Palette.amber[400] : Palette.amber[700])),
                    ]),
                    for (final r in atRisk.take(5))
                      Tap(
                        onTap: () => onChat(r),
                        scale: 1,
                        semanticsLabel: 'Message ${r.name}',
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            spacing: Spacing.sm,
                            children: [
                              // AppBadge does not truncate; scale a long name's pill down instead of overflowing the row.
                              ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
                                child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: AppBadge(label: r.name, tone: r.risk.flags.length >= 2 ? BadgeTone.destructive : BadgeTone.warning)),
                              ),
                              Expanded(child: AppText(r.risk.reasons.join(' · '), variant: TextVariant.small, tone: TextTone.muted, maxLines: 2)),
                              Icon(LucideIcons.chevronRight, size: 14, color: c.mutedForeground),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            // Wrap, not Row: two labelled buttons do not fit side by side at 320 dp × 1.6 text scale.
            Padding(
              padding: const EdgeInsets.only(top: Spacing.md),
              child: LayoutBuilder(
                builder: (context, box) {
                  final twoUp = box.maxWidth >= 300;
                  final w = twoUp ? (box.maxWidth - Spacing.sm) / 2 : box.maxWidth;
                  return Wrap(
                    spacing: Spacing.sm,
                    runSpacing: Spacing.sm,
                    children: [
                      SizedBox(width: w, child: AppButton(title: 'Mark Attendance', size: ButtonSize.sm, onPressed: onAttendance, disabled: !b.isActive, icon: const Icon(LucideIcons.clipboardCheck, size: 16, color: Palette.white))),
                      SizedBox(width: w, child: AppButton(title: 'Message Batch', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onMessage, disabled: !b.isActive, icon: Icon(LucideIcons.megaphone, size: 16, color: c.foreground))),
                      if (onStudents != null) SizedBox(width: w, child: AppButton(title: 'Students', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onStudents, icon: Icon(LucideIcons.users, size: 16, color: c.foreground))),
                      if (onRegister != null) SizedBox(width: w, child: AppButton(title: 'Register', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: onRegister, icon: Icon(LucideIcons.table, size: 16, color: c.foreground))),
                    ],
                  );
                },
              ),
            ),
            Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: AppText('Batch ID: ${b.id.length > 8 ? b.id.substring(0, 8) : b.id}', variant: TextVariant.small, tone: TextTone.muted)),
          ],
        ),
      ),
    );
  }
}
