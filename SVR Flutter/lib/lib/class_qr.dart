/// Class QR attendance (SVR-TUITION/supabase/migrations/20260929_class_qr.sql). The admin prints one code per batch,
/// or one for the whole centre, and hands it to the tutor; the tutor scans it daily before marking. Students carry
/// nothing. Printed payload: `svr:class:v1:<qrId>:<batchId|all>:<secret>`.
library;

import '../core/supabase.dart';

const classQrPrefix = 'svr:class:v1:';

/// Shown when the camera reads any other QR (an old student card, a UPI code, a URL).
const notClassQrMessage = 'This is not an SVR class QR. Scan the attendance QR your centre printed.';

final _uuid = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$');
// Same rule as the class_qr_codes.secret CHECK constraint.
final _secret = RegExp(r'^[A-Za-z0-9_-]{16,128}$');

/// One printed code. [batchId] null = whole centre.
class ClassQr {
  final String id;
  final String? batchId;
  final String secret;
  const ClassQr({required this.id, required this.batchId, required this.secret});

  String get payload => '$classQrPrefix$id:${batchId ?? 'all'}:$secret';

  /// `classQr` in the save-sheet body.
  Map<String, String> toJson() => {'id': id, 'secret': secret};
}

/// The code in a scanned payload, or null for anything that is not a v1 class QR.
ClassQr? parseClassQr(String? raw) {
  final v = raw?.trim() ?? '';
  if (!v.startsWith(classQrPrefix)) return null;
  final parts = v.substring(classQrPrefix.length).split(':');
  if (parts.length != 3) return null;
  final id = parts[0].toLowerCase(), batch = parts[1].toLowerCase(), secret = parts[2];
  if (!_uuid.hasMatch(id) || (batch != 'all' && !_uuid.hasMatch(batch)) || !_secret.hasMatch(secret)) return null;
  return ClassQr(id: id, batchId: batch == 'all' ? null : batch, secret: secret);
}

/// A code the tutor scanned. Sent as `classQr` with every save it [covers]; [verified] false = scanned offline,
/// the server checks it when the save syncs.
class ScannedClassQr {
  final ClassQr qr;
  /// Batch the code opens (the server's answer when verified); null = whole centre.
  final String? batchId;
  /// IST day of the scan, `yyyy-MM-dd`.
  final String date;
  final String label;
  final bool verified;
  const ScannedClassQr({required this.qr, required this.batchId, required this.date, required this.label, required this.verified});

  /// A centre code covers every batch that day; a batch code only its own batch.
  bool covers(String batchId, String date) => date == this.date && (this.batchId == null || this.batchId == batchId);
}

typedef QrBatch = ({String id, String name});

/// `class_qr_verify` answer: the batches the code opens (a batch code: its batch; a centre code: the caller's).
class ClassQrCheck {
  final String? label;
  final String? batchId;
  final List<QrBatch> batches;
  const ClassQrCheck({this.label, this.batchId, this.batches = const []});

  factory ClassQrCheck.fromJson(Map<String, dynamic> j) => ClassQrCheck(
        label: j['label'] as String?,
        batchId: j['batch_id'] as String?,
        batches: [
          for (final b in (j['batches'] as List?) ?? const [])
            if (b is Map) (id: (b['id'] ?? '').toString(), name: (b['name'] ?? 'Batch').toString()),
        ],
      );
}

/// Verifies a scan and logs the tutor's check-in. Throws the server's reason ('This QR code is not valid anymore',
/// 'This QR is for a batch you do not teach') as a PostgrestException.
Future<ClassQrCheck> verifyClassQr(ClassQr qr) async {
  final r = await supabase.rpc('class_qr_verify', params: {'p_qr_id': qr.id, 'p_secret': qr.secret});
  return ClassQrCheck.fromJson(Map<String, dynamic>.from(r as Map));
}
