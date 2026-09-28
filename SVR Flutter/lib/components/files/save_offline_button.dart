import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/retry.dart';
import '../../lib/confirm.dart';
import '../../lib/haptics.dart';
import '../../lib/offline_files.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Download → progress ring → saved check. Tapping (or long-pressing) a saved file offers to remove it.
class SaveOfflineButton extends HookConsumerWidget {
  final OfflineItem item;
  final double size;
  final double iconSize;
  /// Filled circle behind the icon (transparent when null).
  final Color? color;
  const SaveOfflineButton({super.key, required this.item, this.size = 40, this.iconSize = 18, this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final saved = ref.watch(offlineFilesProvider.select((l) => l.any((i) => i.url == item.url)));
    // null = idle, 0 = starting / unknown length, 0..1 = whole-percent progress.
    final progress = useState<double?>(null);

    final toast = ref.read(toastProvider);

    Future<void> save() async {
      progress.value = 0;
      try {
        await saveOffline(item, onProgress: (written, total) {
          if (!context.mounted || total <= 0) return;
          // Whole percents only: a chunk callback per 64 KB would otherwise rebuild hundreds of times.
          final p = (written * 100 ~/ total) / 100;
          if (p != progress.value) progress.value = p;
        });
        haptics.successPattern();
        toast.success('Saved for offline', item.title);
      } catch (e) {
        haptics.errorPattern();
        toast.error('Could not save offline', errorMessage(e));
      } finally {
        if (context.mounted) progress.value = null;
      }
    }

    Future<void> remove() async {
      final ok = await confirm(context, 'Remove "${item.title}" from offline downloads?', title: 'Remove download', confirmLabel: 'Remove', destructive: true);
      if (!ok) return;
      await removeOffline(item.url);
      haptics.lightClick();
      toast.info('Removed from downloads');
    }

    final p = progress.value;
    if (p != null) {
      final pct = (p * 100).round();
      return Semantics(
        label: pct > 0 ? 'Saving for offline, $pct percent' : 'Saving for offline',
        child: SizedBox(
          width: size,
          height: size,
          child: Center(
            child: SizedBox(
              width: iconSize + 2,
              height: iconSize + 2,
              child: CircularProgressIndicator(value: p > 0 ? p : null, strokeWidth: 2, color: c.primary, backgroundColor: c.muted),
            ),
          ),
        ),
      );
    }
    return AppIconButton(
      size: size,
      color: color,
      accessibilityLabel: saved ? 'Saved offline. Remove download' : 'Save for offline',
      icon: Icon(saved ? LucideIcons.circleCheck : LucideIcons.cloudDownload, size: iconSize, color: saved ? c.success : c.foreground),
      onPressed: saved ? remove : save,
      onLongPress: saved ? remove : null,
    );
  }
}
