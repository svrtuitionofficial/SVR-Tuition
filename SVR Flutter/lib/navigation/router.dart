import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../auth/admin_scope.dart';
import '../auth/auth_provider.dart';
import '../hooks/use_async_data.dart' show routeObserver;
import '../models/profile.dart';
import '../screens/admin/access_screen.dart';
import '../screens/admin/activity_screen.dart';
import '../screens/admin/analytics_screen.dart';
import '../screens/admin/batch_enrollments_screen.dart';
import '../screens/admin/batches_screen.dart';
import '../screens/admin/capacity_screen.dart';
import '../screens/admin/health/health_screen.dart';
import '../screens/admin/dashboard_screen.dart';
import '../screens/admin/exams_screen.dart';
import '../screens/admin/finance_screen.dart';
import '../screens/admin/import_screen.dart';
import '../screens/admin/linking_screen.dart';
import '../screens/admin/parents_screen.dart';
import '../screens/admin/payments_screen.dart';
import '../screens/admin/question_papers_screen.dart';
import '../screens/admin/search_screen.dart';
import '../screens/admin/sheets_screen.dart';
import '../screens/admin/students_screen.dart';
import '../screens/admin/timings_screen.dart';
import '../screens/admin/tutor_activity_screen.dart';
import '../screens/admin/tutors_screen.dart';
import '../screens/auth/complete_profile_screen.dart';
import '../screens/auth/contact_screen.dart';
import '../screens/auth/delete_account_screen.dart';
import '../screens/auth/forgot_password_screen.dart';
import '../screens/auth/landing_screen.dart';
import '../screens/auth/login_screen.dart';
import '../screens/auth/privacy_screen.dart';
import '../screens/auth/reset_password_screen.dart';
import '../screens/auth/signup_screen.dart';
import '../screens/auth/terms_screen.dart';
import '../screens/parent/attendance_screen.dart';
import '../screens/parent/calendar_screen.dart';
import '../screens/parent/dashboard_screen.dart';
import '../screens/parent/payments_screen.dart';
import '../screens/parent/results_screen.dart';
import '../screens/shared/doubt_thread_screen.dart';
import '../screens/shared/doubts_screen.dart';
import '../screens/shared/notifications_screen.dart';
import '../screens/shared/profile_screen.dart';
import '../screens/shared/report_cards_screen.dart';
import '../screens/shared/splash_screen.dart';
import '../screens/shared/web_viewer_screen.dart';
import '../screens/student/attendance_screen.dart';
import '../screens/student/calendar_screen.dart';
import '../screens/student/chat_list_screen.dart';
import '../screens/student/chat_screen.dart';
import '../screens/student/dashboard_screen.dart';
import '../screens/student/exams_screen.dart';
import '../screens/student/homework_screen.dart';
import '../screens/student/homework_view_screen.dart';
import '../screens/student/materials_screen.dart';
import '../screens/student/papers_hub_screen.dart';
import '../screens/student/payments_screen.dart';
import '../screens/student/question_papers_screen.dart';
import '../screens/student/quiz_attempt_screen.dart';
import '../screens/student/quizzes_screen.dart';
import '../screens/student/results_screen.dart';
import '../screens/student/test_papers_screen.dart';
import '../screens/tutor/attendance_screen.dart';
import '../screens/tutor/batches_screen.dart';
import '../screens/tutor/broadcasts_screen.dart';
import '../screens/tutor/calendar_screen.dart';
import '../screens/tutor/chat_list_screen.dart';
import '../screens/tutor/chat_screen.dart';
import '../screens/tutor/dashboard_screen.dart';
import '../screens/tutor/fees_screen.dart';
import '../screens/tutor/homework_screen.dart';
import '../screens/tutor/homework_submissions_screen.dart';
import '../screens/tutor/marks_screen.dart';
import '../screens/tutor/materials_screen.dart';
import '../screens/tutor/quiz_builder_screen.dart';
import '../screens/tutor/students_screen.dart';
import '../screens/tutor/test_paper_submissions_screen.dart';
import '../screens/tutor/test_paper_upload_screen.dart';
import '../screens/tutor/test_papers_screen.dart';
import '../screens/tutor/timings_screen.dart';
import '../screens/admin/admissions/admissions_screen.dart';
import '../screens/admin/control/approvals_screen.dart';
import '../screens/admin/control/audit_screen.dart';
import '../screens/admin/control/security_screen.dart';
import '../screens/admin/growth/growth_screen.dart';
import '../screens/admin/marketing/id_cards_screen.dart';
import '../screens/admin/marketing/marketing_screen.dart';
import '../screens/admin/payments/fee_plans_screen.dart';
import '../screens/admin/payments/reconcile_screen.dart';
import '../screens/admin/payroll/my_payslips_screen.dart';
import '../screens/admin/payroll/payroll_screen.dart';
import '../screens/admin/rewards_admin_screen.dart';
import '../screens/admin/timetable/timetable_screen.dart';
import '../screens/ai/answer_feedback_screen.dart';
import '../screens/ai/ask_data_screen.dart';
import '../screens/ai/grading_screen.dart';
import '../screens/ai/paper_generator_screen.dart';
import '../screens/shared/insights_screen.dart';
import '../screens/shared/live_classes_screen.dart';
import '../screens/shared/messaging_hub_screen.dart';
import '../screens/shared/mock_tests_screen.dart';
import '../screens/shared/rewards_screen.dart';
import '../screens/shared/syllabus_screen.dart';
import '../screens/shared/work_done_screen.dart';
import '../screens/shared/work_done_viewer_screen.dart';
import '../screens/tutor/topic_mastery_screen.dart';
import '../shell/role_shell.dart';
import 'role_nav.dart';

