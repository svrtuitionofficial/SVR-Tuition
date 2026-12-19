import 'dart:io';

import 'package:cunning_document_scanner/cunning_document_scanner.dart';
import 'package:image_picker/image_picker.dart' hide PickedFile;
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'file_validation.dart';

/// Launches the free on-device document scanner (ML Kit on Android, VisionKit on iOS)
/// and returns a ready-to-upload PDF [PickedFile].
///
/// On low-RAM Android Go phones or devices where Play Services / the scanner fails,
/// it gracefully falls back to a standard camera photo converted into a PDF.
Future<PickedFile?> scanAnswerScriptPdf({int maxPages = 10}) async {
  try {
    final result = await CunningDocumentScanner.scanDocuments(
      noOfPages: maxPages,
      scannerSource: ScannerSource.cameraAndGallery,
      output: ScanOutput.pdf,
    );
    if (result == null) return null; // User cancelled.
    final pdfPath = result.pdf;
    if (pdfPath != null && pdfPath.isNotEmpty) {
      final f = File(pdfPath);
      if (await f.exists()) {
        final dir = await getTemporaryDirectory();
        final copied = await f.copy('${dir.path}/scanned-answer-script-${DateTime.now().millisecondsSinceEpoch}.pdf');
        final size = await copied.length();
        if (size > 0) {
          return PickedFile(
            uri: copied.path,
            name: 'scanned-answer-script-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
            size: size,
            mimeType: 'application/pdf',
          );
        }
      }
    }
    if (result.images.isNotEmpty) {
      return await _imagesToPdf(result.images);
    }
    return null;
  } on CunningDocumentScannerException catch (e) {
    if (e.code == 'permission_denied') rethrow;
    return _fallbackCameraToPdf();
  } catch (_) {
    return _fallbackCameraToPdf();
  }
}

Future<PickedFile?> _fallbackCameraToPdf() async {
  final shot = await ImagePicker().pickImage(source: ImageSource.camera, imageQuality: 85, maxWidth: 1600, maxHeight: 2200);
  if (shot == null) return null;
  return _imagesToPdf([shot.path]);
}

Future<PickedFile> _imagesToPdf(List<String> paths) async {
  final doc = pw.Document();
  for (final p in paths) {
    final bytes = await File(p).readAsBytes();
    final img = pw.MemoryImage(bytes);
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(12),
        build: (_) => pw.Center(child: pw.Image(img, fit: pw.BoxFit.contain)),
      ),
    );
  }
  final outBytes = await doc.save();
  final dir = await getTemporaryDirectory();
  final out = File('${dir.path}/scanned-answer-script-${DateTime.now().millisecondsSinceEpoch}.pdf');
  await out.writeAsBytes(outBytes, flush: true);
  return PickedFile(
    uri: out.path,
    name: 'scanned-answer-script-${DateTime.now().toIso8601String().substring(0, 10)}.pdf',
    size: outBytes.length,
    mimeType: 'application/pdf',
  );
}
