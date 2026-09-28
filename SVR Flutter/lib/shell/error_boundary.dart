import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/monitoring.dart';
import '../theme/theme.dart';
import '../ui/page_state.dart';

/// Ported from components/ui/ErrorBoundary + route-error pages ("Something went wrong", Try Again).
/// Flutter has no componentDidCatch: build-phase exceptions are routed through `ErrorWidget.builder`,
/// so the failed subtree renders [ErrorFallback] and "Try again" remounts the child.
class ErrorBoundary extends StatefulWidget {
  final Widget child;
  const ErrorBoundary({super.key, required this.child});

  @override
  State<ErrorBoundary> createState() => _ErrorBoundaryState();
}

class _ErrorBoundaryState extends State<ErrorBoundary> {
  static _ErrorBoundaryState? _active;
  late final ErrorWidgetBuilder _previous;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _active = this;
    _previous = ErrorWidget.builder;
    ErrorWidget.builder = (details) {
      debugPrint('App error boundary stack: ${details.stack ?? details.exception}');
      captureException(details.exception, stack: details.stack, context: {'flutter': {'library': details.library, 'context': details.context?.toDescription()}});
      return ErrorFallback(error: details.exception, onRetry: () => _active?._retry());
    };
  }

  @override
  void dispose() {
    ErrorWidget.builder = _previous;
    if (_active == this) _active = null;
    super.dispose();
  }

  void _retry() {
    if (mounted) setState(() => _generation++);
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(key: ValueKey(_generation), child: widget.child);
}

class ErrorFallback extends StatelessWidget {
  final Object error;
  final VoidCallback onRetry;
  const ErrorFallback({super.key, required this.error, required this.onRetry});

  /// Shown to users. The exception itself ("type 'Null' is not a subtype of…") goes to the crash report and
  /// the debug console (see the builder above).
  static const message = 'We could not load this page right now. Please try again.';

  @override
  Widget build(BuildContext context) {
    // The builder can fire anywhere in the tree, so supply the ambient widgets a page needs.
    return Directionality(
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      child: Consumer(
        builder: (context, ref, _) {
          final c = ref.watch(colorsProvider);
          return Material(
            color: c.background,
            // Scrolls: the failed widget may have been given a 100 dp slot, or 1.6x text on a 320 dp phone.
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(Spacing.xxl),
                child: ErrorState(title: 'Something went wrong', error: message, onRetry: onRetry),
              ),
            ),
          );
        },
      ),
    );
  }
}
