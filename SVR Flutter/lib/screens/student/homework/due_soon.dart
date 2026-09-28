import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'homework_index.dart';
import 'homework_item.dart';
import 'homework_shared.dart';

/// Red (overdue) / amber (due within two days) accent, shared by the "Due soon" rows and the list cards.
Color? urgencyColor(HomeworkUrgency u, bool isDark) => switch (u) {
  HomeworkUrgency.overdue => isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48),
  HomeworkUrgency.soon => isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
  HomeworkUrgency.none => null,
};

/// "DUE SOON" block pinned above the Homework list: unsubmitted work that is overdue or due within two days.
/// [total] is how many the index knows about; [items] the loaded rows (at most a handful).
class HomeworkDueSoon extends ConsumerWidget {
  final List<HomeworkItem> items;
  final int total;
  final String today;
  final void Function(HomeworkItem hw) onOpen;
  const HomeworkDueSoon({super.key, required this.items, required this.total, required this.today, required this.onOpen});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final hair = 1 / MediaQuery.devicePixelRatioOf(context);
    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.xl),
          border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : const Color(0xFFFDE68A)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            Row(
              spacing: 6,
              children: [
                Icon(LucideIcons.alarmClock, size: 14, color: urgencyColor(HomeworkUrgency.soon, isDark)),
                Expanded(
                  child: AppText(
                    'DUE SOON ($total)',
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                    color: urgencyColor(HomeworkUrgency.soon, isDark),
                    maxLines: 1,
                    style: const TextStyle(letterSpacing: 0.8),
                  ),
                ),
              ],
            ),
            for (final hw in items)
              () {
                final u = homeworkUrgency(submitted: hw.submission != null, dueDate: hw.dueDate, today: today);
                final color = urgencyColor(u, isDark) ?? c.mutedForeground;
                final batch = hw.batch?.name ?? '';
                return Semantics(
                  button: true,
                  key: ValueKey(hw.id),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(Radii.md),
                    onTap: () => onOpen(hw),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: kTouchTarget),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      decoration: BoxDecoration(
                        border: Border(
                          top: BorderSide(color: c.border, width: hair),
                        ),
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          Container(
                            width: 4,
                            height: 32,
                            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AppText(hw.title, fontSize: 13, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 2),
                                AppText(
                                  [getDueStatus(hw.dueDate).label, if (batch.isNotEmpty) batch].join(' • '),
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: color,
                                  maxLines: 1,
                                ),
                              ],
                            ),
                          ),
                          Icon(LucideIcons.chevronRight, size: 14, color: c.mutedForeground),
                        ],
                      ),
                    ),
                  ),
                );
              }(),
            if (total > items.length) AppText('+${total - items.length} more below', fontSize: 11, color: c.mutedForeground),
          ],
        ),
      ),
    );
  }
}
