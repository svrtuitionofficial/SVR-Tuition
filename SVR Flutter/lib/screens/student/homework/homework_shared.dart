/// Helpers + small pills shared by the student Homework list and Homework view (RN exports
/// `getSubjectTheme` / `getDueStatus` from HomeworkScreen.tsx).
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../lib/device_profile.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';

const kHomeworkAccept = ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'];

/// RN `fmtDate`: `toLocaleDateString('en-US', { month: 'short', day: 'numeric', year: 'numeric' })`.
String fmtHomeworkDate(String d) {
  final dt = DateTime.tryParse(d);
  return dt == null ? d : DateFormat('MMM d, y').format(dt.toLocal());
}

class SubjectTheme {
  final Color bg, text, border, dot;
  const SubjectTheme({required this.bg, required this.text, required this.border, required this.dot});
}

SubjectTheme getSubjectTheme(String? subject, bool isDark) {
  final s = (subject ?? '').toLowerCase().trim();
  if (s.contains('math')) {
    return SubjectTheme(
      bg: isDark ? const Color.fromRGBO(99, 102, 241, 0.16) : const Color(0xFFEEF2FF),
      text: isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4F46E5),
      border: isDark ? const Color.fromRGBO(99, 102, 241, 0.3) : const Color(0xFFC7D2FE),
      dot: const Color(0xFF6366F1),
    );
  }
  if (s.contains('sci') || s.contains('phys') || s.contains('chem') || s.contains('bio')) {
    return SubjectTheme(
      bg: isDark ? const Color.fromRGBO(16, 185, 129, 0.16) : const Color(0xFFECFDF5),
      text: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF059669),
      border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0),
      dot: const Color(0xFF10B981),
    );
  }
  if (s.contains('soc') || s.contains('hist') || s.contains('geog')) {
    return SubjectTheme(
      bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.16) : const Color(0xFFFFFBEB),
      text: isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
      border: isDark ? const Color.fromRGBO(245, 158, 11, 0.3) : const Color(0xFFFDE68A),
      dot: const Color(0xFFF59E0B),
    );
  }
  if (s.contains('eng')) {
    return SubjectTheme(
      bg: isDark ? const Color.fromRGBO(14, 165, 233, 0.16) : const Color(0xFFF0F9FF),
      text: isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0284C7),
      border: isDark ? const Color.fromRGBO(14, 165, 233, 0.3) : const Color(0xFFBAE6FD),
      dot: const Color(0xFF0EA5E9),
    );
  }
  if (s.contains('tam') || s.contains('lang') || s.contains('hin')) {
    return SubjectTheme(
      bg: isDark ? const Color.fromRGBO(168, 85, 247, 0.16) : const Color(0xFFFAF5FF),
      text: isDark ? const Color(0xFFD8B4FE) : const Color(0xFF9333EA),
      border: isDark ? const Color.fromRGBO(168, 85, 247, 0.3) : const Color(0xFFE9D5FF),
      dot: const Color(0xFFA855F7),
    );
  }
  return SubjectTheme(
    bg: isDark ? const Color.fromRGBO(100, 116, 139, 0.16) : const Color(0xFFF8FAFC),
    text: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
    border: isDark ? const Color.fromRGBO(100, 116, 139, 0.3) : const Color(0xFFE2E8F0),
    dot: const Color(0xFF64748B),
  );
}

/// Outstanding-homework rule shared by the student Homework list ("Pending (N)" / "Overdue (N)" tabs) and
/// the Dashboard "Pending Homework" tile, so the two numbers cannot drift apart.
/// [dueDate] and [todayIso] are IST `YYYY-MM-DD` strings (`getTodayIST()`).
///
/// Overdue: unsubmitted and past its due date — study topics included, which used to sit under "Pending"
/// forever on the list while the dashboard dropped them from the count entirely.
bool isHomeworkOverdue(bool submitted, String? dueDate, String todayIso) => !submitted && dueDate != null && dueDate.isNotEmpty && dueDate.compareTo(todayIso) < 0;