const _authPaths = {'/', '/login', '/signup', '/forgot-password', '/reset-password', '/contact', '/privacy', '/terms', '/delete-account'};

/// Pending role deep link (push tap / svrtuition:// URL) waiting for a session with a role stack.
class PendingPath extends Notifier<String?> {
  @override
  String? build() => null;
  void set(String? v) => state = v;
}

final pendingPathProvider = NotifierProvider<PendingPath, String?>(PendingPath.new);

/// go_router refresh bridge for Riverpod auth state.
class _AuthListenable extends ChangeNotifier {
  _AuthListenable(Ref ref) {
    // Only what redirect() reads. A whole-state listen fired 5-7 times per cold start (session, each auth
    // event, cached + network profile, initializing) and on every token refresh, each one rebuilding every
    // matched route builder - the whole live shell.
    ref.listen(authProvider.select((s) => (s.initializing, s.session != null, s.role, s.needsProfileCompletion, s.passwordRecovery)), (_, _) => notifyListeners());
    ref.listen<String?>(pendingPathProvider, (_, _) => notifyListeners());
    ref.listen(adminScopeProvider, (_, _) => notifyListeners());
  }
}

final rootNavigatorKey = GlobalKey<NavigatorState>();

final routerProvider = Provider<GoRouter>((ref) {
  final listenable = _AuthListenable(ref);
  ref.onDispose(listenable.dispose);

  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    refreshListenable: listenable,
    observers: [routeObserver],
    debugLogDiagnostics: false,
    redirect: (context, state) {
      final auth = ref.read(authProvider);
      final loc = state.uri.path;
      final full = state.uri.toString();

      // Auth gate (replaces proxy.ts middleware + role layouts):
      // initializing → Splash; no session → Auth; incomplete student profile → CompleteProfile; else role stack.
      if (auth.initializing) return loc == '/splash' ? null : '/splash';
      if (auth.session != null && auth.passwordRecovery) return loc == '/reset-password' ? null : '/reset-password';
      if (auth.session == null || auth.profile == null) {
        if (loc == '/splash') return '/';
        if (_authPaths.contains(loc)) return null;
        // Remember a role deep link so it continues after sign-in.
        if (rolePathRe.hasMatch(loc)) {
          Future.microtask(() => ref.read(pendingPathProvider.notifier).set(full));
        }
        return '/';
      }
      if (auth.needsProfileCompletion) return loc == '/complete-profile' ? null : '/complete-profile';

      final role = auth.role!;
      final root = roleRoot[role]!;
      // Student & parent share one unified portal: rewrite any legacy /parent/* URL to /student/*.
      final legacyStudent = mapLegacyParentPath(full);
      if (legacyStudent != null) return legacyStudent;
      // Flush a pending deep link once the role stack is available.
      final pending = ref.read(pendingPathProvider);
      if (pending != null) {
        final target = roleTarget(pending, role);
        final isTab = target != null && roleTabs[role]!.any((t) => t.path == Uri.parse(target).path);
        // Non-tab screens are top-level GoRoutes: replacing the location with one leaves it alone on the
        // stack (no back button, hardware back exits). Land on the role root first; go_router re-runs this
        // redirect on the returned location in the same pass, so the push is scheduled only on that second
        // pass (scheduling it on both stacked the screen twice).
        if (target != null && target != full && !isTab && !loc.startsWith(root)) return root;
        Future.microtask(() => ref.read(pendingPathProvider.notifier).set(null));
        if (target != null && target != full) {
          if (isTab) return target;
          WidgetsBinding.instance.addPostFrameCallback((_) => rootNavigatorKey.currentContext?.push(target));
          return null;
        }
      }
      // Delete Account asks a signed-out user to sign in first (?redirect=/delete-account): return them there.
      if (loc == '/login' && state.uri.queryParameters['redirect'] == '/delete-account') return '/delete-account';
      // /delete-account is public but also usable while signed in (web parity); other auth pages bounce to the role root.
      if (loc == '/splash' || loc == '/complete-profile' || (_authPaths.contains(loc) && loc != '/delete-account')) return root;
      // Only the caller's own role tree is reachable.
      if (!loc.startsWith(root)) {
        final twin = roleTarget(full, role);
        return twin ?? root;
      }
      // Sub-admin workspace scope (admin_scopes): areas outside it land on the admin home.
      if (role == UserRole.admin && !adminCanOpen(ref.read(adminScopeProvider), loc)) return root;
      return null;
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/', builder: (_, _) => const LandingScreen()),
      GoRoute(path: '/login', builder: (_, s) => LoginScreen(redirect: s.uri.queryParameters['redirect'], error: s.uri.queryParameters['error'], message: s.uri.queryParameters['message'])),
      GoRoute(path: '/signup', builder: (_, _) => const SignupScreen()),
      GoRoute(path: '/forgot-password', builder: (_, _) => const ForgotPasswordScreen()),
      GoRoute(path: '/reset-password', builder: (_, _) => const ResetPasswordScreen()),
      GoRoute(path: '/contact', builder: (_, _) => const ContactScreen()),
      GoRoute(path: '/privacy', builder: (_, _) => const PrivacyScreen()),
      GoRoute(path: '/terms', builder: (_, _) => const TermsScreen()),
      GoRoute(path: '/delete-account', builder: (_, _) => const DeleteAccountScreen()),
      GoRoute(path: '/complete-profile', builder: (_, _) => const CompleteProfileScreen()),

      // ---------------- Student ----------------
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => RoleShell(role: UserRole.student, navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/student', builder: (_, _) => const StudentDashboardScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/student/papers', builder: (_, _) => const StudentPapersHubScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/student/homework', builder: (_, _) => const StudentHomeworkScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/student/results', builder: (_, _) => const StudentResultsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/student/chat', builder: (_, _) => const StudentChatListScreen())]),
        ],
      ),
      GoRoute(path: '/student/attendance', builder: (_, _) => const StudentAttendanceScreen()),
      GoRoute(path: '/student/payments', builder: (_, s) => StudentPaymentsScreen(payId: s.uri.queryParameters['pay'] ?? s.uri.queryParameters['payId'])),
      GoRoute(path: '/student/calendar', builder: (_, _) => const StudentCalendarScreen()),
      GoRoute(path: '/student/work-done', builder: (_, _) => const WorkDoneViewerScreen()),
      GoRoute(path: '/student/exams', builder: (_, _) => const StudentExamsScreen()),
      GoRoute(path: '/student/test-papers', builder: (_, _) => const StudentTestPapersScreen()),
      GoRoute(path: '/student/question-papers', builder: (_, _) => const StudentQuestionPapersScreen()),
      GoRoute(path: '/student/materials', builder: (_, _) => const StudentMaterialsScreen()),
      GoRoute(path: '/student/quizzes', builder: (_, _) => const StudentQuizzesScreen()),
      GoRoute(path: '/student/quizzes/:id', builder: (_, s) => StudentQuizAttemptScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/student/homework/:id/view', builder: (_, s) => StudentHomeworkViewScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/student/chat/:tutorId', builder: (_, s) => StudentChatScreen(tutorId: s.pathParameters['tutorId']!, tutorName: s.uri.queryParameters['name'], tutorEmail: s.uri.queryParameters['email'])),
      // v4.0
      GoRoute(path: '/student/insights', builder: (_, _) => const InsightsScreen()),
      GoRoute(path: '/student/mock-tests', builder: (_, _) => const MockTestsScreen()),
      GoRoute(path: '/student/ai-feedback', builder: (_, _) => const AiAnswerFeedbackScreen()),
      GoRoute(path: '/student/rewards', builder: (_, _) => const RewardsScreen()),
      GoRoute(path: '/student/live', builder: (_, _) => const LiveClassesScreen()),
      ..._sharedRoutes('/student'),

      // ---------------- Tutor ----------------
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => RoleShell(role: UserRole.tutor, navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/tutor', builder: (_, _) => const TutorDashboardScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/tutor/test-papers', builder: (_, _) => const TutorTestPapersScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/tutor/homework', builder: (_, _) => const TutorHomeworkScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/tutor/marks', builder: (_, _) => const TutorMarksScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/tutor/chat', builder: (_, _) => const TutorChatListScreen())]),
        ],
      ),
      GoRoute(path: '/tutor/timings', builder: (_, _) => const TutorTimingsScreen()),
      GoRoute(path: '/tutor/work-done', builder: (_, s) => WorkDoneScreen(initialBatchId: s.uri.queryParameters['batchId'], initialStudentId: s.uri.queryParameters['studentId'])),
      GoRoute(path: '/tutor/calendar', builder: (_, _) => const TutorCalendarScreen()),
      GoRoute(path: '/tutor/batches', builder: (_, _) => const TutorBatchesScreen()),
      GoRoute(path: '/tutor/attendance', builder: (_, s) => TutorAttendanceScreen(batchId: s.uri.queryParameters['batchId'], preset: s.uri.queryParameters['preset'])),
      GoRoute(path: '/tutor/fees', builder: (_, s) => TutorFeesScreen(studentId: s.uri.queryParameters['studentId'])),
      GoRoute(path: '/tutor/materials', builder: (_, s) => TutorMaterialsScreen(batchId: s.uri.queryParameters['batchId'])),
      GoRoute(path: '/tutor/quiz-builder', builder: (_, _) => const TutorQuizBuilderScreen()),
      GoRoute(path: '/tutor/students', builder: (_, _) => const TutorStudentsScreen()),
      GoRoute(path: '/tutor/broadcasts', builder: (_, _) => const TutorBroadcastsScreen()),
      GoRoute(path: '/tutor/report-cards', builder: (_, _) => const ReportCardsScreen()),
      GoRoute(path: '/tutor/test-papers/upload', builder: (_, _) => const TutorTestPaperUploadScreen()),
      GoRoute(path: '/tutor/test-papers/:id/submissions', builder: (_, s) => TutorTestPaperSubmissionsScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/tutor/homework/:id/submissions', builder: (_, s) => TutorHomeworkSubmissionsScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/tutor/chat/:studentId', builder: (_, s) => TutorChatScreen(studentId: s.pathParameters['studentId']!, studentName: s.uri.queryParameters['name'], studentEmail: s.uri.queryParameters['email'])),
      // v4.0
      GoRoute(path: '/tutor/mock-tests', builder: (_, _) => const MockTestsScreen()),
      GoRoute(path: '/tutor/live', builder: (_, _) => const LiveClassesScreen()),
      GoRoute(path: '/tutor/ai-paper', builder: (_, _) => const AiPaperGeneratorScreen()),
      GoRoute(path: '/tutor/ai-grading', builder: (_, _) => const AiGradingScreen()),
      GoRoute(path: '/tutor/syllabus', builder: (_, _) => const SyllabusScreen()),
      GoRoute(path: '/tutor/topic-mastery', builder: (_, _) => const TopicMasteryScreen()),
      GoRoute(path: '/tutor/messaging', builder: (_, _) => const MessagingHubScreen()),
      GoRoute(path: '/tutor/payslips', builder: (_, _) => const MyPayslipsScreen()),
      ..._sharedRoutes('/tutor'),

      // ---------------- Parent ----------------
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => RoleShell(role: UserRole.parent, navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/parent', builder: (_, _) => const ParentDashboardScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/parent/calendar', builder: (_, _) => const ParentCalendarScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/parent/attendance', builder: (_, _) => const ParentAttendanceScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/parent/results', builder: (_, _) => const ParentResultsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/parent/payments', builder: (_, s) => ParentPaymentsScreen(payId: s.uri.queryParameters['pay'] ?? s.uri.queryParameters['payId']))]),
        ],
      ),
      // v4.0
      GoRoute(path: '/parent/insights', builder: (_, _) => const InsightsScreen()),
      GoRoute(path: '/parent/work-done', builder: (_, _) => const WorkDoneViewerScreen(isParent: true)),
      GoRoute(path: '/parent/rewards', builder: (_, _) => const RewardsScreen()),
      ..._sharedRoutes('/parent'),

      // ---------------- Admin ----------------
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => RoleShell(role: UserRole.admin, navigationShell: shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/admin', builder: (_, _) => const AdminDashboardScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/admin/students', builder: (_, _) => const AdminStudentsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/admin/tutors', builder: (_, _) => const AdminTutorsScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/admin/batches', builder: (_, _) => const AdminBatchesScreen())]),
          StatefulShellBranch(routes: [GoRoute(path: '/admin/payments', builder: (_, _) => const AdminPaymentsScreen())]),
        ],
      ),
      GoRoute(path: '/admin/timings', builder: (_, _) => const AdminTimingsScreen()),
      GoRoute(path: '/admin/work-done', builder: (_, s) => WorkDoneScreen(initialBatchId: s.uri.queryParameters['batchId'], initialStudentId: s.uri.queryParameters['studentId'])),
      GoRoute(path: '/admin/attendance', builder: (_, _) => const TutorAttendanceScreen()),
      GoRoute(path: '/admin/homework', builder: (_, _) => const TutorHomeworkScreen()),
      GoRoute(path: '/admin/homework/:id/submissions', builder: (_, s) => TutorHomeworkSubmissionsScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/admin/test-papers', builder: (_, _) => const TutorTestPapersScreen()),
      GoRoute(path: '/admin/test-papers/:id/submissions', builder: (_, s) => TutorTestPaperSubmissionsScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '/admin/quiz-builder', builder: (_, _) => const TutorQuizBuilderScreen()),
      GoRoute(path: '/admin/chat', builder: (_, _) => const TutorChatListScreen()),
      GoRoute(path: '/admin/chat/:studentId', builder: (_, s) => TutorChatScreen(studentId: s.pathParameters['studentId']!, studentName: s.uri.queryParameters['name'], studentEmail: s.uri.queryParameters['email'])),
      GoRoute(path: '/admin/parents', builder: (_, _) => const AdminParentsScreen()),
      GoRoute(path: '/admin/linking', builder: (_, _) => const AdminLinkingScreen()),
      GoRoute(path: '/admin/exams', builder: (_, _) => const AdminExamsScreen()),
      GoRoute(path: '/admin/analytics', builder: (_, _) => const AdminAnalyticsScreen()),
      GoRoute(path: '/admin/question-papers', builder: (_, _) => const AdminQuestionPapersScreen()),
      GoRoute(path: '/admin/sheets', builder: (_, _) => const AdminSheetsScreen()),
      GoRoute(path: '/admin/batches/:batchId/enrollments', builder: (_, s) => AdminBatchEnrollmentsScreen(batchId: s.pathParameters['batchId']!)),
      GoRoute(path: '/admin/search', builder: (_, s) => AdminSearchScreen(key: ValueKey(s.uri.queryParameters['q']))),
      GoRoute(path: '/admin/finance', builder: (_, _) => const AdminFinanceScreen()),
      GoRoute(path: '/admin/tutor-activity', builder: (_, _) => const AdminTutorActivityScreen()),
      GoRoute(path: '/admin/activity', builder: (_, _) => const AdminActivityScreen()),
      GoRoute(path: '/admin/import', builder: (_, _) => const AdminImportScreen()),
      GoRoute(path: '/admin/capacity', builder: (_, _) => const AdminCapacityScreen()),
      GoRoute(path: '/admin/access', builder: (_, _) => const AdminAccessScreen()),
      GoRoute(path: '/admin/report-cards', builder: (_, _) => const ReportCardsScreen()),
      GoRoute(path: '/admin/health', builder: (_, _) => const AdminHealthScreen()),
      // v4.0
      GoRoute(path: '/admin/ai-paper', builder: (_, _) => const AiPaperGeneratorScreen()),
      GoRoute(path: '/admin/syllabus', builder: (_, _) => const SyllabusScreen()),
      GoRoute(path: '/admin/messaging', builder: (_, _) => const MessagingHubScreen()),
      GoRoute(path: '/admin/admissions', builder: (_, _) => const AdmissionsScreen()),
      GoRoute(path: '/admin/fee-plans', builder: (_, _) => const FeePlansScreen()),
      GoRoute(path: '/admin/reconcile', builder: (_, _) => const ReconcileScreen()),
      GoRoute(path: '/admin/ask', builder: (_, _) => const AskDataScreen()),
      GoRoute(path: '/admin/payroll', builder: (_, _) => const PayrollScreen()),
      GoRoute(path: '/admin/timetable', builder: (_, _) => const TimetableScreen()),
      GoRoute(path: '/admin/growth', builder: (_, _) => const GrowthScreen()),
      GoRoute(path: '/admin/marketing', builder: (_, _) => const MarketingScreen()),
      GoRoute(path: '/admin/id-cards', builder: (_, _) => const IdCardsScreen()),
      GoRoute(path: '/admin/rewards', builder: (_, _) => const RewardsAdminScreen()),
      GoRoute(path: '/admin/approvals', builder: (_, _) => const ApprovalsScreen()),
      GoRoute(path: '/admin/audit', builder: (_, _) => const AuditLogScreen()),
      GoRoute(path: '/admin/security', builder: (_, _) => const SecurityScreen()),
      ..._sharedRoutes('/admin'),
    ],
    errorBuilder: (context, state) => Scaffold(body: Center(child: Text('Page not found: ${state.uri}'))),
  );
});

