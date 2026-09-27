import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../navigation/router.dart';
import '../../../theme/theme.dart';
import '../../../ui/page_state.dart';
import '../../../ui/text.dart';

/// Amber "read-only" strip used at the bottom of attendance / results / payments.
class ReadOnlyNotice extends ConsumerWidget {
  final String text;
  const ReadOnlyNotice({super.key, required this.text});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(isDarkProvider);
    return Container(
      padding: const EdgeInsets.all(Spacing.lg),
      decoration: BoxDecoration(
        color: isDark ? const Color.fromRGBO(245, 158, 11, 0.12) : Palette.amber[50],
        border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : Palette.amber[200]!),
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Row(
        spacing: Spacing.md,
        children: [
          Icon(LucideIcons.eye, size: 20, color: Palette.amber[600]),
          Expanded(child: AppText(text, variant: TextVariant.caption, tone: TextTone.muted)),
        ],
      ),
    );
  }
}

/// Web: Eye icon + "No Students Linked" (attendance/results/payments copy).
class NoStudentsLinked extends ConsumerWidget {
  final String description;
  const NoStudentsLinked({super.key, this.description = 'Contact the administrator to link your account.'});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return EmptyState(
      title: 'No Students Linked',
      description: description,
      icon: Icon(LucideIcons.eye, size: 26, color: c.mutedForeground),
      actionLabel: 'Contact Admin',
      action: () => context.pushShared('contact'),
    );
  }
}
