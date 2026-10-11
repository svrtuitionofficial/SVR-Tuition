import 'package:hooks_riverpod/hooks_riverpod.dart';

/// Tracks which onboarding / permission prompt is currently presenting
/// so bottom sheets, toasts, and in-app banners never fight for screen real estate.
enum ActivePrompt {
  none,
  biometricSheet,
  pushPrompt,
}

class PromptCoordinator extends Notifier<ActivePrompt> {
  @override
  ActivePrompt build() => ActivePrompt.none;

  void setActive(ActivePrompt prompt) {
    state = prompt;
  }

  void clear() {
    state = ActivePrompt.none;
  }

  bool get isSheetActive => state == ActivePrompt.biometricSheet;
  bool get isPromptActive => state != ActivePrompt.none;
}

final promptCoordinatorProvider =
    NotifierProvider<PromptCoordinator, ActivePrompt>(PromptCoordinator.new);
