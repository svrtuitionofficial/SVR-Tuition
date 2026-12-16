import 'package:flutter/foundation.dart';

import '../../../../data/repositories/portal_workflows_repository.dart';
import '../../../../domain/models/portal_workflows_models.dart';

/// ViewModel for staff quiz question & answer review.
class QuizAnswerReviewViewModel extends ChangeNotifier {
  final PortalWorkflowsRepository _repository;

  QuizAnswerReviewViewModel({PortalWorkflowsRepository? repository})
      : _repository = repository ?? const PortalWorkflowsRepository();

  QuizReview? _review;
  QuizReview? get review => _review;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  Object? _error;
  Object? get error => _error;

  Future<void> load({required String quizId, required String studentId}) async {
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      _review = await _repository.getQuizReview(quizId: quizId, studentId: studentId);
    } catch (e) {
      _error = e;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}