/// Shared screens registered in every role stack (Notifications, Profile, WebViewer, Doubts, legal pages).
List<RouteBase> _sharedRoutes(String prefix) => [
      GoRoute(path: '$prefix/notifications', builder: (_, _) => const NotificationsScreen()),
      GoRoute(path: '$prefix/profile', builder: (_, _) => const ProfileScreen()),
      GoRoute(path: '$prefix/web-viewer', builder: (_, s) => WebViewerScreen(url: s.uri.queryParameters['url'] ?? '', title: s.uri.queryParameters['title'], resolve: s.uri.queryParameters['resolve'] != '0')),
      GoRoute(path: '$prefix/doubts', builder: (_, _) => const DoubtsScreen()),
      GoRoute(path: '$prefix/doubts/:id', builder: (_, s) => DoubtThreadScreen(id: s.pathParameters['id']!)),
      GoRoute(path: '$prefix/contact', builder: (_, _) => const ContactScreen()),
      GoRoute(path: '$prefix/privacy', builder: (_, _) => const PrivacyScreen()),
      GoRoute(path: '$prefix/terms', builder: (_, _) => const TermsScreen()),
    ];

/// Navigation helpers so screens never hardcode role prefixes for shared screens.
extension RoleNav on BuildContext {
  String get rolePrefix {
    final loc = GoRouterState.of(this).uri.path;
    final m = rolePathRe.firstMatch(loc);
    return m == null ? '/student' : '/${m.group(1)}';
  }

