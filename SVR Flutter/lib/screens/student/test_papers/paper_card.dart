import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../hooks/use_layout.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import '../question_papers/illustrations.dart';
import 'papers_data.dart';

/// RN `renderPaper`: badges row, title, and the dual "Question Paper" / "Answer Sheet" action cells.
class PaperCard extends ConsumerWidget {
  final Paper paper;
  final bool busy;
  final VoidCallback onInfo;
  final VoidCallback onDownload;
  final VoidCallback onViewSubmission;
  final VoidCallback? onViewCorrected;
  final VoidCallback onUpload;
  const PaperCard({
    super.key,
    required this.paper,
    required this.busy,
    required this.onInfo,
    required this.onDownload,
    required this.onViewSubmission,
    this.onViewCorrected,
    required this.onUpload,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final p = paper;
    final tuition = p.isTuition;
    final sub = p.submission;
    final subject = (p.batch?.subject ?? '').isNotEmpty ? p.batch!.subject : 'General';
    final batchName = (p.batch?.name ?? '').isNotEmpty ? p.batch!.name : 'Assigned Test';

    Widget pill({required Color bg, required Color border, required Widget child, double radius = Radii.md, double? maxWidth}) => Container(
          constraints: maxWidth != null ? BoxConstraints(maxWidth: maxWidth) : null,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(radius), border: Border.all(color: border)),
          child: child,
        );

    // Answer-sheet cell tint set (amber = in-class, emerald = submitted, indigo = pending).
    final (cellBg, cellBorder, iconBg, iconBorder, tint) = tuition
        ? (
            isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : const Color(0xfffefce8),
            isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!,
            isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[100]!,
            Palette.amber[300]!,
            Palette.amber[isDark ? 400 : 700]!,
          )
        : sub != null
            ? (
                isDark ? const Color.fromRGBO(16, 185, 129, 0.1) : const Color(0xfff0fdf4),
                isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!,
                isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : Palette.emerald[100]!,
                Palette.emerald[300]!,
                Palette.emerald[isDark ? 400 : 700]!,
              )
            : (
                isDark ? const Color.fromRGBO(99, 102, 241, 0.1) : const Color(0xfff5f7ff),
                isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!,
                isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100]!,
                Palette.indigo[300]!,
                Palette.indigo[isDark ? 400 : 700]!,
              );

