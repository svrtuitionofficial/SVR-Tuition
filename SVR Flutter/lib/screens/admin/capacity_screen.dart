import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/admin_scope.dart';
import '../../core/supabase.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_layout.dart';
import '../../lib/haptics.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'components/paged_select.dart';

// ---------------------------------------------------------------------------------------------------
// Pure schedule parsing / bucketing (tested in test/capacity_heatmap_test.dart).
// ---------------------------------------------------------------------------------------------------

const capacityDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _dayKeys = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

/// `batches.capacity` default (schema: `capacity INTEGER DEFAULT 30`); also used for null / non-positive values.
const defaultBatchCapacity = 30;

/// 'monday' / 'Mon' / 'TUE' → 0..6 (Mon = 0); anything else → null.
int? parseScheduleDay(Object? v) {
  final s = v?.toString().trim().toLowerCase() ?? '';
  return s.length < 3 ? null : switch (_dayKeys.indexOf(s.substring(0, 3))) { -1 => null, final i => i };
}

final _timeRe = RegExp(r'(\d{1,2})(?::(\d{2}))?\s*(?:([ap])\.?\s*m\b\.?)?', caseSensitive: false);

/// Start hour (0..23) of a schedule time such as '16:00-17:30', '4:30 PM - 6 PM' or '4pm'. A bare number
/// without ':' or am/pm is not a time; unparseable → null (the "Unscheduled" row).
int? parseScheduleStartHour(Object? time) {
  if (time is! String) return null;
  for (final m in _timeRe.allMatches(time)) {
    final meridiem = m[3]?.toLowerCase();
    if (m[2] == null && meridiem == null) continue;
    var h = int.parse(m[1]!);
    if (m[2] != null && int.parse(m[2]!) > 59) return null;
    if (meridiem != null) {
      if (h < 1 || h > 12) return null;
      h = h % 12 + (meridiem == 'p' ? 12 : 0);
    }
    return h <= 23 ? h : null;
  }
  return null;
}

/// Row label: 16 → '4 PM', 0 → '12 AM', null → 'Unscheduled'.
String capacityHourLabel(int? h) => h == null ? 'Unscheduled' : '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'AM' : 'PM'}';

class CapacityBatch {
  final String id, name, subject;
  final int capacity, enrolled;
  /// Mon = 0 … Sun = 6, sorted, unique.
  final List<int> days;
  /// Start hour bucket; null when the schedule time cannot be parsed.
  final int? hour;
  const CapacityBatch({required this.id, required this.name, required this.subject, required this.capacity, required this.enrolled, this.days = const [], this.hour});

  /// A `batches` row (`schedule` jsonb `{days: [...], time: '16:00-17:30'}`) plus its active enrollment count.
  factory CapacityBatch.fromRow(Map<String, dynamic> row, int enrolled) {
    final s = row['schedule'];
    final days = s is Map && s['days'] is List ? ((s['days'] as List).map(parseScheduleDay).whereType<int>().toSet().toList()..sort()) : <int>[];
    final cap = (row['capacity'] as num?)?.toInt();
    return CapacityBatch(
      id: (row['id'] as String?) ?? '',
      name: (row['name'] as String?) ?? '',
      subject: (row['subject'] as String?) ?? '',
      capacity: cap == null || cap <= 0 ? defaultBatchCapacity : cap,
      enrolled: enrolled,
      days: days,
      hour: s is Map ? parseScheduleStartHour(s['time']) : null,
    );
  }

  factory CapacityBatch.fromJson(Map<String, dynamic> j) => CapacityBatch(
        id: j['id'] as String,
        name: (j['name'] as String?) ?? '',
        subject: (j['subject'] as String?) ?? '',
        capacity: (j['capacity'] as num?)?.toInt() ?? defaultBatchCapacity,
        enrolled: (j['enrolled'] as num?)?.toInt() ?? 0,
        days: [for (final d in (j['days'] as List?) ?? const []) (d as num).toInt()],
        hour: (j['hour'] as num?)?.toInt(),
      );
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'subject': subject, 'capacity': capacity, 'enrolled': enrolled, 'days': days, 'hour': hour};

  double get fill => enrolled / capacity;
}

/// Seats summed over a group of batches (a heatmap cell, the whole centre).
({int enrolled, int capacity, double fill}) capacityTotals(Iterable<CapacityBatch> batches) {
  var e = 0, c = 0;
  for (final b in batches) {
    e += b.enrolled;
    c += b.capacity;
  }
  return (enrolled: e, capacity: c, fill: c == 0 ? 0 : e / c);
}

