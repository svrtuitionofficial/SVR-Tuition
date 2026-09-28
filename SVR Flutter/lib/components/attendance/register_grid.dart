/// Monthly register grid: students down, days across, the name column pinned while the days scroll sideways.
///
/// Built for 60 students × 31 days on a 2 GB phone: rows come from a fixed-extent `ListView.builder` (only the
/// visible ones exist), and a row's 31 day cells + 6 totals are one `CustomPaint` on its own layer, so scrolling
/// in either direction moves cached layers instead of laying out ~2,000 text widgets.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../lib/device_tier.dart' show listCacheExtent;
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'register_data.dart';

/// Column widths and row heights for one viewport. Tablets stretch the day columns to use the width.
class RegisterMetrics {
  static const totals = 6;
  final int days;
  final double nameW, cellW, totalW, rowH, headH, footH, scale;
  const RegisterMetrics({
    required this.days,
    required this.nameW,
    required this.cellW,
    required this.totalW,
    required this.rowH,
    required this.headH,
    required this.footH,
    required this.scale,
  });

  factory RegisterMetrics.fit({required double width, required double height, required int days, double textScale = 1}) {
    final s = textScale.clamp(1.0, 1.6).toDouble();
    final nameW = width >= 700 ? 200.0 : (width * 0.34).clamp(104.0, 160.0).toDouble();
    final totalW = (30 * s).clamp(38.0, 56.0).toDouble();
    final minCell = (22 * s).clamp(32.0, 40.0).toDouble();
    final spare = (width - nameW - totals * totalW) / days;
    return RegisterMetrics(
      days: days,
      nameW: nameW,
      // A landscape tablet shows the whole month without sideways scrolling, even if the cells get a little
      // narrower than on a phone; anything tighter than that scrolls at the comfortable width.
      cellW: spare >= 26 * s ? spare.clamp(26 * s, 56.0).toDouble() : minCell,
      totalW: totalW,
      rowH: 36 * s + 12,
      headH: 26 * s + 18,
      // Short viewports (a phone in landscape) give the rows the room instead of the per-day totals.
      footH: height >= 360 ? 3 * (11 * s + 3) + 8 : 0,
      scale: s,
    );
  }

  double get daysW => days * cellW;
  double get stripW => daysW + totals * totalW;
  double get width => nameW + stripW;

  /// Day (1-based) under [dx] measured from the start of the day strip; null over the totals.
  int? dayAt(double dx) => dx < 0 || dx >= daysW ? null : (dx ~/ cellW) + 1;

  @override
  bool operator ==(Object other) =>
      other is RegisterMetrics &&
      other.days == days &&
      other.nameW == nameW &&
      other.cellW == cellW &&
      other.totalW == totalW &&
      other.rowH == rowH &&
      other.headH == headH &&
      other.footH == footH &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(days, nameW, cellW, totalW, rowH, headH, footH, scale);
}

typedef _Tone = ({Color bg, Color fg});

/// Colours + laid-out glyphs shared by every painter of one grid. Text layout is the expensive part of a cell;
/// "P", "A", "L", "LV" and the numbers are laid out once and stamped.
class _Ink {
  final ThemeColors c;
  final bool isDark;
  final double scale;
  final _cache = <(String, int, double, int), TextPainter>{};
  _Ink(this.c, this.isDark, this.scale);

  _Tone _tone(Map<int, Color> p) =>
      isDark ? (bg: p[500]!.withValues(alpha: 0.22), fg: p[300] ?? Color.lerp(p[500], Palette.white, 0.45)!) : (bg: p[100]!, fg: p[700]!);
  late final _Tone present = _tone(Palette.green);
  late final _Tone late = _tone(Palette.amber);
  late final _Tone absent = _tone(Palette.red);
  late final _Tone leave = isDark
      ? (bg: const Color.fromRGBO(139, 92, 246, 0.22), fg: const Color(0xffc4b5fd))
      : (bg: Palette.violet[50]!, fg: Palette.violet[600]!);
  late final Color today = c.primary.withValues(alpha: isDark ? 0.16 : 0.08);
  late final Color rest = c.muted.withValues(alpha: isDark ? 0.35 : 0.5);

