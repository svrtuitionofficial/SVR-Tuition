import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/class_qr.dart';
import 'package:svr_tuition/lib/class_qr_print.dart';

const _qr = '3f2b8c1e-0d4a-4b6f-9a1e-7c5d2e8f9a10';
const _batch = '9b1d4e2f-6a3c-4d8e-8f0a-1b2c3d4e5f60';
const _secret = '0123456789abcdef0123456789abcdef';

void main() {
  group('class QR payload', () {
    test('round-trips batch and whole-centre codes', () {
      const batch = ClassQr(id: _qr, batchId: _batch, secret: _secret);
      expect(batch.payload, 'svr:class:v1:$_qr:$_batch:$_secret');
      final parsed = parseClassQr(batch.payload)!;
      expect((parsed.id, parsed.batchId, parsed.secret), (_qr, _batch, _secret));

      const centre = ClassQr(id: _qr, batchId: null, secret: _secret);
      expect(centre.payload, 'svr:class:v1:$_qr:all:$_secret');
      expect(parseClassQr(centre.payload)!.batchId, isNull);
      expect(centre.toJson(), {'id': _qr, 'secret': _secret});
    });

    test('tolerates whitespace and upper-case ids but keeps the secret exact', () {
      final p = parseClassQr('  svr:class:v1:${_qr.toUpperCase()}:ALL:AbCdEf0123456789xyz_-\n')!;
      expect(p.id, _qr);
      expect(p.batchId, isNull);
      expect(p.secret, 'AbCdEf0123456789xyz_-');
    });

    test('rejects everything that is not a v1 class QR', () {
      for (final raw in [
        null,
        '',
        'hello',
        'svr:student:$_qr', // retired per-student ID card
        'upi://pay?pa=svr@upi&am=1500',
        'https://svr.example/$_qr',
        'svr:class:v2:$_qr:all:$_secret',
        'SVR:CLASS:V1:$_qr:all:$_secret',
        'svr:class:v1:$_qr:all',
        'svr:class:v1:$_qr:all:$_secret:extra',
        'svr:class:v1:not-a-uuid:all:$_secret',
        'svr:class:v1:$_qr:batch-1:$_secret',
        'svr:class:v1:$_qr:all:short',
        'svr:class:v1:$_qr:all:$_secret!',
      ]) {
        expect(parseClassQr(raw), isNull, reason: '$raw');
      }
    });
  });

  test('a scan covers its own day: a batch code only its batch, a centre code every batch', () {
    const qr = ClassQr(id: _qr, batchId: _batch, secret: _secret);
    const batchScan = ScannedClassQr(qr: qr, batchId: _batch, date: '2026-09-28', label: 'Class 10', verified: true);
    expect(batchScan.covers(_batch, '2026-09-28'), isTrue);
    expect(batchScan.covers('other-batch', '2026-09-28'), isFalse);
    expect(batchScan.covers(_batch, '2026-09-27'), isFalse);

    const centreScan = ScannedClassQr(qr: qr, batchId: null, date: '2026-09-28', label: 'Whole centre', verified: false);
    expect(centreScan.covers('any-batch', '2026-09-28'), isTrue);
    expect(centreScan.covers('any-batch', '2026-09-29'), isFalse);
  });

  test('verify answer lists the batches it opens and tolerates junk', () {
    final c = ClassQrCheck.fromJson({
      'qr_id': _qr,
      'label': 'Whole centre',
      'batch_id': null,
      'batches': [
        {'id': _batch, 'name': 'Class 10 Maths'},
        'junk',
      ],
    });
    expect(c.batchId, isNull);
    expect(c.label, 'Whole centre');
    expect(c.batches, [(id: _batch, name: 'Class 10 Maths')]);
    expect(ClassQrCheck.fromJson(const {}).batches, isEmpty);
  });

  group('class QR poster PDF', () {
    ClassQrPoster poster(String title) => (qr: const ClassQr(id: _qr, batchId: null, secret: _secret), title: title, label: 'Room 2 door', issued: '28 Sep 2026');

    test('one A4 page per code, every character drawable', () async {
      // The pdf package reports glyphs it cannot draw via print() in debug builds (they render as boxes).
      final missing = <String>[];
      final bytes = await runZoned(
        () => classQrPdf([poster('All batches'), poster('Class 12 CBSE Physics, Chemistry & Mathematics — Evening ‘B’…')]),
        zoneSpecification: ZoneSpecification(print: (_, _, _, line) => line.contains('Unable to find a font') ? missing.add(line) : null),
      );
      expect(missing, isEmpty);
      final text = latin1.decode(bytes);
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
      expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, 2);
      expect(RegExp(r'/MediaBox\s*\[\s*0 0 595\.\d+ 841\.\d+\s*\]').allMatches(text).length, 2);
    });

    test('builds off the UI isolate', () async {
      final bytes = await buildClassQrPdf([poster('Class 10 Maths')]);
      expect(ascii.decode(bytes.sublist(0, 5)), '%PDF-');
    });
  });
}
