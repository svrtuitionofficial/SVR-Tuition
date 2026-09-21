import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../theme/theme.dart';
import '../ui/text.dart';

/// `window.confirm` / `Alert.alert` replacement. Resolves false when dismissed by tapping outside.
Future<bool> confirm(
  BuildContext context,
  String message, {
  String? title,
  String confirmLabel = 'OK',
  String cancelLabel = 'Cancel',
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => Consumer(
      builder: (ctx, ref, _) {
        final c = ref.watch(colorsProvider);
        Widget action(String label, bool value, {bool isDestructive = false}) {
          final color = isDestructive ? c.destructive : c.primary;
          if (Platform.isIOS) {
            return CupertinoDialogAction(
              isDestructiveAction: isDestructive,
              isDefaultAction: !value,
              onPressed: () => Navigator.of(ctx).pop(value),
              child: Text(label),
            );
          }
          return TextButton(
            onPressed: () => Navigator.of(ctx).pop(value),
            child: Text(label, style: TextStyle(color: value ? color : c.mutedForeground, fontWeight: FontWeight.w600)),
          );
        }

        return AlertDialog.adaptive(
          backgroundColor: c.card,
          surfaceTintColor: Colors.transparent,
          title: AppText(title ?? 'Please confirm', variant: TextVariant.heading),
          content: AppText(message, variant: TextVariant.caption, tone: TextTone.muted),
          actions: [
            action(cancelLabel, false),
            action(confirmLabel, true, isDestructive: destructive),
          ],
        );
      },
    ),
  );
  return result ?? false;
}