class CapacityGrid {
  /// Hour rows ascending, then null ('Unscheduled') when any batch has days but no parseable time.
  final List<int?> rows;
  /// (hour, day) → batches meeting then.
  final Map<(int?, int), List<CapacityBatch>> cells;
  /// Batches with no class days at all: they cannot sit in a day column.
  final List<CapacityBatch> unplaced;
  const CapacityGrid({required this.rows, required this.cells, required this.unplaced});

  List<CapacityBatch> at(int? hour, int day) => cells[(hour, day)] ?? const [];
}

CapacityGrid buildCapacityGrid(List<CapacityBatch> batches) {
  final cells = <(int?, int), List<CapacityBatch>>{};
  final unplaced = <CapacityBatch>[];
  for (final b in batches) {
    if (b.days.isEmpty) {
      unplaced.add(b);
      continue;
    }
    for (final d in b.days) {
      (cells[(b.hour, d)] ??= []).add(b);
    }
  }
  final hours = {for (final k in cells.keys) k.$1}.whereType<int>().toList()..sort();
  return CapacityGrid(rows: [...hours, if (cells.keys.any((k) => k.$1 == null)) null], cells: cells, unplaced: unplaced);
}

/// 'Over 90% full' (fullest first) and 'Under 40% full' (emptiest first).
({List<CapacityBatch> over, List<CapacityBatch> under}) rankCapacity(List<CapacityBatch> batches) => (
      over: batches.where((b) => b.fill >= 0.9).toList()..sort((a, b) => b.fill.compareTo(a.fill)),
      under: batches.where((b) => b.fill < 0.4).toList()..sort((a, b) => a.fill.compareTo(b.fill)),
    );

// ---------------------------------------------------------------------------------------------------
// Data: two requests in one parallel round, no per-batch lookups.
// ---------------------------------------------------------------------------------------------------

Future<List<CapacityBatch>> _load() async {
  // ponytail: counts come from one `batch_id` column of active enrollments (paged); a grouped RPC is the
  // upgrade if enrollments reach tens of thousands.
  final res = await Future.wait([
    supabase.from('batches').select('id, name, subject, capacity, schedule').eq('is_active', true).order('name', ascending: true),
    selectAll((f, t) => supabase.from('enrollments').select('batch_id').eq('is_active', true).order('id').range(f, t)),
  ]);
  final counts = <String, int>{};
  for (final r in res[1]) {
    counts.update(r['batch_id'] as String, (v) => v + 1, ifAbsent: () => 1);
  }
  return [for (final r in res[0]) CapacityBatch.fromRow(r, counts[r['id']] ?? 0)];
}

const _tabular = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// Heat colour by fill: blue (<40 %), emerald, amber (≥75 %), red (≥90 %).
Color capacityFillColor(double fill) => fill >= 0.9
    ? Palette.red[500]!
    : fill >= 0.75
        ? Palette.amber[500]!
        : fill >= 0.4
            ? Palette.emerald[500]!
            : Palette.blue[500]!;

String _pct(double f) => '${(f * 100).round()}%';

// ---------------------------------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------------------------------

class AdminCapacityScreen extends HookConsumerWidget {
  const AdminCapacityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final layout = useLayout();
    final scope = ref.watch(adminScopeProvider);
    final canBatches = adminCanOpen(scope, '/admin/batches');
    final data = useAsyncData<List<CapacityBatch>>(
      _load,
      cacheKey: 'admin-capacity',
      decode: (j) => [for (final e in j as List) CapacityBatch.fromJson(Map<String, dynamic>.from(e as Map))],
      encode: (v) => [for (final b in v) b.toJson()],
    );
    final batches = data.data;
    final grid = useMemoized(() => buildCapacityGrid(batches ?? const []), [batches]);
    final ranks = useMemoized(() => rankCapacity(batches ?? const []), [batches]);
    final totals = useMemoized(() => capacityTotals(batches ?? const []), [batches]);

    void openRoster(String id) => context.push('/admin/batches/$id/enrollments');

