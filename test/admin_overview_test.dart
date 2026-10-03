import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/auth/admin_scope.dart';
import 'package:svr_tuition/screens/admin/analytics_screen.dart';
import 'package:svr_tuition/screens/admin/dashboard_screen.dart';

void main() {
  final rpc = {
    'today': '2026-10-04',
    'students_total': 120,
    'students_active': 110,
    'tutors_total': 12,
    'tutors_active': 10,
    'parents_total': 95,
    'batches_total': 9,
    'batches_active': 8,
    'month_revenue': 4500000,
    'pending_count': 7,
    'pending_amount': '1050000', // numeric may arrive as a string
    'attendance_today': {'total': 40, 'present': 30, 'late': 4, 'absent': 6},
    'enrollments_7d': 3,
    'homework_7d': 55,
  };

  test('admin_overview JSON parses and round-trips through the cache encoding', () {
    final o = AdminOverview.fromJson(rpc);
    expect(o.studentsActive, 110);
    expect(o.pendingAmount, 1050000);
    expect(o.attendance, (total: 40, present: 30, late: 4, absent: 6));
    // Late is not present: 30 / 40.
    expect(o.attendanceRate, 75);
    final again = AdminOverview.fromJson(o.toJson());
    expect(again.toJson(), o.toJson());
  });

  test('fallback overview keeps unknown tiles null, and survives the cache', () {
    const o = AdminOverview(studentsActive: 5, monthRevenue: 100);
    final back = AdminOverview.fromJson(o.toJson());
    expect(back.pendingCount, isNull);
    expect(back.parentsTotal, isNull);
    expect(back.attendance, isNull);
    expect(back.attendanceRate, 0);
  });

  test('withPending patches only the pending numbers', () {
    final o = AdminOverview.fromJson(rpc).withPending(9, 2000);
    expect((o.pendingCount, o.pendingAmount), (9, 2000));
    expect(o.monthRevenue, 4500000);
    expect(o.attendance?.present, 30);
  });

  test('zero attendance marks is a 0% rate, not NaN', () {
    final o = AdminOverview.fromJson({...rpc, 'attendance_today': {'total': 0, 'present': 0, 'late': 0, 'absent': 0}});
    expect(o.attendanceRate, 0);
  });

  test('bento columns and cell widths fill a row exactly', () {
    expect(bentoColumns(288, isSmall: true), 1);
    expect(bentoColumns(328, isSmall: false), 2);
    expect(bentoColumns(748, isSmall: false), 4);
    const w = 748.0, gap = 12.0;
    final unit = bentoCellWidth(w, 4, 1, gap);
    final pair = bentoCellWidth(w, 4, 2, gap);
    expect(unit * 2 + pair + gap * 2, lessThanOrEqualTo(w));
    expect(bentoCellWidth(w, 2, 4, gap), closeTo(w, 0.02)); // span clamps to the column count
  });

  test('quick actions respect sub-admin scope', () {
    bool visible(Set<AdminSection>? scope, String path) => adminQuickActions.where((a) => adminCanOpen(scope, a.path)).any((a) => a.path == path);
    expect(adminQuickActions.every((a) => adminCanOpen(null, a.path)), isTrue);
    const finance = {AdminSection.finance};
    expect(visible(finance, '/admin/finance'), isTrue);
    expect(visible(finance, '/admin/search'), isTrue);
    expect(visible(finance, '/admin/access'), isFalse);
    expect(visible(finance, '/admin/import'), isFalse);
  });
}
