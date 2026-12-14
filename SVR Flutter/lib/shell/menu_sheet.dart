import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../auth/admin_scope.dart';
import '../auth/auth_provider.dart';
import '../components/auth/delete_account_dialog.dart';
import '../core/api.dart';
import '../core/supabase.dart';
import '../lib/confirm.dart';
import '../lib/date_utils.dart' show getISTDateParts, monthNames;
import '../lib/haptics.dart';
import '../lib/offline_queue.dart';
import '../models/profile.dart';
import '../navigation/role_nav.dart';
import '../navigation/router.dart';
import '../lib/images.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

const Map<String, ({Color bg, Color color, String desc})> _itemMeta = {
  'Dashboard': (bg: Color.fromRGBO(99, 102, 241, 0.12), color: Color(0xff6366f1), desc: 'Overview & daily highlights'),
  'Messages': (bg: Color.fromRGBO(14, 165, 233, 0.12), color: Color(0xff0ea5e9), desc: 'Faculty & batch discussions'),
  'Attendance': (bg: Color.fromRGBO(16, 185, 129, 0.12), color: Color(0xff10b981), desc: 'Presence & streak records'),
  'Academic Papers': (bg: Color.fromRGBO(59, 130, 246, 0.12), color: Color(0xff3b82f6), desc: 'Study notes & curriculum'),
  'Homework': (bg: Color.fromRGBO(245, 158, 11, 0.12), color: Color(0xfff59e0b), desc: 'Assignments & deadlines'),
  'Test Papers': (bg: Color.fromRGBO(249, 115, 22, 0.12), color: Color(0xfff97316), desc: 'Practice & model tests'),
  'Question Papers': (bg: Color.fromRGBO(139, 92, 246, 0.12), color: Color(0xff8b5cf6), desc: 'Past question archives'),
  'View Results': (bg: Color.fromRGBO(236, 72, 153, 0.12), color: Color(0xffec4899), desc: 'Scores & grade analysis'),
  'Exam Timetable': (bg: Color.fromRGBO(168, 85, 247, 0.12), color: Color(0xffa855f7), desc: 'Schedules & hall dates'),
  'Calendar': (bg: Color.fromRGBO(6, 182, 212, 0.12), color: Color(0xff06b6d4), desc: 'Events & timetable planner'),
  'Fee Status': (bg: Color.fromRGBO(34, 197, 94, 0.12), color: Color(0xff22c55e), desc: 'Fee ledger & payment history'),
  'Tuition Timings': (bg: Color.fromRGBO(234, 88, 12, 0.12), color: Color(0xffea580c), desc: 'Weekly schedule & class hours'),
  'My Batches': (bg: Color.fromRGBO(99, 102, 241, 0.12), color: Color(0xff6366f1), desc: 'Enrolled student batches'),
  'Quiz Builder': (bg: Color.fromRGBO(168, 85, 247, 0.12), color: Color(0xffa855f7), desc: 'Interactive online quizzes'),
  'Marks Entry': (bg: Color.fromRGBO(236, 72, 153, 0.12), color: Color(0xffec4899), desc: 'Grade evaluations input'),
  'Students': (bg: Color.fromRGBO(59, 130, 246, 0.12), color: Color(0xff3b82f6), desc: 'Student enrollment list'),
  'Tutors': (bg: Color.fromRGBO(16, 185, 129, 0.12), color: Color(0xff10b981), desc: 'Faculty management'),
  'Batches': (bg: Color.fromRGBO(99, 102, 241, 0.12), color: Color(0xff6366f1), desc: 'Batch schedules & capacity'),
  'Link Audit': (bg: Color.fromRGBO(245, 158, 11, 0.12), color: Color(0xfff59e0b), desc: 'Parent-student linkages'),
  'Exams': (bg: Color.fromRGBO(168, 85, 247, 0.12), color: Color(0xffa855f7), desc: 'Exam schedules'),
  'Payments': (bg: Color.fromRGBO(34, 197, 94, 0.12), color: Color(0xff22c55e), desc: 'Fee transactions'),
  'Analytics': (bg: Color.fromRGBO(14, 165, 233, 0.12), color: Color(0xff0ea5e9), desc: 'Academic trends'),
  'Export Data': (bg: Color.fromRGBO(100, 116, 139, 0.12), color: Color(0xff64748b), desc: 'CSV & sheet downloads'),
  'Class Materials': (bg: Color.fromRGBO(59, 130, 246, 0.12), color: Color(0xff3b82f6), desc: 'Study notes & downloads'),
  'Quizzes': (bg: Color.fromRGBO(168, 85, 247, 0.12), color: Color(0xffa855f7), desc: 'Online tests & instant score'),
  'Doubt Desk': (bg: Color.fromRGBO(20, 184, 166, 0.12), color: Color(0xff14b8a6), desc: 'Ask doubts & tutor replies'),
  'Fee Collection': (bg: Color.fromRGBO(34, 197, 94, 0.12), color: Color(0xff22c55e), desc: 'Record & collect fees'),
  'My Students': (bg: Color.fromRGBO(244, 63, 94, 0.12), color: Color(0xfff43f5e), desc: 'Who needs attention'),
  'Report Cards': (bg: Color.fromRGBO(79, 70, 229, 0.12), color: Color(0xff4f46e5), desc: 'Monthly progress reports'),
  'Broadcasts': (bg: Color.fromRGBO(219, 39, 119, 0.12), color: Color(0xffdb2777), desc: 'Batch messages & read receipts'),
  'Parents': (bg: Color.fromRGBO(217, 119, 6, 0.12), color: Color(0xffd97706), desc: 'Parent accounts & links'),
  'Import Students': (bg: Color.fromRGBO(14, 165, 233, 0.12), color: Color(0xff0ea5e9), desc: 'CSV upload with dry-run check'),
  'Batch Capacity': (bg: Color.fromRGBO(16, 185, 129, 0.12), color: Color(0xff10b981), desc: 'Seats filled by slot'),
  'Finance': (bg: Color.fromRGBO(22, 163, 74, 0.12), color: Color(0xff16a34a), desc: 'Collected, overdue & forecast'),
  'Tutor Scorecard': (bg: Color.fromRGBO(234, 88, 12, 0.12), color: Color(0xffea580c), desc: 'Tutor compliance & results'),
  'Activity Log': (bg: Color.fromRGBO(100, 116, 139, 0.12), color: Color(0xff64748b), desc: 'Who changed what'),
  'Search': (bg: Color.fromRGBO(79, 70, 229, 0.12), color: Color(0xff4f46e5), desc: 'Find anyone or anything'),
  'Admin Access': (bg: Color.fromRGBO(220, 38, 38, 0.12), color: Color(0xffdc2626), desc: 'Sub-admin workspaces'),
  'System Health': (bg: Color.fromRGBO(225, 29, 72, 0.12), color: Color(0xffe11d48), desc: 'Data fixes & app errors'),
};

