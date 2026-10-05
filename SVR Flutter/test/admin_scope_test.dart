import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/auth/admin_scope.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/navigation/role_nav.dart';

void main() {
  test('full admins open everything, including access management', () {
    for (final item in roleNav[UserRole.admin]!) {
      expect(adminCanOpen(null, item.path), isTrue, reason: item.path);
    }
  });

  test('a finance-only admin sees finance + always-open areas, never access management', () {
    const scope = {AdminSection.finance};
    expect(adminCanOpen(scope, '/admin'), isTrue);
    expect(adminCanOpen(scope, '/admin/search?q=x'), isTrue);
    expect(adminCanOpen(scope, '/admin/notifications'), isTrue);
    expect(adminCanOpen(scope, '/admin/payments'), isTrue);
    expect(adminCanOpen(scope, '/admin/finance'), isTrue);
    expect(adminCanOpen(scope, '/admin/students'), isFalse);
    expect(adminCanOpen(scope, '/admin/batches/abc/enrollments'), isFalse);
    expect(adminCanOpen(scope, '/admin/analytics'), isFalse);
    expect(adminCanOpen(scope, '/admin/access'), isFalse);
    expect(adminCanOpen(scope, '/admin/health'), isFalse);
    expect(adminCanOpen(null, '/admin/health'), isTrue);
  });

  test('every admin nav item outside dashboard/search/doubts-free areas maps to a section', () {
    const open = {'/admin', '/admin/search', '/admin/access', '/admin/health', '/admin/approvals', '/admin/audit', '/admin/security'}; // full-admin only areas
    for (final item in roleNav[UserRole.admin]!) {
      if (open.contains(item.path)) continue;
      expect(adminSectionOf(item.path), isNotNull, reason: '${item.path} has no section');
    }
  });

  test('parseAdminSections ignores unknown values', () {
    expect(parseAdminSections(['finance', 'bogus', 'people']), {AdminSection.finance, AdminSection.people});
    expect(parseAdminSections(null), isNull);
  });
}
