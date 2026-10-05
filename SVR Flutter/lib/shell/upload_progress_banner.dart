import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/device_profile.dart';
import '../lib/file_validation.dart';
import '../lib/upload_progress.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

/// Global "Uploading… 65%" banner fed by uploadFile(). Shows real multipart byte progress
/// so large PDFs / camera scans on slow networks don't look frozen. Cancel aborts the task.
class UploadProgressBanner extends ConsumerWidget {
  const UploadProgressBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final jobs = ref.watch(uploadProgressProvider);
    if (jobs.isEmpty) return const SizedBox.shrink();
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final accent = isDark ? Palette.indigo[400]! : Palette.indigo[600]!;
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));

    return Positioned(
      top: MediaQuery.paddingOf(context).top + 64,
      left: Spacing.lg,
      right: Spacing.lg,
      child: Column(
        spacing: Spacing.sm,
        children: [
          for (final j in jobs)
            () {
              final pct = uploadPercent(j);
              final indeterminate = j.totalBytes == 0;
              // Own layer per card: byte-progress ticks repaint the bar, not the screen underneath.
              return RepaintBoundary(
                key: ValueKey(j.id),
                child: Semantics(
                  liveRegion: true,
                  label: 'Uploading ${j.name}',
                  value: '$pct%',
                  child: Container(
                    padding: const EdgeInsets.all(Spacing.md),
                    decoration: BoxDecoration(
                      color: c.card,
                      borderRadius: BorderRadius.circular(Radii.lg),
                      border: Border.all(color: isDark ? Palette.indigo[800]! : Palette.indigo[200]!),
                      boxShadow: shadows ? Shadows.raised : null,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: Spacing.sm,
                      children: [
                        Row(
                          spacing: Spacing.md,
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[50], borderRadius: BorderRadius.circular(Radii.md)),
                              child: Center(child: Icon(LucideIcons.cloudUpload, size: 18, color: accent)),
                            ),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  AppText('Uploading ${j.name}… ${indeterminate ? '' : '$pct%'}', variant: TextVariant.label, maxLines: 1),
                                  AppText(
                                    '${indeterminate ? 'Preparing…' : '${formatFileSize(j.bytesSent)} of ${formatFileSize(j.totalBytes)}'}${pct >= 100 ? ' · Waiting for server' : ''}',
                                    variant: TextVariant.small,
                                    tone: TextTone.muted,
                                  ),
                                ],
                              ),
                            ),
                            if (j.cancel != null) AppIconButton(label: 'Cancel upload', size: 32, onPressed: j.cancel, icon: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
                          ],
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: Container(
                            height: 6,
                            color: c.muted,
                            alignment: Alignment.centerLeft,
                            child: FractionallySizedBox(
                              widthFactor: (indeterminate ? 30 : pct.clamp(2, 100)) / 100,
                              child: DecoratedBox(decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3))),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }(),
        ],
      ),
    );
  }
}
