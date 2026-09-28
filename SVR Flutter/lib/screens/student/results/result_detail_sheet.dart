/// "Comprehensive Details Modal" of the student Results screen (RN `<Sheet visible={!!detail}>`).
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/files.dart';
import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'result_card.dart';
import 'results_data.dart';

Future<void> showResultDetailSheet(BuildContext context, ResultItem detail) => showAppSheet<void>(
      context,
      footer: Builder(builder: (ctx) => AppButton(title: 'Close', variant: ButtonVariant.outline, fullWidth: true, onPressed: () => Navigator.of(ctx).pop())),
      builder: (_) => ResultDetailSheet(detail: detail),
    );

class ResultDetailSheet extends ConsumerWidget {
  final ResultItem detail;
  const ResultDetailSheet({super.key, required this.detail});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final subj = getSubjectMeta(detail.title.isNotEmpty ? detail.title : detail.batchName, isDark);
    final cat = categoryMeta[detail.category]!;
    final pct = detail.percentage;
    final pass = (pct ?? 0) >= 40;

    final photos = detail.source == ResultSource.exam
        ? (detail.marksheetPhotos != null && detail.marksheetPhotos!.isNotEmpty
            ? detail.marksheetPhotos!
            : detail.marksheetUrl != null && detail.marksheetUrl!.isNotEmpty
                ? [MarksheetPhoto(url: detail.marksheetUrl!, name: detail.marksheetFileName?.isNotEmpty == true ? detail.marksheetFileName : 'Marksheet')]
                : const <MarksheetPhoto>[])
        : const <MarksheetPhoto>[];

    final date = detail.date != null ? DateTime.tryParse(detail.date!)?.toLocal() : null;
    final captionStyle = TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: Palette.slate[400]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        // Modal Header
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Row(
              spacing: 12,
              children: [
                SubjectSquircle(subj: subj, size: 44, radius: 14, shadow: false),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          CategoryBadge(meta: cat, text: cat.long, withIcon: false),
                          if (detail.batchName != null)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
                                borderRadius: BorderRadius.circular(Radii.sm),
                                border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
                              ),
                              child: Text(detail.batchName!, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: c.foreground)),
                            ),
                        ],
                      ),
                      Text(detail.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, letterSpacing: -0.2, height: 23 / 18, color: c.foreground)),
                    ],
                  ),
                ),
              ],
            ),
            if (date != null)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  spacing: 4,
                  children: [
                    Icon(LucideIcons.calendar, size: 12, color: c.mutedForeground),
                    Flexible(child: AppText(DateFormat('EEEE, MMMM d, y').format(date), variant: TextVariant.caption, tone: TextTone.muted)),
                  ],
                ),
              ),
          ],
        ),

        // Score Breakdown Box
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(255, 255, 255, 0.03) : Palette.slate[50],
            borderRadius: BorderRadius.circular(Radii.xl),
            border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!),
            boxShadow: shadows ? Shadows.card : null,
          ),
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text('SCORE OBTAINED', style: captionStyle),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      spacing: 2,
                      children: [
                        Text(
                          detail.score != null ? numStr(detail.score) : (detail.rawGrade?.isNotEmpty == true ? detail.rawGrade! : '—'),
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.4, color: Palette.indigo[isDark ? 400 : 600]),
                        ),
                        if (detail.totalMarks != null && detail.totalMarks != 0) Text('/ ${numStr(detail.totalMarks)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.mutedForeground)),
                      ],
                    ),
                  ],
                ),
              ),
              if (pct != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  spacing: 4,
                  children: [
                    Text('EVALUATION', style: captionStyle),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: pass ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100]) : (isDark ? const Color.fromRGBO(244, 63, 94, 0.2) : Palette.rose[100]),
                        borderRadius: BorderRadius.circular(Radii.sm),
                      ),
                      child: Text(
                        '${pct.toStringAsFixed(1)}% • ${pass ? 'PASS' : 'FAIL'}',
                        style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: pass ? Palette.emerald[isDark ? 300 : 800] : Palette.rose[isDark ? 300 : 800]),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),

        // Teacher Feedback Card
        if (detail.remarks != null && detail.remarks!.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : const Color(0xfff5f7ff),
              borderRadius: BorderRadius.circular(Radii.xl),
              border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : Palette.indigo[200]!),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 5,
              children: [
                Row(
                  spacing: 6,
                  children: [
                    Icon(LucideIcons.messageSquare, size: 13, color: Palette.indigo[600]),
                    Text('Teacher Feedback', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Palette.indigo[isDark ? 300 : 700])),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 18),
                  child: Text('"${detail.remarks}"', style: TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, height: 18 / 12.5, color: c.foreground)),
                ),
              ],
            ),
          ),

        // Marksheet Attachments
        if (photos.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.xs,
            children: [
              Text('MARKSHEET ATTACHMENTS (${photos.length})', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: Palette.slate[400])),
              for (final (i, p) in photos.indexed)
                Semantics(
                  link: true,
                  child: Tap(
                    onTap: () => openExternal(p.url, context: context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(255, 255, 255, 0.04) : c.card,
                        borderRadius: BorderRadius.circular(Radii.xl),
                        border: Border.all(color: isDark ? c.cardBorder : Palette.slate[200]!),
                        boxShadow: shadows ? Shadows.card : null,
                      ),
                      child: Row(
                        spacing: Spacing.sm,
                        children: [
                          Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50], borderRadius: BorderRadius.circular(8)),
                            child: Center(child: Icon(LucideIcons.fileImage, size: 15, color: Palette.emerald[600])),
                          ),
                          Expanded(
                            child: Text(
                              '${photos.length == 1 ? 'View Marksheet Photo' : 'Marksheet Page ${i + 1}'}${p.name != null && p.name!.isNotEmpty ? ' • ${p.name}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.foreground),
                            ),
                          ),
                          Icon(LucideIcons.externalLink, size: 14, color: c.mutedForeground),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}
