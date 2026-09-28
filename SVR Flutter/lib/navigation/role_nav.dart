import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/profile.dart';

/// Routes ARE the web paths (notifications.link, push `url`, svrtuition://student/...), so a
/// deep link is just `context.go(path)` after the role check in [roleTarget].
class RoleNavItem {
  final String label;
  final IconData icon;

  /// go_router path (web path)
  final String path;

  /// true when this item lives in the bottom tab bar
  final bool tab;
  final String? description;
  const RoleNavItem({required this.label, required this.icon, required this.path, this.tab = false, this.description});
}

/// Sidebar/menu nav items per role (ported from `src/app/[role]/layout.tsx`).
const Map<UserRole, List<RoleNavItem>> roleNav = {
  UserRole.student: [
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.layoutDashboard, path: '/student', tab: true),
    RoleNavItem(label: 'Academic Papers', icon: LucideIcons.layers, path: '/student/papers', tab: true),
    RoleNavItem(label: 'Attendance', icon: LucideIcons.clipboardCheck, path: '/student/attendance'),
    RoleNavItem(label: 'Homework', icon: LucideIcons.bookOpen, path: '/student/homework', tab: true),
    RoleNavItem(label: 'View Results', icon: LucideIcons.chartColumn, path: '/student/results', tab: true),
    RoleNavItem(label: 'Fee Status', icon: LucideIcons.creditCard, path: '/student/payments'),
    RoleNavItem(label: 'Messages', icon: LucideIcons.messageSquare, path: '/student/chat', tab: true),
    RoleNavItem(label: 'Calendar', icon: LucideIcons.calendarDays, path: '/student/calendar'),
    RoleNavItem(label: 'Exam Timetable', icon: LucideIcons.clipboardList, path: '/student/exams'),
    RoleNavItem(label: 'Test Papers', icon: LucideIcons.fileText, path: '/student/test-papers'),
    RoleNavItem(label: 'Question Papers', icon: LucideIcons.folderOpen, path: '/student/question-papers'),
    RoleNavItem(label: 'Class Materials', icon: LucideIcons.folderDown, path: '/student/materials'),
    RoleNavItem(label: 'Quizzes', icon: LucideIcons.listChecks, path: '/student/quizzes'),
    RoleNavItem(label: 'Mistake Notebook', icon: LucideIcons.notebookPen, path: '/student/mistakes'),
    RoleNavItem(label: 'My Progress', icon: LucideIcons.trendingUp, path: '/student/progress'),
    RoleNavItem(label: 'Offline Downloads', icon: LucideIcons.hardDriveDownload, path: '/student/downloads'),
    RoleNavItem(label: 'Leaderboard', icon: LucideIcons.trophy, path: '/student/leaderboard'),
    RoleNavItem(label: 'Leave Requests', icon: LucideIcons.calendarMinus, path: '/student/leave'),
    RoleNavItem(label: 'Doubt Desk', icon: LucideIcons.messageCircleQuestionMark, path: '/student/doubts'),
    RoleNavItem(label: 'Search', icon: LucideIcons.search, path: '/student/search'),
  ],
  UserRole.tutor: [
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.layoutDashboard, path: '/tutor', tab: true),
    RoleNavItem(label: 'Tuition Timings', icon: LucideIcons.clock, path: '/tutor/timings'),
    RoleNavItem(label: 'Calendar', icon: LucideIcons.calendarDays, path: '/tutor/calendar'),
    RoleNavItem(label: 'My Batches', icon: LucideIcons.calendar, path: '/tutor/batches'),
    RoleNavItem(label: 'Attendance', icon: LucideIcons.clipboardCheck, path: '/tutor/attendance'),
    RoleNavItem(label: 'Monthly Register', icon: LucideIcons.table, path: '/tutor/attendance-register'),
    RoleNavItem(label: 'My Students', icon: LucideIcons.users, path: '/tutor/students'),
    RoleNavItem(label: 'Announcements', icon: LucideIcons.megaphone, path: '/tutor/announcements'),
    RoleNavItem(label: 'Fee Collection', icon: LucideIcons.indianRupee, path: '/tutor/fees'),
    RoleNavItem(label: 'Class Materials', icon: LucideIcons.folderUp, path: '/tutor/materials'),
    RoleNavItem(label: 'Test Papers', icon: LucideIcons.fileText, path: '/tutor/test-papers', tab: true),
    RoleNavItem(label: 'Quiz Builder', icon: LucideIcons.listChecks, path: '/tutor/quiz-builder'),
    RoleNavItem(label: 'Leave Approvals', icon: LucideIcons.calendarCheck, path: '/tutor/leave-approvals'),
    RoleNavItem(label: 'Leaderboard', icon: LucideIcons.trophy, path: '/tutor/leaderboard'),
    RoleNavItem(label: 'Report Cards', icon: LucideIcons.fileText, path: '/tutor/report-cards'),
    RoleNavItem(label: 'Marks Entry', icon: LucideIcons.award, path: '/tutor/marks', tab: true),
    RoleNavItem(label: 'Homework', icon: LucideIcons.bookOpen, path: '/tutor/homework', tab: true),
    RoleNavItem(label: 'Doubt Desk', icon: LucideIcons.messageCircleQuestionMark, path: '/tutor/doubts'),
    RoleNavItem(label: 'Messages', icon: LucideIcons.messageSquare, path: '/tutor/chat', tab: true),
  ],
  UserRole.parent: [
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.chartColumn, path: '/parent', tab: true, description: "Overview of your child's progress"),
    RoleNavItem(label: 'Calendar', icon: LucideIcons.calendarDays, path: '/parent/calendar', tab: true, description: 'Classes, exams, homework and fees'),
    RoleNavItem(label: 'Attendance', icon: LucideIcons.calendar, path: '/parent/attendance', tab: true, description: 'View attendance records'),
    RoleNavItem(label: 'Results', icon: LucideIcons.bookOpen, path: '/parent/results', tab: true, description: 'View exam results & grades'),
    RoleNavItem(label: 'Payments', icon: LucideIcons.creditCard, path: '/parent/payments', tab: true, description: 'View payment history'),
    RoleNavItem(label: 'Leave Requests', icon: LucideIcons.calendarMinus, path: '/parent/leave', description: "Apply for your child's leave"),
    RoleNavItem(label: 'Leaderboard', icon: LucideIcons.trophy, path: '/parent/leaderboard', description: 'Batch test and quiz ranks'),
  ],
  UserRole.admin: [
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.layoutDashboard, path: '/admin', tab: true),
    RoleNavItem(label: 'Tuition Timings', icon: LucideIcons.clock, path: '/admin/timings'),
    RoleNavItem(label: 'Students', icon: LucideIcons.users, path: '/admin/students', tab: true),
    RoleNavItem(label: 'Tutors', icon: LucideIcons.userCog, path: '/admin/tutors', tab: true),
    RoleNavItem(label: 'Parents', icon: LucideIcons.userRound, path: '/admin/parents'),
    RoleNavItem(label: 'Batches', icon: LucideIcons.calendar, path: '/admin/batches', tab: true),
    RoleNavItem(label: 'Link Audit', icon: LucideIcons.link2, path: '/admin/linking'),
    RoleNavItem(label: 'Exams', icon: LucideIcons.bookOpen, path: '/admin/exams'),
    RoleNavItem(label: 'Payments', icon: LucideIcons.creditCard, path: '/admin/payments', tab: true),
    RoleNavItem(label: 'Payment Activity', icon: LucideIcons.rotateCcwClock, path: '/admin/activity'),
    RoleNavItem(label: 'Finance', icon: LucideIcons.wallet, path: '/admin/finance'),
    RoleNavItem(label: 'Report Cards', icon: LucideIcons.fileText, path: '/admin/report-cards'),
    RoleNavItem(label: 'Search', icon: LucideIcons.search, path: '/admin/search'),
    RoleNavItem(label: 'Announcements', icon: LucideIcons.megaphone, path: '/admin/announcements'),
    RoleNavItem(label: 'Attendance', icon: LucideIcons.clipboardCheck, path: '/admin/attendance'),
    RoleNavItem(label: 'Monthly Register', icon: LucideIcons.table, path: '/admin/attendance-register'),
    RoleNavItem(label: 'Tutor Activity', icon: LucideIcons.userCheck, path: '/admin/tutor-activity'),
    RoleNavItem(label: 'Attendance Insights', icon: LucideIcons.chartLine, path: '/admin/attendance-insights'),
    RoleNavItem(label: 'Class QR Codes', icon: LucideIcons.qrCode, path: '/admin/class-qr'),
    RoleNavItem(label: 'Leave Approvals', icon: LucideIcons.calendarCheck, path: '/admin/leave-approvals'),
    RoleNavItem(label: 'Leaderboard', icon: LucideIcons.trophy, path: '/admin/leaderboard'),
    RoleNavItem(label: 'Analytics', icon: LucideIcons.chartColumn, path: '/admin/analytics'),
    RoleNavItem(label: 'Question Papers', icon: LucideIcons.fileText, path: '/admin/question-papers'),
    RoleNavItem(label: 'Export Data', icon: LucideIcons.fileSpreadsheet, path: '/admin/sheets'),
    RoleNavItem(label: 'Doubt Desk', icon: LucideIcons.messageCircleQuestionMark, path: '/admin/doubts'),
  ],
};