    Widget cellIcon(Color bg, Color border, Widget icon) => Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10), border: Border.all(color: border)),
          child: Center(child: icon),
        );

    Widget cell({required Color bg, required Color border, required Widget head, required Widget action}) => Container(
          padding: const EdgeInsets.all(Spacing.sm + 2),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: border), boxShadow: Shadows.card),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.sm,
            children: [head, action],
          ),
        );

    Widget cellHead(Widget icon, String caption, Color captionColor, String status, Color statusColor) => Row(
          spacing: Spacing.xs + 2,
          children: [
            icon,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(caption, fontSize: 8, fontWeight: FontWeight.w800, color: captionColor, style: const TextStyle(letterSpacing: 0.5)),
                  Padding(padding: const EdgeInsets.only(top: 1), child: AppText(status, fontSize: 11, fontWeight: FontWeight.w800, color: statusColor, maxLines: 1)),
                ],
              ),
            ),
          ],
        );

    return GlowCard(
      color: c.card,
      borderColor: isDark ? c.cardBorder : Palette.slate[200]!,
      orbs: [AmbientOrb(color: tuition ? Palette.amber[500]! : Palette.purple[500]!, opacity: isDark ? 0.12 : 0.06, size: 120, top: -20, right: -20)],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          // 1. Header Badges Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.xs,
            children: [
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    pill(
                      bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : Palette.indigo[50]!,
                      border: isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : Palette.indigo[200]!,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Icon(LucideIcons.bookOpen, size: 11, color: Palette.indigo[isDark ? 400 : 700]),
                          Flexible(child: AppText(subject, fontSize: 11, fontWeight: FontWeight.w800, color: Palette.indigo[isDark ? 300 : 700], maxLines: 1)),
                        ],
                      ),
                    ),
                    pill(
                      bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!,
                      border: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!,
                      maxWidth: 140,
                      child: AppText(batchName, fontSize: 10, fontWeight: FontWeight.w600, color: c.foreground, maxLines: 1),
                    ),
                    pill(
                      bg: tuition
                          ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.14) : const Color(0xfffffbeb))
                          : (isDark ? const Color.fromRGBO(59, 130, 246, 0.14) : const Color(0xffeff6ff)),
                      border: tuition
                          ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!)
                          : (isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!),
                      child: AppText(
                        tuition ? 'In-Class Test' : 'Home Exam',
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        maxLines: 1,
                        color: tuition ? Palette.amber[isDark ? 400 : 700] : Palette.blue[isDark ? 400 : 700],
                      ),
                    ),
                  ],
                ),
              ),
              Tap(
                semanticsLabel: 'Paper Details',
                onTap: onInfo,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
                  ),
                  child: Icon(LucideIcons.info, size: 16, color: c.mutedForeground),
                ),
              ),
            ],
          ),

          // 2. Test Title & Description
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
            children: [
              AppText(p.title, fontSize: 16, fontWeight: FontWeight.w900, color: c.foreground, maxLines: 2, style: const TextStyle(letterSpacing: -0.2)),
              if (p.description != null && p.description!.isNotEmpty) AppText(p.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
            ],
          ),

          // 3. Dual Action Cells
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Builder(
              builder: (context) {
                final cells = [
                  cell(
                    bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.03) : Palette.slate[50]!,
                    border: isDark ? c.cardBorder : Palette.slate[200]!,
                    head: cellHead(
                      cellIcon(
                        isDark ? const Color.fromRGBO(99, 102, 241, 0.15) : Palette.indigo[50]!,
                        isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!,
                        Icon(LucideIcons.fileText, size: 16, color: Palette.indigo[isDark ? 400 : 600]),
                      ),
                      'QUESTION PAPER',
                      Palette.slate[400]!,
                      p.fileUrl.isNotEmpty ? 'PDF Ready' : 'Pending Upload',
                      c.foreground,
                    ),
                    action: AppButton(
                      title: p.fileUrl.isNotEmpty ? 'Get Paper' : 'Unavailable',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      disabled: p.fileUrl.isEmpty,
                      onPressed: onDownload,
                      icon: Icon(LucideIcons.download, size: 13, color: c.foreground),
                    ),
                  ),
                  cell(
                    bg: cellBg,
                    border: cellBorder,
                    head: cellHead(
                      cellIcon(
                        iconBg,
                        iconBorder,
                        Icon(tuition ? LucideIcons.graduationCap : sub != null ? LucideIcons.circleCheck : LucideIcons.clock, size: 16, color: tint),
                      ),
                      'ANSWER SHEET',
                      tint,
                      tuition
                          ? 'Physical Review'
                          : sub != null
                              ? (sub.grade != null && sub.grade!.isNotEmpty ? 'Grade: ${sub.grade}' : 'Submitted')
                              : 'Not Submitted',
                      tint,
                    ),
                    action: tuition
                        ? Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            decoration: BoxDecoration(
                              color: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[100],
                              borderRadius: BorderRadius.circular(Radii.md),
                            ),
                            alignment: Alignment.center,
                            child: AppText('In-Class Evaluation', fontSize: 10, fontWeight: FontWeight.w800, color: Palette.amber[isDark ? 300 : 800]),
                          )
                        : sub != null
                            ? AppButton(
                                title: 'View Sheet',
                                size: ButtonSize.sm,
                                variant: ButtonVariant.outline,
                                onPressed: onViewSubmission,
                                icon: Icon(LucideIcons.eye, size: 13, color: c.foreground),
                              )
                            : AppButton(
                                title: busy ? 'Saving...' : 'Upload',
                                size: ButtonSize.sm,
                                loading: busy,
                                onPressed: onUpload,
                                color: Palette.indigo[600],
                                icon: const Icon(LucideIcons.upload, size: 13, color: Palette.white),
                              ),
                  ),
                ];
                // Side by side normally; stacked on 320 dp phones where a 110 dp cell cannot hold
                // "Unavailable" at 1.6x text scale.
                final textScaler = MediaQuery.textScalerOf(context);
                final rowHeight = math.max(104.0, textScaler.scale(76.0) + 28.0);
                return layoutOf(context).isSmall
                    ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: cells)
                    : SizedBox(
                        height: rowHeight,
                        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: Spacing.sm, children: [for (final w in cells) Expanded(child: w)]),
                      );
              },
            ),
          ),
          if (sub != null && ((sub.feedback != null && sub.feedback!.isNotEmpty) || (sub.correctedFileUrl != null && sub.correctedFileUrl!.isNotEmpty)))
            Container(
              padding: const EdgeInsets.all(Spacing.sm + 2),
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(16, 185, 129, 0.1) : const Color(0xFFECFDF5),
                borderRadius: BorderRadius.circular(Radii.lg),
                border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 6,
                children: [
                  if (sub.feedback != null && sub.feedback!.isNotEmpty)
                    AppText(
                      'Tutor Remark: ${sub.feedback}',
                      variant: TextVariant.caption,
                      color: isDark ? const Color(0xFFD1FAE5) : const Color(0xFF065F46),
                    ),
                  if (sub.correctedFileUrl != null && sub.correctedFileUrl!.isNotEmpty && onViewCorrected != null)
                    AppButton(
                      title: 'View Corrected${sub.correctedFileName != null && sub.correctedFileName!.isNotEmpty ? ': ${sub.correctedFileName}' : ' File'}',
                      size: ButtonSize.sm,
                      variant: ButtonVariant.outline,
                      onPressed: onViewCorrected!,
                      icon: const Icon(LucideIcons.fileCheck, size: 13, color: Color(0xFF059669)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
