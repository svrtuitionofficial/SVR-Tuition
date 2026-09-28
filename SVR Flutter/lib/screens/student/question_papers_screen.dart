import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../auth/auth_provider.dart';
import '../../components/files/save_all_offline_button.dart';
import '../../core/api.dart';
import '../../hooks/use_async_data.dart';
import '../../hooks/use_windowed.dart';
import '../../lib/downloads.dart';
import '../../lib/files.dart';
import '../../lib/offline_files.dart';
import '../../lib/pool.dart';
import '../../shell/role_shell.dart';
import '../../lib/device_profile.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';
import 'question_papers/folder_contents.dart';
import 'question_papers/illustrations.dart';
import 'question_papers/papers_top_nav.dart';
import 'question_papers/qp_data.dart';

class StudentQuestionPapersScreen extends HookConsumerWidget {
  const StudentQuestionPapersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final uid = ref.watch(profileProvider.select((p) => p!.id));

    final crumbs = useState<List<Crumb>>(const []);
    final search = useState('');
    final progress = useState<DownloadProgress?>(null);
    final abortRef = useRef<AbortController?>(null);
    final current = crumbs.value.lastOrNull;

    final roots = useAsyncData<List<RootFolder>>(
      () => loadRoots(uid),
      cacheKey: 'question-papers:$uid:root',
      keys: [uid],
      encode: (v) => [for (final f in v) f.toJson()],
      decode: (j) => [for (final f in j as List) RootFolder.fromJson(Map<String, dynamic>.from(f as Map))],
    );
    final contents = useAsyncData<FolderContents?>(
      // No toast here: the hook falls back to cached contents when offline and renders ErrorState otherwise.
      () async => current == null ? null : FolderContents.fromJson(await api<Map<String, dynamic>>('/api/student/question-papers/${current.id}/contents')),
      cacheKey: current != null ? 'question-papers:$uid:contents:${current.id}' : null,
      keys: [current?.id],
      enabled: current != null,
      encode: (v) => v?.toJson(),
      decode: (j) => j == null ? null : FolderContents.fromJson(Map<String, dynamic>.from(j as Map)),
    );

    useEffect(() {
      search.value = '';
      return null;
    }, [current?.id]);
    useEffect(() => () => abortRef.value?.abort(), const []);

    void up() => crumbs.value = crumbs.value.sublist(0, crumbs.value.length - 1);

    final q = search.value.trim().toLowerCase();
    final rootList = useMemoized(
      () => (roots.data ?? const <RootFolder>[]).where((f) => q.isEmpty || f.name.toLowerCase().contains(q) || (f.description ?? '').toLowerCase().contains(q)).toList(),
      [roots.data, q],
    );
    // Assigned collections are few, but nothing caps them: a page of cards at a time.
    final rootWindow = useWindowed(rootList);
    final subfolders = useMemoized(() => (contents.data?.folders ?? const <DriveFolder>[]).where((f) => q.isEmpty || f.name.toLowerCase().contains(q)).toList(), [contents.data, q]);
    final files = useMemoized(() => (contents.data?.files ?? const <DriveFile>[]).where((f) => q.isEmpty || f.name.toLowerCase().contains(q)).toList(), [contents.data, q]);

    Future<void> downloadFile(DriveFile f) async {
      final t = fileDownloadUrl(f);
      try {
        await downloadAndShare(t.url, t.name, resolveRedirect: false);
      } catch (e) {
        toast.error(errorMessage(e, 'Download failed'));
      }
    }

    Future<void> downloadZip() async {
      if (current == null) return;
      final safe = current.name.replaceAll(RegExp(r'[^a-z0-9-_]+', caseSensitive: false), '_');
      final name = '$safe-Papers.zip';
      try {
        await downloadAndShare('/api/student/question-papers/${current.id}/download-all?name=${Uri.encodeComponent(current.name)}', name, resolveRedirect: false);
        toast.success('"$name" downloading to your device Downloads folder! 📁');
      } catch (e) {
        toast.error(errorMessage(e, 'ZIP download failed'));
      }
    }

