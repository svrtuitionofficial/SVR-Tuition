import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'learning_logic.dart';

const _cellW = 56.0;
const _cellH = 40.0;
const _headerH = 64.0;

String cellKey(String studentId, String chapterId) => '$studentId|$chapterId';

/// Students × chapters heatmap. The grid is one CustomPaint (one layer, no per-cell widgets); the first row is the
/// class average. Names stay pinned on the left while chapters scroll horizontally.
class MasteryHeatmap extends ConsumerWidget {
  final MasteryGrid grid;
  final Set<String> selected;
  final void Function(MasteryStudent student, MasteryChapter chapter) onCellTap;
  final ValueChanged<MasteryChapter> onChapterTap;
  const MasteryHeatmap({super.key, required this.grid, required this.selected, required this.onCellTap, required this.onChapterTap});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final nameW = (MediaQuery.sizeOf(context).width * 0.32).clamp(96.0, 180.0);
    final rows = grid.students.length + 1;
    final width = grid.chapters.length * _cellW;
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);

    Widget nameCell(String text, {bool strong = false}) => SizedBox(
          height: _cellH,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(right: Spacing.sm),
              child: AppText(text, variant: strong ? TextVariant.label : TextVariant.small, maxLines: 1, overflow: TextOverflow.ellipsis, tone: strong ? TextTone.primary : TextTone.defaultTone),
            ),
          ),
        );

    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: scaler),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: nameW,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: _headerH, child: Align(alignment: Alignment.bottomLeft, child: Padding(padding: EdgeInsets.only(bottom: 6), child: AppText('Student', variant: TextVariant.small, tone: TextTone.muted)))),
                nameCell('Class average', strong: true),
                for (final s in grid.students) nameCell(s.name),
              ],
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: width,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: _headerH,
                      child: Row(
                        children: [
                          for (final ch in grid.chapters)
                            Semantics(
                              button: true,
                              label: 'Chapter ${ch.label}',
                              child: InkWell(
                                onTap: () => onChapterTap(ch),
                                child: SizedBox(
                                  width: _cellW,
                                  height: _headerH,
                                  child: Padding(
                                    padding: const EdgeInsets.fromLTRB(3, 2, 3, 6),
                                    child: Align(
                                      alignment: Alignment.bottomCenter,
                                      child: Text(
                                        ch.chapterNo != null ? 'Ch ${ch.chapterNo}\n${ch.title}' : ch.title,
                                        maxLines: 3,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(fontSize: 10, height: 1.15, fontWeight: FontWeight.w600, color: ch.covered ? c.foreground : c.mutedForeground),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) {
                        final col = (d.localPosition.dx / _cellW).floor();
                        final row = (d.localPosition.dy / _cellH).floor();
                        if (col < 0 || col >= grid.chapters.length || row < 0 || row >= rows) return;
                        if (row == 0) {
                          onChapterTap(grid.chapters[col]);
                        } else {
                          onCellTap(grid.students[row - 1], grid.chapters[col]);
                        }
                      },
                      child: RepaintBoundary(
                        child: CustomPaint(
                          size: Size(width, rows * _cellH),
                          painter: _HeatmapPainter(grid: grid, selected: selected, colors: c, scale: scaler.scale(10) / 10),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeatmapPainter extends CustomPainter {
  final MasteryGrid grid;
  final Set<String> selected;
  final ThemeColors colors;
  final double scale;
  _HeatmapPainter({required this.grid, required this.selected, required this.colors, required this.scale});

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint();
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = colors.foreground;
    final tp = TextPainter(textDirection: TextDirection.ltr, textAlign: TextAlign.center, maxLines: 1);

    void cell(int row, int col, double? pct, {bool isSelected = false, bool bold = false}) {
      final r = Rect.fromLTWH(col * _cellW + 2, row * _cellH + 2, _cellW - 4, _cellH - 4);
      final rr = RRect.fromRectAndRadius(r, const Radius.circular(6));
      final color = masteryColor(pct);
      fill.color = color ?? colors.muted;
      canvas.drawRRect(rr, fill);
      if (isSelected) canvas.drawRRect(rr.deflate(1.25), ring);
      tp.text = TextSpan(
        text: pct == null ? '–' : '${pct.round()}',
        style: TextStyle(
          fontSize: 12 * scale,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
          color: color == null ? colors.mutedForeground : (pct! >= 40 && pct < 75 ? Palette.slate[900] : Palette.white),
        ),
      );
      tp.layout(maxWidth: r.width);
      tp.paint(canvas, Offset(r.center.dx - tp.width / 2, r.center.dy - tp.height / 2));
    }

    for (var col = 0; col < grid.chapters.length; col++) {
      final ch = grid.chapters[col];
      cell(0, col, grid.chapterAverage(ch.id), bold: true);
      for (var row = 0; row < grid.students.length; row++) {
        final s = grid.students[row];
        cell(row + 1, col, grid.cell(s.id, ch.id)?.pct, isSelected: selected.contains(cellKey(s.id, ch.id)));
      }
    }
    // Separator under the class-average row.
    fill.color = colors.border;
    canvas.drawRect(Rect.fromLTWH(0, _cellH - 0.5, size.width, 1), fill);
  }

  @override
  bool shouldRepaint(_HeatmapPainter old) => old.grid != grid || old.selected != selected || old.colors != colors || old.scale != scale;
}
