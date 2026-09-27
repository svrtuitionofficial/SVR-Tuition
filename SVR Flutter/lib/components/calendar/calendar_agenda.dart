import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../hooks/use_windowed.dart';
import '../../lib/calendar_events.dart';
import '../../lib/device_tier.dart' show listPageSize;
import '../../lib/date_utils.dart';
import '../../lib/files.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

DateTime _local(String iso) => (DateTime.tryParse(iso) ?? DateTime.now()).toLocal();

/// `toLocaleTimeString('en-IN', { hour: '2-digit', minute: '2-digit', hour12: true })`.
final _hm = DateFormat('hh:mm a');
final _headingFmt = DateFormat('EEEE, d MMMM y');
String _time(String iso) => _hm.format(_local(iso)).toLowerCase();

/// `new Date('YYYY-MM-DD')` = UTC midnight, then `en-IN` long date in local time.
String _groupHeading(String ymd) => _headingFmt.format((DateTime.tryParse('${ymd}T00:00:00.000Z') ?? DateTime.now()).toLocal());

int _ms(String s) => (DateTime.tryParse(s) ?? DateTime.tryParse('${s}T00:00:00.000Z'))?.millisecondsSinceEpoch ?? 0;

class _Group {
  final String date;
  final List<CalendarEventItem> items;
  const _Group(this.date, this.items);
}

/// Agenda list grouped by IST day, with .ics export and Google Calendar links per event.
class CalendarAgenda extends HookConsumerWidget {
  final String title;
  final String? subtitle;
  final List<CalendarEventItem> events;
  final String fileName;
  final bool loading;
  final Object? error;
  final VoidCallback? onRetry;

  const CalendarAgenda({super.key, required this.title, this.subtitle, required this.events, required this.fileName, this.loading = false, this.error, this.onRetry});

  List<_Group> _grouped() {
    final groups = <String, List<({int at, CalendarEventItem e})>>{};
    for (final e in events) {
      (groups[formatDateIST(e.start)] ??= []).add((at: _ms(e.start), e: e));
    }
    final out = [
      for (final en in groups.entries) (at: _ms(en.key), g: _Group(en.key, [for (final x in en.value..sort((a, b) => a.at.compareTo(b.at))) x.e])),
    ]..sort((a, b) => a.at.compareTo(b.at));
    return [for (final x in out) x.g];
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    // Grouped once per event list (dates parsed once, not inside comparators on every build); ~45 days of
    // generated class events render a page of days at a time instead of a few hundred cards at once.
    final groups = useMemoized(_grouped, [events]);
    // Days per page follow the device budget: 5 on lite phones, up to 15 on flagships.
    final window = useWindowed(groups, pageSize: (listPageSize ~/ 4).clamp(5, 15));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppText(title, variant: TextVariant.title),
            if (subtitle != null) Padding(padding: const EdgeInsets.only(top: 2), child: AppText(subtitle!, variant: TextVariant.caption, tone: TextTone.muted)),
          ],
        ),
        AppButton(
          title: 'Download All (.ics)',
          variant: ButtonVariant.outline,
          disabled: events.isEmpty,
          onPressed: () => downloadIcs(events, fileName),
          icon: Icon(LucideIcons.download, size: 16, color: c.foreground),
        ),
        if (loading && events.isEmpty)
          const SkeletonList(count: 3, lines: 2)
        else if (error != null && events.isEmpty)
          ErrorState(error: error, onRetry: onRetry)
        else if (events.isEmpty)
          EmptyState(title: 'No upcoming events to display', icon: Icon(LucideIcons.calendar, size: 26, color: c.mutedForeground))
        else
          for (final g in window.visible)
            AppCard(
              key: ValueKey(g.date),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(padding: const EdgeInsets.only(bottom: Spacing.sm), child: AppText(_groupHeading(g.date), variant: TextVariant.heading)),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: Spacing.sm,
                    children: [
                      for (final e in g.items)
                        Container(
                          key: ValueKey(e.id),
                          padding: const EdgeInsets.all(Spacing.md),
                          decoration: BoxDecoration(color: c.surface, border: Border.all(color: c.cardBorder), borderRadius: BorderRadius.circular(Radii.lg)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 4,
                            children: [
                              AppText(e.title, variant: TextVariant.subheading),
                              AppText('${_time(e.start)} - ${_time(e.end ?? e.start)}${e.category != null ? ' • ${e.category}' : ''}', variant: TextVariant.caption, tone: TextTone.muted),
                              if (e.description != null && e.description!.isNotEmpty) AppText(e.description!, variant: TextVariant.caption, tone: TextTone.muted),
                              Padding(
                                padding: const EdgeInsets.only(top: Spacing.sm),
                                // Wrap: the two buttons do not fit one line on a 320 dp screen at large text scale.
                                child: Wrap(
                                  spacing: Spacing.sm,
                                  runSpacing: Spacing.xs,
                                  children: [
                                    AppButton(title: 'ICS', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => downloadIcs([e], '$fileName-${e.id}'), icon: Icon(LucideIcons.download, size: 14, color: c.foreground)),
                                    AppButton(title: 'Google', size: ButtonSize.sm, variant: ButtonVariant.outline, onPressed: () => openExternal(getGoogleCalendarLink(e), context: context), icon: Icon(LucideIcons.externalLink, size: 14, color: c.foreground)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
        if (events.isNotEmpty) ShowMore(remaining: window.remaining, pageSize: window.pageSize, onTap: window.showMore),
      ],
    );
  }
}
