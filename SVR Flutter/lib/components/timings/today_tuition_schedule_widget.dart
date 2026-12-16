import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../lib/date_utils.dart' show formatDisplayDateIST;
import '../../models/profile.dart';
import '../../models/timings.dart';
import '../../models/tuition_timing.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'today_batch_subjects.dart';

/// Port of `src/components/timings/TodayTuitionScheduleWidget.tsx` (student / tutor / admin dashboards).
class TodayTuitionScheduleWidget extends ConsumerWidget {
  final TuitionTiming? timing;
  final UserRole role;
  final VoidCallback? onManage;
  final String? studentId;
  const TodayTuitionScheduleWidget({super.key, required this.timing, required this.role, this.onManage, this.studentId});

  static String? _joinSubjectNotes(String? subject, String? notes) {
    final s = [subject, notes].whereType<String>().map((v) => v.trim()).where((v) => v.isNotEmpty).join(' · ');
    return s.isEmpty ? null : s;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final t = timing;
    final isHoliday = t != null && t.isHoliday;
    final holidayReason = (t?.holidayReason ?? '').isNotEmpty ? t!.holidayReason! : 'Center Closed';
    final hasMorning = t != null && !isHoliday && t.morningActive && (t.morningStartTime ?? '').isNotEmpty;
    final hasEvening = t != null && !isHoliday && t.eveningActive && (t.eveningStartTime ?? '').isNotEmpty;
    final canManage = role == UserRole.admin || role == UserRole.tutor;
    final todayFormatted = formatDisplayDateIST(DateTime.now(), 'EEE, d MMM');
    final manageFg = canManage ? (isDark ? Palette.emerald[300]! : Palette.emerald[700]!) : c.foreground;

    return AppCard(
      radius: BorderRadius.circular(Radii.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (role == UserRole.student || role == UserRole.parent) TodayBatchSubjects(studentId: studentId),
          // Top Header Row: Left Clock + Title + Date; Right "Calendar" Button
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Row(
                  spacing: 10,
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(color: Palette.emerald[600], borderRadius: BorderRadius.circular(11)),
                      child: const Center(child: Icon(LucideIcons.clock, size: 18, color: Palette.white)),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 3,
                        children: [
                          Text("Today's Tuition Schedule", maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: c.foreground)),
                          Row(
                            spacing: 6,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: isDark ? const Color.fromRGBO(16, 185, 129, 0.18) : Palette.emerald[50],
                                  borderRadius: BorderRadius.circular(Radii.full),
                                  border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : Palette.emerald[200]!),
                                ),
                                child: Text(todayFormatted, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: isDark ? Palette.emerald[300] : Palette.emerald[700])),
                              ),
                              Flexible(child: Text('• Daily timings', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.mutedForeground))),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (onManage != null)
                Tap(
                  onTap: onManage,
                  scale: 1,
                  semanticsLabel: canManage ? 'Manage Timings' : 'View Calendar',
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: canManage ? (isDark ? const Color.fromRGBO(16, 185, 129, 0.15) : Palette.emerald[50]) : (isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : c.surface),
                      borderRadius: BorderRadius.circular(Radii.full),
                      border: Border.all(color: canManage ? (isDark ? Palette.emerald[800]! : Palette.emerald[200]!) : c.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Text(canManage ? 'Manage' : 'Calendar', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: manageFg)),
                        Icon(LucideIcons.arrowRight, size: 12, color: canManage ? manageFg : c.mutedForeground),
                      ],
                    ),
                  ),
                ),
            ],
          ),

          // Content: Holiday Alert or Morning & Evening Sessions
          if (isHoliday)
            Container(
              margin: const EdgeInsets.only(top: Spacing.md),
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(
                color: isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : Palette.rose[50],
                borderRadius: BorderRadius.circular(Radii.xl),
                border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.35) : Palette.rose[200]!),
              ),
              child: Row(
                spacing: Spacing.md,
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: Palette.rose[500], borderRadius: BorderRadius.circular(12)),
                    child: const Center(child: Icon(LucideIcons.treePalm, size: 20, color: Palette.white)),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text('Holiday / Tuition Closed Today', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: isDark ? Palette.rose[200] : Palette.rose[800])),
                        Text('Reason: $holidayReason', style: TextStyle(fontSize: 11, color: isDark ? Palette.rose[300] : Palette.rose[700])),
                      ],
                    ),
                  ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: Spacing.md),
              child: Column(
                spacing: Spacing.md,
                children: [
                  _Session(
                    icon: const Icon(LucideIcons.sun, size: 15, color: Palette.white),
                    title: 'Morning Tuition',
                    scheduled: hasMorning,
                    time: hasMorning ? formatTimeRange(t.morningStartTime, t.morningEndTime) : '06:00 AM – 08:00 AM (Default)',
                    notes: _joinSubjectNotes(t?.morningSubject, t?.morningNotes),
                    fallback: 'Morning academic session',
                    accent: Palette.amber[500]!,
                    soft: isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[100]!,
                    border: isDark ? const Color.fromRGBO(245, 158, 11, 0.25) : Palette.amber[200]!,
                    bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.06) : const Color(0xfffffdf8),
                  ),
                  _Session(
                    icon: const Icon(LucideIcons.moon, size: 15, color: Palette.white),
                    title: 'Evening Tuition',
                    scheduled: hasEvening,
                    time: hasEvening ? formatTimeRange(t.eveningStartTime, t.eveningEndTime) : '05:30 PM – 08:30 PM (Default)',
                    notes: _joinSubjectNotes(t?.eveningSubject, t?.eveningNotes),
                    fallback: 'Evening academic session',
                    accent: Palette.indigo[600]!,
                    soft: isDark ? const Color.fromRGBO(99, 102, 241, 0.2) : Palette.indigo[100]!,
                    border: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : Palette.indigo[200]!,
                    bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.06) : const Color(0xfffafbff),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Session extends ConsumerWidget {
  final Widget icon;
  final String title;
  final bool scheduled;
  final String time;
  final String? notes;
  final String fallback;
  final Color accent, soft, border, bg;
  const _Session({required this.icon, required this.title, required this.scheduled, required this.time, required this.notes, required this.fallback, required this.accent, required this.soft, required this.border, required this.bg});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final hasNotes = notes != null && notes!.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(Spacing.md),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 4,
        children: [
          // Session Header: Left Icon + Title, Right Status Badge
          Row(
            spacing: Spacing.xs,
            children: [
              Expanded(
                child: Row(
                  spacing: 8,
                  children: [
                    Container(width: 26, height: 26, decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(8)), child: Center(child: icon)),
                    Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.foreground))),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(color: scheduled ? soft : (isDark ? const Color.fromRGBO(148, 163, 184, 0.15) : Palette.slate[100]), borderRadius: BorderRadius.circular(Radii.full)),
                child: Text(scheduled ? 'Scheduled' : 'Not Scheduled', maxLines: 1, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: scheduled ? accent : c.mutedForeground)),
              ),
            ],
          ),
          // Time display
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(time, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.3, color: c.foreground)),
          ),
          // Notes or fallback subtitle
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: hasNotes
                ? Text('📝 $notes', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: accent))
                : Text(fallback, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: c.mutedForeground)),
          ),
        ],
      ),
    );
  }
}
