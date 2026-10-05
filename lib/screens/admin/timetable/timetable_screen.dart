import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/supabase.dart';
import '../../../hooks/use_async_data.dart';
import '../../../hooks/use_layout.dart';
import '../../../lib/date_utils.dart' show addDaysIST, formatDisplayDate, getTodayIST;
import '../../../lib/holidays.dart';
import '../../../shell/role_shell.dart' show stackAppBar;
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../batches_screen.dart' show kWeekdays;
import '../components/paged_select.dart' show idChunks, selectAll;
import 'holidays_screen.dart';
import 'timetable_logic.dart';
import 'timetable_sheets.dart';

const timetableMigration = '20261006_admin_control.sql';

class Room {
  final String id, name;
  final int? capacity;
  const Room(this.id, this.name, this.capacity);
}

class TimetableData {
  final List<TtBatch> batches;
  final List<Room> rooms;
  final Map<String, String> tutorNames;
  final List<Holiday> holidays; // next 60 days
  /// False until the admin-control migration runs (no rooms / holidays tables yet).
  final bool ready;
  const TimetableData({this.batches = const [], this.rooms = const [], this.tutorNames = const {}, this.holidays = const [], this.ready = true});

  Map<String, int?> get roomCapacity => {for (final r in rooms) r.id: r.capacity};
  Map<String, String> get roomNames => {for (final r in rooms) r.id: r.name};
  List<Clash> get clashes => detectClashes(batches, roomCapacity: roomCapacity);
}

Future<TimetableData> loadTimetable() async {
  var ready = true;
  List<Map<String, dynamic>> batchRows;
  try {
    batchRows = await selectAll((f, t) => supabase.from('batches').select('id, name, subject, schedule, capacity, room_id').eq('is_active', true).order('name').range(f, t));
  } catch (e) {
    if (!isMissingSchema(e)) rethrow;
    ready = false;
    batchRows = await selectAll((f, t) => supabase.from('batches').select('id, name, subject, schedule, capacity').eq('is_active', true).order('name').range(f, t));
  }
  final ids = [for (final b in batchRows) '${b['id']}'];
  final links = <Map<String, dynamic>>[];
  final seats = <String, int>{};
  for (final chunk in idChunks(ids)) {
    links.addAll(await supabase.from('batch_tutors').select('batch_id, tutor_id').inFilter('batch_id', chunk));
    final enr = await selectAll((f, t) => supabase.from('enrollments').select('batch_id').eq('is_active', true).inFilter('batch_id', chunk).order('id').range(f, t));
    for (final e in enr) {
      seats['${e['batch_id']}'] = (seats['${e['batch_id']}'] ?? 0) + 1;
    }
  }
  final tutorsOf = <String, List<String>>{};
  for (final l in links) {
    (tutorsOf['${l['batch_id']}'] ??= []).add('${l['tutor_id']}');
  }
  final names = <String, String>{};
  for (final chunk in idChunks({for (final l in links) '${l['tutor_id']}'}.toList())) {
    for (final p in await supabase.from('profiles').select('id, full_name, email').inFilter('id', chunk)) {
      final n = '${p['full_name'] ?? ''}'.trim();
      names['${p['id']}'] = n.isNotEmpty ? n : '${p['email'] ?? 'Tutor'}';
    }
  }
  var rooms = <Room>[];
  var holidays = <Holiday>[];
  if (ready) {
    try {
      rooms = [
        for (final r in await supabase.from('rooms').select('id, name, capacity').eq('is_active', true).order('name').limit(200))
          Room('${r['id']}', '${r['name']}', (r['capacity'] as num?)?.toInt()),
      ];
      holidays = [
        for (final h in await supabase.from('holidays').select('id, date, name, applies_to, batch_ids, notified_at').gte('date', getTodayIST()).lte('date', addDaysIST(60)).order('date').limit(50))
          Holiday.fromJson(h),
      ];
    } catch (e) {
      if (!isMissingSchema(e)) rethrow;
      ready = false;
    }
  }
  return TimetableData(
    batches: [for (final b in batchRows) TtBatch.fromRow(b, tutorIds: tutorsOf['${b['id']}'] ?? const [], students: seats['${b['id']}'] ?? 0)],
    rooms: rooms,
    tutorNames: names,
    holidays: holidays,
    ready: ready,
  );
}

