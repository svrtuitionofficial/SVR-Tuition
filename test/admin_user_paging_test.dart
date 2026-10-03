// Paging / selection math behind the admin people lists (UserManager): page merge + dedupe, hasMore,
// the unpaged fallback, optimistic overrides, selection maps, bulk summaries and the batch-move plan.
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/models/profile.dart';
import 'package:svr_tuition/screens/admin/components/user_manager.dart';

Profile _p(String id, {bool active = true, String? name, String? father}) =>
    Profile.fromJson({'id': id, 'email': '$id@example.com', 'full_name': name ?? 'User $id', 'role': 'student', 'is_active': active, 'father_name': father, 'created_at': '2024-11-05T00:00:00Z'});

List<Profile> _page(int from, int n) => [for (var i = from; i < from + n; i++) _p('u$i')];

void main() {
  test('UsersPage detects the unpaged (older deploy) response and round-trips the cache', () {
    final paged = UsersPage.fromResponse({'data': [_p('a').toJson()], 'count': 80});
    expect((paged.paged, paged.count, paged.rows.single.id), (true, 80, 'a'));
    final legacy = UsersPage.fromResponse({'data': [_p('a').toJson(), _p('b').toJson()]});
    expect((legacy.paged, legacy.count), (false, 2));
    final back = UsersPage.fromJson(paged.toJson());
    expect((back.paged, back.count, back.rows.single.email), (true, 80, 'a@example.com'));
    expect(UsersPage.fromJson(legacy.toJson()).paged, isFalse);
  });

  test('mergeUserPages keeps order and drops rows that shifted into the next page', () {
    final first = _page(0, 3);
    expect(identical(mergeUserPages(first, const []), first), isTrue);
    final merged = mergeUserPages(first, [_p('u2'), _p('u3')]);
    expect(merged.map((p) => p.id), ['u0', 'u1', 'u2', 'u3']);
  });

  test('hasMore: full last page and fewer than count fetched; never for the unpaged fallback', () {
    final first = UsersPage(_page(0, 25), 60, true);
    var more = const MorePages();
    expect(hasMoreAfter(first, more), isTrue);
    more = more.append(_page(25, 25));
    expect((more.pages, more.fetched), (1, 25));
    expect(hasMoreAfter(first, more), isTrue);
    more = more.append(_page(50, 10));
    expect(hasMoreAfter(first, more), isFalse);
    // Exactly one full page and count matches: done.
    expect(hasMoreAfter(UsersPage(_page(0, 25), 25, true), const MorePages()), isFalse);
    // Short first page.
    expect(hasMoreAfter(UsersPage(_page(0, 7), 7, true), const MorePages()), isFalse);
    expect(hasMoreAfter(UsersPage(_page(0, 300), 300, false), const MorePages()), isFalse);
  });

  test('filterUsersLocal matches name/email/phone and, for students, parent fields', () {
    final users = [_p('a', name: 'Priya'), _p('b', name: 'Ravi', father: 'Kumar')];
    expect(filterUsersLocal(users, '', UserRole.student), same(users));
    expect(filterUsersLocal(users, 'PRI', UserRole.student).map((u) => u.id), ['a']);
    expect(filterUsersLocal(users, 'kumar', UserRole.student).map((u) => u.id), ['b']);
    expect(filterUsersLocal(users, 'kumar', UserRole.tutor), isEmpty);
    expect(filterUsersLocal(users, 'b@example', UserRole.tutor).map((u) => u.id), ['b']);
  });

  test('applyActiveOverrides patches only overridden rows', () {
    final users = [_p('a'), _p('b', active: false)];
    expect(identical(applyActiveOverrides(users, const {}), users), isTrue);
    final out = applyActiveOverrides(users, {'a': false, 'b': false});
    expect(out.map((u) => u.isActive), [false, false]);
    expect(identical(out[1], users[1]), isTrue);
    expect(out[0].email, 'a@example.com');
  });

  test('selection helpers', () {
    final a = _p('a'), b = _p('b');
    var sel = toggleSelected(const {}, a);
    expect(sel.keys, ['a']);
    sel = toggleSelected(sel, a);
    expect(sel, isEmpty);
    sel = selectAllLoaded({'a': a}, [a, b]);
    expect(sel.keys.toSet(), {'a', 'b'});
    expect(allLoadedSelected(sel, [a, b]), isTrue);
    expect(allLoadedSelected({'a': a}, [a, b]), isFalse);
    expect(allLoadedSelected(const {}, const []), isFalse);
  });

  test('bulk helpers', () {
    expect(needsActiveChange([_p('a'), _p('b', active: false)], true).map((u) => u.id), ['b']);
    expect(bulkSummary(12, 0), 'Updated 12');
    expect(bulkSummary(12, 1), 'Updated 12, failed 1');
    expect(chunked([1, 2, 3, 4, 5], 2), [[1, 2], [3, 4], [5]]);
    expect(chunked(<int>[], 200), isEmpty);
  });

  test('planBatchMove splits reactivate / insert / already active', () {
    final plan = planBatchMove(['s1', 's2', 's3', 's3'], [
      {'id': 'e1', 'student_id': 's1', 'is_active': true},
      {'id': 'e2', 'student_id': 's2', 'is_active': false},
    ]);
    expect(plan.reactivate, ['e2']);
    expect(plan.insert, ['s3']);
    expect(plan.alreadyActive, 1);
  });

  test('selectionCsv quotes cells and formats the joined date', () {
    final csv = selectionCsv([_p('a', name: 'Doe, Jane')]);
    final lines = csv.split('\n');
    expect(lines.first, 'Name,Email,Phone,Active,Joined Date');
    expect(lines[1], startsWith('"Doe, Jane",a@example.com,,Yes,'));
  });
}
