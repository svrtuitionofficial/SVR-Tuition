import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_paged_query.dart';
import '../../hooks/use_layout.dart';
import '../../lib/device_profile.dart';
import '../../lib/haptics.dart';
import '../../models/attendance.dart';
import '../../models/enums.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'attendance/attendance_data.dart';
import 'attendance/month_grid.dart';

// Intl formatting is the slowest call; each date is formatted once per process, not once per row per render.
final _dateLabels = <String, String>{};
String _dateLabel(String date) => _dateLabels[date] ??= DateFormat('EEE, MMM d, y').format(DateTime.tryParse(date) ?? DateTime.now());

class _Row {
  final Attendance att;
  final String batchName;
  const _Row(this.att, this.batchName);
  Map<String, dynamic> toJson() => {...att.raw, 'batch_name': batchName};
  factory _Row.fromJson(Map<String, dynamic> j) => _Row(Attendance.fromJson(j), (j['batch_name'] ?? 'General Batch').toString());

  /// A network row with the `batch:batches(name)` embed.
  factory _Row.fromRow(Map<String, dynamic> r) {
    final name = (r['batch'] is Map ? (r['batch'] as Map)['name'] : null) as String?;
    return _Row(Attendance.fromJson(r), name?.isNotEmpty == true ? name! : 'General Batch');
  }
}

class _Stats {
  final int total, present, absent, late;
  const _Stats({this.total = 0, this.present = 0, this.absent = 0, this.late = 0});
  Map<String, dynamic> toJson() => {'total': total, 'present': present, 'absent': absent, 'late': late};
  factory _Stats.fromJson(Map<String, dynamic> j) => _Stats(total: (j['total'] as num?)?.toInt() ?? 0, present: (j['present'] as num?)?.toInt() ?? 0, absent: (j['absent'] as num?)?.toInt() ?? 0, late: (j['late'] as num?)?.toInt() ?? 0);
}

// Rates come from whole-history HEAD counts (same numbers as the dashboard tile); the log itself pages from the
// server, newest first, with the batch name embedded instead of a second round trip for batches.
Future<_Stats> _loadStats(String uid) async {
  final n = await loadAttendanceCounts(uid);
  return _Stats(total: n.total, present: n.present, absent: n.absent, late: n.late);
}

Future<List<_Row>> _loadPage(String uid, AttendanceStatus? status, PageRequest<_Row> page) async {
  final rows = await withLateMinutes((late) {
    var q = supabase.from('attendance').select('id, student_id, batch_id, date, status, notes, created_at$late, batch:batches(name)').eq('student_id', uid);
    if (status != null) q = q.eq('status', status.name);
    return q.order('date', ascending: false).order('id').range(page.from, page.to);
  });
  return rows.map(_Row.fromRow).toList();
}

({Color color, IconData icon}) _status(AttendanceStatus s) => switch (s) {
      AttendanceStatus.present => (color: Palette.emerald[600]!, icon: LucideIcons.check),
      AttendanceStatus.late => (color: Palette.amber[600]!, icon: LucideIcons.clock),
      AttendanceStatus.absent => (color: Palette.rose[600]!, icon: LucideIcons.x),
    };

class _DonutPainter extends CustomPainter {
  final double rate;
  final Color color, track;
  const _DonutPainter(this.rate, this.color, this.track);

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 10.0;
    final r = (size.width - stroke) / 2;
    final center = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(center, r, Paint()..color = track..style = PaintingStyle.stroke..strokeWidth = stroke);
    final sweep = 2 * math.pi * (rate.clamp(0, 100) / 100);
    if (sweep > 0) {
      canvas.drawArc(Rect.fromCircle(center: center, radius: r), -math.pi / 2, sweep, false, Paint()..color = color..style = PaintingStyle.stroke..strokeWidth = stroke..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.rate != rate || old.color != color || old.track != track;
}

class _Donut extends HookConsumerWidget {
  final int rate;
  final Color color;
  const _Donut({required this.rate, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final displayRate = useCountUp(rate, duration: 700);
    // The count-up repaints the arc ~40 times; keep that on its own layer.
    return SizedBox(
      width: 96,
      height: 96,
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _DonutPainter(displayRate.toDouble(), color, c.muted),
          child: Center(child: AppText('$displayRate%', variant: TextVariant.heading, color: color, fontWeight: FontWeight.w800)),
        ),
      ),
    );
  }
}

class _AnimatedTile extends HookConsumerWidget {
  final String label;
  final int value;
  final Color color;
  const _AnimatedTile({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final animated = useCountUp(value, duration: 600);
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: isDark ? c.card : color.withValues(alpha: 0x14 / 255),
        border: Border.all(color: color.withValues(alpha: 0x44 / 255)),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        children: [
          AppText('$animated', variant: TextVariant.title, color: color, fontWeight: FontWeight.w800),
          AppText(label, variant: TextVariant.small, tone: TextTone.muted),
        ],
      ),
    );
  }
}

