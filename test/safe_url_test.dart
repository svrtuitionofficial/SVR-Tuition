// Port of scripts/safe-url.check.ts
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/safe_url.dart';

void main() {
  test('rejects everything that is not an absolute http(s) URL', () {
    for (final bad in [
      null, 42, '', '   ', 'not a url', '/api/files/view?token=x', 'javascript:alert(1)',
      'intent://scan/#Intent;scheme=zxing;end', 'file:///data/data/com.svrtuition.app/x', 'content://x/y', 'data:text/html,hi', 'http://',
    ]) {
      expect(safeWebUrl(bad), isNull, reason: '$bad');
    }
  });

  test('accepts and normalises http(s) URLs', () {
    expect(safeWebUrl(' https://drive.google.com/file/d/abc/preview '), 'https://drive.google.com/file/d/abc/preview');
    expect(safeWebUrl('http://example.com'), 'http://example.com/');
  });
}
