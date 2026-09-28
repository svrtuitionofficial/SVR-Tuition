import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:open_filex/open_filex.dart';

import '../../lib/confirm.dart';
import '../../lib/date_utils.dart';
import '../../lib/device_profile.dart';
import '../../lib/downloads.dart';
import '../../lib/file_validation.dart';
import '../../lib/haptics.dart';
import '../../lib/offline_files.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Files saved for offline use: open from the device copy, remove one, or remove all.
class OfflineDownloadsScreen extends HookConsumerWidget {
  const OfflineDownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final perf = ref.watch(perfProvider);
    final toast = ref.read(toastProvider);
    final items = ref.watch(offlineFilesProvider);
    // The provider starts empty until the index is read; don't flash "no downloads" before that.
    final loaded = useFuture(useMemoized(listOffline)).connectionState == ConnectionState.done;
    final totalBytes = useMemoized(() => items.fold<int>(0, (a, i) => a + i.bytes), [items]);

    Future<void> open(OfflineItem item) async {
      final file = await cachedFile(item.url);
      if (file == null) {
        toast.error('File no longer on this device', 'Save it again from ${item.kind == OfflineKind.homework ? 'the homework' : 'Class Materials or Question Papers'}.');
        await removeOffline(item.url);
        return;
      }
      final r = await OpenFilex.open(file.path);
      if (r.type != ResultType.done) {
        toast.error('Unable to open file', r.type == ResultType.noAppToOpen ? 'No app on this device can open this file type.' : r.message);
      }
    }

    Future<void> remove(OfflineItem item) async {
      final ok = await confirm(context, 'Remove "${item.title}" from this device?', title: 'Remove download', confirmLabel: 'Remove', destructive: true);
      if (!ok) return;
      await removeOffline(item.url);
      haptics.lightClick();
    }

    Future<void> removeAll() async {
      final ok = await confirm(
        context,
        'Delete all ${items.length} offline file${items.length == 1 ? '' : 's'} (${formatFileSize(totalBytes)})? You can save them again any time.',
        title: 'Remove all downloads',
        confirmLabel: 'Remove all',
        destructive: true,
      );
      if (!ok) return;
      await removeAllOffline();
      haptics.mediumClick();
      toast.info('All downloads removed');
    }

    final Widget? empty = items.isNotEmpty
        ? null
        : !loaded
        ? const SkeletonList(count: 3)
        : EmptyState(
            title: 'No downloads yet',
            description: 'Tap the cloud icon on homework material or class materials to keep a copy for offline use.',
            icon: Icon(LucideIcons.cloudDownload, size: 26, color: c.mutedForeground),
            action: () => context.push('/student/materials'),
            actionLabel: 'Browse class materials',
          );

    final header = items.isEmpty
        ? const SizedBox.shrink()
        : AppCard(
            child: Row(
              spacing: Spacing.md,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Radii.md)),
                  child: Icon(LucideIcons.hardDrive, size: 20, color: c.primary),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AppText('${items.length} file${items.length == 1 ? '' : 's'}', variant: TextVariant.subheading, maxLines: 1),
                      AppText('${formatFileSize(totalBytes)} on this device', variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                    ],
                  ),
                ),
                AppButton(title: 'Remove all', variant: ButtonVariant.outline, size: ButtonSize.sm, onPressed: removeAll),
              ],
            ),
          );

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Downloads'),
      body: AppScreen(
        scroll: false,
        padded: false,
        // Pull to re-check the device copies: a file the OS cleared drops out instead of failing on tap.
        child: RefreshIndicator.adaptive(
          onRefresh: pruneMissingOffline,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            padding: EdgeInsets.fromLTRB(Spacing.lg, Spacing.lg, Spacing.lg, Spacing.lg + MediaQuery.paddingOf(context).bottom),
            scrollCacheExtent: ScrollCacheExtent.pixels(perf.listCacheExtent),
            addAutomaticKeepAlives: false,
            itemCount: 1 + (empty != null ? 1 : items.length),
            itemBuilder: (context, i) {
              if (i == 0) return header;
              if (empty != null) return empty;
              final item = items[i - 1];
              return Padding(
                key: ValueKey(item.url),
                padding: const EdgeInsets.only(top: Spacing.sm),
                child: OfflineFileRow(item: item, onOpen: () => open(item), onRemove: () => remove(item)),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// One saved file: title, kind · size · saved date, trash button.
class OfflineFileRow extends ConsumerWidget {
  final OfflineItem item;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  const OfflineFileRow({super.key, required this.item, required this.onOpen, required this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final homework = item.kind == OfflineKind.homework;
    final meta = [
      homework ? 'Homework' : 'Class material',
      if (item.bytes > 0) formatFileSize(item.bytes),
      if (item.savedAt != null) 'Saved ${formatDisplayDate(item.savedAt)}',
    ].join(' · ');
    return ListRow(
      title: item.title,
      subtitle: meta,
      chevron: false,
      onTap: onOpen,
      left: Icon(homework ? LucideIcons.clipboardCheck : LucideIcons.fileText, size: 20, color: c.primary),
      right: AppIconButton(
        size: 40,
        accessibilityLabel: 'Remove ${item.title} from downloads',
        icon: Icon(LucideIcons.trash2, size: 18, color: c.destructive),
        onPressed: onRemove,
      ),
    );
  }
}