sealed class _Entry {}

class _SectionHead extends _Entry {
  final String title;
  final int count;
  _SectionHead(this.title, this.count);
}

class _Item extends _Entry {
  final _Row row;
  _Item(this.row);
}

class StudentAttendanceScreen extends HookConsumerWidget {
  const StudentAttendanceScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final perf = ref.watch(perfProvider);
    final layout = useLayout();
    final uid = ref.watch(profileProvider.select((p) => p!.id));
    final status = useState<AttendanceStatus?>(null); // null = 'all' (server-side filter)
    final statsQ = useAsyncData<_Stats>(
      () => _loadStats(uid),
      cacheKey: 'student-attendance-stats:$uid',
      keys: [uid],
      encode: (v) => v.toJson(),
      decode: (j) => _Stats.fromJson(Map<String, dynamic>.from(j as Map)),
    );
    final paged = usePagedQuery<_Row>(
      (page) => _loadPage(uid, status.value, page),
      cacheKey: 'student-attendance-log:$uid:${status.value?.name ?? 'all'}',
      keys: [uid, status.value],
      idOf: (r) => r.att.id,
      decodeItem: (j) => _Row.fromJson(Map<String, dynamic>.from(j as Map)),
      encodeItem: (r) => r.toJson(),
    );
    final search = useState('');
    final stats = statsQ.data ?? const _Stats();
    final noSessions = stats.total == 0;
    final rate = noSessions ? 0 : (((stats.present + stats.late) / stats.total) * 100).round();
    final good = rate >= 75;
    final accent = noSessions
        ? Palette.slate[500]!
        : good
            ? Palette.emerald[600]!
            : Palette.amber[600]!;

    final entries = useMemoized(() {
      final q = search.value.trim().toLowerCase();
      final rows = paged.items.where((r) => q.isEmpty || r.batchName.toLowerCase().contains(q) || r.att.date.contains(q) || r.att.status.name.contains(q));
      final groups = <String, List<_Row>>{};
      for (final r in rows) {
        (groups[r.batchName] ??= []).add(r);
      }
      final out = <_Entry>[];
      for (final e in groups.entries) {
        out.add(_SectionHead(e.key, e.value.length));
        out.addAll(e.value.map(_Item.new));
      }
      return out;
    }, [paged.items, search.value]);

    final pills = <({AttendanceStatus? v, String label, Color color})>[
      (v: null, label: 'All (${stats.total})', color: Palette.slate[800]!),
      (v: AttendanceStatus.present, label: 'Present', color: Palette.emerald[600]!),
      if (stats.late > 0) (v: AttendanceStatus.late, label: 'Late', color: Palette.amber[600]!),
      if (stats.absent > 0) (v: AttendanceStatus.absent, label: 'Absent', color: Palette.rose[600]!),
    ];
    final tiles = [
      (label: 'Total', value: stats.total, color: Palette.slate[500]!),
      (label: 'Present', value: stats.present, color: Palette.emerald[600]!),
      (label: 'Late', value: stats.late, color: Palette.amber[600]!),
      (label: 'Absent', value: stats.absent, color: Palette.rose[600]!),
    ];