/// Shown in the admin SETTINGS group even before role_nav lists it (deduplicated by path once it does).
const _systemHealth = RoleNavItem(label: 'System Health', icon: LucideIcons.activity, path: '/admin/health');

typedef _NavGroup = ({String title, List<RoleNavItem> items});

List<_NavGroup> _groupedNav(UserRole role) {
  final all = roleNav[role] ?? const [];
  List<RoleNavItem> pick(List<String> labels) => all.where((i) => labels.contains(i.label)).toList();
  return switch (role) {
    UserRole.student => [
        (title: 'CORE HUB', items: pick(['Dashboard', 'Messages', 'Attendance', 'Live Classes'])),
        (title: 'ACADEMICS & STUDY', items: pick(['Academic Papers', 'Homework', 'Quizzes', 'Mock Tests', 'AI Answer Check', 'Doubt Desk', 'Test Papers', 'Question Papers', 'Class Materials'])),
        (title: 'PERFORMANCE & SCHEDULE', items: pick(['View Results', 'Progress Insights', 'Streaks & Rewards', 'Exam Timetable', 'Calendar', 'Fee Status'])),
      ],
    UserRole.tutor => [
        (title: 'CORE', items: pick(['Dashboard', 'Messages', 'Broadcasts', 'Messaging Hub', 'Live Classes', 'Doubt Desk'])),
        (title: 'CLASSES & TIMINGS', items: pick(['Tuition Timings', 'My Batches', 'My Students', 'Calendar', 'Attendance', 'Syllabus Tracker', 'Fee Collection', 'Class Materials', 'My Payslips'])),
        (title: 'EVALUATIONS', items: pick(['Test Papers', 'Quiz Builder', 'Mock Tests', 'AI Paper Generator', 'AI Grading', 'Marks Entry', 'Topic Mastery', 'Homework', 'Report Cards'])),
      ],
    UserRole.parent => [
        (title: 'ACADEMIC OVERVIEW', items: pick(['Dashboard', 'Results', 'Progress Insights', 'Streaks & Rewards'])),
        (title: 'SCHEDULE & ATTENDANCE', items: pick(['Calendar', 'Attendance'])),
        (title: 'FEES & PAYMENTS', items: pick(['Payments'])),
      ],
    UserRole.admin => [
        (title: 'MANAGEMENT', items: pick(['Dashboard', 'Search', 'Admissions', 'Students', 'Tutors', 'Parents', 'Batches', 'Batch Capacity', 'Timetable', 'Link Audit', 'Import Students', 'ID Cards & Certificates'])),
        (title: 'ACADEMICS', items: pick(['Tuition Timings', 'Exams', 'Syllabus Tracker', 'AI Paper Generator', 'Question Papers', 'Report Cards', 'Messaging Hub', 'Rewards Store', 'Doubt Desk'])),
        (title: 'FINANCE & INSIGHTS', items: pick(['Payments', 'Fee Plans', 'Bank Reconciliation', 'Finance', 'Tutor Payroll', 'Ask Your Data', 'Growth Analytics', 'Analytics', 'Marketing Kit', 'Tutor Scorecard', 'Activity Log', 'Export Data'])),
        (title: 'SETTINGS', items: [...pick(['Admin Access', 'Approvals', 'Audit Log', 'Security & Backups', 'System Health']), if (!all.any((i) => i.path == _systemHealth.path)) _systemHealth]),
      ],
  };
}

