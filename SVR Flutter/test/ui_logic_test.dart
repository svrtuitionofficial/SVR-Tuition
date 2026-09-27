import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/avatar_gender.dart';
import 'package:flutter/services.dart';
import 'package:svr_tuition/lib/fee_summary.dart';
import 'package:svr_tuition/lib/orientation.dart';
import 'package:svr_tuition/models/enums.dart';
import 'package:svr_tuition/models/payment.dart';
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

  test('phones lock to portrait; tablets and unfolded foldables rotate', () {
    expect(orientationsFor(const Size(360, 780)), [DeviceOrientation.portraitUp]);
    expect(orientationsFor(const Size(780, 360)), [DeviceOrientation.portraitUp], reason: 'a phone held sideways is still a phone');
    expect(orientationsFor(const Size(800, 1280)), DeviceOrientation.values);
    expect(orientationsFor(const Size(1280, 800)), DeviceOrientation.values);
    expect(orientationsFor(const Size(673, 841)), DeviceOrientation.values, reason: 'unfolded Galaxy Fold inner display');
  });

  group('tutor fee tools', () {
    Payment pay(String id, String student, int amount, PaymentStatus status, {int month = 9, String? utr, String method = 'upi'}) =>
        Payment(id: id, studentId: student, amount: amount, status: status, month: month, year: 2026, transactionId: utr, paymentMethod: method);

    test('month summary: collected, awaiting approval, and who is still due', () {
      final s = summarizeFeeMonth([
        pay('1', 'a', 150000, PaymentStatus.paid, method: 'cash'),
        pay('2', 'b', 150000, PaymentStatus.pending, utr: '412345678901'),
        pay('3', 'c', 150000, PaymentStatus.pending), // started, no proof: not awaiting approval
        pay('4', 'd', 150000, PaymentStatus.failed, utr: 'X'),
        pay('5', 'a', 150000, PaymentStatus.paid, month: 8), // other month
      ], ['a', 'b', 'c', 'd', 'e'], 9, 2026);
      expect(s.collectedPaise, 150000);
      expect(s.collectedCount, 1);
      expect(s.awaitingPaise, 150000);
      expect(s.awaitingCount, 1);
      expect(s.dueStudents, 3, reason: 'c (no proof), d (rejected) and e (nothing) are due; a paid, b awaiting');
    });

    test('ledger CSV: rupees, method and status labels, escaping', () {
      final csv = feeLedgerCsv([pay('1', 'a', 150050, PaymentStatus.paid, method: 'cash')], {'a': (name: 'Ravi, K', email: 'r@x.in')});
      final lines = csv.trim().split(RegExp(r'?
'));
      expect(lines.first, contains('Amount (Rs)'));
      expect(lines[1], contains('"Ravi, K"'));
      expect(lines[1], contains('1500.50'));
      expect(lines[1], contains('Cash'));
      expect(lines[1], contains('Paid'));
    });
  });
}
