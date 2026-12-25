import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/navigation/role_nav.dart';

/// Every entry of the RN `screenForWebPath` table (src/navigation/roleNav.ts), plus one sample for each of its
/// regex branches and the `?pay=` fee-reminder branch. Each must resolve to a route declared in router.dart.
const _rnTable = [
  '/student', '/student/papers', '/student/homework', '/student/results', '/student/chat', '/student/attendance',
  '/student/payments', '/student/calendar', '/student/exams', '/student/test-papers', '/student/question-papers',
  '/student/notifications', '/student/materials', '/student/quizzes', '/student/doubts',
  '/tutor/doubts', '/tutor/fees', '/tutor/materials', '/admin/doubts',
  '/tutor', '/tutor/test-papers', '/tutor/homework', '/tutor/marks', '/tutor/chat', '/tutor/timings', '/tutor/calendar',
  '/tutor/batches', '/tutor/attendance', '/tutor/quiz-builder', '/tutor/test-papers/upload', '/tutor/notifications',
  '/parent', '/parent/calendar', '/parent/attendance', '/parent/results', '/parent/payments', '/parent/notifications',
  '/admin', '/admin/students', '/admin/tutors', '/admin/batches', '/admin/payments', '/admin/timings', '/admin/linking',
  '/admin/exams', '/admin/analytics', '/admin/question-papers', '/admin/sheets', '/admin/notifications',
  // regex branches
  '/student/homework/abc-1/view', '/tutor/test-papers/abc-1/submissions', '/tutor/homework/abc-1/submissions',
  '/admin/batches/abc-1/enrollments', '/student/quizzes/abc-1',
  '/student/doubts/abc-1', '/tutor/doubts/abc-1', '/admin/doubts/abc-1', '/parent/doubts/abc-1',
  // ?pay= fee reminder
  '/student/payments?pay=123e4567-e89b-12d3-a456-426614174000', '/parent/payments?pay=123e4567-e89b-12d3-a456-426614174000',
];

/// go_router path patterns declared in lib/navigation/router.dart (`GoRoute(path: '...')` plus `_sharedRoutes` per prefix).
List<RegExp> _routerPatterns() {
  final src = File('lib/navigation/router.dart').readAsStringSync();
  final paths = <String>{};
  for (final m in RegExp(r"GoRoute\(path: '([^']+)'").allMatches(src)) {
    final p = m.group(1)!;
    if (p.startsWith(r'$prefix')) {
      for (final prefix in roleRoot.values) {
        paths.add(p.replaceFirst(r'$prefix', prefix));
      }
    } else {
      paths.add(p);
    }
  }
  return [for (final p in paths) RegExp('^${p.replaceAllMapped(RegExp(r':\w+'), (_) => '[^/]+')}\$')];
}

UserRole _roleOf(String path) => UserRole.values.firstWhere((r) => path.startsWith('/${r.name}'));

void main() {
  final patterns = _routerPatterns();
  test('router.dart declares role routes', () => expect(patterns.length, greaterThan(40)));

  for (final path in _rnTable) {
    test('RN table entry $path resolves to a declared route', () {
      final role = _roleOf(path);
      final target = roleTarget(path, role);
      expect(target, isNotNull, reason: 'roleTarget returned null');
      final loc = Uri.parse(target!).path;
      expect(patterns.any((re) => re.hasMatch(loc)), isTrue, reason: '$loc not in router.dart');
      // Query string (e.g. ?pay=) survives the mapping so the screen can read it.
      if (path.contains('?')) expect(Uri.parse(target).queryParameters['pay'], isNotEmpty);
    });
  }

  test('legacy /parent/* links rewrite to /student/*; other cross-role links are refused', () {
    expect(roleTarget('/student/payments?pay=x', UserRole.parent), '/student/payments?pay=x');
    expect(roleTarget('/parent/payments?pay=x', UserRole.student), '/student/payments?pay=x');
    expect(roleTarget('/parent/work-done', UserRole.student), '/student/work-done');
    expect(roleTarget('/student/homework', UserRole.parent), '/student/homework', reason: 'student and parent share the unified /student portal');
    expect(mapLegacyParentPath('/parent'), '/student');
    expect(mapLegacyParentPath('/parent/unknown'), '/student');
    expect(mapLegacyParentPath('/student/calendar'), null);
    expect(roleTarget('/tutor', UserRole.student), null);
    expect(roleTarget('/admin/students', UserRole.tutor), null);
    expect(roleTarget('student/homework', UserRole.student), '/student/homework');
    expect(screenForWebPath('/student/unknown'), null);
    expect(screenForWebPath('/student/homework/'), '/student/homework');
  });

  test('roleTabs paths are all roleNav tab items and exist in router.dart', () {
    for (final role in UserRole.values) {
      final tabs = roleTabs[role]!.map((t) => t.path).toList();
      final navTabs = roleNav[role]!.where((i) => i.tab).map((i) => i.path).toList();
      expect(tabs, unorderedEquals(navTabs), reason: 'tab set for $role');
      for (final p in tabs) {
        expect(patterns.any((re) => re.hasMatch(p)), isTrue, reason: '$p not in router.dart');
      }
    }
  });
}
