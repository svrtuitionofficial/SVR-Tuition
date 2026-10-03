import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/auth/admin_scope.dart';
import 'package:svr_tuition/screens/admin/search_screen.dart';

void main() {
  test('ilikeTerm drops PostgREST or() grammar and wildcards, collapses spaces', () {
    expect(ilikeTerm('  ravi,(kumar)  %*"x\\y:z  '), 'ravi kumar x y z');
    expect(ilikeTerm('john_doe'), 'john_doe');
  });

  test('or filters escape _ and list the right columns', () {
    expect(batchSearchOr('a_b'), r'name.ilike.%a\_b%,subject.ilike.%a\_b%');
    expect(profileSearchOr(SearchKind.tutors, 'ra'), 'full_name.ilike.%ra%,email.ilike.%ra%,phone.ilike.%ra%');
    expect(profileSearchOr(SearchKind.students, 'ra'), contains('mother_phone.ilike.%ra%'));
  });

  test('amounts and payment refs', () {
    expect(amountPaise('1500'), 150000);
    expect(amountPaise(ilikeTerm('₹1,500.50')), 150050);
    expect(amountPaise('Rs 200'), 20000);
    expect(amountPaise('UPI123'), isNull);
    expect(paymentRefOr('1500'), r'reference_id.ilike.%1500%,transaction_id.ilike.%1500%,amount.eq.150000');
    expect(paymentRefOr('UPI12'), isNot(contains('amount')));
    expect(paymentTermIsRef('ravi'), isFalse);
    expect(paymentTermIsRef('T2309'), isTrue);
  });

  test('pushRecent dedupes case-insensitively, caps at 8, ignores short terms', () {
    final list = List.generate(8, (i) => 'term$i');
    expect(pushRecent(list, 'TERM3'), ['TERM3', 'term0', 'term1', 'term2', 'term4', 'term5', 'term6', 'term7']);
    expect(identical(pushRecent(list, 'a'), list), isTrue);
    expect(pushRecent(const [], 'x' * 60).single.length, 40);
  });

  test('studentSubtitle explains a parent match', () {
    final s = {'full_name': 'Asha', 'email': 'asha@x.com', 'phone': null, 'father_name': 'Ravi', 'father_phone': '999', 'mother_phone': '888'};
    expect(studentSubtitle(s, 'ravi'), 'Father · Ravi · 999');
    expect(studentSubtitle(s, 'asha'), 'asha@x.com · 999');
  });

  test('searchKindsFor hides groups outside the sub-admin scope', () {
    expect(searchKindsFor(null), SearchKind.values);
    expect(searchKindsFor({AdminSection.finance}), [SearchKind.payments]);
    expect(searchKindsFor({AdminSection.people}), [SearchKind.students, SearchKind.tutors, SearchKind.parents]);
    expect(searchKindsFor(const {}), isEmpty);
  });

  test('groupResults caps, flags hasMore, orders by kind, drops empty/failed groups', () {
    final students = List.generate(6, (i) => <String, dynamic>{'id': 's$i', 'full_name': 'S$i', 'email': 's$i@x.com', 'is_active': i != 0});
    final groups = groupResults({
      SearchKind.batches: [
        {'id': 'b1', 'name': 'Maths 10', 'subject': null, 'is_active': true},
      ],
      SearchKind.students: students,
      SearchKind.tutors: const [],
      SearchKind.parents: null,
      SearchKind.payments: [
        {'id': 'p1', 'amount': 150000, 'status': 'paid', 'month': 3, 'year': 2025, 'reference_id': 'UPI99', 'student': {'full_name': 'Asha', 'email': 'asha@x.com'}},
      ],
    }, '99');
    expect(groups.map((g) => g.kind), [SearchKind.students, SearchKind.batches, SearchKind.payments]);
    expect(groups[0].hits.length, searchGroupLimit);
    expect(groups[0].hasMore, isTrue);
    expect(groups[0].hits.first.active, isFalse);
    expect(groups[0].hits.first.href, '/admin/students?q=s0%40x.com');
    expect(groups[1].hits.single.href, '/admin/batches/b1/enrollments');
    expect(groups[1].hits.single.subtitle, 'Batch');
    final pay = groups[2].hits.single;
    expect(pay.title, 'Asha');
    expect(pay.subtitle, contains('Mar 2025'));
    expect(pay.subtitle, contains('Ref UPI99'));
    expect(pay.href, '/admin/payments?q=asha%40x.com');
  });

  test('groups round-trip through the cache encoding', () {
    const g = SearchGroup(kind: SearchKind.tutors, hits: [SearchHit(id: 't1', title: 'T', subtitle: 'x', href: '/admin/tutors?q=t', email: 't@x', active: false)], hasMore: true);
    final back = SearchGroup.fromJson(g.toJson())!;
    expect(back.kind, SearchKind.tutors);
    expect(back.hasMore, isTrue);
    expect(back.hits.single.toJson(), g.hits.single.toJson());
    expect(SearchGroup.fromJson({'kind': 'gone'}), isNull);
  });
}