const _batchColors = [Palette.blue, Palette.emerald, Palette.violet, Palette.amber, Palette.rose, Palette.cyan, Palette.indigo, Palette.orange, Palette.teal, Palette.purple];

/// Stable colour per batch id.
Color batchColor(String id) => _batchColors[id.codeUnits.fold<int>(7, (h, c) => (h * 31 + c) & 0x7fffffff) % _batchColors.length][600]!;

String _dayShort(String d) => '${d[0].toUpperCase()}${d.substring(1, 3)}';

String clashText(Clash c, TimetableData d) {
  final names = [for (final id in c.batchIds) d.batches.where((b) => b.id == id).firstOrNull?.name ?? 'Batch'];
  final when = c.day == null ? '' : '${_dayShort(c.day!)} ${minTo12h(c.startMin ?? 0)}–${minTo12h(c.endMin ?? 0)}';
  return switch (c.kind) {
    ClashKind.tutor => '${d.tutorNames[c.tutorId] ?? 'A tutor'} teaches ${names.join(' and ')} at the same time · $when',
    ClashKind.room => '${names.join(' and ')} share ${d.roomNames[c.roomId] ?? 'a room'} · $when',
    ClashKind.capacity => () {
        final b = d.batches.where((x) => x.id == c.batchIds.first).firstOrNull;
        return '${names.first} has ${b?.students ?? 0} students; ${d.roomNames[c.roomId] ?? 'its room'} seats ${d.roomCapacity[c.roomId] ?? 0}';
      }(),
  };
}

/// Admin › Timetable: weekly view of every active batch (phone: day picker + list; tablet: week grid), clashes with
/// tap-to-fix, rooms, holidays and one-off reschedules.
class TimetableScreen extends HookConsumerWidget {
  const TimetableScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = useAsyncData(loadTimetable);

    Future<void> editBatch(TtBatch b) async {
      final d = data.data;
      if (d == null) return;
      final saved = await showAppSheet<bool>(context, title: b.name, subtitle: 'Weekly class days, time and room', builder: (_) => BatchScheduleSheet(batch: b, data: d));
      if (saved == true) await data.refetch();
    }

    Future<void> openRooms() async {
      final d = data.data;
      if (d == null) return;
      if (!d.ready) {
        ref.read(toastProvider).info('Rooms need a one-time update', 'Run $timetableMigration in Supabase first.');
        return;
      }
      await showAppSheet<void>(context, title: 'Rooms', subtitle: 'Seats per room are checked against each batch', builder: (_) => RoomsSheet(rooms: d.rooms, batches: d.batches));
      await data.refetch();
    }

    Future<void> reschedule([TtBatch? b]) async {
      final d = data.data;
      if (d == null || d.batches.isEmpty) return;
      await showAppSheet<bool>(context, title: 'Move or cancel a class', subtitle: 'Changes one date only; the weekly timetable stays', builder: (_) => RescheduleSheet(batches: d.batches, initial: b));
    }

    final d = data.data;
    Widget body;
    if (data.error != null && d == null) {
      body = Padding(padding: const EdgeInsets.all(Spacing.lg), child: ErrorState(error: data.error, onRetry: data.refetch));
    } else if (d == null) {
      body = const Padding(padding: EdgeInsets.all(Spacing.lg), child: SkeletonList());
    } else {
      body = TimetableView(
        data: d,
        onEdit: editBatch,
        onReschedule: reschedule,
        onRefresh: data.refresh,
        onOpenHolidays: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const HolidaysScreen())).then((_) => data.refetch()),
        onRetrySetup: data.refetch,
      );
    }
    return Scaffold(
      appBar: stackAppBar(context, ref, 'Timetable', actions: [
        AppIconButton(icon: const Icon(LucideIcons.calendarX2, size: 20), accessibilityLabel: 'Move or cancel a class', onPressed: d == null ? null : () => reschedule()),
        AppIconButton(icon: const Icon(LucideIcons.doorOpen, size: 20), accessibilityLabel: 'Rooms', onPressed: d == null ? null : openRooms),
      ]),
      body: body,
    );
  }
}