  void pushShared(String name, {Map<String, String>? query}) {
    final uri = Uri(path: '$rolePrefix/$name', queryParameters: query == null || query.isEmpty ? null : query);
    push(uri.toString());
  }

  /// Open a document in the in-app viewer (RN WebViewer route).
  void openWebViewer(String url, {String? title, bool resolve = true}) {
    final q = <String, String>{'url': url, 'resolve': resolve ? '1' : '0'};
    if (title != null) q['title'] = title;
    pushShared('web-viewer', query: q);
  }
}

/// Navigate to a web path (notification link / push url) for the signed-in role; queues it until ready.
void openWebPath(WidgetRef ref, String? path) {
  if (path == null || path.isEmpty) return;
  final p = path.startsWith('/') ? path : '/$path';
  final auth = ref.read(authProvider);
  final role = auth.readyRole;
  final target = roleTarget(p, role);
  if (role != null && target != null) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) return;
    // Tab paths switch the shell branch (RN `navigate(RoleTabs, {screen})`); everything else stacks on top.
    final isTab = (roleTabs[role] ?? const []).any((t) => t.path == Uri.parse(target).path);
    isTab ? ctx.go(target) : ctx.push(target);
  } else {
    ref.read(pendingPathProvider.notifier).set(p);
  }
}