class RoleTab {
  final String path;
  final String label;
  final IconData icon;
  const RoleTab(this.path, this.label, this.icon);
}

/// Bottom tab entries (BottomNav mobileLabel rules). Order = tab index.
const Map<UserRole, List<RoleTab>> roleTabs = {
  UserRole.student: [
    RoleTab('/student', 'Dashboard', LucideIcons.layoutDashboard),
    RoleTab('/student/papers', 'Papers', LucideIcons.layers),
    RoleTab('/student/homework', 'Homework', LucideIcons.bookOpen),
    RoleTab('/student/results', 'Results', LucideIcons.chartColumn),
    RoleTab('/student/chat', 'Messages', LucideIcons.messageSquare),
  ],
  UserRole.tutor: [
    RoleTab('/tutor', 'Dashboard', LucideIcons.layoutDashboard),
    RoleTab('/tutor/test-papers', 'Papers', LucideIcons.fileText),
    RoleTab('/tutor/homework', 'Homework', LucideIcons.bookOpen),
    RoleTab('/tutor/marks', 'Results', LucideIcons.award),
    RoleTab('/tutor/chat', 'Messages', LucideIcons.messageSquare),
  ],
  UserRole.parent: [
    RoleTab('/parent', 'Dashboard', LucideIcons.chartColumn),
    RoleTab('/parent/calendar', 'Calendar', LucideIcons.calendarDays),
    RoleTab('/parent/attendance', 'Attendance', LucideIcons.calendar),
    RoleTab('/parent/results', 'Results', LucideIcons.bookOpen),
    RoleTab('/parent/payments', 'Payments', LucideIcons.creditCard),
  ],
  UserRole.admin: [
    RoleTab('/admin', 'Home', LucideIcons.layoutDashboard),
    RoleTab('/admin/students', 'Students', LucideIcons.users),
    RoleTab('/admin/tutors', 'Tutors', LucideIcons.userCog),
    RoleTab('/admin/batches', 'Batches', LucideIcons.calendar),
    RoleTab('/admin/payments', 'Pay', LucideIcons.creditCard),
  ],
};