/// Opens the role navigation menu as a bottom sheet (RN `MenuSheet visible`). [context] is the header's
/// context: navigation happens from it after the sheet closes.
Future<void> showMenuSheet(BuildContext context, WidgetRef ref, UserRole role) => showAppSheet<void>(
      context,
      maxHeightFraction: 0.94,
      header: _MenuHeader(role: role),
      builder: (_) => MenuSheet(role: role, host: context, hostRef: ref),
    );

/// Pinned top header with Back button on left, brand in center, and Close button on right.
class _MenuHeader extends ConsumerWidget {
  final UserRole role;
  const _MenuHeader({required this.role});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final theme = roleTheme[role]!;
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    void close() => Navigator.of(context).pop();
    return Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: hairline))),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Tap(
            semanticsLabel: 'Go back',
            onTap: close,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.full), border: Border.all(color: c.border, width: hairline)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Icon(LucideIcons.arrowLeft, size: 16, color: c.foreground),
                  Text('Back', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.foreground)),
                ],
              ),
            ),
          ),
          Row(
            spacing: 8,
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.12) : const Color.fromRGBO(0, 0, 0, 0.08)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.asset('assets/svr-logo.jpeg', fit: BoxFit.contain, cacheWidth: cacheWidthFor(context, 24)),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text.rich(TextSpan(
                    style: TextStyle(fontSize: 15, color: c.foreground),
                    children: [
                      const TextSpan(text: 'SVR ', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: -0.3)),
                      TextSpan(text: 'Tuition', style: TextStyle(color: theme.primary, fontWeight: FontWeight.w700)),
                    ],
                  )),
                  Text('${role.name.toUpperCase()} PORTAL', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, letterSpacing: 1, color: c.mutedForeground)),
                ],
              ),
            ],
          ),
          Tap(
            semanticsLabel: 'Close navigation menu',
            onTap: close,
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: c.muted, shape: BoxShape.circle, border: Border.all(color: c.border, width: hairline)),
              child: Center(child: Icon(LucideIcons.x, size: 18, color: c.foreground)),
            ),
          ),
        ],
      ),
    );
  }
}

