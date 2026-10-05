/// Shared plumbing for the v4.0 AI screens: the server call, friendly error text, resized photo picking and a
/// few small widgets (photo strip, disclaimer, bullet list).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/api.dart';
import '../../lib/permissions.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// AI routes run up to 60 s on the server.
const aiTimeout = Duration(seconds: 75);

Future<Map<String, dynamic>> aiPost(String path, Map<String, dynamic> body) => api<Map<String, dynamic>>(path, body: body, timeout: aiTimeout);

/// True when the server has no AI provider configured (503 `ai_unavailable`).
bool isAiUnavailable(Object? e) => e is ApiError && e.status == 503 && e.body is Map && (e.body as Map)['code'] == 'ai_unavailable';

/// A message a student / tutor can act on.
String aiErrorText(Object e) {
  if (isAiUnavailable(e)) return 'AI is not set up yet. Ask the admin to add the AI key on the server.';
  if (e is TimeoutException) return 'The AI took too long. Check your internet and try again.';
  if (e is ApiError && e.status == 404) return 'This AI feature is not on the server yet. Ask the admin to deploy the latest server.';
  return errorMessage(e, 'The AI request failed. Please try again.');
}

/// A picked photo, already resized on the device (Vercel caps a request at 4.5 MB).
class AiPhoto {
  final String name;
  final Uint8List bytes;
  final String path;
  const AiPhoto({required this.name, required this.bytes, required this.path});
  String get base64 => base64Encode(bytes);
}

/// Camera or gallery picker resized to [maxSide] px JPEG (~150-400 KB). null when cancelled or denied.
Future<AiPhoto?> pickAiPhoto(BuildContext context, {double maxSide = 1600}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take photo'), onTap: () => Navigator.of(ctx).pop(ImageSource.camera)),
          ListTile(leading: const Icon(Icons.photo_library_outlined), title: const Text('Choose from gallery'), onTap: () => Navigator.of(ctx).pop(ImageSource.gallery)),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  if (!await ensurePermission(context, source == ImageSource.camera ? PermissionKind.camera : PermissionKind.photos)) return null;
  final XFile? f;
  try {
    f = await ImagePicker().pickImage(source: source, maxWidth: maxSide, maxHeight: maxSide, imageQuality: 70);
  } catch (_) {
    return null;
  }
  if (f == null) return null;
  final bytes = await f.readAsBytes();
  if (bytes.isEmpty) return null;
  return AiPhoto(name: f.name, bytes: bytes, path: f.path);
}

/// Thumbnails with remove buttons plus an "add" tile while under [max].
class AiPhotoStrip extends ConsumerWidget {
  final List<AiPhoto> photos;
  final int max;
  final String addLabel;
  final VoidCallback? onAdd;
  final ValueChanged<int> onRemove;
  const AiPhotoStrip({super.key, required this.photos, required this.max, required this.addLabel, required this.onAdd, required this.onRemove});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    const size = 84.0;
    final cache = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return Wrap(
      spacing: Spacing.sm,
      runSpacing: Spacing.sm,
      children: [
        for (var i = 0; i < photos.length; i++)
          SizedBox(
            width: size,
            height: size,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(borderRadius: BorderRadius.circular(Radii.md), child: Image.memory(photos[i].bytes, fit: BoxFit.cover, cacheWidth: cache, gaplessPlayback: true)),
                Positioned(
                  top: 2,
                  right: 2,
                  child: Semantics(
                    button: true,
                    label: 'Remove photo ${i + 1}',
                    child: InkWell(
                      onTap: () => onRemove(i),
                      customBorder: const CircleBorder(),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), shape: BoxShape.circle),
                        child: const Icon(LucideIcons.x, size: 14, color: Colors.white),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (photos.length < max)
          Semantics(
            button: true,
            label: addLabel,
            child: InkWell(
              onTap: onAdd,
              borderRadius: BorderRadius.circular(Radii.md),
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(border: Border.all(color: c.inputBorder), borderRadius: BorderRadius.circular(Radii.md), color: c.surface),
                padding: const EdgeInsets.all(Spacing.xs),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  spacing: 4,
                  children: [
                    Icon(LucideIcons.camera, size: 20, color: onAdd == null ? c.mutedForeground : c.primary),
                    AppText(addLabel, variant: TextVariant.small, tone: TextTone.muted, textAlign: TextAlign.center, maxLines: 2),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// "AI estimate" note shown under every AI result.
class AiDisclaimer extends ConsumerWidget {
  final String text;
  const AiDisclaimer(this.text, {super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: Spacing.sm,
      children: [
        Padding(padding: const EdgeInsets.only(top: 2), child: Icon(LucideIcons.sparkles, size: 14, color: c.mutedForeground)),
        Expanded(child: AppText(text, variant: TextVariant.small, tone: TextTone.muted)),
      ],
    );
  }
}

/// Titled bullet list (skipped when empty).
class AiBullets extends ConsumerWidget {
  final String title;
  final List<String> items;
  final IconData icon;
  final Color color;
  const AiBullets({super.key, required this.title, required this.items, required this.icon, required this.color});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 6,
      children: [
        Row(spacing: 6, children: [Icon(icon, size: 16, color: color), Expanded(child: AppText(title, variant: TextVariant.label, color: color, maxLines: 2))]),
        for (final s in items)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: Spacing.sm,
            children: [
              Padding(padding: const EdgeInsets.only(top: 7, left: 6), child: Container(width: 5, height: 5, decoration: BoxDecoration(color: color, shape: BoxShape.circle))),
              Expanded(child: AppText(s, variant: TextVariant.body)),
            ],
          ),
      ],
    );
  }
}

/// Full-width notice for "AI is not set up" (503) instead of a raw error.
class AiUnavailableState extends ConsumerWidget {
  final VoidCallback? onRetry;
  const AiUnavailableState({super.key, this.onRetry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return EmptyState(
      title: 'AI is not set up yet',
      description: 'The server has no AI key. Ask the admin to add GEMINI_API_KEY (free) in the server settings and redeploy.',
      icon: Icon(LucideIcons.bot, size: 26, color: c.mutedForeground),
      action: onRetry,
      actionLabel: onRetry == null ? null : 'Check again',
    );
  }
}