    void openList(String title, List<CapacityBatch> list) {
      haptics.selection();
      final t = capacityTotals(list);
      showAppSheet<void>(
        context,
        title: title,
        subtitle: '${list.length} batch${list.length == 1 ? '' : 'es'} · ${t.enrolled}/${t.capacity} seats · ${_pct(t.fill)}',
        builder: (sheet) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final b in list)
              CapacityBatchRow(
                key: ValueKey(b.id),
                batch: b,
                onOpen: canBatches
                    ? () {
                        Navigator.of(sheet).pop();
                        openRoster(b.id);
                      }
                    : null,
              ),
          ],
        ),
      );
    }

    void openBatches() {
      haptics.selection();
      context.go('/admin/batches');
    }

    Widget rankCard(String title, String empty, List<CapacityBatch> list, String suggestion, String actionLabel, IconData actionIcon) => AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              CardHeader(title: '$title (${list.length})'),
              if (list.isEmpty)
                AppText(empty, variant: TextVariant.caption, tone: TextTone.muted)
              else ...[
                for (final b in list) CapacityBatchRow(key: ValueKey(b.id), batch: b, suggestion: suggestion, onOpen: canBatches ? () => openRoster(b.id) : null),
                if (canBatches)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.sm),
                    child: AppButton(title: actionLabel, variant: ButtonVariant.outline, fullWidth: true, icon: Icon(actionIcon, size: 16, color: c.foreground), onPressed: openBatches),
                  ),
              ],
            ],
          ),
        );

    Widget body;
    if (data.loading && batches == null) {
      body = const SkeletonList(count: 4);
    } else if (data.error != null && batches == null) {
      body = ErrorState(error: data.error, onRetry: data.refetch);
    } else if (batches == null || batches.isEmpty) {
      body = EmptyState(
        title: 'No active batches',
        description: 'Batch capacity shows here once a batch is active.',
        icon: Icon(LucideIcons.grid3x3, size: 26, color: c.mutedForeground),
        action: canBatches ? () => context.go('/admin/batches') : null,
        actionLabel: canBatches ? 'Open Batches' : null,
      );
    } else {
      final over = rankCard('Over 90% full', 'No batch is above 90% full.', ranks.over, 'Nearly full: open a new batch for this slot, or raise its capacity', 'Open a new batch', LucideIcons.calendarPlus);
      final under = rankCard('Under 40% full', 'Every batch is at least 40% full.', ranks.under, 'Mostly empty: merge it with another batch, or promote it', 'Merge or edit batches', LucideIcons.merge);
      final byFill = [...batches]..sort((a, b) => b.fill.compareTo(a.fill));
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          StatGrid(
            children: [
              StatTile(label: 'Active batches', value: batches.length, color: Palette.indigo[600], onTap: canBatches ? openBatches : null),
              StatTile(label: 'Seats filled', value: '${totals.enrolled}/${totals.capacity}', color: Palette.emerald[600], onTap: () => openList('All batches, fullest first', byFill)),
              StatTile(label: 'Overall fill', value: _pct(totals.fill), color: capacityFillColor(totals.fill), onTap: () => openList('All batches, fullest first', byFill)),
              StatTile(
                label: 'Over 90% full',
                value: ranks.over.length,
                color: Palette.red[600],
                onTap: ranks.over.isEmpty ? null : () => openList('Over 90% full', ranks.over),
              ),
            ],
          ),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: Spacing.sm,
              children: [
                const CardHeader(title: 'Weekly heatmap', subtitle: 'Seats filled per time slot. Tap a slot to see its batches.'),
                if (grid.rows.isEmpty)
                  const AppText('No batch has class days set yet.', variant: TextVariant.caption, tone: TextTone.muted)
                else
                  CapacityHeatmap(grid: grid, onCell: (hour, day, list) => openList('${capacityDays[day]} · ${capacityHourLabel(hour)}', list)),
                const _Legend(),
                if (grid.unplaced.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: AppButton(
                      title: '${grid.unplaced.length} without class days',
                      variant: ButtonVariant.ghost,
                      size: ButtonSize.sm,
                      icon: Icon(LucideIcons.calendarX, size: 14, color: c.primary),
                      onPressed: () => openList('No class days set', grid.unplaced),
                    ),
                  ),
              ],
            ),
          ),
          if (layout.isWide)
            Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: Spacing.md, children: [Expanded(child: over), Expanded(child: under)])
          else ...[
            over,
            under,
          ],
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Batch Capacity'),
      body: AppScreen(
        refreshing: data.refreshing,
        onRefresh: data.refresh,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.md,
          children: [
            const AppText('Fill rate of every active batch by weekday and start time.', variant: TextVariant.caption, tone: TextTone.muted),
            body,
          ],
        ),
      ),
    );
  }
}

/// Days across, hour slots down. Fits the width when 7 × 52 dp cells do, otherwise scrolls sideways.
class CapacityHeatmap extends ConsumerWidget {
  final CapacityGrid grid;
  final void Function(int? hour, int day, List<CapacityBatch> batches) onCell;
  const CapacityHeatmap({super.key, required this.grid, required this.onCell});

