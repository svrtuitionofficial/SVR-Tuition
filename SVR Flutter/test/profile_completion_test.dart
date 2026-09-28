// Missing student details: what is missing, per-field validation, what gets written, reminder cadence, and who
// is still sent to the full registration form.
import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/auth/roles.dart';
import 'package:svr_tuition/lib/profile_completion.dart';
import 'package:svr_tuition/models/profile.dart';

Profile _p(Map<String, dynamic> over, {String role = 'student'}) => Profile.fromJson({'id': 's1', 'email': 's1@example.com', 'role': role, 'full_name': 'Arun', ...over});

void main() {
  test('lists the blank details of a student in form order; other roles have none', () {
    final p = _p({'phone': '9876543210', 'father_name': ' ', 'address': '12, Main Road, Chennai'});
    expect(missingProfileFields(p), [ProfileField.fatherName, ProfileField.fatherPhone, ProfileField.motherName, ProfileField.motherPhone, ProfileField.dateOfBirth]);
    expect(missingProfileFields(_p({}, role: 'tutor')), isEmpty);
    expect(missingProfileFields(null), isEmpty);
    expect(missingSummary(missingProfileFields(p)), '5 details missing: Father Name, Father Mobile Number, Mother Name and 2 more');
    expect(missingSummary([ProfileField.address]), '1 detail missing: Residential Address');
  });

  test('validates only what was typed', () {
    final now = DateTime(2026, 9, 28);
    expect(validateProfileField(ProfileField.fatherPhone, ''), isNull, reason: 'blank = fill later');
    expect(validateProfileField(ProfileField.fatherPhone, '98765 43210'), isNull);
    expect(validateProfileField(ProfileField.fatherPhone, '12345'), contains('valid mobile'));
    expect(validateProfileField(ProfileField.address, 'Chennai'), contains('complete address'));
    expect(validateProfileField(ProfileField.dateOfBirth, '2012-04-05', now: now), isNull);
    expect(validateProfileField(ProfileField.dateOfBirth, '2027-01-01', now: now), contains('future'));
    expect(validateProfileField(ProfileField.dateOfBirth, '05/04/2012', now: now), contains('valid date'));
    expect(validateProfileField(ProfileField.motherName, 'K'), contains('full name'));
  });

  test('writes only filled fields, phones without spaces', () {
    expect(profileFieldUpdates({ProfileField.fatherPhone: ' 98765 43210 ', ProfileField.motherName: '', ProfileField.address: ' 12, Main Road, Chennai '}), {
      'father_phone': '9876543210',
      'address': '12, Main Road, Chennai',
    });
  });

  test('reminds on some visits, at most once a day', () {
    final now = DateTime(2026, 9, 28, 18);
    expect(shouldRemindProfile(now: now, roll: 0.1), isTrue);
    expect(shouldRemindProfile(now: now, roll: 0.9), isFalse);
    expect(shouldRemindProfile(now: now, lastShown: now.subtract(const Duration(hours: 3)), roll: 0.1), isFalse);
    expect(shouldRemindProfile(now: now, lastShown: now.subtract(const Duration(days: 1)), roll: 0.1), isTrue);
  });

  test('only Google sign-ins are sent to the full registration form', () {
    expect(signedInWithGoogle({'provider': 'google', 'providers': ['google']}), isTrue);
    expect(signedInWithGoogle({'provider': 'email', 'providers': ['email']}), isFalse);
    expect(signedInWithGoogle({'provider': 'email', 'providers': ['email', 'google']}), isFalse);
    expect(signedInWithGoogle(null), isFalse);
  });
}
