import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/saved_accounts.dart';

void main() {
  test('upserts case-insensitively, moves to front, and caps at maxSavedAccounts', () {
    var list = const <SavedAccountHint>[];
    for (var i = 1; i <= 6; i++) {
      list = upsertSavedAccountList(list, 'Kid$i@example.com', label: 'Kid $i');
    }
    expect(list.length, maxSavedAccounts);
    expect(list.first.email, 'kid6@example.com');
    expect(list.any((a) => a.email == 'kid1@example.com'), isFalse);

    list = upsertSavedAccountList(list, 'KID3@EXAMPLE.COM', label: 'Updated Kid 3');
    expect(list.length, maxSavedAccounts);
    expect(list.first.email, 'kid3@example.com');
    expect(list.first.label, 'Updated Kid 3');
  });

  test('ignores invalid emails and removes matching entry', () {
    final initial = upsertSavedAccountList(const [], 'a@example.com', label: 'A');
    expect(upsertSavedAccountList(initial, 'not-an-email').length, 1);
    expect(removeSavedAccountFromList(initial, 'A@EXAMPLE.COM'), isEmpty);
  });
}
