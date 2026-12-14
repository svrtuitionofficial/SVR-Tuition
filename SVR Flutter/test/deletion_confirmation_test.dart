import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/auth/auth_provider.dart';

void main() {
  test('only explicit account deletion success is accepted', () {
    expect(deletionConfirmed({'success': true}), isTrue);
    for (final response in <Map<String, dynamic>?>[
      null, {}, {'success': false}, {'success': 'true'},
      {'success': true, 'error': 'incomplete'},
    ]) {
      expect(deletionConfirmed(response), isFalse);
    }
  });
}
