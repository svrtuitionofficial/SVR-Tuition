import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/tutor/marks_screen.dart';

void main() {
  test('pasted spreadsheet column keeps blank / AB cells aligned and drops the trailing newline', () {
    final cells = parsePastedMarksColumn('45\r\n38\n\nAB\na\n46/50\n120\nabc\n', 50);
    expect(cells.map((c) => c.raw).toList(), ['45', '38', '', 'AB', 'a', '46/50', '120', 'abc']);
    expect(cells.map((c) => c.score).toList(), [45, 38, null, null, null, 46, null, null]);
    expect(cells.map((c) => c.absent).toList(), [false, false, true, true, true, false, false, false]);
  });

  test('tabs, commas and quotes separate cells too', () {
    final cells = parsePastedMarksColumn('"12"\t13,14', 100);
    expect(cells.map((c) => c.score).toList(), [12, 13, 14]);
    expect(parsePastedMarksColumn('  \n\n', 100), isEmpty);
  });

  test('inline marks error: empty/valid ok, negative and over-max flagged', () {
    expect(marksInputError('', 50), isNull);
    expect(marksInputError('46', 50), isNull);
    expect(marksInputError('46/50', 50), isNull);
    expect(marksInputError('-3', 50), "Marks can't be negative");
    expect(marksInputError('51', 50), 'Max marks is 50');
    expect(marksInputError('x', 0), 'Enter marks like 46 or 46/100');
  });
}
