import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/tutor/homework_screen.dart';

void main() {
  test('duplicateDueDate keeps the created->due gap from today, never in the past', () {
    const today = '2026-10-03';
    expect(duplicateDueDate('2026-09-01T10:00:00Z', '2026-09-08T23:59:59.000Z', today), '2026-10-10');
    // 20:00Z is already the next day in IST, so the gap is 6 days.
    expect(duplicateDueDate('2026-09-01T20:00:00Z', '2026-09-08', today), '2026-10-09');
    expect(duplicateDueDate('2026-09-10T10:00:00Z', '2026-09-08', today), today);
    expect(duplicateDueDate(null, '2026-09-08', today), today);
    expect(duplicateDueDate('2026-09-01T10:00:00Z', null, today), '');
    expect(duplicateDueDate('2026-12-30T10:00:00Z', '2027-01-02', '2026-12-31'), '2027-01-03');
  });

  test('reusableFileUrl only passes refs the create API accepts', () {
    expect(reusableFileUrl('https://drive.google.com/file/d/abc/view'), 'https://drive.google.com/file/d/abc/view');
    expect(reusableFileUrl('/api/files/view?token=x'), '/api/files/view?token=x');
    expect(reusableFileUrl('homework/batch/file.pdf'), isNull);
    expect(reusableFileUrl(''), isNull);
    expect(reusableFileUrl(null), isNull);
  });
}