class RoleTheme {
  final Color primary;
  final List<Color> gradient;
  final Color soft;
  const RoleTheme(this.primary, this.gradient, this.soft);
}

/// Role accent colours (SidebarNav / BottomNav gradients).
const Map<UserRole, RoleTheme> roleTheme = {
  UserRole.admin: RoleTheme(Color(0xff2563eb), [Color(0xff2563eb), Color(0xff4f46e5)], Color(0x1f2563eb)),
  UserRole.tutor: RoleTheme(Color(0xff0284c7), [Color(0xff0284c7), Color(0xff0891b2)], Color(0x1f0284c7)),
  UserRole.student: RoleTheme(Color(0xff4f46e5), [Color(0xff4f46e5), Color(0xff9333ea)], Color(0x1f4f46e5)),
  UserRole.parent: RoleTheme(Color(0xffd97706), [Color(0xffd97706), Color(0xffea580c)], Color(0x24d97706)),
};

const roleRoot = {UserRole.student: '/student', UserRole.tutor: '/tutor', UserRole.parent: '/parent', UserRole.admin: '/admin'};

final rolePathRe = RegExp(r'^/(student|tutor|parent|admin)(?:[/?]|$)');

/// Every routable web path (query string preserved). Unknown paths → null.
final _known = <RegExp>[
  RegExp(r'^/(student|tutor|parent|admin)$'),
  RegExp(
    r'^/student/(papers|homework|results|chat|attendance|payments|calendar|exams|test-papers|question-papers|notifications|notification-settings|materials|quizzes|progress|downloads|leave|leaderboard|search|mistakes|doubts|profile)$',
  ),
  RegExp(r'^/student/homework/[^/]+/view$'),
  RegExp(r'^/student/quizzes/[^/]+$'),
  RegExp(r'^/student/chat/[^/]+$'),
  RegExp(
    r'^/tutor/(test-papers|homework|marks|chat|timings|calendar|batches|attendance|attendance-register|students|announcements|fees|materials|quiz-builder|leave-approvals|leaderboard|report-cards|notifications|notification-settings|doubts|profile)$',
  ),
  RegExp(r'^/tutor/test-papers/upload$'),
  RegExp(r'^/tutor/test-papers/[^/]+/submissions$'),
  RegExp(r'^/tutor/homework/[^/]+/submissions$'),
  RegExp(r'^/tutor/chat/[^/]+$'),
  RegExp(r'^/tutor/students/[^/]+$'),
  RegExp(r'^/parent/(calendar|attendance|results|payments|notifications|notification-settings|progress|leave|leaderboard|profile|doubts)$'),
  RegExp(
    r'^/admin/(students|tutors|parents|batches|payments|timings|linking|exams|analytics|question-papers|sheets|activity|attendance|attendance-insights|attendance-register|announcements|search|tutor-activity|class-qr|finance|finance/expenses|finance/income|leave-approvals|leaderboard|report-cards|notifications|notification-settings|doubts|profile)$',
  ),
  RegExp(r'^/admin/batches/[^/]+/enrollments$'),
  RegExp(r'^/admin/students/[^/]+$'),
  RegExp(r'^/(student|tutor|admin|parent)/doubts/[^/]+$'),
];

