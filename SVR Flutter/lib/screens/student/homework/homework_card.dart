import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/retry.dart';
import '../../../lib/date_utils.dart' show getTodayIST;
import '../../../lib/device_profile.dart';
import '../../../lib/files.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'due_soon.dart' show urgencyColor;
import 'homework_index.dart';
import 'homework_item.dart';
import 'homework_shared.dart';

final _fmtSubmitted = DateFormat('MMM d, hh:mm a');

/// One assignment card in the student Homework list (RN `renderCard`).
class HomeworkCard extends ConsumerWidget {
  final HomeworkItem hw;
  final int index;
  final VoidCallback onOpen;
  final VoidCallback onSubmit;
  final VoidCallback onRetry;
  final VoidCallback onDiscard;
  const HomeworkCard({super.key, required this.hw, required this.index, required this.onOpen, required this.onSubmit, required this.onRetry, required this.onDiscard});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final toast = ref.read(toastProvider);
    final write = hw.write;
    final sub = hw.submission;
    final due = getDueStatus(hw.dueDate);
    final subTheme = getSubjectTheme(hw.batch?.subject, isDark);
    // Red = overdue, amber = due within two days (unsubmitted only): the border and the due badge say it.
    final urgency = homeworkUrgency(submitted: sub != null, dueDate: hw.dueDate, today: getTodayIST());
    final soonColor = urgencyColor(urgency, isDark);
    final dueColors = urgency == HomeworkUrgency.soon && !due.isToday
        ? (bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : const Color(0xFFFFFBEB), border: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : const Color(0xFFFDE68A), fg: soonColor!)
        : dueBadgeColors(due, isDark, c.mutedForeground);
    final indigoIcon = isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5);
    final indigoText = isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA);

    Future<void> viewSheet(String id) async {
      try {
        await openFile('/api/student/homework/submissions/$id/view');
      } catch (e) {
        toast.error(errorMessage(e, 'Unable to open submission'));
      }
    }

    return Reveal(
      once: 'hw-${hw.id}',
      delay: (index < 6 ? index : 6) * 45,
      // List row with its own decoration: isolate its raster from the entrance animation and neighbours.
      child: RepaintBoundary(
      child: Container(
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(Radii.xl),
          border: Border.all(
            color: due.isOverdue && sub == null
                ? const Color.fromRGBO(244, 63, 94, 0.35)
                : urgency == HomeworkUrgency.soon
                    ? const Color.fromRGBO(245, 158, 11, 0.45)
                    : c.cardBorder,
          ),
          boxShadow: shadows ? Shadows.card : null,
        ),
        child: Stack(
          children: [
            AmbientOrb(
              top: -15,
              right: -15,
              size: 60,
              color: sub != null
                  ? const Color(0xFF10B981)
                  : due.isOverdue
                      ? const Color(0xFFF43F5E)
                      : write
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF6366F1),
              opacity: isDark ? 0.12 : 0.06,
            ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  // Top row: subject badge + type pill + due status. The due badge sits at the right edge
                  // while it fits and drops to its own line on narrow phones / large text.
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (hw.batch?.subject != null && hw.batch!.subject!.isNotEmpty) SubjectTag(subject: hw.batch!.subject!, theme: subTheme),
                          TypePill(write: write, isDark: isDark, label: write ? 'WRITTEN' : 'SELF-STUDY'),
                          if (hw.batch?.name != null && hw.batch!.name.isNotEmpty)
                            AppText('• ${hw.batch!.name}', fontSize: 11, fontWeight: FontWeight.w500, color: c.mutedForeground, maxLines: 1),
                        ],
                      ),
                      if (write)
                        DueBadge(icon: LucideIcons.clock, label: due.label, colors: dueColors)
                      else
                        DueBadge(
                          icon: LucideIcons.calendarDays,
                          label: hw.dueDate != null && hw.dueDate!.isNotEmpty ? 'Due: ${fmtHomeworkDate(hw.dueDate!)}' : 'No Due Date',
                          colors: (
                            bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!,
                            border: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!,
                            fg: c.mutedForeground,
                          ),
                        ),
                    ],
                  ),

                  // Title & description (RN: card gap 6 + title marginTop 8)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Semantics(
                      link: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onOpen,
                        child: AppText(hw.title, fontSize: 15.5, fontWeight: FontWeight.w800, color: c.foreground, maxLines: 3, style: const TextStyle(letterSpacing: -0.2, height: 20 / 15.5)),
                      ),
                    ),
                  ),
                  if (hw.description != null && hw.description!.isNotEmpty)
                    AppText(hw.description!, fontSize: 12, color: c.mutedForeground, maxLines: 2, style: const TextStyle(height: 17 / 12)),

                  // Material attachment chip
                  if (hw.fileUrl != null && hw.fileUrl!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Semantics(
                        link: true,
                        child: GestureDetector(
                          onTap: onOpen,
                          child: PillBox(
                            bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.12) : const Color(0xFFEEF2FF),
                            border: isDark ? const Color.fromRGBO(99, 102, 241, 0.25) : const Color(0xFFC7D2FE),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                            gap: 5,
                            radius: Radii.md,
                            children: [
                              Icon(LucideIcons.paperclip, size: 12, color: indigoIcon),
                              AppText('Assignment Material Attached', fontSize: 11, fontWeight: FontWeight.w700, color: indigoText),
                              Icon(LucideIcons.chevronRight, size: 12, color: indigoIcon),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Submission status box OR actions
                  if (sub != null)
                    _SubmissionBox(sub: sub, isDark: isDark, onView: () => viewSheet(sub.id), onResubmit: onSubmit, onRetry: onRetry, onDiscard: onDiscard)
                  else if (write)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Tap(
                        onTap: onSubmit,
                        scale: 1,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8.5),
                          decoration: BoxDecoration(color: const Color(0xFFF59E0B), borderRadius: BorderRadius.circular(Radii.lg)),
                          child: const Row(
                            spacing: 6,
                            children: [
                              Icon(LucideIcons.upload, size: 14, color: Palette.white),
                              Expanded(child: AppText('Submit Homework', fontSize: 12.5, fontWeight: FontWeight.w800, color: Palette.white, maxLines: 1)),
                              Opacity(opacity: 0.85, child: Icon(LucideIcons.chevronRight, size: 14, color: Palette.white)),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Tap(
                        onTap: onOpen,
                        scale: 1,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7.5),
                          decoration: BoxDecoration(
                            color: isDark ? const Color.fromRGBO(99, 102, 241, 0.14) : const Color(0xFFEEF2FF),
                            borderRadius: BorderRadius.circular(Radii.lg),
                            border: Border.all(color: isDark ? const Color.fromRGBO(99, 102, 241, 0.28) : const Color(0xFFC7D2FE)),
                          ),
                          child: Row(
                            spacing: 6,
                            children: [
                              Icon(LucideIcons.sparkles, size: 13, color: indigoIcon),
                              Expanded(child: AppText('Self-Study Topic', fontSize: 11.5, fontWeight: FontWeight.w700, color: isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4F46E5), maxLines: 1)),
                              AppText('View Notes', fontSize: 11, fontWeight: FontWeight.w800, color: indigoIcon, maxLines: 1),
                              Icon(LucideIcons.chevronRight, size: 13, color: indigoIcon),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _SubmissionBox extends ConsumerWidget {
  final Submission sub;
  final bool isDark;
  final VoidCallback onView, onResubmit, onRetry, onDiscard;
  const _SubmissionBox({required this.sub, required this.isDark, required this.onView, required this.onResubmit, required this.onRetry, required this.onDiscard});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final statusColor = sub.isFailed
        ? (isDark ? const Color(0xFFFB7185) : const Color(0xFFBE123C))
        : sub.isPending
            ? (isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309))
            : (isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857));
    final submittedAt = DateTime.tryParse(sub.submittedAt);
    final statusText = sub.isPending
        ? 'Queued for sync (Offline)'
        : sub.isFailed
            ? 'Sync failed - resubmit needed'
            : 'Submitted on ${submittedAt == null ? sub.submittedAt : _fmtSubmitted.format(submittedAt.toLocal())}';
    final settled = !sub.isPending && !sub.isFailed;

    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: sub.isFailed ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.12) : const Color(0xFFFFF1F2)) : (isDark ? const Color.fromRGBO(16, 185, 129, 0.12) : const Color(0xFFECFDF5)),
        borderRadius: BorderRadius.circular(Radii.lg),
        border: Border.all(color: sub.isFailed ? (isDark ? const Color.fromRGBO(244, 63, 94, 0.3) : const Color(0xFFFECDD3)) : (isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (sub.isPending)
                    const Icon(LucideIcons.clock, size: 15, color: Color(0xFFD97706))
                  else if (sub.isFailed)
                    const Icon(LucideIcons.circleAlert, size: 15, color: Color(0xFFE11D48))
                  else
                    const Icon(LucideIcons.circleCheck, size: 15, color: Color(0xFF059669)),
                  // Flexible: a Wrap child gets the full row width at most; at 1.6x text on 320 dp the status wraps.
                  Flexible(child: AppText(statusText, fontSize: 11.5, fontWeight: FontWeight.w700, color: statusColor)),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  if (settled)
                    SmallActionButton(
                      onTap: onView,
                      bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.white,
                      border: isDark ? const Color.fromRGBO(255, 255, 255, 0.15) : Palette.slate[200]!,
                      icon: Icon(LucideIcons.eye, size: 12, color: c.foreground),
                      label: 'View Sheet',
                      labelColor: c.foreground,
                    ),
                  if ((sub.grade == null || sub.grade!.isEmpty) && settled)
                    SmallActionButton(
                      onTap: onResubmit,
                      bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.15) : const Color(0xFFFFFBEB),
                      border: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : const Color(0xFFFDE68A),
                      label: 'Resubmit',
                      labelColor: const Color(0xFFD97706),
                    ),
                ],
              ),
            ],
          ),
          if (sub.grade != null && sub.grade!.isNotEmpty) GradedBlock(grade: sub.grade!, feedback: sub.feedback, isDark: isDark, remarkLabel: 'Tutor Remark:'),
          if (sub.isFailed)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                spacing: 8,
                children: [
                  Tap(
                    onTap: onRetry,
                    scale: 1,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(color: const Color(0xFFE11D48), borderRadius: BorderRadius.circular(Radii.md)),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 4,
                        children: [
                          Icon(LucideIcons.rotateCcw, size: 12, color: Palette.white),
                          AppText('Retry Sync', fontSize: 10.5, fontWeight: FontWeight.w700, color: Palette.white),
                        ],
                      ),
                    ),
                  ),
                  Tap(
                    onTap: onDiscard,
                    scale: 1,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(Radii.md),
                        border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.4) : const Color(0xFFFECDD3)),
                      ),
                      child: const AppText('Discard', fontSize: 10.5, fontWeight: FontWeight.w700, color: Color(0xFFE11D48)),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
