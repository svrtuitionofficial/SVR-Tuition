import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/screens/tutor/homework_submissions_screen.dart';

void main() {
  test('gradeOutOf picks the most common total, 100 when none', () {
    expect(gradeOutOf([null, '', 'bad']), 100);
    expect(gradeOutOf(['40/50', '45/50', '80/100']), 50);
    expect(gradeOutOf(['20/25', '80/100']), 100, reason: 'ties prefer 100');
  });

  test('quickScores scales 100%..40% to the total', () {
    expect(quickScores(100), [100, 90, 80, 70, 60, 50, 40]);
    expect(quickScores(50), [50, 45, 40, 35, 30, 25, 20]);
    expect(quickScores(5), [5, 4, 3, 2], reason: 'rounded and distinct');
  });
}