/// Map a web path (as stored in notifications.link or role-permissions) to an app route.
String? screenForWebPath(String? path) {
  if (path == null || path.isEmpty) return null;
  final q = path.contains('?') ? path.substring(path.indexOf('?')) : '';
  final clean = path.split('?').first.replaceAll(RegExp(r'/+$'), '');
  final base = clean.isEmpty ? '/' : clean;
  for (final re in _known) {
    if (re.hasMatch(base)) return '$base$q';
  }
  return null;
}

/// Resolve a web-style role path for the signed-in role. Only the caller's own role tree is reachable;
/// parents get the /parent twin of /student links (backend notifications are written with /student paths
/// for the whole family).
String? roleTarget(String? path, UserRole? role) {
  if (path == null || path.isEmpty || role == null) return null;
  final p = path.startsWith('/') ? path : '/$path';
  // The notification backend defaults link-less rows to /student/notifications for every recipient: each role
  // opens its own inbox (tutors/admins previously got nothing on tap).
  if (RegExp(r'^/(student|tutor|parent|admin)/notifications$').hasMatch(p.split('?').first)) return '${roleRoot[role]}/notifications';
  final m = rolePathRe.firstMatch(p);
  if (m == null) return null;
  if (m.group(1) == role.name) return screenForWebPath(p);
  if (role == UserRole.parent && m.group(1) == 'student') {
    // Student-only areas (homework, papers, exams, quizzes, materials, chat) have no parent twin: land on the
    // family calendar, which is where a parent sees those items.
    final twin = screenForWebPath(p.replaceFirst(RegExp(r'^/student'), '/parent'));
    if (twin != null) return twin;
    if (RegExp(r'^/student/(homework|test-papers|question-papers|papers|exams|quizzes|materials)').hasMatch(p)) return '/parent/calendar';
    if (RegExp(r'^/student/chat').hasMatch(p)) return '/parent';
    return null;
  }
  return null;
}
