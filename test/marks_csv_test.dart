// Port of the __DEV__ self-check in src/lib/marks-csv.ts
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/marks_csv.dart';

void main() {
  test('parseMarksCsv matches by name, email, unique prefix; rejects out-of-range and unknown', () {
    const s = [StudentLite(id: '1', fullName: 'Asha Rao', email: 'asha@x.com'), StudentLite(id: '2', fullName: 'Bala K', email: 'bala@x.com')];
    final r = parseMarksCsv('Name,Marks\nasha rao,45\nbala@x.com,120\nnobody,10\nAsh,30', s, 100);
    expect(r.length, 4);
    expect(r[0].studentId, '1');
    expect(r[0].score, 45);
    expect(r[1].score, isNull);
    expect(r[2].studentId, isNull);
    expect(r[3].studentId, '1');
  });
}