class MenuSheet extends HookConsumerWidget {
  final UserRole role;
  /// Header context (outlives the sheet) used for navigation once the sheet has closed.
  final BuildContext host;
  final WidgetRef hostRef;
  const MenuSheet({super.key, required this.role, required this.host, required this.hostRef});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final profile = ref.watch(profileProvider);
    final preference = ref.watch(themeProvider.select((t) => t.preference));
    final toast = ref.read(toastProvider);
    final theme = roleTheme[role]!;
    final sendingReminders = useState(false);
    final signingOut = useState(false);
    // Sub-admins (admin_scopes) only see their workspace areas.
    final adminScope = role == UserRole.admin ? ref.watch(adminScopeProvider) : null;
    final navGroups = useMemoized(
      () => [for (final g in _groupedNav(role)) (title: g.title, items: [for (final i in g.items) if (adminCanOpen(adminScope, i.path)) i])],
      [role, adminScope],
    );
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);
    final cardBg = isDark ? const Color.fromRGBO(15, 23, 42, 0.5) : const Color(0xffffffff);

    void close() => Navigator.of(context).pop();

    void go(void Function(BuildContext host) navigate) {
      haptics.lightClick();
      close();
      Future.delayed(const Duration(milliseconds: 120), () {
        if (host.mounted) navigate(host);
      });
    }

    Future<void> sendReminders() async {
      if (sendingReminders.value) return;
      final now = getISTDateParts(DateTime.now());
      final period = '${monthNames[now.month - 1]} ${now.year}';
      final ok = await confirm(
        context,
        'This emails a fee reminder now to every active student with an unpaid fee for $period, and to their linked parents '
        '— including anyone who was already reminded this month.\n\n'
        'It can take up to a minute. Do not send again while it runs.',
        title: 'Send fee reminders?',
        confirmLabel: 'Send emails',
      );
      if (!ok || !context.mounted) return;
      sendingReminders.value = true;
      try {
        // The server runs up to 60 s: wait longer than that so a slow run is not reported as a failure (and re-sent).
        final data = await api<Map<String, dynamic>>('/api/admin/payments/reminders', method: 'POST', timeout: const Duration(seconds: 75));
        final sent = (data['sentEmails'] as num?)?.toInt() ?? 0;
        final failed = (data['failedEmails'] as num?)?.toInt() ?? 0;
        final marked = (data['remindersMarked'] as num?)?.toInt() ?? 0;
        final failures = data['failures'];
        final firstReason = failures is List && failures.isNotEmpty && failures.first is Map ? (failures.first as Map)['reason']?.toString() : null;
        if (data['skipped'] == true) {
          toast.info(data['reason']?.toString() ?? 'No reminders were sent.');
        } else if (sent <= 0 && failed <= 0) {
          toast.info('No reminders needed', 'No active student with an email on file has an unpaid fee for $period.');
        } else if (sent <= 0) {
          toast.error('No reminder emails were accepted by the mail server.', firstReason);
        } else if (failed > 0) {
          toast.info('Fee reminders partial: $sent accepted, $failed failed, $marked student(s) covered.');
        } else {
          toast.success('Fee reminders sent: $sent email(s), $marked payment record(s) updated.');
        }
      } on TimeoutException {
        toast.info('Reminders are still sending', 'The server is still working. Check Payments in a few minutes instead of sending again.');
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to send payment reminders'));
      } finally {
        if (context.mounted) sendingReminders.value = false;
      }
    }

    Future<void> signOut() async {
      if (signingOut.value) return;
      signingOut.value = true;
      try {
        // Sign-out wipes the offline write queue: try to deliver it first, and never drop it silently.
        var pending = (await getQueuedEntries()).length;
        if (pending > 0) pending = (await flushOfflineQueue()).remaining;
        if (pending > 0 && context.mounted) {
          final go = await confirm(
            context,
            '$pending change${pending == 1 ? '' : 's'} saved while offline ${pending == 1 ? 'has' : 'have'} not reached the server yet and will be lost if you sign out now.\n\n'
            'Connect to the internet and wait for them to sync, or sign out anyway.',
            title: 'Unsynced changes',
            confirmLabel: 'Sign out anyway',
            cancelLabel: 'Stay signed in',
            destructive: true,
          );
          if (!go) return;
        }
        if (!context.mounted) return;
        close();
        await ref.read(authProvider.notifier).signOut();
      } finally {
        if (context.mounted) signingOut.value = false;
      }
    }

    Widget sectionHeading(String title) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(title, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.4, color: c.mutedForeground)),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.lg,
      children: [
        // Student / User Profile Hero Card at Top
        Tap(
          semanticsLabel: 'View Profile',
          onTap: () => go((h) => h.pushShared('profile')),
          child: Container(
            padding: const EdgeInsets.all(Spacing.md),
            decoration: BoxDecoration(
              color: isDark ? const Color.fromRGBO(30, 41, 59, 0.65) : const Color(0xfff8fafc),
              borderRadius: BorderRadius.circular(Radii.xl),
              border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.08) : const Color.fromRGBO(0, 0, 0, 0.08)),
            ),
            child: Row(
              spacing: Spacing.md,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Avatar(name: profile?.fullName, email: profile?.email, url: profile?.avatarUrl, size: 46),
                    Positioned(
                      bottom: -1,
                      right: -1,
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(color: theme.primary, shape: BoxShape.circle, border: Border.all(color: const Color(0xffffffff), width: 2)),
                      ),
                    ),
                  ],
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Flexible(
                            child: AppText(
                              _capitalize((profile?.fullName?.trim().isNotEmpty == true ? profile?.fullName?.trim() : null) ?? 'Account'),
                              variant: TextVariant.subheading,
                              fontWeight: FontWeight.w700,
                              maxLines: 1,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(color: theme.soft, borderRadius: BorderRadius.circular(Radii.full)),
                            child: Text(role.name.toUpperCase(), style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: theme.primary)),
                          ),
                        ],
                      ),
                      AppText((profile?.email.isNotEmpty == true ? profile?.email : null) ?? 'Logged in user', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : const Color.fromRGBO(0, 0, 0, 0.04),
                    borderRadius: BorderRadius.circular(Radii.full),
                    border: Border.all(color: c.border, width: hairline),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 4,
                    children: [
                      Text('Edit', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.primary)),
                      Icon(LucideIcons.chevronRight, size: 14, color: theme.primary),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),

        // Categorized Navigation Groups
        for (final group in navGroups)
          if (group.items.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 6,
              children: [
                sectionHeading(group.title),
                Container(
                  decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: c.border, width: hairline)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      for (var idx = 0; idx < group.items.length; idx++)
                        () {
                          final item = group.items[idx];
                          final meta = _itemMeta[item.label] ?? (bg: theme.soft, color: theme.primary, desc: item.description ?? '');
                          final isLast = idx == group.items.length - 1;
                          return Tap(
                            semanticsLabel: item.label,
                            onTap: () => go((h) => item.tab ? h.go(item.path) : h.push(item.path)),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 12),
                              decoration: isLast ? null : BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: hairline))),
                              child: Row(
                                spacing: Spacing.md,
                                children: [
                                  _IconChip(bg: meta.bg, child: Icon(item.icon, size: 18, color: meta.color)),
                                  Expanded(child: AppText(item.label, variant: TextVariant.subheading, fontWeight: FontWeight.w600, fontSize: 15)),
                                  Icon(LucideIcons.chevronRight, size: 16, color: c.mutedForeground.withValues(alpha: 0.45)),
                                ],
                              ),
                            ),
                          );
                        }(),
                    ],
                  ),
                ),
              ],
            ),

        if (role == UserRole.parent) _ParentExtras(sectionHeading: sectionHeading, cardBg: cardBg),

        // Appearance Settings Card
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 6,
          children: [
            sectionHeading('PREFERENCES'),
            Container(
              padding: const EdgeInsets.all(Spacing.md),
              decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: c.border, width: hairline)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.md,
                children: [
                  Row(
                    spacing: Spacing.md,
                    children: [
                      _IconChip(
                        bg: const Color.fromRGBO(99, 102, 241, 0.12),
                        child: isDark ? const Icon(LucideIcons.moon, size: 18, color: Color(0xff818cf8)) : const Icon(LucideIcons.sun, size: 18, color: Color(0xff6366f1)),
                      ),
                      const Expanded(child: AppText('Appearance', variant: TextVariant.subheading, fontWeight: FontWeight.w600, fontSize: 15)),
                    ],
                  ),
                  Segmented<ThemePreference>(
                    value: preference,
                    options: const [
                      SegmentOption(value: ThemePreference.light, label: 'Light'),
                      SegmentOption(value: ThemePreference.dark, label: 'Dark'),
                      SegmentOption(value: ThemePreference.system, label: 'System'),
                    ],
                    onChanged: (v) => ref.read(themeProvider.notifier).setPreference(v),
                  ),
                ],
              ),
            ),
          ],
        ),

        if (role == UserRole.admin && adminCanOpen(adminScope, '/admin/payments'))
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 6,
            children: [
              sectionHeading('FEE REMINDERS'),
              AppButton(
                title: sendingReminders.value ? 'Sending reminders…' : 'Send fee reminders now',
                variant: ButtonVariant.outline,
                loading: sendingReminders.value,
                onPressed: sendReminders,
                icon: Icon(sendingReminders.value ? LucideIcons.loaderCircle : LucideIcons.sendHorizontal, size: 16, color: c.foreground),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: AppText('Emails every family with an unpaid fee this month. You confirm before anything is sent.', variant: TextVariant.small, tone: TextTone.muted),
              ),
            ],
          ),

        // Sign Out & Account Management
        Padding(
          padding: const EdgeInsets.only(top: Spacing.xs),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              AppButton(
                title: signingOut.value ? 'Syncing before sign out…' : 'Sign Out',
                variant: ButtonVariant.secondary,
                loading: signingOut.value,
                icon: Icon(LucideIcons.logOut, size: 16, color: c.secondaryForeground),
                onPressed: signOut,
              ),
              if (role != UserRole.admin)
                Tap(
                  onTap: () {
                    close();
                    Future.delayed(const Duration(milliseconds: 150), () {
                      if (host.mounted) showDeleteAccountDialog(host, hostRef);
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 6,
                      children: [
                        Icon(LucideIcons.trash2, size: 14, color: Palette.red[500]),
                        AppText('Delete Account', variant: TextVariant.small, color: Palette.red[500], fontWeight: FontWeight.w500),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// RN `textTransform: 'capitalize'` (first letter of each word).
String _capitalize(String s) => s.split(' ').map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');

class _IconChip extends StatelessWidget {
  final Color bg;
  final Widget child;
  const _IconChip({required this.bg, required this.child});

  @override
  Widget build(BuildContext context) => Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.md)),
        child: Center(child: child),
      );
}

class _ParentExtras extends HookConsumerWidget {
  final Widget Function(String title) sectionHeading;
  final Color cardBg;
  const _ParentExtras({required this.sectionHeading, required this.cardBg});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final profileId = ref.watch(profileProvider.select((p) => p?.id));
    final students = useState<List<Map<String, dynamic>>>(const []);
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    useEffect(() {
      if (profileId == null) return null;
      var alive = true;
      () async {
        try {
          final links = await supabase.from('parent_student').select('student_id').eq('parent_id', profileId);
          final ids = links.map((l) => l['student_id'] as String).toList();
          if (ids.isEmpty) return;
          final data = await supabase.from('profiles').select('id, full_name').inFilter('id', ids);
          if (alive) students.value = data;
        } catch (_) {}
      }();
      return () => alive = false;
    }, [profileId]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.sm,
      children: [
        sectionHeading('LINKED STUDENTS'),
        Container(
          decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: c.border, width: hairline)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var idx = 0; idx < students.value.length; idx++)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: 12),
                  decoration: idx < students.value.length - 1 ? BoxDecoration(border: Border(bottom: BorderSide(color: c.border, width: hairline))) : null,
                  child: Row(
                    spacing: Spacing.md,
                    children: [
                      _IconChip(bg: const Color.fromRGBO(217, 119, 6, 0.14), child: Icon(LucideIcons.graduationCap, size: 18, color: Palette.amber[600])),
                      AppText((students.value[idx]['full_name'] as String?) ?? '', variant: TextVariant.subheading, fontWeight: FontWeight.w600, fontSize: 14),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(217, 119, 6, 0.15) : Palette.amber[50],
            borderRadius: BorderRadius.circular(Radii.lg),
            border: Border.all(color: isDark ? Palette.amber[700]! : Palette.amber[200]!),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              AppText('VIEW-ONLY ACCESS', variant: TextVariant.small, color: isDark ? Palette.amber[400] : Palette.amber[700], style: const TextStyle(letterSpacing: 1)),
              AppText('Read-only access to child records. Contact admin for changes.', variant: TextVariant.caption, color: isDark ? Palette.amber[200] : Palette.amber[800]),
            ],
          ),
        ),
      ],
    );
  }
}