/// Timetable body (layout-tested): summary, clashes, holidays, unscheduled batches and the week.
class TimetableView extends HookConsumerWidget {
  final TimetableData data;
  final void Function(TtBatch) onEdit;
  final void Function([TtBatch?]) onReschedule;
  final Future<void> Function() onRefresh;
  final VoidCallback onOpenHolidays;
  final VoidCallback onRetrySetup;
  const TimetableView({super.key, required this.data, required this.onEdit, required this.onReschedule, required this.onRefresh, required this.onOpenHolidays, required this.onRetrySetup});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final layout = useLayout();
    final grid = layout.width >= 700;
    final day = useState(weekdayKey(DateTime.parse(getTodayIST())));
    final showAllClashes = useState(false);
    final clashes = useMemoized(() => data.clashes, [data]);
    final slots = useMemoized(() => slotsOf(data.batches), [data]);
    final unscheduled = data.batches.where((b) => !b.scheduled).toList();
    final daySlots = slots.where((s) => s.day == day.value).toList();
    final clashIds = {for (final cl in clashes) ...cl.batchIds};

    final header = <Widget>[
      if (!data.ready)
        AppCard(
          borderColor: c.warning.withValues(alpha: 0.5),
          child: Row(spacing: Spacing.sm, children: [
            Icon(LucideIcons.databaseZap, size: 18, color: c.warning),
            Expanded(child: AppText('Rooms and holidays need $timetableMigration. The weekly timetable already works.', variant: TextVariant.caption)),
            AppButton(title: 'Check', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: onRetrySetup),
          ]),
        ),
      Wrap(spacing: Spacing.sm, runSpacing: Spacing.sm, children: [
        AppBadge(label: '${slots.length} classes / week', tone: BadgeTone.primary, icon: const Icon(LucideIcons.calendarDays, size: 12)),
        AppBadge(label: '${data.batches.length} batches'),
        AppBadge(label: clashes.isEmpty ? 'No clashes' : '${clashes.length} clash${clashes.length == 1 ? '' : 'es'}', tone: clashes.isEmpty ? BadgeTone.success : BadgeTone.destructive),
      ]),
      if (clashes.isNotEmpty)
        AppCard(
          borderColor: c.destructive.withValues(alpha: 0.4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              Row(spacing: Spacing.sm, children: [
                Icon(LucideIcons.triangleAlert, size: 18, color: c.destructive),
                const Expanded(child: AppText('Clashes · tap one to fix', variant: TextVariant.label)),
              ]),
              for (final cl in (showAllClashes.value ? clashes : clashes.take(4)))
                InkWell(
                  borderRadius: BorderRadius.circular(Radii.md),
                  onTap: () {
                    final b = data.batches.where((x) => x.id == cl.batchIds.last).firstOrNull;
                    if (b != null) onEdit(b);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                    child: Row(spacing: Spacing.sm, children: [
                      Icon(switch (cl.kind) { ClashKind.tutor => LucideIcons.userX, ClashKind.room => LucideIcons.doorClosed, ClashKind.capacity => LucideIcons.users }, size: 16, color: c.mutedForeground),
                      Expanded(child: AppText(clashText(cl, data), variant: TextVariant.caption, maxLines: 3)),
                      Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
                    ]),
                  ),
                ),
              if (clashes.length > 4)
                Align(
                  alignment: Alignment.centerLeft,
                  child: AppButton(
                    title: showAllClashes.value ? 'Show fewer' : 'Show all ${clashes.length}',
                    size: ButtonSize.sm,
                    variant: ButtonVariant.ghost,
                    onPressed: () => showAllClashes.value = !showAllClashes.value,
                  ),
                ),
            ],
          ),
        ),
      AppCard(
        onTap: data.ready ? onOpenHolidays : null,
        child: Row(spacing: Spacing.sm, children: [
          Icon(LucideIcons.palmtree, size: 18, color: c.primary),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const AppText('Holidays', variant: TextVariant.label),
              AppText(
                data.holidays.isEmpty
                    ? 'No holidays in the next 60 days'
                    : data.holidays.take(2).map((h) => '${formatDisplayDate(h.date, 'd MMM')} · ${h.name}${h.centreWide ? '' : ' (some batches)'}').join('\n'),
                variant: TextVariant.caption,
                tone: TextTone.muted,
                maxLines: 2,
              ),
            ]),
          ),
          if (data.ready) Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
        ]),
      ),
      if (unscheduled.isNotEmpty)
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              AppText('${unscheduled.length} batch${unscheduled.length == 1 ? ' has' : 'es have'} no class days / time', variant: TextVariant.label),
              for (final b in unscheduled.take(12))
                InkWell(
                  borderRadius: BorderRadius.circular(Radii.md),
                  onTap: () => onEdit(b),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                    child: Row(spacing: Spacing.sm, children: [
                      Icon(LucideIcons.calendarPlus, size: 16, color: c.primary),
                      Expanded(child: AppText(b.name, variant: TextVariant.caption, maxLines: 1)),
                      AppText('Set timing', variant: TextVariant.small, tone: TextTone.primary),
                    ]),
                  ),
                ),
              if (unscheduled.length > 12) AppText('+${unscheduled.length - 12} more in Batches', variant: TextVariant.small, tone: TextTone.muted),
            ],
          ),
        ),
      if (!grid)
        Segmented<String>(
          value: day.value,
          scrollable: true,
          options: [for (final d in kWeekdays) SegmentOption(value: d, label: _dayShort(d), count: slots.where((s) => s.day == d).length)],
          onChanged: (v) => day.value = v,
        ),
    ];

    final items = <Widget>[
      ...header,
      if (grid)
        WeekGrid(slots: slots, clashIds: clashIds, onTap: (s) => onEdit(s.batch))
      else if (daySlots.isEmpty)
        EmptyState(title: 'No classes on ${day.value[0].toUpperCase()}${day.value.substring(1)}', icon: Icon(LucideIcons.coffee, size: 26, color: c.mutedForeground))
      else
        for (final s in daySlots) _SlotRow(slot: s, data: data, clash: clashIds.contains(s.batch.id), onTap: () => onEdit(s.batch), onReschedule: () => onReschedule(s.batch)),
    ];

    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.xxxl),
        itemCount: items.length,
        itemBuilder: (_, i) => Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : Spacing.md), child: items[i]),
      ),
    );
  }
}