    Future<void> downloadAll() async {
      final list = contents.data?.files ?? const <DriveFile>[];
      if (list.isEmpty) return;
      // Android: native folder picker once (remembered). iOS: files land in Files › SVR Tuition › downloads.
      final dir = await getSaveDirectory();
      final ctrl = AbortController();
      abortRef.value = ctrl;
      progress.value = (current: 0, total: list.length);
      try {
        final r = await downloadMany(
          [for (final f in list) DownloadItem(url: fileDownloadUrl(f).url, name: fileDownloadUrl(f).name, resolveRedirect: false)],
          signal: ctrl,
          onProgress: (p) => progress.value = (current: p.done + p.failed, total: p.total),
        );
        final saved = await saveToDevice(r.files, dir);
        final n = r.files.length;
        if (r.cancelled) {
          toast.info('Download cancelled.', n > 0 ? '$n file${n == 1 ? '' : 's'} kept.' : null);
        } else if (r.failed > 0) {
          toast.error('${r.failed} of ${list.length} files failed.', '$n saved — tap Download All again to retry.');
        } else if (dir != null) {
          toast.success('$saved file${saved == 1 ? '' : 's'} saved to your device folder 📁');
        } else if (Platform.isIOS) {
          toast.success('$n files saved 📁', 'Files app › On My iPhone › SVR Tuition › downloads');
        } else {
          toast.success('$n files saved in the app 📁', 'Available offline — tap a file to open or share it.');
        }
      } catch (e) {
        toast.error(errorMessage(e, 'Download failed'));
      } finally {
        progress.value = null;
        abortRef.value = null;
      }
    }

    final loading = current != null ? contents.loading && contents.data == null : roots.loading && roots.data == null;
    final error = current != null ? (contents.data == null ? contents.error : null) : (roots.data == null ? roots.error : null);
    final refreshing = current != null ? contents.refreshing : roots.refreshing;
    final refresh = current != null ? contents.refresh : roots.refresh;

    final isInside = current != null;
    final isSubfolder = crumbs.value.length > 1;
    final parentCrumb = isSubfolder ? crumbs.value[crumbs.value.length - 2] : null;