  static const _labelW = 64.0, _minCell = 52.0, _cellH = 52.0, _gap = 4.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, box) {
          final fits = box.maxWidth >= _labelW + 7 * _minCell;
          final cellW = fits ? (box.maxWidth - _labelW) / 7 : _minCell;
          Widget label(String s, {Alignment align = Alignment.centerLeft}) => FittedBox(fit: BoxFit.scaleDown, alignment: align, child: AppText(s, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1));
          final table = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const SizedBox(width: _labelW),
                  for (final d in capacityDays) SizedBox(width: cellW, height: 24, child: label(d, align: Alignment.center)),
                ],
              ),
              for (final hour in grid.rows)
                Row(
                  children: [
                    SizedBox(width: _labelW, height: _cellH + _gap, child: label(capacityHourLabel(hour))),
                    for (var day = 0; day < 7; day++)
                      SizedBox(
                        width: cellW,
                        height: _cellH + _gap,
                        child: Padding(padding: const EdgeInsets.all(_gap / 2), child: _cell(c, isDark, hour, day, grid.at(hour, day))),
                      ),
                  ],
                ),
            ],
          );
          return fits ? table : SingleChildScrollView(scrollDirection: Axis.horizontal, child: SizedBox(width: _labelW + 7 * _minCell, child: table));
        },
      ),
    );
  }

  Widget _cell(ThemeColors c, bool isDark, int? hour, int day, List<CapacityBatch> list) {
    final radius = BorderRadius.circular(Radii.md);
    if (list.isEmpty) {
      return Semantics(
        label: '${capacityDays[day]} ${capacityHourLabel(hour)}: no batches',
        child: DecoratedBox(
          decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: c.border)),
          child: const Center(child: AppText('–', variant: TextVariant.small, tone: TextTone.muted)),
        ),
      );
    }
    final t = capacityTotals(list);
    final tint = capacityFillColor(t.fill);
    return Semantics(
      button: true,
      label: '${capacityDays[day]} ${capacityHourLabel(hour)}: ${t.enrolled} of ${t.capacity} seats filled',
      excludeSemantics: true,
      child: Material(
        color: tint.withValues(alpha: (isDark ? 0.2 : 0.12) + 0.45 * t.fill.clamp(0, 1)),
        shape: RoundedRectangleBorder(borderRadius: radius, side: BorderSide(color: tint.withValues(alpha: 0.5))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => onCell(hour, day, list),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppText('${t.enrolled}/${t.capacity}', variant: TextVariant.label, style: _tabular),
                  AppText(_pct(t.fill), variant: TextVariant.small, tone: TextTone.muted, style: _tabular),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: Spacing.md,
        runSpacing: Spacing.xs,
        children: [
          for (final (label, f) in const [('< 40%', 0.0), ('40–74%', 0.5), ('75–89%', 0.8), ('≥ 90%', 0.95)])
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: capacityFillColor(f), borderRadius: BorderRadius.circular(Radii.full))),
                AppText(label, variant: TextVariant.small, tone: TextTone.muted),
              ],
            ),
        ],
      );
}

/// One batch with its fill bar; optional suggestion line and roster link.
class CapacityBatchRow extends ConsumerWidget {
  final CapacityBatch batch;
  final String? suggestion;
  final VoidCallback? onOpen;
  const CapacityBatchRow({super.key, required this.batch, this.suggestion, this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final tint = capacityFillColor(batch.fill);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
      child: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                AppText(batch.name, variant: TextVariant.label, maxLines: 2),
                AppText(
                  '${batch.subject.isEmpty ? '' : '${batch.subject} · '}${batch.enrolled}/${batch.capacity} seats · ${_pct(batch.fill)}',
                  variant: TextVariant.small,
                  tone: TextTone.muted,
                  style: _tabular,
                  maxLines: 2,
                ),
                ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.full),
                  child: SizedBox(
                    height: 6,
                    child: ColoredBox(
                      color: c.muted,
                      child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: batch.fill.clamp(0, 1).toDouble(), child: ColoredBox(color: tint)),
                    ),
                  ),
                ),
                if (suggestion != null) AppText(suggestion!, variant: TextVariant.small, color: tint, maxLines: 2),
              ],
            ),
          ),
          if (onOpen != null)
            AppIconButton(
              label: 'Open ${batch.name} roster',
              size: 44,
              onPressed: onOpen,
              icon: Icon(LucideIcons.chevronRight, size: 18, color: c.mutedForeground),
            ),
        ],
      ),
    );
  }
}
