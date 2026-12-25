import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/work_done.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

class PrivacyFieldToggles extends ConsumerWidget {
  final WorkDonePrivacyFlags privacy;
  final String preview;
  final String? error;
  final ValueChanged<WorkDonePrivacyFlags> onChanged;

  const PrivacyFieldToggles({
    super.key,
    required this.privacy,
    required this.preview,
    required this.onChanged,
    this.error,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shared = privacy.showToStudent;
    final count = countVisibleFields(privacy);

    final bg = shared
        ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : Palette.emerald[50]!)
        : (isDark ? const Color.fromRGBO(245, 158, 11, 0.10) : Palette.amber[50]!);
    final border = shared
        ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.45) : Palette.emerald[200]!)
        : (isDark ? const Color.fromRGBO(245, 158, 11, 0.40) : Palette.amber[200]!);
    final accent = shared
        ? (isDark ? Palette.emerald[400]! : Palette.emerald[700]!)
        : (isDark ? Palette.amber[400]! : Palette.amber[700]!);

    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.sm,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Icon(shared ? LucideIcons.eye : LucideIcons.eyeOff, size: 18, color: accent),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const AppText('Show to Student & Parent', variant: TextVariant.label),
                    AppText(
                      shared
                          ? 'Visible ($count/$totalWorkDonePrivacyFields fields shared). Unchecked fields stay hidden on the server.'
                          : 'Private draft — only tutors and admins can see this entry.',
                      variant: TextVariant.small,
                      tone: TextTone.muted,
                    ),
                  ],
                ),
              ),
              Switch.adaptive(
                value: shared,
                onChanged: (v) => onChanged(privacy.copyWith(showToStudent: v)),
              ),
            ],
          ),
          if (shared) ...[
            Divider(color: border, height: 1),
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                AppButton(
                  title: 'All except Notes',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: () => onChanged(const WorkDonePrivacyFlags(showToStudent: true)),
                ),
                AppButton(
                  title: 'Subject & Time',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: () => onChanged(const WorkDonePrivacyFlags(
                    showToStudent: true,
                    showSubject: true,
                    showTiming: true,
                    showTopic: false,
                    showPortions: false,
                    showPages: false,
                    showTutor: false,
                    showNotes: false,
                  )),
                ),
                AppButton(
                  title: 'Everything',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: () => onChanged(const WorkDonePrivacyFlags(
                    showToStudent: true,
                    showSubject: true,
                    showTiming: true,
                    showTopic: true,
                    showPortions: true,
                    showPages: true,
                    showTutor: true,
                    showNotes: true,
                  )),
                ),
              ],
            ),
            Wrap(
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                AppChip(
                  label: 'Subject',
                  selected: privacy.showSubject,
                  onTap: () => onChanged(privacy.copyWith(showSubject: !privacy.showSubject)),
                ),
                AppChip(
                  label: 'Timing',
                  selected: privacy.showTiming,
                  onTap: () => onChanged(privacy.copyWith(showTiming: !privacy.showTiming)),
                ),
                AppChip(
                  label: 'Topic',
                  selected: privacy.showTopic,
                  onTap: () => onChanged(privacy.copyWith(showTopic: !privacy.showTopic)),
                ),
                AppChip(
                  label: 'Portions',
                  selected: privacy.showPortions,
                  onTap: () => onChanged(privacy.copyWith(showPortions: !privacy.showPortions)),
                ),
                AppChip(
                  label: 'Pages',
                  selected: privacy.showPages,
                  onTap: () => onChanged(privacy.copyWith(showPages: !privacy.showPages)),
                ),
                AppChip(
                  label: 'Tutor',
                  selected: privacy.showTutor,
                  onTap: () => onChanged(privacy.copyWith(showTutor: !privacy.showTutor)),
                ),
                AppChip(
                  label: 'Notes',
                  selected: privacy.showNotes,
                  onTap: () => onChanged(privacy.copyWith(showNotes: !privacy.showNotes)),
                ),
              ],
            ),
            Container(
              padding: const EdgeInsets.all(Spacing.sm),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: BorderRadius.circular(Radii.md),
                border: Border.all(color: border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: Spacing.xs,
                children: [
                  Icon(LucideIcons.sparkles, size: 14, color: accent),
                  Expanded(
                    child: AppText(
                      'Student sees: $preview',
                      variant: TextVariant.small,
                      tone: TextTone.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (error != null)
              AppText(error!, variant: TextVariant.small, tone: TextTone.destructive),
          ],
        ],
      ),
    );
  }
}
