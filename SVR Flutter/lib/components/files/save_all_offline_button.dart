import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/retry.dart';
import '../../lib/haptics.dart';
import '../../lib/offline_files.dart';
import '../../lib/pool.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Toast for a finished "Save all for offline" run (pure wording, tested).
({bool error, String title, String? detail}) bulkSaveSummary(BulkSaveResult r) {
  String files(int n) => '$n file${n == 1 ? '' : 's'}';
  if (r.outOfSpace) return (error: true, title: 'Not enough storage space', detail: '${files(r.saved)} saved. Free up some space on this phone and try again.');
  if (r.cancelled) return (error: false, title: 'Stopped saving', detail: '${files(r.saved)} saved for offline.');
  if (r.failed > 0) {
    return (
      error: true,
      title: '${r.failed} of ${r.total - r.skipped} could not be saved',
      detail: '${files(r.saved)} saved. ${r.firstError == null ? '' : '${errorMessage(r.firstError!)} '}Tap Save all again to retry.'.trim(),
    );
  }
  if (r.saved == 0) return (error: false, title: r.total == 0 ? 'No files to save' : 'Everything here is already saved for offline', detail: null);
  return (error: false, title: 'Saved ${files(r.saved)} for offline', detail: r.skipped > 0 ? '${files(r.skipped)} were already saved.' : null);
}

/// "Save all for offline" for a folder / batch: bounded-concurrency download into the offline index (Downloads
/// screen), "Saving 3 of 12" with a progress bar, Cancel, and one summary toast. [load] returns the files (it
/// may fetch the whole folder, not just the rows on screen).
class SaveAllOfflineButton extends HookConsumerWidget {
  final Future<List<OfflineItem>> Function() load;
  final String label;

  /// The URLs stream the files themselves (see `saveOffline`).
  final bool direct;
  const SaveAllOfflineButton({super.key, required this.load, this.label = 'Save all for offline', this.direct = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final progress = useState<(int, int)?>(null);
    final ctl = useRef<AbortController?>(null);
    useEffect(
      () =>
          () => ctl.value?.abort(),
      const [],
    );

    Future<void> run() async {
      final signal = ctl.value = AbortController();
      progress.value = (0, 0);
      try {
        final items = await load();
        final r = await saveAllOffline(
          items,
          signal: signal,
          direct: direct,
          onProgress: (d, t) {
            if (context.mounted) progress.value = (d, t);
          },
        );
        final s = bulkSaveSummary(r);
        if (s.error) {
          haptics.errorPattern();
          toast.error(s.title, s.detail);
        } else {
          if (r.saved > 0) haptics.successPattern();
          r.cancelled ? toast.info(s.title, s.detail) : toast.success(s.title, s.detail);
        }
      } catch (e) {
        toast.error('Could not save offline', isOutOfSpace(e) ? outOfSpaceMessage : errorMessage(e));
      } finally {
        ctl.value = null;
        if (context.mounted) progress.value = null;
      }
    }

    final p = progress.value;
    if (p == null) {
      return AppButton(
        title: label,
        size: ButtonSize.sm,
        variant: ButtonVariant.outline,
        onPressed: run,
        icon: Icon(LucideIcons.cloudDownload, size: 14, color: c.foreground),
      );
    }
    final (done, total) = p;
    return Container(
      padding: const EdgeInsets.all(Spacing.sm),
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 6,
        children: [
          Row(
            spacing: Spacing.sm,
            children: [
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: AppText(total == 0 ? 'Preparing…' : 'Saving ${done < total ? done + 1 : total} of $total', variant: TextVariant.label, maxLines: 1),
                ),
              ),
              AppButton(title: 'Cancel', size: ButtonSize.sm, variant: ButtonVariant.ghost, onPressed: () => ctl.value?.abort()),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(value: total == 0 ? null : done / total, minHeight: 5, color: c.primary, backgroundColor: c.muted),
          ),
        ],
      ),
    );
  }
}
