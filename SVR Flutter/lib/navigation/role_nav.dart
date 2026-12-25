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
    RoleNavItem(label: 'Work Done Log', icon: LucideIcons.calendarCheck2, path: '/student/work-done'),
    RoleNavItem(label: 'Exam Timetable', icon: LucideIcons.clipboardList, path: '/student/exams'),
    RoleNavItem(label: 'Test Papers', icon: LucideIcons.fileText, path: '/student/test-papers'),
    RoleNavItem(label: 'Question Papers', icon: LucideIcons.folderOpen, path: '/student/question-papers'),
    RoleNavItem(label: 'Class Materials', icon: LucideIcons.folderDown, path: '/student/materials'),
    RoleNavItem(label: 'Quizzes', icon: LucideIcons.listChecks, path: '/student/quizzes'),
    RoleNavItem(label: 'Doubt Desk', icon: LucideIcons.messageCircleQuestionMark, path: '/student/doubts'),
    RoleNavItem(label: 'Progress Insights', icon: LucideIcons.chartLine, path: '/student/insights'),
    RoleNavItem(label: 'Mock Tests', icon: LucideIcons.timer, path: '/student/mock-tests'),
    RoleNavItem(label: 'AI Answer Check', icon: LucideIcons.sparkles, path: '/student/ai-feedback'),
    RoleNavItem(label: 'Streaks & Rewards', icon: LucideIcons.flame, path: '/student/rewards'),
    RoleNavItem(label: 'Live Classes', icon: LucideIcons.video, path: '/student/live'),
  ],
  UserRole.tutor: [
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.layoutDashboard, path: '/tutor', tab: true),
    RoleNavItem(label: 'Tuition Timings', icon: LucideIcons.clock, path: '/tutor/timings'),
    RoleNavItem(label: 'Schedule & Work Done', icon: LucideIcons.calendarCheck2, path: '/tutor/work-done'),
    RoleNavItem(label: 'Calendar', icon: LucideIcons.calendarDays, path: '/tutor/calendar'),
    RoleNavItem(label: 'My Batches', icon: LucideIcons.calendar, path: '/tutor/batches'),
    RoleNavItem(label: 'My Students', icon: LucideIcons.usersRound, path: '/tutor/students'),
    RoleNavItem(label: 'Attendance', icon: LucideIcons.clipboardCheck, path: '/tutor/attendance'),
    RoleNavItem(label: 'Fee Collection', icon: LucideIcons.indianRupee, path: '/tutor/fees'),
    RoleNavItem(label: 'Class Materials', icon: LucideIcons.folderUp, path: '/tutor/materials'),
    RoleNavItem(label: 'Test Papers', icon: LucideIcons.fileText, path: '/tutor/test-papers', tab: true),
    RoleNavItem(label: 'Quiz Builder', icon: LucideIcons.listChecks, path: '/tutor/quiz-builder'),
    RoleNavItem(label: 'Marks Entry', icon: LucideIcons.award, path: '/tutor/marks', tab: true),
    RoleNavItem(label: 'Homework', icon: LucideIcons.bookOpen, path: '/tutor/homework', tab: true),
    RoleNavItem(label: 'Report Cards', icon: LucideIcons.fileChartColumn, path: '/tutor/report-cards'),
    RoleNavItem(label: 'Broadcasts', icon: LucideIcons.megaphone, path: '/tutor/broadcasts'),
    RoleNavItem(label: 'Doubt Desk', icon: LucideIcons.messageCircleQuestionMark, path: '/tutor/doubts'),
    RoleNavItem(label: 'Messages', icon: LucideIcons.messageSquare, path: '/tutor/chat', tab: true),
    RoleNavItem(label: 'Live Classes', icon: LucideIcons.video, path: '/tutor/live'),
    RoleNavItem(label: 'Mock Tests', icon: LucideIcons.timer, path: '/tutor/mock-tests'),
    RoleNavItem(label: 'AI Paper Generator', icon: LucideIcons.sparkles, path: '/tutor/ai-paper'),
    RoleNavItem(label: 'AI Grading', icon: LucideIcons.scanLine, path: '/tutor/ai-grading'),
    RoleNavItem(label: 'Syllabus Tracker', icon: LucideIcons.listTodo, path: '/tutor/syllabus'),
    RoleNavItem(label: 'Topic Mastery', icon: LucideIcons.grid3x3, path: '/tutor/topic-mastery'),
    RoleNavItem(label: 'Messaging Hub', icon: LucideIcons.send, path: '/tutor/messaging'),
    RoleNavItem(label: 'My Payslips', icon: LucideIcons.receipt, path: '/tutor/payslips'),
  ],
  UserRole.parent: [
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.chartColumn, path: '/parent', tab: true, description: "Overview of your child's progress"),
    RoleNavItem(label: 'Calendar', icon: LucideIcons.calendarDays, path: '/parent/calendar', tab: true, description: 'Classes, exams, homework and fees'),
    RoleNavItem(label: 'Work Done Log', icon: LucideIcons.calendarCheck2, path: '/parent/work-done', description: 'Shared daily subjects, topics and portions'),
    RoleNavItem(label: 'Attendance', icon: LucideIcons.calendar, path: '/parent/attendance', tab: true, description: 'View attendance records'),
    RoleNavItem(label: 'Results', icon: LucideIcons.bookOpen, path: '/parent/results', tab: true, description: 'View exam results & grades'),
    RoleNavItem(label: 'Payments', icon: LucideIcons.creditCard, path: '/parent/payments', tab: true, description: 'View payment history'),
    RoleNavItem(label: 'Progress Insights', icon: LucideIcons.chartLine, path: '/parent/insights', description: 'Strengths, weak chapters and rank trend'),
    RoleNavItem(label: 'Streaks & Rewards', icon: LucideIcons.flame, path: '/parent/rewards', description: "Your child's streak and reward points"),
  ],
  UserRole.admin: [
    RoleNavItem(label: 'Attendance', icon: LucideIcons.clipboardCheck, path: '/admin/attendance'),
    RoleNavItem(label: 'Homework', icon: LucideIcons.bookOpen, path: '/admin/homework'),
    RoleNavItem(label: 'Test Papers', icon: LucideIcons.fileText, path: '/admin/test-papers'),
    RoleNavItem(label: 'Quiz Builder', icon: LucideIcons.listChecks, path: '/admin/quiz-builder'),
    RoleNavItem(label: 'Messages', icon: LucideIcons.messageSquare, path: '/admin/chat'),
    RoleNavItem(label: 'Dashboard', icon: LucideIcons.layoutDashboard, path: '/admin', tab: true),
    RoleNavItem(label: 'Tuition Timings', icon: LucideIcons.clock, path: '/admin/timings'),
    RoleNavItem(label: 'Schedule & Work Done', icon: LucideIcons.calendarCheck2, path: '/admin/work-done'),
    RoleNavItem(label: 'Students', icon: LucideIcons.users, path: '/admin/students', tab: true),
    RoleNavItem(label: 'Tutors', icon: LucideIcons.userCog, path: '/admin/tutors', tab: true),
    RoleNavItem(label: 'Import Students', icon: LucideIcons.fileUp, path: '/admin/import'),
    RoleNavItem(label: 'Batches', icon: LucideIcons.calendar, path: '/admin/batches', tab: true),
    RoleNavItem(label: 'Batch Capacity', icon: LucideIcons.grid3x3, path: '/admin/capacity'),
    RoleNavItem(label: 'Link Audit', icon: LucideIcons.link2, path: '/admin/linking'),
    RoleNavItem(label: 'Exams', icon: LucideIcons.bookOpen, path: '/admin/exams'),
    RoleNavItem(label: 'Payments', icon: LucideIcons.creditCard, path: '/admin/payments', tab: true),
    RoleNavItem(label: 'Finance', icon: LucideIcons.wallet, path: '/admin/finance'),
    RoleNavItem(label: 'Analytics', icon: LucideIcons.chartColumn, path: '/admin/analytics'),
    RoleNavItem(label: 'Tutor Scorecard', icon: LucideIcons.gauge, path: '/admin/tutor-activity'),
    RoleNavItem(label: 'Activity Log', icon: LucideIcons.history, path: '/admin/activity'),
    RoleNavItem(label: 'Question Papers', icon: LucideIcons.fileText, path: '/admin/question-papers'),
    RoleNavItem(label: 'Report Cards', icon: LucideIcons.fileChartColumn, path: '/admin/report-cards'),
    RoleNavItem(label: 'Export Data', icon: LucideIcons.fileSpreadsheet, path: '/admin/sheets'),
    RoleNavItem(label: 'Doubt Desk', icon: LucideIcons.messageCircleQuestionMark, path: '/admin/doubts'),
    RoleNavItem(label: 'Search', icon: LucideIcons.search, path: '/admin/search'),
    RoleNavItem(label: 'Admin Access', icon: LucideIcons.shieldCheck, path: '/admin/access'),
    RoleNavItem(label: 'System Health', icon: LucideIcons.activity, path: '/admin/health', description: 'Auto-fix data issues and see app errors'),
    RoleNavItem(label: 'Admissions', icon: LucideIcons.userPlus, path: '/admin/admissions'),
    RoleNavItem(label: 'Fee Plans', icon: LucideIcons.receiptIndianRupee, path: '/admin/fee-plans'),
    RoleNavItem(label: 'Bank Reconciliation', icon: LucideIcons.landmark, path: '/admin/reconcile'),
    RoleNavItem(label: 'Messaging Hub', icon: LucideIcons.send, path: '/admin/messaging'),
    RoleNavItem(label: 'Ask Your Data', icon: LucideIcons.sparkles, path: '/admin/ask'),
    RoleNavItem(label: 'AI Paper Generator', icon: LucideIcons.fileText, path: '/admin/ai-paper'),
    RoleNavItem(label: 'Syllabus Tracker', icon: LucideIcons.listTodo, path: '/admin/syllabus'),
    RoleNavItem(label: 'Tutor Payroll', icon: LucideIcons.wallet, path: '/admin/payroll'),
    RoleNavItem(label: 'Timetable', icon: LucideIcons.calendarRange, path: '/admin/timetable'),
    RoleNavItem(label: 'Growth Analytics', icon: LucideIcons.trendingUp, path: '/admin/growth'),
    RoleNavItem(label: 'Marketing Kit', icon: LucideIcons.megaphone, path: '/admin/marketing'),
    RoleNavItem(label: 'ID Cards & Certificates', icon: LucideIcons.idCard, path: '/admin/id-cards'),
    RoleNavItem(label: 'Rewards Store', icon: LucideIcons.gift, path: '/admin/rewards'),
    RoleNavItem(label: 'Approvals', icon: LucideIcons.badgeCheck, path: '/admin/approvals'),
    RoleNavItem(label: 'Audit Log', icon: LucideIcons.scrollText, path: '/admin/audit'),
    RoleNavItem(label: 'Security & Backups', icon: LucideIcons.lock, path: '/admin/security'),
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

const roleRoot = {UserRole.student: '/student', UserRole.tutor: '/tutor', UserRole.parent: '/student', UserRole.admin: '/admin'};

final rolePathRe = RegExp(r'^/(student|tutor|parent|admin)(?:[/?]|$)');

/// Every routable web path (query string preserved). Unknown paths → null.
final _known = <RegExp>[
  RegExp(r'^/(student|tutor|parent|admin)$'),
  RegExp(r'^/student/(papers|homework|results|chat|attendance|payments|calendar|work-done|exams|test-papers|question-papers|notifications|materials|quizzes|doubts|profile|insights|mock-tests|ai-feedback|rewards|live)$'),
  RegExp(r'^/student/homework/[^/]+/view$'),
  RegExp(r'^/student/quizzes/[^/]+$'),
  RegExp(r'^/student/chat/[^/]+$'),
  RegExp(r'^/tutor/(test-papers|homework|marks|chat|timings|work-done|calendar|batches|attendance|fees|materials|quiz-builder|notifications|doubts|profile|students|broadcasts|report-cards|mock-tests|live|ai-paper|ai-grading|syllabus|topic-mastery|messaging|payslips)$'),
  RegExp(r'^/tutor/test-papers/upload$'),
  RegExp(r'^/tutor/test-papers/[^/]+/submissions$'),
  RegExp(r'^/tutor/homework/[^/]+/submissions$'),
  RegExp(r'^/tutor/chat/[^/]+$'),
  RegExp(r'^/parent/(calendar|work-done|attendance|results|payments|notifications|profile|doubts|insights|rewards)$'),
  RegExp(r'^/admin/(students|tutors|parents|batches|payments|timings|work-done|linking|exams|analytics|question-papers|sheets|notifications|doubts|profile|search|finance|tutor-activity|activity|import|capacity|access|report-cards|health|ai-paper|syllabus|messaging|admissions|fee-plans|reconcile|ask|payroll|timetable|growth|marketing|id-cards|rewards|approvals|audit|security)$'),
  RegExp(r'^/admin/batches/[^/]+/enrollments$'),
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

/// Student and parent share one unified account & portal.
/// Maps any legacy `/parent/*` path to its `/student/*` equivalent while preserving query params.
String? mapLegacyParentPath(String path) {
  final q = path.contains('?') ? path.substring(path.indexOf('?')) : '';
  final clean = path.split('?').first.replaceAll(RegExp(r'/+$'), '');
  if (clean == '/parent') return '/student$q';
  if (!clean.startsWith('/parent/')) return null;
  final twin = clean.replaceFirst(RegExp(r'^/parent'), '/student');
  if (RegExp(r'^/student/(calendar|work-done|attendance|results|payments|notifications|profile|doubts|insights|rewards)(/[^/]+)?$').hasMatch(twin)) {
    return '$twin$q';
  }
  return '/student$q';
}

/// Resolve a web-style role path for the signed-in role. Only the caller's own role tree is reachable;
/// student and parent share the single unified `/student` portal so legacy `/parent/*` links rewrite there.
String? roleTarget(String? path, UserRole? role) {
  if (path == null || path.isEmpty || role == null) return null;
  final raw = path.startsWith('/') ? path : '/$path';
  final p = mapLegacyParentPath(raw) ?? raw;
  // The notification backend defaults link-less rows to /student/notifications for every recipient: each role
  // opens its own inbox (tutors/admins previously got nothing on tap).
  if (RegExp(r'^/(student|tutor|parent|admin)/notifications$').hasMatch(p.split('?').first)) return '${roleRoot[role]}/notifications';
  final m = rolePathRe.firstMatch(p);
  if (m == null) return null;
  if (m.group(1) == role.name) return screenForWebPath(p);
  if (role == UserRole.parent && m.group(1) == 'student') return screenForWebPath(p);
  return null;
}
