/// Result list card, date section header and the hero "3D Pastel Report Card" illustration
/// (RN `ResultsScreen.tsx` renderItem / renderSectionHeader / ReportCardIllustration).
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../homework/homework_shared.dart' show AmbientOrb;
import 'results_data.dart';

/// Category pill shared by the card and the detail sheet.
class CategoryBadge extends StatelessWidget {
  final CategoryMeta meta;
  final String text;
  final bool withIcon;
  const CategoryBadge({super.key, required this.meta, required this.text, this.withIcon = true});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: meta.bg, borderRadius: BorderRadius.circular(Radii.sm), border: Border.all(color: meta.border)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (withIcon) Icon(meta.icon, size: 10, color: meta.color),
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: meta.color))),
          ],
        ),
      );
}

/// Subject squircle icon shared by the card and the detail sheet.
class SubjectSquircle extends StatelessWidget {
  final SubjectMeta subj;
  final double size;
  final double radius;
  final bool shadow;
  const SubjectSquircle({super.key, required this.subj, this.size = 46, this.radius = 14, this.shadow = true});

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: subj.bg, borderRadius: BorderRadius.circular(radius), border: Border.all(color: subj.border), boxShadow: shadow ? Shadows.card : null),
        child: Center(child: Icon(subj.icon, size: 22, color: subj.color)),
      );
}

class ResultSectionHeader extends ConsumerWidget {
  final String title;
  const ResultSectionHeader({super.key, required this.title});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.xs),
      child: Row(
        spacing: Spacing.sm,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
              borderRadius: BorderRadius.circular(Radii.full),
              border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [
                Icon(LucideIcons.calendar, size: 11, color: c.mutedForeground),
                Text(title, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: c.mutedForeground)),
              ],
            ),
          ),
          Expanded(child: Container(height: 1, color: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.slate[200])),
        ],
      ),
    );
  }
}

