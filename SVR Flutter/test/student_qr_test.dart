import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/student_qr.dart';

void main() {
  const idA = '12345678-1111-2222-3333-444455556666';
  const idB = 'abcdef12-1111-2222-3333-444455556666';
  const idADup = '12345678-9999-2222-3333-444455556666';

  test('parses svr:student:<uuid>, raw uuid, and SVR-XXXXXXXX codes', () {
    expect(parseStudentQrOrCode('svr:student:$idA'), (studentId: idA, codePrefix: null));
    expect(parseStudentQrOrCode('SVR:STUDENT:${idA.toUpperCase()}'), (studentId: idA, codePrefix: null));
    expect(parseStudentQrOrCode(' $idB '), (studentId: idB, codePrefix: null));
    expect(parseStudentQrOrCode('SVR-12345678'), (studentId: null, codePrefix: '12345678'));
    expect(parseStudentQrOrCode('svr-abcdef12'), (studentId: null, codePrefix: 'ABCDEF12'));
    expect(parseStudentQrOrCode('hello world'), isNull);
    expect(parseStudentQrOrCode('svr:student:not-a-uuid'), isNull);
  });

  test('matches exact student ids and rejects ambiguous short codes', () {
    expect(matchStudentIdFromScan('svr:student:$idA', [idA, idB]), idA);
    expect(matchStudentIdFromScan('SVR-ABCDEF12', [idA, idB]), idB);
    expect(matchStudentIdFromScan('SVR-12345678', [idA, idADup]), isNull);
    expect(matchStudentIdFromScan('svr:student:$idA', [idA, idADup]), idA);
    expect(matchStudentIdFromScan('SVR-99999999', [idA, idB]), isNull);
  });
}
