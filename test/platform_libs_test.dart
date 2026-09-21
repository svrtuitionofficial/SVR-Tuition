import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/lib/downloads.dart';
import 'package:svr_tuition/lib/file_validation.dart';
import 'package:svr_tuition/lib/offline_queue.dart';
import 'package:svr_tuition/lib/upi_payment.dart';
import 'package:svr_tuition/lib/upload_progress.dart';

void main() {
  test('file validation mirrors web limits and copy', () {
    expect(validateFile(null, FileEntityType.homework).errorCode, FileValidationErrorCode.emptyFile);
    final big = PickedFile(uri: '/x/a.pdf', name: 'a.pdf', size: 11 * 1024 * 1024);
    expect(validateFile(big, FileEntityType.homework).error, 'File size (11.00MB) exceeds maximum allowed (10MB)');
    final ext = PickedFile(uri: '/x/a.exe', name: 'a.exe', size: 10);
    expect(validateFile(ext, FileEntityType.testPaper).error, 'File type ".exe" is not allowed. Allowed types: pdf');
    final ok = PickedFile(uri: '/x/a.pdf', name: 'a.pdf', size: 10);
    expect(validateFile(ok, FileEntityType.homework, 1).errorCode, FileValidationErrorCode.tooManyFiles);
    expect(validateFile(ok, FileEntityType.homework).valid, isTrue);
    expect(formatFileSize(0), '0 Bytes');
    expect(formatFileSize(1536), '1.5 KB');
    expect(formatFileSize(10 * 1024 * 1024), '10 MB');
    expect(getFileLimitDescription(FileEntityType.testSubmission), 'Max 5 files, up to 15MB each. Allowed: pdf, jpg, jpeg, png');
    expect(getMimeType('docx'), 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    expect(getMimeType('xyz'), 'application/octet-stream');
    expect(isImageFile('A.PNG'), isTrue);
    expect(isDocumentFile('notes.rtf'), isTrue);
  });

  test('upi links match the web builder', () {
    const pay = PaymentDetails(amount: 1500, studentId: 's', studentName: 'n', description: 'March 2026');
    expect(generateGPayLink(pay), 'gpay://upi/pay?pa=9344628724%40ybl&pn=SVR%20Tuition&am=1500.00&cu=INR&tn=Fee%20payment%20-%20March%202026');
    expect(buildGenericUpiLink(const GPayDeepLinkOptions(amountRupees: 0)), 'upi://pay?pa=9344628724%40ybl&pn=SVR%20Tuition&cu=INR&tn=Fee%20payment%20-%20SVR%20Tuition');
    expect(buildPaytmDeepLink(const GPayDeepLinkOptions(amountRupees: 99.5), defaultUpiAccounts[1]), startsWith('paytmmp://pay?pa=9344628724%40paytm&'));
    expect(formatINR(1234567.4), '₹12,34,567');
    expect(generateTransactionRef(), matches(RegExp(r'^SVR[A-Z0-9]+$')));
  });

  test('queue labels, safeName and upload percent', () {
    final e = QueueEntry(id: '1', path: '/api/x', method: 'POST', body: {'entries': [1, 2], 'date': '2026-03-12'}, createdAt: 0, retryCount: 0, meta: const QueueMeta(kind: 'attendance-save', clientId: 'c'));
    expect(describeQueueEntry(e), 'Attendance sheet · 2 students · 2026-03-12');
    final chat = QueueEntry(id: '2', path: '/api/chat', method: 'POST', body: {'text': 'x' * 50}, createdAt: 0, retryCount: 0, meta: const QueueMeta(kind: 'chat-message', clientId: 'c'));
    expect(describeQueueEntry(chat), 'Message: “${'x' * 40}…”');
    expect(QueueEntry.fromJson(e.toJson()).meta.kind, 'attendance-save');
    expect(safeName('a b/c:d?.pdf'), 'a_b_c_d_.pdf');
    expect(safeName(''), startsWith('file-'));
    final id = startUploadJob('a.pdf', 200);
    updateUploadJob(id, 130, 0);
    expect(uploadPercent(UploadJob(id: id, name: 'a.pdf', bytesSent: 130, totalBytes: 200, startedAt: 0)), 65);
    finishUploadJob(id);
  });
}
