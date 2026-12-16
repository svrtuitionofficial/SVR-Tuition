import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../models/models.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'papers_data.dart';

class _FilterOption {
  final String id, label;
  final String? sub;
  const _FilterOption(this.id, this.label, this.sub);
}

/// "Filter by Batch" sheet. Resolves with the picked id ('all' | 'personal' | batchId) or null when dismissed.
Future<String?> showBatchFilterSheet(BuildContext context, {required String current, required bool hasPersonal, required List<Batch> batches}) {
  final options = [
    const _FilterOption('all', 'All Test Papers', 'Show all tests'),
    if (hasPersonal) const _FilterOption('personal', 'Personal Tests', 'Tests assigned specifically to you'),
    for (final b in batches) _FilterOption(b.id, b.name, b.subject),
  ];
  return showAppSheet<String>(
    context,
    title: 'Filter by Batch',
    subtitle: 'Filter test papers by your assigned batches.',
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final c = ref.watch(colorsProvider);
        final isDark = ref.watch(isDarkProvider);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              for (final o in options)
                () {
                  final selected = current == o.id;
                  return Semantics(
                    button: true,
                    selected: selected,
                    child: Material(
                      color: selected ? (isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : Palette.indigo[50]!) : c.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(Radii.xl),
                        side: BorderSide(color: selected ? Palette.indigo[500]! : c.cardBorder),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => Navigator.of(ctx).pop(o.id),
                        child: Padding(
                          padding: const EdgeInsets.all(Spacing.md),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  spacing: 2,
                                  children: [
                                    AppText(o.label, fontSize: 14, fontWeight: FontWeight.w800, color: selected ? Palette.indigo[isDark ? 300 : 700] : c.foreground),
                                    if (o.sub != null && o.sub!.isNotEmpty) AppText(o.sub!, variant: TextVariant.small, tone: TextTone.muted),
                                  ],
                                ),
                              ),
                              if (selected) Icon(LucideIcons.circleCheck, size: 18, color: Palette.indigo[600]),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }(),
            ],
          ),
        );
      },
    ),
  );
}