class ResultCard extends ConsumerWidget {
  final ResultItem r;
  final VoidCallback onOpen;
  const ResultCard({super.key, required this.r, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final cat = categoryMeta[r.category]!;
    final subj = getSubjectMeta(r.title.isNotEmpty ? r.title : r.batchName, isDark);
    final pct = r.percentage;
    final pass = (pct ?? 0) >= 40;
    final hasMarksheet = (r.marksheetUrl != null && r.marksheetUrl!.isNotEmpty) || (r.marksheetPhotos != null && r.marksheetPhotos!.isNotEmpty);
    final hasGrade = r.rawGrade != null && r.rawGrade!.isNotEmpty;

    final scoreBg = pct != null
        ? pass
            ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : const Color(0xfff0fdf4))
            : (isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : const Color(0xfffff1f2))
        : hasGrade
            ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : const Color(0xfff5f7ff))
            : (isDark ? const Color.fromRGBO(255, 255, 255, 0.05) : Palette.slate[100]!);
    final scoreBorder = pct != null
        ? pass
            ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!)
            : (isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : Palette.rose[200]!)
        : hasGrade
            ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!)
            : (isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.slate[200]!);
    final passColor = pass ? Palette.emerald[isDark ? 400 : 700]! : Palette.rose[isDark ? 400 : 700]!;

    return Reveal(
      once: 'result-${r.id}',
      // List row with its own decoration: own raster layer, shadow only within the device budget.
      child: RepaintBoundary(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.xxl),
          border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!),
          boxShadow: shadows ? Shadows.card : null,
        ),
        child: Stack(
          children: [
            // Ambient Corner Glow
            AmbientOrb(top: -15, right: -15, size: 100, color: pct != null ? (pass ? Palette.emerald[500]! : Palette.rose[500]!) : Palette.indigo[500]!, opacity: isDark ? 0.12 : 0.06),
            Padding(
              padding: const EdgeInsets.all(Spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  // Top Main Info Row
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: Spacing.md,
                    children: [
                      Padding(padding: const EdgeInsets.only(top: 2), child: SubjectSquircle(subj: subj, shadow: shadows)),
                      // Center Details
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 2.5,
                          children: [
                            Text(r.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w900, letterSpacing: -0.2, height: 19 / 14.5, color: c.foreground)),
                            Text(
                              r.remarks?.isNotEmpty == true ? r.remarks! : (r.batchName != null ? '${r.batchName} evaluation' : 'Academic evaluation'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.mutedForeground),
                            ),
                            if (r.batchName != null) Text(r.batchName!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: subj.tagColor)),
                            // Category Badge Pill & Marksheet Tag
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Wrap(
                                spacing: 5,
                                runSpacing: 5,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  CategoryBadge(meta: cat, text: cat.label),
                                  if (hasMarksheet)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50],
                                        borderRadius: BorderRadius.circular(Radii.sm),
                                        border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 4,
                                        children: [
                                          Icon(LucideIcons.fileImage, size: 10, color: Palette.emerald[600]),
                                          Flexible(child: Text('Marksheet', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: Palette.emerald[isDark ? 300 : 700]))),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      // Right Score Box
                      Container(
                        constraints: const BoxConstraints(minWidth: 95),
                        padding: const EdgeInsets.all(Spacing.sm),
                        decoration: BoxDecoration(color: scoreBg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: scoreBorder), boxShadow: shadows ? Shadows.card : null),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: pct != null
                              ? [
                                  Text('${numStr(r.score)}${r.totalMarks != null && r.totalMarks != 0 ? '/${numStr(r.totalMarks)}' : ''}', textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: -0.2, color: passColor)),
                                  Padding(padding: const EdgeInsets.only(top: 1), child: Text('${pct.round()}% • ${pass ? 'PASS' : 'FAIL'}', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: passColor))),
                                ]
                              : hasGrade
                                  ? [
                                      Padding(padding: const EdgeInsets.only(bottom: 2), child: Icon(LucideIcons.circleCheck, size: 15, color: Palette.indigo[isDark ? 400 : 600])),
                                      Text(r.rawGrade!, textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: -0.2, color: Palette.indigo[isDark ? 300 : 700])),
                                      Padding(padding: const EdgeInsets.only(top: 1), child: Text('Graded', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: Palette.indigo[isDark ? 400 : 600]))),
                                    ]
                                  : [
                                      Padding(padding: const EdgeInsets.only(bottom: 2), child: Icon(LucideIcons.fileText, size: 15, color: c.mutedForeground)),
                                      Padding(padding: const EdgeInsets.only(top: 1), child: Text('Marks Pending', textAlign: TextAlign.center, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.3, color: c.mutedForeground))),
                                    ],
                        ),
                      ),
                    ],
                  ),

                  // Bottom Action Button: View Evaluation Details
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.xs),
                    child: Tap(
                      onTap: onOpen,
                      semanticsLabel: 'View evaluation details for ${r.title}',
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                        decoration: BoxDecoration(color: resultsAccent, borderRadius: BorderRadius.circular(Radii.xl), boxShadow: shadows ? Shadows.card : null),
                        child: const Row(
                          spacing: 7,
                          children: [
                            Icon(LucideIcons.eye, size: 14, color: Palette.white),
                            Expanded(child: Text('View Evaluation Details', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Palette.white, fontSize: 12, fontWeight: FontWeight.w800))),
                            Icon(LucideIcons.chevronRight, size: 15, color: Palette.white),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

/// 3D Pastel Report Card vector (RN SVG, viewBox 160×140 drawn at 104×92), painted with plain CustomPaint.
class ReportCardIllustration extends StatelessWidget {
  const ReportCardIllustration({super.key});

  @override
  Widget build(BuildContext context) => const RepaintBoundary(child: CustomPaint(size: Size(104, 92), painter: _ReportCardPainter()));
}

class _ReportCardPainter extends CustomPainter {
  const _ReportCardPainter();

  void _rotatedRect(Canvas canvas, double x, double y, double w, double h, double rx, double deg, Paint p) {
    canvas.save();
    canvas.translate(x, y);
    canvas.rotate(deg * math.pi / 180);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(0, 0, w, h), Radius.circular(rx)), p);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 160, size.height / 140);
    // Back Tilted Sheets
    _rotatedRect(canvas, 56, 22, 68, 92, 14, 18, Paint()..color = const Color(0xff93c5fd).withValues(alpha: 0.35));
    _rotatedRect(canvas, 42, 16, 68, 92, 14, 8, Paint()..color = const Color(0xffc7d2fe).withValues(alpha: 0.6));
    // Main Front White Sheet
    final sheet = RRect.fromRectAndRadius(const Rect.fromLTWH(26, 12, 74, 98), const Radius.circular(14));
    canvas.drawRRect(sheet, Paint()..color = const Color(0xffffffff));
    canvas.drawRRect(
      sheet,
      Paint()
        ..color = const Color(0xffe0e7ff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    // Header Accent Bar + Content Skeleton Lines
    RRect bar(double x, double y, double w) => RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, 5), const Radius.circular(2.5));
    canvas.drawRRect(bar(40, 28, 22), Paint()..color = const Color(0xff6366f1).withValues(alpha: 0.4));
    canvas.drawRRect(bar(40, 42, 46), Paint()..color = const Color(0xff818cf8));
    canvas.drawRRect(bar(40, 55, 42), Paint()..color = const Color(0xffa5b4fc));
    canvas.drawRRect(bar(40, 68, 28), Paint()..color = const Color(0xffc7d2fe));
    // Verified Floating Medal Stamp
    canvas.drawCircle(
      const Offset(34, 98),
      18,
      Paint()..shader = const LinearGradient(colors: [Color(0xff7c3aed), Color(0xff5b21b6)]).createShader(const Rect.fromLTRB(16, 80, 52, 116)),
    );
    final white = Paint()
      ..color = const Color(0xffffffff)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(
      Path()
        ..moveTo(34, 90)
        ..lineTo(34, 102)
        ..moveTo(29, 97)
        ..lineTo(34, 102)
        ..lineTo(39, 97),
      white,
    );
    canvas.drawLine(const Offset(28, 106), const Offset(40, 106), white);
    // Sparkles and Confetti
    canvas.drawCircle(const Offset(118, 22), 3.5, Paint()..color = const Color(0xfff59e0b));
    canvas.drawPath(
      Path()
        ..moveTo(142, 50)
        ..lineTo(144, 54.5)
        ..lineTo(149, 56)
        ..lineTo(144, 57.5)
        ..lineTo(142, 62)
        ..lineTo(140, 57.5)
        ..lineTo(135, 56)
        ..lineTo(140, 54.5)
        ..close(),
      Paint()..color = const Color(0xff6366f1),
    );
    canvas.drawPath(
      Path()
        ..moveTo(20, 42)
        ..lineTo(21.5, 45.5)
        ..lineTo(25, 47)
        ..lineTo(21.5, 48.5)
        ..lineTo(20, 52)
        ..lineTo(18.5, 48.5)
        ..lineTo(15, 47)
        ..lineTo(18.5, 45.5)
        ..close(),
      Paint()..color = const Color(0xffec4899),
    );
    canvas.drawCircle(const Offset(110, 118), 3.5, Paint()..color = const Color(0xff3b82f6).withValues(alpha: 0.7));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ReportCardPainter oldDelegate) => false;
}