/// Pending: unsubmitted, not yet past due (or undated). The dashboard tile counts pending + overdue.
bool isHomeworkPending(bool submitted, String? dueDate, String todayIso) => !submitted && !isHomeworkOverdue(submitted, dueDate, todayIso);

class DueStatus {
  final String label;
  final BadgeTone tone;
  final bool isOverdue, isToday;
  const DueStatus({required this.label, required this.tone, required this.isOverdue, required this.isToday});
}

DueStatus getDueStatus(String? dueDateStr) {
  if (dueDateStr == null || dueDateStr.isEmpty) {
    return const DueStatus(label: 'No Due Date', tone: BadgeTone.neutral, isOverdue: false, isToday: false);
  }
  final parsed = DateTime.tryParse(dueDateStr)?.toLocal();
  if (parsed == null) return const DueStatus(label: 'No Due Date', tone: BadgeTone.neutral, isOverdue: false, isToday: false);
  final due = DateTime(parsed.year, parsed.month, parsed.day);
  final n = DateTime.now();
  final now = DateTime(n.year, n.month, n.day);
  final diff = (due.difference(now).inMilliseconds / 86400000).round();
  if (diff < 0) {
    return DueStatus(label: -diff == 1 ? 'Overdue by 1 day' : 'Overdue by ${-diff} days', tone: BadgeTone.destructive, isOverdue: true, isToday: false);
  }
  if (diff == 0) return const DueStatus(label: 'Due Today', tone: BadgeTone.warning, isOverdue: false, isToday: true);
  if (diff == 1) return const DueStatus(label: 'Due Tomorrow', tone: BadgeTone.info, isOverdue: false, isToday: false);
  return DueStatus(label: 'Due in $diff days', tone: BadgeTone.neutral, isOverdue: false, isToday: false);
}

/// Colours for the due badge (overdue / today / neutral), shared by list card + view screen.
({Color bg, Color border, Color fg}) dueBadgeColors(DueStatus due, bool isDark, Color mutedForeground) {
  if (due.isOverdue) {
    return (
      bg: isDark ? const Color.fromRGBO(244, 63, 94, 0.18) : const Color(0xFFFFF1F2),
      border: isDark ? const Color.fromRGBO(244, 63, 94, 0.35) : const Color(0xFFFECDD3),
      fg: isDark ? const Color(0xFFFB7185) : const Color(0xFFE11D48),
    );
  }
  if (due.isToday) {
    return (
      bg: isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : const Color(0xFFFFFBEB),
      border: isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : const Color(0xFFFDE68A),
      fg: isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706),
    );
  }
  return (
    bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!,
    border: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!,
    fg: mutedForeground,
  );
}

/// RN `borderStyle: 'dashed'` box.
class DashedBorderBox extends StatelessWidget {
  final Widget child;
  final Color color;
  final Color? fill;
  final double width;
  final double radius;
  final EdgeInsets padding;
  final BoxConstraints? constraints;
  const DashedBorderBox({super.key, required this.child, required this.color, this.fill, this.width = 1, required this.radius, required this.padding, this.constraints});

  @override
  // Own layer: the dash path is ~60 drawPath calls and must not re-rasterise with the list around it.
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _DashedPainter(color, radius, width),
          child: Container(
            constraints: constraints,
            padding: padding,
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(radius)),
            child: child,
          ),
        ),
      );
}

class _DashedPainter extends CustomPainter {
  final Color color;
  final double radius, width;
  const _DashedPainter(this.color, this.radius, this.width);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)).deflate(width / 2));
    for (final m in path.computeMetrics()) {
      var d = 0.0;
      while (d < m.length) {
        canvas.drawPath(m.extractPath(d, d + 6), paint);
        d += 10;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedPainter old) => old.color != color || old.radius != radius || old.width != width;
}