    Widget statChip(IconData icon, Color iconColor, String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100],
            borderRadius: BorderRadius.circular(Radii.full),
            border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [Icon(icon, size: 11, color: iconColor), Flexible(child: AppText(text, fontSize: 10, fontWeight: FontWeight.w700, color: c.foreground, maxLines: 1))],
          ),
        );

    Widget crumbChip({required VoidCallback onTap, required String label, required String semantics, required IconData icon, required Color bg, required Color border, required Color fg, required FontWeight weight}) =>
        Tap(
          semanticsLabel: semantics,
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 160),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(Radii.full), border: Border.all(color: border)),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 5,
              children: [Icon(icon, size: icon == LucideIcons.house ? 12 : 11, color: fg), Flexible(child: AppText(label, fontSize: 11, fontWeight: weight, color: fg, maxLines: 1))],
            ),
          ),
        );

    // 2. Futuristic Glowing Ambient Header Card
    final hero = GlowCard(
      color: isDark
          ? (isSubfolder ? const Color.fromRGBO(45, 28, 15, 0.45) : const Color.fromRGBO(30, 27, 75, 0.45))
          : (isSubfolder ? const Color(0xfffffdfa) : const Color(0xfff6f9fe)),
      borderColor: isDark
          ? (isSubfolder ? const Color.fromRGBO(245, 158, 11, 0.3) : const Color.fromRGBO(59, 130, 246, 0.25))
          : (isSubfolder ? Palette.amber[200]! : Palette.blue[200]!),
      margin: const EdgeInsets.only(bottom: Spacing.xs),
      orbs: [
        AmbientOrb(color: isSubfolder ? Palette.amber[500]! : Palette.blue[500]!, opacity: isDark ? 0.16 : 0.1, size: 140, top: -20, right: -20),
        AmbientOrb(color: isSubfolder ? Palette.orange[500]! : Palette.cyan[500]!, opacity: isDark ? 0.12 : 0.08, size: 120, bottom: -20, left: -20),
      ],
      child: Row(
        spacing: Spacing.md,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: isSubfolder
                  ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.18) : const Color(0xfffffbeb))
                  : (isDark ? const Color.fromRGBO(59, 130, 246, 0.16) : const Color(0xffeff6ff)),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isSubfolder
                    ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!)
                    : (isDark ? const Color.fromRGBO(59, 130, 246, 0.35) : Palette.blue[200]!),
              ),
              boxShadow: shadows ? Shadows.card : null,
            ),
            alignment: Alignment.center,
            child: isSubfolder ? subfolderSvg(28) : miniFolderSvg(30),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 3,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  spacing: Spacing.xs,
                  children: [
                    Flexible(child: AppText(current?.name ?? 'Question Papers', fontSize: 18, fontWeight: FontWeight.w900, color: c.foreground, maxLines: 1, style: const TextStyle(letterSpacing: -0.3))),
                    Flexible(
                      child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: isSubfolder
                            ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.2) : Palette.amber[50])
                            : isInside
                                ? (isDark ? const Color.fromRGBO(59, 130, 246, 0.18) : Palette.blue[50])
                                : (isDark ? const Color.fromRGBO(99, 102, 241, 0.18) : Palette.indigo[50]),
                        borderRadius: BorderRadius.circular(Radii.full),
                        border: Border.all(
                          color: isSubfolder
                              ? (isDark ? const Color.fromRGBO(245, 158, 11, 0.35) : Palette.amber[200]!)
                              : isInside
                                  ? (isDark ? const Color.fromRGBO(59, 130, 246, 0.35) : Palette.blue[200]!)
                                  : (isDark ? const Color.fromRGBO(99, 102, 241, 0.35) : Palette.indigo[200]!),
                        ),
                      ),
                      child: AppText(
                        isSubfolder ? 'SUBFOLDER • LVL ${crumbs.value.length}' : isInside ? 'COLLECTION' : 'QUESTION BANK',
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                        maxLines: 1,
                        color: isSubfolder ? Palette.amber[isDark ? 300 : 700] : isInside ? Palette.blue[isDark ? 300 : 700] : Palette.indigo[isDark ? 300 : 700],
                        style: const TextStyle(letterSpacing: 0.8),
                      ),
                    ),
                    ),
                  ],
                ),
                if (isSubfolder && parentCrumb != null)
                  Tap(
                    semanticsLabel: 'Up to ${parentCrumb.name}',
                    onTap: up,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Row(
                        spacing: 4,
                        children: [
                          Icon(LucideIcons.cornerLeftUp, size: 11, color: Palette.amber[isDark ? 400 : 600]),
                          Flexible(child: AppText('Inside: ${parentCrumb.name}', fontSize: 11, fontWeight: FontWeight.w700, color: Palette.amber[isDark ? 400 : 700], maxLines: 1)),
                        ],
                      ),
                    ),
                  )
                else
                  AppText(isInside ? 'Folder documents & academic sub-collections' : '${rootList.length} assigned question paper collections', variant: TextVariant.caption, tone: TextTone.muted),
                if (isInside)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        statChip(LucideIcons.folder, Palette.amber[isDark ? 400 : 600]!, '${subfolders.length} ${subfolders.length == 1 ? 'Subfolder' : 'Subfolders'}'),
                        statChip(LucideIcons.fileText, Palette.blue[isDark ? 400 : 600]!, '${files.length} ${files.length == 1 ? 'Document' : 'Documents'}'),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    // 3. Breadcrumb trail
    final breadcrumbs = current == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: Spacing.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    spacing: 5,
                    children: [
                      crumbChip(
                        onTap: () => crumbs.value = const [],
                        label: 'Root',
                        semantics: 'Navigate to Root Collections',
                        icon: LucideIcons.house,
                        bg: isDark ? const Color.fromRGBO(59, 130, 246, 0.15) : Palette.blue[50]!,
                        border: isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!,
                        fg: Palette.blue[isDark ? 300 : 600]!,
                        weight: FontWeight.w800,
                      ),
                      for (final (i, cr) in crumbs.value.indexed) ...[
                        Icon(LucideIcons.chevronRight, size: 13, color: c.mutedForeground),
                        () {
                          final isLast = i == crumbs.value.length - 1;
                          return crumbChip(
                            onTap: () => crumbs.value = crumbs.value.sublist(0, i + 1),
                            label: cr.name,
                            semantics: 'Navigate to folder ${cr.name}',
                            icon: LucideIcons.folderOpen,
                            bg: isLast ? Palette.blue[600]! : isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!,
                            border: isLast ? Palette.blue[600]! : isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!,
                            fg: isLast ? Palette.white : isDark ? Palette.slate[300]! : Palette.slate[700]!,
                            weight: isLast ? FontWeight.w800 : FontWeight.w600,
                          );
                        }(),
                      ],
                    ],
                  ),
                ),
                if (isSubfolder)
                  Tap(
                    semanticsLabel: 'Up to ${parentCrumb!.name}',
                    onTap: up,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
                      decoration: BoxDecoration(
                        color: isDark ? const Color.fromRGBO(245, 158, 11, 0.1) : const Color(0xfffefce8),
                        borderRadius: BorderRadius.circular(Radii.full),
                        border: Border.all(color: isDark ? const Color.fromRGBO(245, 158, 11, 0.25) : Palette.amber[200]!),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 5,
                        children: [
                          Icon(LucideIcons.cornerLeftUp, size: 12, color: Palette.amber[isDark ? 400 : 700]),
                          Flexible(child: AppText('Up to "${parentCrumb.name}"', fontSize: 11, fontWeight: FontWeight.w700, color: Palette.amber[isDark ? 300 : 800], maxLines: 1)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );

    // 5. Content views
    Widget content() {
      if (loading) return const SkeletonList(count: 5);
      if (error != null) return ErrorState(error: error, onRetry: current != null ? contents.refetch : roots.refetch);
      if (current == null) {
        if (rootList.isEmpty) {
          return EmptyState(
            title: 'No question folders found',
            description: search.value.isNotEmpty ? 'No folders match your search query.' : 'No question paper folders have been assigned to your batch yet. Your class materials are a good place to start.',
            icon: Icon(LucideIcons.folder, size: 28, color: c.mutedForeground),
            action: search.value.isNotEmpty ? () => search.value = '' : () => context.push('/student/materials'),
            actionLabel: search.value.isNotEmpty ? 'Clear search' : 'Open class materials',
          );
        }
        return Reveal(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              for (final f in rootWindow.visible)
                Tap(
                  key: ValueKey(f.driveFolderId),
                  onTap: () => crumbs.value = [Crumb(f.driveFolderId, f.name)],
                  semanticsLabel: '${f.name}, collection folder',
                  child: GlowCard(
                    color: c.card,
                    borderColor: isDark ? c.cardBorder : Palette.slate[200]!,
                    orbs: [AmbientOrb(color: Palette.blue[500]!, opacity: isDark ? 0.12 : 0.08, size: 110, top: -15, right: -15)],
                    child: Row(
                      spacing: Spacing.md,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: isDark ? const Color.fromRGBO(59, 130, 246, 0.14) : const Color(0xffeff6ff),
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(color: isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!),
                            boxShadow: shadows ? Shadows.card : null,
                          ),
                          alignment: Alignment.center,
                          child: miniFolderSvg(28),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 3,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                spacing: Spacing.xs,
                                children: [
                                  Flexible(child: AppText(f.name, fontSize: 15, fontWeight: FontWeight.w900, color: c.foreground, maxLines: 1, style: const TextStyle(letterSpacing: -0.2))),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: isDark ? const Color.fromRGBO(59, 130, 246, 0.15) : Palette.blue[50],
                                      borderRadius: BorderRadius.circular(Radii.full),
                                      border: Border.all(color: isDark ? const Color.fromRGBO(59, 130, 246, 0.3) : Palette.blue[200]!),
                                    ),
                                    child: AppText('COLLECTION', fontSize: 9, fontWeight: FontWeight.w800, color: Palette.blue[isDark ? 400 : 700], style: const TextStyle(letterSpacing: 0.5)),
                                  ),
                                ],
                              ),
                              if (f.description != null && f.description!.isNotEmpty) AppText(f.description!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 2),
                            ],
                          ),
                        ),
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(59, 130, 246, 0.12) : Palette.blue[50], borderRadius: BorderRadius.circular(12)),
                          child: Icon(LucideIcons.chevronRight, size: 18, color: Palette.blue[isDark ? 400 : 600]),
                        ),
                      ],
                    ),
                  ),
                ),
              ShowMore(remaining: rootWindow.remaining, pageSize: rootWindow.pageSize, onTap: rootWindow.showMore),
            ],
          ),
        );
      }
      if (subfolders.isEmpty && files.isEmpty) {
        return EmptyDirectoryCard(
          isSubfolder: isSubfolder,
          folderName: current.name,
          parentName: parentCrumb?.name,
          search: search.value,
          onUp: () => isSubfolder ? up() : crumbs.value = const [],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.lg,
        children: [
          if (subfolders.isNotEmpty) SubfoldersSection(subfolders: subfolders, onOpen: (sf) => crumbs.value = [...crumbs.value, Crumb(sf.id, sf.name)]),
          if (files.isNotEmpty)
            FilesSection(
              files: files,
              progress: progress.value,
              onCancel: () => abortRef.value?.abort(),
              onZip: downloadZip,
              onDownloadAll: downloadAll,
              onDownload: downloadFile,
              // Into the app's offline index (Downloads screen), separate from "Download All" to the device.
              offlineAction: Align(
                alignment: Alignment.centerLeft,
                child: SaveAllOfflineButton(
                  key: ValueKey('offline-${current.id}'),
                  direct: true,
                  load: () async => [
                    for (final f in contents.data?.files ?? const <DriveFile>[])
                      OfflineItem(url: fileDownloadUrl(f).url, name: fileDownloadUrl(f).name, title: f.name, kind: OfflineKind.material),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    return Scaffold(
      appBar: stackAppBar(context, ref, 'Question Papers'),
      // Hardware back: navigate up one folder level before exiting the screen (RN BackHandler).
      body: PopScope(
        canPop: crumbs.value.isEmpty,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && crumbs.value.isNotEmpty) up();
        },
        child: AppScreen(
          onRefresh: refresh,
          refreshing: refreshing,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.md,
            children: [
              PapersTopNav(
                active: PapersTab.questionPapers,
                backLabel: current != null ? 'Back' : 'Papers Hub',
                onBack: () => current != null
                    ? up()
                    : context.canPop()
                        ? context.pop()
                        : context.go('/student/papers'),
              ),
              hero,
              ?breadcrumbs,
              AppInput(
                placeholder: current != null ? 'Search files & subfolders in this directory...' : 'Search question paper folders...',
                value: search.value,
                onChanged: (v) => search.value = v,
                left: Icon(LucideIcons.search, size: 17, color: c.mutedForeground),
                right: search.value.isNotEmpty
                    ? Semantics(
                        button: true,
                        label: 'Clear search',
                        child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => search.value = '', child: Icon(LucideIcons.x, size: 16, color: c.mutedForeground)),
                      )
                    : null,
              ),
              content(),
            ],
          ),
        ),
      ),
    );
  }
}