/// "Test Paper Details" sheet. [uploadingId] drives the upload button's busy state while the sheet is open.
Future<void> showPaperDetailSheet(
  BuildContext context, {
  required Paper detail,
  required ValueNotifier<String?> uploadingId,
  required void Function(Paper p, BuildContext sheetContext) onUpload,
  required void Function(Paper p) onDownload,
  void Function(Paper p)? onViewCorrected,
}) {
  return showAppSheet<void>(
    context,
    title: 'Test Paper Details',
    subtitle: 'Review full exam instructions & grading status.',
    footer: Builder(
      builder: (ctx) => Row(
        spacing: Spacing.sm,
        children: [
          Expanded(child: AppButton(title: 'Close', variant: ButtonVariant.outline, onPressed: () => Navigator.of(ctx).pop())),
          if (detail.fileUrl.isNotEmpty)
            Expanded(
              child: AppButton(
                title: 'Download Paper',
                color: Palette.indigo[600],
                onPressed: () {
                  onDownload(detail);
                  Navigator.of(ctx).pop();
                },
                icon: const Icon(LucideIcons.download, size: 14, color: Palette.white),
              ),
            ),
        ],
      ),
    ),
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final c = ref.watch(colorsProvider);
        final isDark = ref.watch(isDarkProvider);
        final sub = detail.submission;
        final scheduled = detail.testDate.isNotEmpty && DateTime.tryParse(detail.testDate) != null
            ? DateFormat('EEEE, MMMM d, y').format(DateTime.parse(detail.testDate))
            : 'Unscheduled';
        final uploadedAt = sub?.submittedAt != null && DateTime.tryParse(sub!.submittedAt!) != null
            ? DateFormat('M/d/y, h:mm:ss a').format(DateTime.parse(sub.submittedAt!).toLocal())
            : (sub?.submittedAt ?? '');
        final subject = (detail.batch?.subject ?? '').isNotEmpty ? detail.batch!.subject : 'General';

        Widget box({required Color bg, required Color border, required List<Widget> children}) => Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: border)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 6, children: children),
            );

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      AppBadge(label: subject, tone: BadgeTone.primary),
                      AppBadge(label: detail.isTuition ? 'In-Class Test' : 'Home Exam', tone: detail.isTuition ? BadgeTone.warning : BadgeTone.info),
                    ],
                  ),
                  AppText(detail.title, fontSize: 18, fontWeight: FontWeight.w900, color: c.foreground, style: const TextStyle(letterSpacing: -0.3)),
                  AppText('Scheduled: $scheduled', variant: TextVariant.caption, tone: TextTone.muted),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  const AppText('Instructions & Topics', variant: TextVariant.label, fontWeight: FontWeight.w800),
                  AppText(
                    detail.description != null && detail.description!.isNotEmpty ? detail.description! : 'No instructions provided.',
                    variant: TextVariant.body,
                    tone: TextTone.muted,
                    style: const TextStyle(height: 20 / 16),
                  ),
                ],
              ),
              if (sub != null)
                box(
                  bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : const Color(0xfff0fdf4),
                  border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!,
                  children: [
                    Row(
                      spacing: Spacing.sm,
                      children: [
                        Icon(LucideIcons.circleCheck, size: 16, color: Palette.emerald[600]),
                        AppText('Answer Sheet Submitted', variant: TextVariant.label, color: Palette.emerald[isDark ? 400 : 700], fontWeight: FontWeight.w800),
                      ],
                    ),
                    if (sub.grade != null && sub.grade!.isNotEmpty) AppBadge(label: 'Grade: ${sub.grade}', tone: BadgeTone.success),
                    AppText('File: ${sub.fileName != null && sub.fileName!.isNotEmpty ? sub.fileName : 'Submitted'}', variant: TextVariant.caption, tone: TextTone.muted),
                    AppText('Uploaded: $uploadedAt', variant: TextVariant.caption, tone: TextTone.muted),
                    if (sub.feedback != null && sub.feedback!.isNotEmpty)
                      AppText('Tutor Remark: ${sub.feedback}', variant: TextVariant.caption, color: Palette.emerald[isDark ? 300 : 800]),
                    if (sub.correctedFileUrl != null && sub.correctedFileUrl!.isNotEmpty && onViewCorrected != null)
                      AppButton(
                        title: 'View Corrected${sub.correctedFileName != null && sub.correctedFileName!.isNotEmpty ? ': ${sub.correctedFileName}' : ' File'}',
                        size: ButtonSize.sm,
                        variant: ButtonVariant.outline,
                        onPressed: () => onViewCorrected(detail),
                        icon: Icon(LucideIcons.fileCheck, size: 14, color: Palette.emerald[600]),
                      ),
                  ],
                )
              else if (!detail.isTuition)
                box(
                  bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : const Color(0xfff5f7ff),
                  border: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : Palette.indigo[200]!,
                  children: [
                    AppText('Answer sheet not submitted yet', variant: TextVariant.caption, color: Palette.indigo[isDark ? 300 : 700], fontWeight: FontWeight.w700),
                    ValueListenableBuilder<String?>(
                      valueListenable: uploadingId,
                      builder: (_, id, _) {
                        final busy = id == detail.id;
                        return Align(
                          alignment: Alignment.centerLeft,
                          child: AppButton(
                            title: busy ? 'Saving...' : 'Upload Answer Sheet',
                            size: ButtonSize.sm,
                            loading: busy,
                            color: Palette.indigo[600],
                            onPressed: () => onUpload(detail, ctx),
                            icon: const Icon(LucideIcons.upload, size: 14, color: Palette.white),
                          ),
                        );
                      },
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    ),
  );
}
