import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart' show errorMessage;
import '../../../core/supabase.dart';
import '../../../models/profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../people/student_profile_screen.dart';

/// Bar chart (CustomPaint in a RepaintBoundary). [ghost] bars are drawn hollow (forecast). Tap → [onTap] with the
/// bar index.
class BarChart extends StatelessWidget {
  final List<double> values;
  final List<String> labels;
  final Set<int> ghost;
  final Color color;
  final String Function(double) format;
  final void Function(int index)? onTap;
  final double height;
  final String semanticLabel;
  const BarChart({
    super.key,
    required this.values,
    required this.labels,
    required this.color,
    required this.format,
    required this.semanticLabel,
    this.ghost = const {},
    this.onTap,
    this.height = 180,
  });

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.55);
    final grid = theme.colorScheme.onSurface.withValues(alpha: 0.08);
    return Semantics(
      label: semanticLabel,
      child: LayoutBuilder(builder: (context, box) {
        final size = Size(box.maxWidth, height);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: onTap == null || values.isEmpty
              ? null
              : (d) {
                  final i = (d.localPosition.dx / (size.width / values.length)).floor().clamp(0, values.length - 1);
                  onTap!(i);
                },
          child: RepaintBoundary(
            child: CustomPaint(
              size: size,
              painter: _BarPainter(values: values, labels: labels, ghost: ghost, color: color, muted: muted, grid: grid, format: format, scale: scale),
            ),
          ),
        );
      }),
    );
  }
}

class _BarPainter extends CustomPainter {
  final List<double> values;
  final List<String> labels;
  final Set<int> ghost;
  final Color color, muted, grid;
  final String Function(double) format;
  final TextScaler scale;
  _BarPainter({required this.values, required this.labels, required this.ghost, required this.color, required this.muted, required this.grid, required this.format, required this.scale});

  TextPainter _text(String s, double size, Color c, {FontWeight w = FontWeight.w500}) =>
      TextPainter(text: TextSpan(text: s, style: TextStyle(fontSize: size, color: c, fontWeight: w)), textDirection: TextDirection.ltr, textScaler: scale, maxLines: 1, ellipsis: '…');

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final n = values.length;
    final lineH = (_text('M', 10, muted)..layout()).height;
    final labelH = lineH + 6;
    final topPad = lineH + 6;
    final chartH = size.height - labelH - topPad;
    final maxV = values.fold<double>(0, math.max);
    final slot = size.width / n;
    final barW = math.min(28.0, slot * 0.62);
    final base = topPad + chartH;
    canvas.drawLine(Offset(0, base), Offset(size.width, base), Paint()..color = grid..strokeWidth = 1);
    final every = math.max(1, (n * 34 / size.width).ceil());
    var peak = -1;
    for (var i = 0; i < n; i++) {
      if (peak < 0 || values[i] > values[peak]) peak = i;
    }
    for (var i = 0; i < n; i++) {
      final v = values[i];
      final h = maxV <= 0 ? 0.0 : (v / maxV) * chartH;
      final x = slot * i + (slot - barW) / 2;
      final r = RRect.fromRectAndCorners(Rect.fromLTWH(x, base - h, barW, h), topLeft: const Radius.circular(4), topRight: const Radius.circular(4));
      if (ghost.contains(i)) {
        canvas.drawRRect(r, Paint()..color = color.withValues(alpha: 0.12));
        canvas.drawRRect(r, Paint()..color = color.withValues(alpha: 0.7)..style = PaintingStyle.stroke..strokeWidth = 1.2);
      } else {
        canvas.drawRRect(r, Paint()..color = color);
      }
      if (i % every == 0 || i == n - 1) {
        final t = _text(i < labels.length ? labels[i] : '', 10, muted)..layout(maxWidth: slot * every);
        final lx = (slot * i + slot / 2 - t.width / 2).clamp(0.0, size.width - t.width);
        t.paint(canvas, Offset(lx, base + 4));
      }
    }
    if (maxV > 0) {
      final t = _text(format(values[peak]), 10, muted, w: FontWeight.w700)..layout(maxWidth: math.max(slot * 3, 60));
      final x = (slot * peak + slot / 2 - t.width / 2).clamp(0.0, size.width - t.width);
      final h = values[peak] / maxV * chartH;
      t.paint(canvas, Offset(x, math.max(0, base - h - t.height - 2)));
    }
  }

  @override
  bool shouldRepaint(_BarPainter old) => old.values != values || old.color != color || old.ghost != ghost || old.scale != scale || old.labels != labels;
}

/// Thin horizontal meter (seat fill, funnel).
class Meter extends ConsumerWidget {
  final double fraction;
  final Color color;
  const Meter({super.key, required this.fraction, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        child: Stack(children: [
          Positioned.fill(child: ColoredBox(color: c.muted)),
          FractionallySizedBox(widthFactor: fraction.clamp(0.0, 1.0), child: ColoredBox(color: color)),
        ]),
      ),
    );
  }
}

typedef GrowthListRow = ({String id, String name, int value, String detail});

/// Drill-down: the students behind a number (admin_growth_list RPC). Tap a student to open their profile.
class GrowthListSheet extends HookConsumerWidget {
  final String kind, keyValue;
  final String? from, to;
  final String Function(int value) format;
  const GrowthListSheet({super.key, required this.kind, required this.keyValue, required this.format, this.from, this.to});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final rows = useState<List<GrowthListRow>?>(null);
    final error = useState<Object?>(null);
    final opening = useState<String?>(null);
    Future<void> load() async {
      error.value = null;
      try {
        final r = await supabase.rpc('admin_growth_list', params: {'p_kind': kind, 'p_key': keyValue, 'p_from': from, 'p_to': to});
        if (!context.mounted) return;
        rows.value = [
          for (final x in (r as List? ?? const []))
            if (x is Map) (id: '${x['id']}', name: '${x['name'] ?? 'Student'}', value: (x['value'] as num?)?.toInt() ?? 0, detail: '${x['detail'] ?? ''}'),
        ];
      } catch (e) {
        if (context.mounted) error.value = e;
      }
    }

    useEffect(() {
      load();
      return null;
    }, const []);

    Future<void> open(GrowthListRow r) async {
      if (opening.value != null) return;
      opening.value = r.id;
      try {
        final p = await supabase.from('profiles').select().eq('id', r.id).single();
        if (!context.mounted) return;
        await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => StudentProfileScreen(user: Profile.fromJson(p))));
      } catch (e) {
        toast.error('Could not open the student', errorMessage(e));
      } finally {
        if (context.mounted) opening.value = null;
      }
    }

    final list = rows.value;
    if (error.value != null) return ErrorState(error: error.value, onRetry: load);
    if (list == null) return const SizedBox(height: 240, child: SkeletonList(count: 4, lines: 1));
    if (list.isEmpty) return const EmptyState(title: 'Nobody here', description: 'No students match this number.');
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.6,
      child: ListView.builder(
        itemCount: list.length + (list.length == 500 ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == list.length) return const Padding(padding: EdgeInsets.all(Spacing.md), child: AppText('Showing the first 500.', variant: TextVariant.caption, tone: TextTone.muted));
          final r = list[i];
          return InkWell(
            onTap: () => open(r),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
              child: Row(spacing: Spacing.md, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    AppText(r.name, variant: TextVariant.label, maxLines: 1),
                    if (r.detail.isNotEmpty) AppText(r.detail, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                  ]),
                ),
                if (opening.value == r.id)
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  AppText(format(r.value), variant: TextVariant.label),
                Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground),
              ]),
            ),
          );
        },
      ),
    );
  }
}