class _SlotRow extends ConsumerWidget {
  final TtSlot slot;
  final TimetableData data;
  final bool clash;
  final VoidCallback onTap, onReschedule;
  const _SlotRow({required this.slot, required this.data, required this.clash, required this.onTap, required this.onReschedule});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final b = slot.batch;
    final color = batchColor(b.id);
    final meta = [
      if (b.subject.isNotEmpty) b.subject,
      if (b.roomId != null) data.roomNames[b.roomId] ?? 'Room',
      '${b.students} student${b.students == 1 ? '' : 's'}',
      if (b.tutorIds.isNotEmpty) b.tutorIds.map((t) => data.tutorNames[t] ?? 'Tutor').join(', '),
    ].join(' · ');
    return AppCard(
      padded: false,
      onTap: onTap,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(width: 5, decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.horizontal(left: Radius.circular(Radii.lg)))),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(Spacing.md),
                child: Row(
                  spacing: Spacing.md,
                  children: [
                    SizedBox(
                      width: 72,
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        AppText(minTo12h(slot.startMin), variant: TextVariant.label, maxLines: 1),
                        AppText(slot.assumedEnd ? 'no end time' : minTo12h(slot.endMin), variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                      ]),
                    ),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        AppText(b.name, variant: TextVariant.subheading, maxLines: 2),
                        AppText(meta, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                      ]),
                    ),
                    if (clash) Icon(LucideIcons.triangleAlert, size: 18, color: c.destructive),
                    AppIconButton(icon: Icon(LucideIcons.calendarX2, size: 18, color: c.mutedForeground), accessibilityLabel: 'Move or cancel a class of ${b.name}', onPressed: onReschedule),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Tablet week grid: days across, hours down, overlapping classes side by side.