/// Absolute-positioned soft circle (RN `ambientOrb`). Place inside a clipped Stack.
/// Purely decorative: lite phones keep the (invisible) box so nothing shifts but skip the blended circle.
class AmbientOrb extends ConsumerWidget {
  final double? top, right, bottom, left;
  final double size;
  final Color color;
  final double opacity;
  const AmbientOrb({super.key, this.top, this.right, this.bottom, this.left, required this.size, required this.color, required this.opacity});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lite = ref.watch(perfProvider.select((p) => p.level == PerfLevel.lite));
    return Positioned(
      top: top,
      right: right,
      bottom: bottom,
      left: left,
      child: IgnorePointer(
        child: lite
            ? SizedBox(width: size, height: size)
            : RepaintBoundary(
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(color: color.withValues(alpha: opacity), shape: BoxShape.circle),
                ),
              ),
      ),
    );
  }
}

/// Generic bordered pill row (icon + text) used for subject / type / due / hero chips.
class PillBox extends StatelessWidget {
  final Color bg, border;
  final EdgeInsets padding;
  final double gap;
  final double radius;
  final List<Widget> children;
  const PillBox({super.key, required this.bg, required this.border, required this.padding, this.gap = 4, this.radius = Radii.full, required this.children});

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(radius), border: Border.all(color: border)),
        // Text shrinks instead of overflowing when the pill is squeezed (320 dp phones, 1.6× text scale).
        child: Row(mainAxisSize: MainAxisSize.min, spacing: gap, children: [for (final ch in children) ch is AppText ? Flexible(child: ch) : ch]),
      );
}

class SubjectTag extends StatelessWidget {
  final String subject;
  final SubjectTheme theme;
  final EdgeInsets padding;
  const SubjectTag({super.key, required this.subject, required this.theme, this.padding = const EdgeInsets.symmetric(horizontal: 7.5, vertical: 2.5)});

  @override
  Widget build(BuildContext context) => PillBox(
        bg: theme.bg,
        border: theme.border,
        padding: padding,
        gap: 4.5,
        children: [
          Container(width: 6, height: 6, decoration: BoxDecoration(color: theme.dot, shape: BoxShape.circle)),
          Flexible(child: AppText(subject, fontSize: 10.5, fontWeight: FontWeight.w800, color: theme.text, maxLines: 1)),
        ],
      );
}

class TypePill extends StatelessWidget {
  final bool write;
  final bool isDark;
  final String label;
  final double iconSize;
  final double fontSize;
  final EdgeInsets padding;
  const TypePill({
    super.key,
    required this.write,
    required this.isDark,
    required this.label,
    this.iconSize = 10.5,
    this.fontSize = 9.5,
    this.padding = const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2.5),
  });

  @override
  Widget build(BuildContext context) => PillBox(
        bg: write
            ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : const Color(0xFFFFFBEB))
            : (isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : const Color(0xFFEEF2FF)),
        border: write
            ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.32) : const Color(0xFFFDE68A))
            : (isDark ? const Color.fromRGBO(99, 102, 241, 0.32) : const Color(0xFFC7D2FE)),
        padding: padding,
        children: [
          Icon(write ? LucideIcons.penLine : LucideIcons.bookOpen, size: iconSize, color: write ? const Color(0xFFD97706) : const Color(0xFF4F46E5)),
          AppText(
            label,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            color: write ? (isDark ? const Color(0xFFFCD34D) : const Color(0xFFB45309)) : (isDark ? const Color(0xFFA5B4FC) : const Color(0xFF4338CA)),
            style: const TextStyle(letterSpacing: 0.4),
          ),
        ],
      );
}

class DueBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final ({Color bg, Color border, Color fg}) colors;
  final EdgeInsets padding;
  final double gap;
  const DueBadge({super.key, required this.icon, required this.label, required this.colors, this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3), this.gap = 4});

  @override
  Widget build(BuildContext context) => PillBox(
        bg: colors.bg,
        border: colors.border,
        padding: padding,
        gap: gap,
        children: [
          Icon(icon, size: 11, color: colors.fg),
          AppText(label, fontSize: 10.5, fontWeight: FontWeight.w700, color: colors.fg),
        ],
      );
}