  _Tone? toneOf(String label) => switch (label) {
    'P' => present,
    'L' => late,
    'A' => absent,
    'LV' => leave,
    _ => null,
  };

  void text(Canvas canvas, String s, Color color, double size, Offset center, {FontWeight weight = FontWeight.w600}) {
    if (s.isEmpty) return;
    final tp = _cache[(s, color.toARGB32(), size, weight.value)] ??= TextPainter(
      text: TextSpan(
        text: s,
        style: TextStyle(fontSize: size * scale, color: color, fontWeight: weight, height: 1),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  void dispose() {
    for (final tp in _cache.values) {
      tp.dispose();
    }
    _cache.clear();
  }
}

/// The scrolling register. Needs a bounded height (put it in an `Expanded`).
class AttendanceRegisterGrid extends HookConsumerWidget {
  final AttendanceRegister data;

  /// `yyyy-MM-dd`; days after it are not tappable.
  final String todayIso;
  final ValueChanged<int>? onDayTap;
  final ValueChanged<int>? onStudentTap;
  final void Function(int row, int day)? onCellTap;
  final Future<void> Function()? onRefresh;
  const AttendanceRegisterGrid({super.key, required this.data, required this.todayIso, this.onDayTap, this.onStudentTap, this.onCellTap, this.onRefresh});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final scale = MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.6).toDouble();
    final ink = useMemoized(() => _Ink(c, isDark, scale), [c, isDark, scale]);
    useEffect(() => ink.dispose, [ink]);
    final h = useScrollController();
    final month = data.dateOf(1).substring(0, 8);
    final today = todayIso.startsWith(month) ? int.tryParse(todayIso.substring(8, 10)) : null;
    // Last day that may be opened: today in the current month, every day of a past month, none of a future one.
    final lastOpen = today ?? (data.dateOf(1).compareTo(todayIso) < 0 ? data.days : 0);

    return LayoutBuilder(
      builder: (context, box) {
        final height = box.maxHeight.isFinite ? box.maxHeight : 480.0;
        final m = RegisterMetrics.fit(width: box.maxWidth, height: height, days: data.days, textScale: scale);
        Widget pinned(Widget child) => Positioned(
          left: 0,
          top: 0,
          bottom: 0,
          width: m.nameW,
          child: _Pinned(h: h, child: child),
        );
        Widget corner(String label) => Container(
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
          decoration: BoxDecoration(
            color: c.surface,
            border: Border(right: BorderSide(color: c.border)),
          ),
          child: AppText(label, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
        );

        final header = SizedBox(
          height: m.headH,
          child: Stack(
            children: [
              Positioned(
                left: m.nameW,
                top: 0,
                bottom: 0,
                width: m.stripW,
                child: Semantics(
                  label: 'Days 1 to ${data.days}. Tap a day to open its register.',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: onDayTap == null
                        ? null
                        : (d) {
                            final day = m.dayAt(d.localPosition.dx);
                            if (day != null && day <= lastOpen) onDayTap!(day);
                          },
                    child: RepaintBoundary(child: CustomPaint(painter: _HeaderPainter(data, m, ink, today, lastOpen))),
                  ),
                ),
              ),
              pinned(corner('Student')),
            ],
          ),
        );

        Widget list = ListView.builder(
          physics: const AlwaysScrollableScrollPhysics(),
          itemExtent: m.rowH,
          itemCount: data.students.length,
          scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
          addAutomaticKeepAlives: false,
          // Each row manages its own layers (strip and pinned name), see _RegisterRow.
          addRepaintBoundaries: false,
          itemBuilder: (_, i) => _RegisterRow(data: data, row: i, m: m, ink: ink, c: c, h: h, today: today, onStudentTap: onStudentTap, onCellTap: onCellTap),
        );

        final grid = SingleChildScrollView(
          controller: h,
          scrollDirection: Axis.horizontal,
          // Clamping: a bounce would drag the pinned name column along with the overscroll.
          physics: const ClampingScrollPhysics(),
          child: SizedBox(
            width: m.width < box.maxWidth ? box.maxWidth : m.width,
            height: height,
            child: DecoratedBox(
              decoration: BoxDecoration(color: c.card),
              child: Column(
                children: [
                  header,
                  Divider(height: 1, thickness: 1, color: c.border),
                  Expanded(child: list),
                  if (m.footH > 0) ...[
                    Divider(height: 1, thickness: 1, color: c.border),
                    SizedBox(
                      height: m.footH,
                      child: Stack(
                        children: [
                          Positioned(
                            left: m.nameW,
                            top: 0,
                            bottom: 0,
                            width: m.stripW,
                            child: ExcludeSemantics(
                              child: RepaintBoundary(child: CustomPaint(painter: _FooterPainter(data, m, ink))),
                            ),
                          ),
                          pinned(corner('Per day  P · L · A')),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
        if (onRefresh == null) return grid;
        // The vertical list sits inside the sideways scroller, so its notifications arrive one level deep.
        return RefreshIndicator.adaptive(
          onRefresh: onRefresh!,
          color: c.primary,
          backgroundColor: c.card,
          notificationPredicate: (n) => n.metrics.axis == Axis.vertical,
          child: grid,
        );
      },
    );
  }
}

/// Keeps [child] at the left edge of the viewport while its parent scrolls sideways: the translation follows the
/// scroll offset in the same frame, and the child's own layer is moved, not repainted.
class _Pinned extends StatelessWidget {
  final ScrollController h;
  final Widget child;
  const _Pinned({required this.h, required this.child});

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: h,
    child: RepaintBoundary(child: child),
    builder: (_, child) => Transform.translate(offset: Offset(h.hasClients && h.position.hasPixels ? h.offset : 0, 0), child: child),
  );
}

class _RegisterRow extends StatelessWidget {
  final AttendanceRegister data;
  final int row;
  final RegisterMetrics m;
  final _Ink ink;
  final ThemeColors c;
  final ScrollController h;
  final int? today;
  final ValueChanged<int>? onStudentTap;
  final void Function(int row, int day)? onCellTap;
  const _RegisterRow({
    required this.data,
    required this.row,
    required this.m,
    required this.ink,
    required this.c,
    required this.h,
    required this.today,
    this.onStudentTap,
    this.onCellTap,
  });

  @override
  Widget build(BuildContext context) {
    final s = data.students[row];
    final t = data.studentTotals[row];
    final pct = t.percent;
    void strip(Offset p) {
      final day = m.dayAt(p.dx);
      if (day == null) return onStudentTap?.call(row);
      if (data.mark(row, day) != markNone || data.onLeave(row, day)) onCellTap?.call(row, day);
    }

    return Semantics(
      container: true,
      button: onStudentTap != null,
      label:
          '${s.name}. ${t.present} present, ${t.late} late, ${t.absent} absent${t.leave > 0 ? ', ${t.leave} on leave' : ''}${pct == null ? '' : ', $pct percent'}',
      onTap: onStudentTap == null ? null : () => onStudentTap!(row),
      child: ExcludeSemantics(
        child: Stack(
          children: [
            Positioned(
              left: m.nameW,
              top: 0,
              bottom: 0,
              width: m.stripW,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => strip(d.localPosition),
                onLongPressStart: (d) => strip(d.localPosition),
                child: RepaintBoundary(child: CustomPaint(painter: _RowPainter(data, row, m, ink, today))),
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: m.nameW,
              child: _Pinned(
                h: h,
                child: Material(
                  color: row.isOdd ? c.surface : c.card,
                  child: InkWell(
                    onTap: onStudentTap == null ? null : () => onStudentTap!(row),
                    child: Container(
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
                      decoration: BoxDecoration(
                        border: Border(right: BorderSide(color: c.border)),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText(s.name, variant: TextVariant.label, maxLines: 1, tone: s.active ? TextTone.defaultTone : TextTone.muted),
                          AppText(
                            pct == null ? (s.active ? 'No marks' : 'Left batch') : '$pct%${t.late > 0 ? ' · ${t.late} late' : ''}',
                            variant: TextVariant.small,
                            maxLines: 1,
                            color: pct == null
                                ? c.mutedForeground
                                : (pct >= 75
                                      ? ink.present.fg
                                      : pct >= 50
                                      ? ink.late.fg
                                      : ink.absent.fg),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _columns(Canvas canvas, Size size, AttendanceRegister data, RegisterMetrics m, _Ink ink, int? today) {
  for (var d = 1; d <= data.days; d++) {
    final tint = d == today ? ink.today : (data.isSunday(d) ? ink.rest : null);
    if (tint != null) canvas.drawRect(Rect.fromLTWH((d - 1) * m.cellW, 0, m.cellW, size.height), Paint()..color = tint);
  }
  // One rule between the days and the totals.
  canvas.drawRect(Rect.fromLTWH(m.daysW, 0, 1, size.height), Paint()..color = ink.c.border);
}

class _HeaderPainter extends CustomPainter {
  final AttendanceRegister data;
  final RegisterMetrics m;
  final _Ink ink;
  final int? today;
  final int lastOpen;
  const _HeaderPainter(this.data, this.m, this.ink, this.today, this.lastOpen);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ink.c.surface);
    _columns(canvas, size, data, m, ink, today);
    final dot = Paint()..color = ink.c.primary;
    for (var d = 1; d <= data.days; d++) {
      final x = (d - 0.5) * m.cellW;
      final open = d <= lastOpen;
      ink.text(
        canvas,
        data.weekdayLetter(d),
        data.isSunday(d) ? ink.absent.fg : ink.c.mutedForeground,
        10,
        Offset(x, 5 + 5 * m.scale),
        weight: FontWeight.w500,
      );
      ink.text(
        canvas,
        '$d',
        open ? (d == today ? ink.c.primary : ink.c.foreground) : ink.c.mutedForeground,
        13,
        Offset(x, 10 + 16.5 * m.scale),
        weight: open ? FontWeight.w700 : FontWeight.w400,
      );
      // A class was held (and saved) that day.
      if (data.classHeld(d)) canvas.drawCircle(Offset(x, size.height - 5), 2, dot);
    }
    const labels = ['P', 'L', 'A', 'LV', '%', 'min'];
    final tones = [ink.present.fg, ink.late.fg, ink.absent.fg, ink.leave.fg, ink.c.foreground, ink.c.mutedForeground];
    for (var i = 0; i < labels.length; i++) {
      ink.text(canvas, labels[i], tones[i], 11, Offset(m.daysW + (i + 0.5) * m.totalW, size.height / 2), weight: FontWeight.w700);
    }
  }

  @override
  bool shouldRepaint(_HeaderPainter old) => old.data != data || old.m != m || old.ink != ink || old.today != today || old.lastOpen != lastOpen;
}

class _RowPainter extends CustomPainter {
  final AttendanceRegister data;
  final int row;
  final RegisterMetrics m;
  final _Ink ink;
  final int? today;
  const _RowPainter(this.data, this.row, this.m, this.ink, this.today);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = row.isOdd ? ink.c.surface : ink.c.card);
    _columns(canvas, size, data, m, ink, today);
    final pill = Paint();
    final side = (m.cellW < size.height ? m.cellW : size.height) - 8;
    for (var d = 1; d <= data.days; d++) {
      final label = data.cellLabel(row, d);
      final tone = ink.toneOf(label);
      if (tone == null) continue;
      final centre = Offset((d - 0.5) * m.cellW, size.height / 2);
      // A leave that is not (yet) a marked absence reads lighter: outline only.
      final marked = data.mark(row, d) != markNone;
      pill
        ..color = marked ? tone.bg : tone.fg.withValues(alpha: 0.5)
        ..style = marked ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = 1;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: centre, width: m.cellW - 6, height: side), const Radius.circular(6)), pill);
      ink.text(canvas, label, tone.fg, label.length > 1 ? 10 : 12, centre, weight: FontWeight.w700);
      // Late with a recorded time: a corner tick, the minutes are one tap away.
      if (data.lateMinutes.containsKey(data.indexOf(row, d))) {
        canvas.drawCircle(centre + Offset((m.cellW - 6) / 2 - 4, -side / 2 + 4), 2, Paint()..color = tone.fg);
      }
    }
    final t = data.studentTotals[row];
    final pct = t.percent;
    final cells = [
      ('${t.present}', ink.present.fg),
      ('${t.late}', ink.late.fg),
      ('${t.absent}', ink.absent.fg),
      ('${t.leave}', ink.leave.fg),
      (pct == null ? '–' : '$pct', ink.c.foreground),
      ('${t.lateMinutes}', ink.c.mutedForeground),
    ];
    for (var i = 0; i < cells.length; i++) {
      ink.text(
        canvas,
        cells[i].$1,
        cells[i].$2,
        12,
        Offset(m.daysW + (i + 0.5) * m.totalW, size.height / 2),
        weight: i == 4 ? FontWeight.w700 : FontWeight.w600,
      );
    }
  }

  @override
  bool shouldRepaint(_RowPainter old) => old.data != data || old.row != row || old.m != m || old.ink != ink || old.today != today;
}

class _FooterPainter extends CustomPainter {
  final AttendanceRegister data;
  final RegisterMetrics m;
  final _Ink ink;
  const _FooterPainter(this.data, this.m, this.ink);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = ink.c.surface);
    canvas.drawRect(Rect.fromLTWH(m.daysW, 0, 1, size.height), Paint()..color = ink.c.border);
    final line = (size.height - 8) / 3;
    for (var d = 1; d <= data.days; d++) {
      if (!data.classHeld(d)) continue;
      final t = data.dayTotals[d - 1];
      final x = (d - 0.5) * m.cellW;
      ink.text(canvas, '${t.present}', ink.present.fg, 11, Offset(x, 4 + line * 0.5));
      ink.text(canvas, '${t.late}', ink.late.fg, 11, Offset(x, 4 + line * 1.5));
      ink.text(canvas, '${t.absent + t.leave}', ink.absent.fg, 11, Offset(x, 4 + line * 2.5));
    }
  }

  @override
  bool shouldRepaint(_FooterPainter old) => old.data != data || old.m != m || old.ink != ink;
}

/// Colour key under the grid controls.
class RegisterLegend extends ConsumerWidget {
  const RegisterLegend({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    Widget key(String mark, String label, Map<int, Color> p) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 4,
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 22),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: isDark ? p[500]!.withValues(alpha: 0.22) : p[100], borderRadius: BorderRadius.circular(6)),
          child: Text(
            mark,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: isDark ? (p[300] ?? p[500]) : p[700]),
          ),
        ),
        AppText(label, variant: TextVariant.small, tone: TextTone.muted),
      ],
    );
    return Wrap(
      spacing: Spacing.md,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        key('P', 'Present', Palette.green),
        key('L', 'Late', Palette.amber),
        key('A', 'Absent', Palette.red),
        key('LV', 'Leave', Palette.violet),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
            ),
            const AppText('Class held', variant: TextVariant.small, tone: TextTone.muted),
          ],
        ),
      ],
    );
  }
}
