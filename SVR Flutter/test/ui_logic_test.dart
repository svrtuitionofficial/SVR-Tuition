import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/avatar_gender.dart';
import 'package:svr_tuition/lib/payment_status.dart';
import 'package:svr_tuition/ui/avatar.dart';
import 'package:svr_tuition/ui/icon.dart';

void main() {
  test('initialsOf', () {
    expect(initialsOf('Ajith Kumar', null), 'AK');
    expect(initialsOf(null, 'priya@x.com'), 'PR');
    expect(initialsOf('  ', ''), '?');
    expect(initialsOf('A', null), 'A');
  });

  test('detectGenderFromName: prefix > dictionary > suffix > phonetics', () {
    expect(detectGenderFromName('Mrs Ajith'), CharacterGender.female);
    expect(detectGenderFromName('priya'), CharacterGender.female);
    expect(detectGenderFromName('ajith'), CharacterGender.male);
    expect(detectGenderFromName('xyzkumari'), CharacterGender.female);
    expect(detectGenderFromName('xyzkumar'), CharacterGender.male);
    expect(detectGenderFromName('Bhuvana'), CharacterGender.female);
    expect(detectGenderFromName('Zorb'), CharacterGender.male);
    expect(detectGenderFromName(''), CharacterGender.male);
  });

  test('resolveAvatarGender honours explicit value, else falls back to name then email', () {
    expect(resolveAvatarGender('ajith', null, 'F'), CharacterGender.female);
    expect(resolveAvatarGender('priya', null, 'boy'), CharacterGender.male);
    expect(resolveAvatarGender('', 'priya@x.com', 'other'), CharacterGender.female);
    expect(userGenderKey('42'), 'user_gender_42');
  });

  test('lucideByName covers the RN shim and falls back', () {
    expect(lucideByName('BarChart3'), isNotNull);
    expect(lucideByName('Trash2'), isNotNull);
    expect(lucideByName('Nope'), isNull);
    expect(lucideIconMap.length, 142);
  });

  test('payment method labels: tutor cash/offline entries read as such, missing method is UPI', () {
    expect(paymentMethodLabel('cash'), 'Cash');
    expect(paymentMethodLabel('GPAY'), 'GPay');
    expect(paymentMethodLabel(null), 'UPI');
    expect(paymentMethodLabel('offline'), 'Offline');
    expect(paymentMethodLabel('neft'), 'Neft');
  });

  test('only an approved (paid) status counts as paid', () {
    expect(isPaidLikePaymentStatus('pending'), isFalse);
    expect(isPaidLikePaymentStatus('paid'), isTrue);
    expect(isPaidLikePaymentStatus('confirmed'), isTrue);
    expect(isPaidLikePaymentStatus('failed'), isFalse);
  });
}