/// Small bordered action chip ("View Sheet" / "Resubmit" / "Fullscreen").
class SmallActionButton extends StatelessWidget {
  final VoidCallback onTap;
  final Color bg, border;
  final Widget? icon;
  final String label;
  final Color labelColor;
  final EdgeInsets padding;
  final double fontSize;
  const SmallActionButton({
    super.key,
    required this.onTap,
    required this.bg,
    required this.border,
    this.icon,
    required this.label,
    required this.labelColor,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
    this.fontSize = 10.5,
  });

  @override
  Widget build(BuildContext context) => Tap(
        onTap: onTap,
        scale: 1,
        child: PillBox(
          bg: bg,
          border: border,
          padding: padding,
          radius: Radii.md,
          children: [
            ?icon,
            AppText(label, fontSize: fontSize, fontWeight: FontWeight.w700, color: labelColor),
          ],
        ),
      );
}

/// Green "Grade: X" badge + optional italic tutor remark quote + corrected file link.
class GradedBlock extends StatelessWidget {
  final String? grade;
  final String? feedback;
  final String? correctedFileUrl;
  final String? correctedFileName;
  final VoidCallback? onViewCorrected;
  final bool isDark;
  final String remarkLabel;
  final double paddingTop;
  final double badgeFont;
  final double quoteFont;
  final double quotePadding;
  const GradedBlock({
    super.key,
    this.grade,
    required this.feedback,
    this.correctedFileUrl,
    this.correctedFileName,
    this.onViewCorrected,
    required this.isDark,
    required this.remarkLabel,
    this.paddingTop = 4,
    this.badgeFont = 10.5,
    this.quoteFont = 11.5,
    this.quotePadding = 8,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.only(top: paddingTop),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color.fromRGBO(16, 185, 129, 0.2), width: 0.5))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            if (grade != null && grade!.isNotEmpty)
              Container(
                padding: EdgeInsets.symmetric(horizontal: 8, vertical: badgeFont > 10.5 ? 3.5 : 3),
                decoration: BoxDecoration(color: const Color(0xFF059669), borderRadius: BorderRadius.circular(Radii.md)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 4,
                  children: [
                    Icon(LucideIcons.award, size: badgeFont > 10.5 ? 14 : 13, color: Palette.white),
                    AppText('Grade: $grade', fontSize: badgeFont, fontWeight: FontWeight.w800, color: Palette.white),
                  ],
                ),
              ),
            if (feedback != null && feedback!.isNotEmpty)
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(quotePadding),
                decoration: BoxDecoration(
                  color: isDark ? const Color.fromRGBO(0, 0, 0, 0.2) : const Color.fromRGBO(255, 255, 255, 0.85),
                  borderRadius: BorderRadius.circular(Radii.md),
                  border: Border.all(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.2) : const Color(0xFFD1FAE5)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    AppText(remarkLabel, fontSize: 9.5, fontWeight: FontWeight.w800, color: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857), style: const TextStyle(letterSpacing: 0.5)),
                    AppText(
                      '"$feedback"',
                      fontSize: quoteFont,
                      color: isDark ? const Color(0xFFD1FAE5) : const Color(0xFF065F46),
                      style: TextStyle(fontStyle: FontStyle.italic, height: (quoteFont > 11.5 ? 17 : 16) / quoteFont),
                    ),
                  ],
                ),
              ),
            if (correctedFileUrl != null && correctedFileUrl!.isNotEmpty && onViewCorrected != null)
              SmallActionButton(
                onTap: onViewCorrected!,
                bg: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : Palette.white,
                border: isDark ? const Color.fromRGBO(16, 185, 129, 0.3) : const Color(0xFFA7F3D0),
                icon: const Icon(LucideIcons.fileCheck, size: 12, color: Color(0xFF059669)),
                label: 'View Corrected${correctedFileName != null && correctedFileName!.isNotEmpty ? ': $correctedFileName' : ' File'}',
                labelColor: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF047857),
              ),
          ],
        ),
      );
}
