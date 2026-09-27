import 'dart:math';

import 'package:flutter/widgets.dart';

import '../theme/theme.dart';
import 'button.dart';

/// "Show N more (M left)" footer for useWindowed lists. Renders nothing when the list is fully shown.
class ShowMore extends StatelessWidget {
  final int remaining;
  final int pageSize;
  final VoidCallback onTap;
  const ShowMore({super.key, required this.remaining, required this.pageSize, required this.onTap});

  @override
  Widget build(BuildContext context) {
    if (remaining <= 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: Spacing.md),
      child: AppButton(title: 'Show ${min(remaining, pageSize)} more ($remaining left)', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: onTap),
    );
  }
}
