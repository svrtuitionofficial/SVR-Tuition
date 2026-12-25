import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../core/storage.dart';
import '../core/supabase.dart';
import '../models/profile.dart';
import 'auth_provider.dart';

/// Admin workspace areas a sub-admin can be limited to (public.admin_scopes.sections, 20261003_admin_scopes.sql).
enum AdminSection { people, batches, academics, finance, insights }

const adminSectionLabels = {
  AdminSection.people: 'People',
  AdminSection.batches: 'Batches & timings',
  AdminSection.academics: 'Academics',
  AdminSection.finance: 'Finance',
  AdminSection.insights: 'Insights & exports',
};

const _sectionOfArea = {
  'attendance': AdminSection.academics,
  'homework': AdminSection.academics,
  'test-papers': AdminSection.academics,
  'quiz-builder': AdminSection.academics,
  'chat': AdminSection.academics,
  'students': AdminSection.people,
  'tutors': AdminSection.people,
  'parents': AdminSection.people,
  'linking': AdminSection.people,
  'import': AdminSection.people,
  'batches': AdminSection.batches,
  'timings': AdminSection.batches,
  'work-done': AdminSection.batches,
  'capacity': AdminSection.batches,
  'exams': AdminSection.academics,
  'question-papers': AdminSection.academics,
  'doubts': AdminSection.academics,
  'report-cards': AdminSection.academics,
  'payments': AdminSection.finance,
  'finance': AdminSection.finance,
  'analytics': AdminSection.insights,
  'activity': AdminSection.insights,
  'tutor-activity': AdminSection.insights,
  'sheets': AdminSection.insights,
  'admissions': AdminSection.people,
  'id-cards': AdminSection.people,
  'fee-plans': AdminSection.finance,
  'reconcile': AdminSection.finance,
  'payroll': AdminSection.finance,
  'timetable': AdminSection.batches,
  'syllabus': AdminSection.academics,
  'ai-paper': AdminSection.academics,
  'messaging': AdminSection.academics,
  'rewards': AdminSection.academics,
  'ask': AdminSection.insights,
  'growth': AdminSection.insights,
  'marketing': AdminSection.insights,
};

/// Section an /admin path belongs to; null = open to every admin (dashboard, search, notifications, profile, ...).
AdminSection? adminSectionOf(String path) {
  final parts = Uri.parse(path).path.split('/');
  if (parts.length < 3 || parts[1] != 'admin') return null;
  return _sectionOfArea[parts[2]];
}

/// Full-admin only areas: access management and System Health (server config, cron and mail status).
const _fullAdminOnly = ['/admin/access', '/admin/health', '/admin/approvals', '/admin/audit', '/admin/security'];

/// Whether an admin limited to [scope] (null = full admin) may open [path].
bool adminCanOpen(Set<AdminSection>? scope, String path) {
  if (scope == null) return true;
  final p = Uri.parse(path).path;
  if (_fullAdminOnly.any(p.startsWith)) return false;
  final section = adminSectionOf(p);
  return section == null || scope.contains(section);
}

Set<AdminSection>? parseAdminSections(Object? raw) => raw is List ? {for (final s in raw) ...AdminSection.values.where((v) => v.name == s)} : null;

String _cacheKey(String uid) => 'admin-scope:$uid';

/// The signed-in admin's workspace scope: null = full admin (also every non-admin role, and while the
/// admin_scopes table is not deployed). Paints from the last known value, then refreshes from the server.
/// App-level only: database RLS still treats the account as an admin (see the migration header).
class AdminScopeNotifier extends Notifier<Set<AdminSection>?> {
  @override
  Set<AdminSection>? build() {
    final uid = ref.watch(userIdProvider);
    final role = ref.watch(roleProvider);
    if (uid == null || role != UserRole.admin) return null;
    Future.microtask(() => refresh(uid));
    final cached = Storage.getJSONSync<Object?>(_cacheKey(uid), null);
    return cached is Map ? parseAdminSections(cached['sections']) : null;
  }

  Future<void> refresh([String? forUid]) async {
    final uid = forUid ?? ref.read(userIdProvider);
    if (uid == null) return;
    try {
      final row = await supabase.from('admin_scopes').select('sections').eq('admin_id', uid).maybeSingle();
      if (!ref.mounted || ref.read(userIdProvider) != uid) return;
      final next = row == null ? null : (parseAdminSections(row['sections']) ?? const <AdminSection>{});
      await Storage.setJSON(_cacheKey(uid), next == null ? null : {'sections': [for (final s in next) s.name]});
      if (ref.mounted) state = next;
    } catch (_) {
      // Missing table (migration not applied) or offline: keep the last known scope.
    }
  }
}

final adminScopeProvider = NotifierProvider<AdminScopeNotifier, Set<AdminSection>?>(AdminScopeNotifier.new);