class WeekGrid extends ConsumerWidget {
  final List<TtSlot> slots;
  final Set<String> clashIds;
  final void Function(TtSlot) onTap;
  const WeekGrid({super.key, required this.slots, required this.clashIds, required this.onTap});

  static const hourHeight = 60.0;
  static const timeWidth = 52.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    var first = 8 * 60, last = 19 * 60;
    for (final s in slots) {
      if (s.startMin < first) first = s.startMin;
      if (s.endMin > last) last = s.endMin;
    }
    final startHour = first ~/ 60;
    final endHour = ((last + 59) ~/ 60).clamp(startHour + 1, 24);
    final height = (endHour - startHour) * hourHeight;
    return LayoutBuilder(builder: (context, box) {
      final dayWidth = ((box.maxWidth - timeWidth) / 7).clamp(84.0, 400.0);
      final width = timeWidth + dayWidth * 7;
      final grid = SizedBox(
        width: width,
        child: Column(
          children: [
            Row(children: [
              const SizedBox(width: timeWidth),
              for (final d in kWeekdays)
                SizedBox(width: dayWidth, height: 32, child: Center(child: AppText(_dayShort(d), variant: TextVariant.label, maxLines: 1))),
            ]),
            SizedBox(
              height: height,
              child: RepaintBoundary(
                child: Stack(
                  children: [
                    for (var h = startHour; h < endHour; h++) ...[
                      Positioned(top: (h - startHour) * hourHeight, left: timeWidth, right: 0, child: Container(height: 1, color: c.border)),
                      Positioned(
                        top: (h - startHour) * hourHeight + 2,
                        left: 0,
                        width: timeWidth - 6,
                        child: AppText(minTo12h(h * 60).replaceFirst(':00', ''), variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.right, maxLines: 1),
                      ),
                    ],
                    for (var i = 0; i < 7; i++) ..._dayBlocks(c, kWeekdays[i], timeWidth + i * dayWidth, dayWidth, startHour),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
      return width > box.maxWidth ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: grid) : grid;
    });
  }

  List<Widget> _dayBlocks(ThemeColors c, String day, double left, double width, int startHour) {
    final ds = slots.where((s) => s.day == day).toList();
    final lanes = assignLanes(ds);
    return [
      for (var i = 0; i < ds.length; i++)
        () {
          final s = ds[i];
          final laneWidth = (width - 4) / lanes.lanes;
          final color = batchColor(s.batch.id);
          final top = (s.startMin - startHour * 60) / 60 * hourHeight;
          final h = ((s.endMin - s.startMin) / 60 * hourHeight).clamp(22.0, double.infinity);
          return Positioned(
            top: top,
            left: left + 2 + lanes.lane[i] * laneWidth,
            width: laneWidth - 2,
            height: h,
            child: Semantics(
              button: true,
              label: '${s.batch.name}, ${minTo12h(s.startMin)}',
              child: GestureDetector(
                onTap: () => onTap(s),
                child: Container(
                  clipBehavior: Clip.hardEdge,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                    border: Border(left: BorderSide(color: clashIds.contains(s.batch.id) ? c.destructive : color, width: 3)),
                  ),
                  child: Text(
                    '${s.batch.name}\n${minTo12h(s.startMin)}',
                    maxLines: h >= 40 ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, height: 1.25, fontWeight: FontWeight.w600, color: c.foreground),
                  ),
                ),
              ),
            ),
          );
        }(),
    ];
  }
}
