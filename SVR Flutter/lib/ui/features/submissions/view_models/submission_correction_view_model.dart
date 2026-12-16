import 'package:flutter/material.dart';

import '../../../../data/repositories/portal_workflows_repository.dart';
import '../../../../domain/models/portal_workflows_models.dart';
import '../../../../lib/file_validation.dart';
import '../../../../lib/upload.dart';

/// ViewModel handling corrected file attachment state and saving evaluations
/// (grade + correction text + PDF/text/any non-executable file) on submissions.
class SubmissionCorrectionViewModel extends ChangeNotifier {
  final PortalWorkflowsRepository _repository;

  SubmissionCorrectionViewModel({PortalWorkflowsRepository? repository})
      : _repository = repository ?? const PortalWorkflowsRepository();

  final Map<String, CorrectedAttachment> _attachments = {};
  final Set<String> _uploadingIds = {};

  CorrectedAttachment attachmentFor(String submissionId) =>
      _attachments[submissionId] ?? const CorrectedAttachment();

  bool isUploading(String submissionId) => _uploadingIds.contains(submissionId);

  void seedAttachments(Iterable<({String id, String? url, String? name})> rows) {
    var changed = false;
    for (final row in rows) {
      if (!_attachments.containsKey(row.id)) {
        _attachments[row.id] = CorrectedAttachment(url: row.url, name: row.name);
        changed = true;
      }
    }
    if (changed) notifyListeners();
  }

  void setAttachment(String submissionId, CorrectedAttachment attachment) {
    _attachments[submissionId] = attachment;
    notifyListeners();
  }

  void removeAttachment(String submissionId) {
    _attachments[submissionId] = const CorrectedAttachment();
    notifyListeners();
  }

  /// Pick a photo, camera scan, or any non-executable document and upload it.
  /// Returns `(ok, message)` for user feedback without mixing UI into the repository.
  Future<({bool ok, String? error, CorrectedAttachment? attachment})> pickAndUploadCorrectedFile(
    BuildContext context, {
    required String submissionId,
    required String studentId,
  }) async {
    final picked = await pickAttachment(context);
    if (picked == null) return (ok: false, error: null, attachment: null);

    final validation = validateFile(picked, FileEntityType.correctedSubmission);
    if (!validation.valid) {
      return (ok: false, error: validation.error ?? 'Invalid corrected file', attachment: null);
    }

    _uploadingIds.add(submissionId);
    notifyListeners();
    try {
      final result = await uploadFile(
        picked,
        UploadEntityType.correctedSubmission,
        subPath: studentId.isNotEmpty ? studentId : 'general',
      );
      final attachment = CorrectedAttachment(
        url: result.url,
        name: result.fileName.isNotEmpty ? result.fileName : picked.name,
      );
      _attachments[submissionId] = attachment;
      notifyListeners();
      return (ok: true, error: null, attachment: attachment);
    } catch (e) {
      return (ok: false, error: e.toString(), attachment: null);
    } finally {
      _uploadingIds.remove(submissionId);
      notifyListeners();
    }
  }

  Future<({SubmissionEvaluationPayload? payload, String? error})> saveEvaluation({
    required SubmissionEvaluationKind kind,
    required String submissionId,
    required String grade,
    required String feedback,
    required String gradedBy,
    String? Function(String)? normalizeGrade,
  }) async {
    final attachment = attachmentFor(submissionId);
    final built = PortalWorkflowsRepository.buildEvaluationPayload(
      grade: grade,
      feedback: feedback,
      correctedFileUrl: attachment.url,
      correctedFileName: attachment.name,
      gradedBy: gradedBy,
      normalizeGrade: normalizeGrade,
    );
    if (built.error != null || built.payload == null) {
      return (payload: null, error: built.error);
    }
    await _repository.saveSubmissionEvaluation(
      kind: kind,
      submissionId: submissionId,
      payload: built.payload!,
    );
    return (payload: built.payload, error: null);
  }
}
