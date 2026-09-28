import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../hooks/use_windowed.dart';
import '../../../lib/date_utils.dart' show formatRupees;
import '../../../lib/tuition_dues.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// Students who owe fees (this month or earlier), the longest overdue first, then the larger amount.
/// The months and amounts come from `computeStudentDues`; nothing is recomputed here.
List<StudentDuesItem> feeDefaulters(Iterable<StudentDuesItem> all, {int minMonths = 1}) =>
    all.where((i) => i.dues.totalDuePaise > 0 && i.dues.unpaidMonths.length >= minMonths).toList()..sort((a, b) {
      final months = b.dues.unpaidMonths.length.compareTo(a.dues.unpaidMonths.length);
      return months != 0 ? months : b.dues.totalDuePaise.compareTo(a.dues.totalDuePaise);
    });

/// "Jun, Jul, Aug 2026": the unpaid months, the year once when they share it.
String unpaidMonthsLabel(StudentDuesSummary dues) {
  final m = dues.unpaidMonths;
  if (m.isEmpty) return '';
  String short(MonthDueState s) => s.monthName.substring(0, 3);
  final sameYear = m.every((s) => s.year == m.first.year);
  return sameYear ? '${m.map(short).join(', ')} ${m.first.year}' : m.map((s) => '${short(s)} ${s.year}').join(', ');
}

/// Fee defaulters inside the admin Payments tab: who owes, for how long, and one tap to remind (WhatsApp),
/// notify the family in the app, call, or record the payment.
class FeeDefaultersView extends HookConsumerWidget {
  /// Every student with dues, already searched; sorted here.
  final List<StudentDuesItem> items;
  final Widget searchField;
  final bool emailing;
  final VoidCallback onEmailAll;
  final ValueChanged<List<StudentDuesItem>> onNotifyAll;
  final ValueChanged<StudentDuesItem> onOpen, onRecord, onRemind, onNotify, onCall;
  const FeeDefaultersView({
    super.key,
    required this.items,
    required this.searchField,
    required this.emailing,
    required this.onEmailAll,
    required this.onNotifyAll,
    required this.onOpen,
    required this.onRecord,
    required this.onRemind,
    required this.onNotify,
    required this.onCall,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final minMonths = useState(1);
    final list = useMemoized(() => feeDefaulters(items, minMonths: minMonths.value), [items, minMonths.value]);
    final rows = useWindowed(list);
    final total = useMemoized(() => list.fold<int>(0, (a, i) => a + i.dues.totalDuePaise), [list]);
    final families = list.length == 1 ? '1 family' : '${list.length} families';

    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CardHeader(title: 'Fee Defaulters (${list.length})', subtitle: 'Owed in all: ${formatRupees(total)} • Longest overdue first'),
          searchField,
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
            child: Segmented<int>(
              value: minMonths.value,
              onChanged: (v) => minMonths.value = v,
              options: const [
                SegmentOption(value: 1, label: 'All'),
                SegmentOption(value: 2, label: '2+ months'),
                SegmentOption(value: 3, label: '3+ months'),
              ],
            ),
          ),
          if (list.isEmpty)
            EmptyState(
              title: items.isEmpty ? 'No fee defaulters' : 'Nobody owes that long',
              description: items.isEmpty ? 'Every student matching the search is paid up to this month.' : 'Pick a shorter period to see who owes.',
              icon: Icon(LucideIcons.badgeCheck, size: 26, color: Palette.emerald[600]),
            )
          else ...[
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.sm,
              children: [
                AppButton(
                  title: 'Notify $families',
                  size: ButtonSize.sm,
                  onPressed: () => onNotifyAll(list),
                  icon: const Icon(LucideIcons.bellRing, size: 15, color: Palette.white),
                ),
                AppButton(
                  title: 'Send reminder emails',
                  size: ButtonSize.sm,
                  variant: ButtonVariant.outline,
                  onPressed: onEmailAll,
                  loading: emailing,
                  icon: Icon(LucideIcons.sendHorizontal, size: 15, color: c.foreground),
                ),
              ],
            ),
            for (var i = 0; i < rows.visible.length; i++)
              DefaulterRow(
                key: ValueKey(rows.visible[i].student.id),
                item: rows.visible[i],
                isLast: i == rows.visible.length - 1,
                onOpen: () => onOpen(rows.visible[i]),
                onRecord: () => onRecord(rows.visible[i]),
                onRemind: () => onRemind(rows.visible[i]),
                onNotify: () => onNotify(rows.visible[i]),
                onCall: () => onCall(rows.visible[i]),
              ),
            ShowMore(remaining: rows.remaining, pageSize: rows.pageSize, onTap: rows.showMore),
          ],
        ],
      ),
    );
  }
}

/// One defaulter. Its own repaint layer, so a list of them scrolls without repainting neighbours.
class DefaulterRow extends ConsumerWidget {
  final StudentDuesItem item;
  final bool isLast;
  final VoidCallback onOpen, onRecord, onRemind, onNotify, onCall;
  const DefaulterRow({
    super.key,
    required this.item,
    required this.isLast,
    required this.onOpen,
    required this.onRecord,
    required this.onRemind,
    required this.onNotify,
    required this.onCall,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final s = item.student;
    final dues = item.dues;
    final months = dues.unpaidMonths.length;
    final phone = familyPhone(s);
    final name = studentLabel(s);
    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: Spacing.md),
        decoration: isLast
            ? null
            : BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)),
                ),
              ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: Spacing.xs,
          children: [
            Semantics(
              button: true,
              label: 'Open $name',
              child: InkWell(
                onTap: onOpen,
                child: Row(
                  spacing: Spacing.sm,
                  children: [
                    Avatar(name: name, url: s.avatarUrl, size: 40),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppText(name, variant: TextVariant.label, fontWeight: FontWeight.w800, maxLines: 1, overflow: TextOverflow.ellipsis),
                          AppText(
                            '$months month${months == 1 ? '' : 's'} unpaid · ${unpaidMonthsLabel(dues)}',
                            variant: TextVariant.caption,
                            tone: months >= 2 ? TextTone.destructive : TextTone.muted,
                            maxLines: 2,
                          ),
                          AppText(phone ?? 'No phone number on file', variant: TextVariant.small, tone: TextTone.muted, maxLines: 1),
                        ],
                      ),
                    ),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: AppBadge(label: '${formatRupees(dues.totalDuePaise)} Due', tone: BadgeTone.destructive),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: Spacing.xs,
              runSpacing: Spacing.xs,
              children: [
                if (phone != null) ...[
                  AppIconButton(
                    label: 'Call the family of $name',
                    onPressed: onCall,
                    icon: Icon(LucideIcons.phone, size: 18, color: c.primary),
                  ),
                  AppIconButton(
                    label: 'Remind the family of $name on WhatsApp',
                    onPressed: onRemind,
                    icon: Icon(LucideIcons.messageCircle, size: 18, color: Palette.green[600]),
                  ),
                ],
                AppIconButton(
                  label: 'Notify the family of $name in the app',
                  onPressed: onNotify,
                  icon: Icon(LucideIcons.bellRing, size: 18, color: c.foreground),
                ),
                AppButton(
                  title: 'Record Payment',
                  size: ButtonSize.sm,
                  onPressed: onRecord,
                  icon: const Icon(LucideIcons.plus, size: 14, color: Palette.white),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