    Widget dot(Color color) => Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle));

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Reveal(
          child: Container(
            padding: const EdgeInsets.all(Spacing.xl),
            decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.xxl), boxShadow: perf.shadows ? Shadows.card : null),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Row(spacing: Spacing.sm, children: [dot(accent), const Flexible(child: AppText('ACADEMIC ATTENDANCE', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1, style: TextStyle(letterSpacing: 1.5, fontWeight: FontWeight.w700)))]),
                const AppText('Attendance Records', variant: TextVariant.title, fontWeight: FontWeight.w800),
                Padding(
                  padding: const EdgeInsets.only(top: Spacing.md),
                  child: Row(
                    spacing: Spacing.lg,
                    children: [
                      _Donut(rate: rate, color: accent),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText(
                              noSessions
                                  ? 'No sessions yet'
                                  : good
                                      ? 'Good Standing'
                                      : 'Needs Attention',
                              variant: TextVariant.heading,
                              color: accent,
                              fontWeight: FontWeight.w800,
                            ),
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: AppText(
                                noSessions ? 'Attendance appears once your first class is marked' : '${stats.present} of ${stats.total} sessions recorded',
                                variant: TextVariant.caption,
                                tone: TextTone.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        Reveal(
          delay: 50,
          child: LayoutBuilder(
            builder: (context, box) {
              // flexBasis 22% + grow, minWidth 72: four across; two-up on 320 dp phones where 72 dp cannot hold "Present".
              final cols = layout.isSmall ? 2 : 4;
              final w = math.max(72.0, (box.maxWidth - (cols - 1) * Spacing.sm) / cols);
              return Wrap(
                spacing: Spacing.sm,
                runSpacing: Spacing.sm,
                children: [for (final t in tiles) SizedBox(width: w, child: _AnimatedTile(label: t.label, value: t.value, color: t.color))],
              );
            },
          ),
        ),
        // Read-only month calendar (own month-bounded query, cached per month).
        Reveal(delay: 75, child: StudentAttendanceMonthCard(uid: uid)),
        Reveal(
          delay: 100,
          child: AppInput(
            placeholder: 'Search dates or subjects...',
            value: search.value,
            onChanged: (v) => search.value = v,
            left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground),
            right: search.value.isNotEmpty
                ? Semantics(
                    button: true,
                    label: 'Clear search',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => search.value = '',
                      // RN hitSlop={8}
                      child: Padding(padding: const EdgeInsets.all(8), child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
                    ),
                  )
                : null,
          ),
        ),
        Reveal(
          delay: 140,
          child: Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [
              for (final p in pills)
                Semantics(
                  selected: status.value == p.v,
                  child: Tap(
                    onTap: () {
                      haptics.lightClick();
                      status.value = p.v;
                    },
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: status.value == p.v ? p.color : c.muted, borderRadius: BorderRadius.circular(Radii.full)),
                      child: AppText(p.label, variant: TextVariant.small, color: status.value == p.v ? Palette.white : c.mutedForeground, fontWeight: FontWeight.w600),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );

    final Widget? empty = entries.isNotEmpty
        ? null
        : paged.loading && paged.isEmpty
            ? const SkeletonAttendance()
            : paged.error != null && paged.isEmpty
                ? ErrorState(error: paged.error, onRetry: paged.refetch)
                : search.value.isNotEmpty || status.value != null
                    ? EmptyState(
                        title: 'No attendance logs found matching criteria.',
                        action: () {
                          search.value = '';
                          status.value = null;
                        },
                        actionLabel: 'Show all records',
                      )
                    : EmptyState(
                        title: 'No attendance logs found matching criteria.',
                        description: 'Your record starts once a tutor marks your first class. Check when your next class is.',
                        action: () => context.push('/student/calendar'),
                        actionLabel: 'Open calendar',
                      );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Attendance'),
      body: AppScreen(
        scroll: false,
        padded: false,
        child: RefreshIndicator(
          onRefresh: () => Future.wait([statsQ.refresh(), paged.refresh()]),
          color: c.primary,
          backgroundColor: c.card,
          child: ListView.builder(
            padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.lg + MediaQuery.paddingOf(context).bottom),
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
            addAutomaticKeepAlives: false,
            itemCount: 1 + (empty != null ? 1 : entries.length + 1),
            itemBuilder: (context, i) {
              if (i == 0) return header;
              if (empty != null) return Padding(padding: const EdgeInsets.only(top: Spacing.sm), child: empty);
              if (i > entries.length) return PagedFooter(data: paged);
              final e = entries[i - 1];
              return Padding(
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: switch (e) {
                  _SectionHead(:final title, :final count) => Padding(
                      padding: const EdgeInsets.only(top: Spacing.md),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          dot(c.primary),
                          Expanded(child: AppText(title, variant: TextVariant.label, fontWeight: FontWeight.w700)),
                          AppText('$count logs', variant: TextVariant.small, tone: TextTone.muted),
                        ],
                      ),
                    ),
                  _Item(:final row) => () {
                      final s = _status(row.att.status);
                      return RepaintBoundary(
                        key: ValueKey(row.att.id),
                        child: Container(
                        padding: const EdgeInsets.all(Spacing.md),
                        decoration: BoxDecoration(color: c.card, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg), boxShadow: perf.shadows ? Shadows.card : null),
                        child: Row(
                          spacing: Spacing.md,
                          children: [
                            Container(width: 40, height: 40, decoration: BoxDecoration(color: s.color.withValues(alpha: 0x22 / 255), borderRadius: BorderRadius.circular(Radii.md)), child: Center(child: Icon(s.icon, size: 18, color: s.color))),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppText(_dateLabel(row.att.date), variant: TextVariant.subheading, fontWeight: FontWeight.w700, maxLines: 2),
                                  AppText(row.batchName, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                                  if ((row.att.lateMinutes ?? 0) > 0 && row.att.lateLabel != null)
                                    AppText(row.att.lateLabel!, variant: TextVariant.small, color: s.color, fontWeight: FontWeight.w700, maxLines: 1),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(color: s.color.withValues(alpha: 0x22 / 255), borderRadius: BorderRadius.circular(Radii.full)),
                              child: AppText(row.att.status.name.toUpperCase(), variant: TextVariant.small, color: s.color, fontWeight: FontWeight.w700, maxLines: 1, style: const TextStyle(letterSpacing: 0.6)),
                            ),
                          ],
                        ),
                        ),
                      );
                    }(),
                },
              );
            },
          ),
        ),
      ),
    );
  }
}
