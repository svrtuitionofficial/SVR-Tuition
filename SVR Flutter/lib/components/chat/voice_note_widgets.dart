import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../core/api.dart';
import '../../lib/file_validation.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

const _maxVoiceSeconds = 120;

String _fmtSec(int sec) {
  final m = sec ~/ 60;
  final s = sec % 60;
  return '$m:${s.toString().padLeft(2, '0')}';
}

/// Compact free voice-note recorder using `record` (AAC-LC `.m4a`, 32 kbps / 16 kHz).
/// Auto-stops at 2 minutes so attachments stay well under the 5 MB chat limit.
class VoiceNoteRecorderButton extends HookConsumerWidget {
  final bool enabled;
  final ValueChanged<PickedFile> onRecorded;
  final bool compact;
  const VoiceNoteRecorderButton({
    super.key,
    this.enabled = true,
    required this.onRecorded,
    this.compact = true,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final recorder = useMemoized(AudioRecorder.new);
    final recording = useState(false);
    final seconds = useState(0);
    final timerRef = useRef<Timer?>(null);
    final transitioning = useRef(false);

    void clearTimer() {
      timerRef.value?.cancel();
      timerRef.value = null;
    }

    useEffect(() {
      return () {
        clearTimer();
        recorder.dispose();
      };
    }, [recorder]);

    Future<void> finish({required bool cancel}) async {
      if (transitioning.value) return;
      transitioning.value = true;
      clearTimer();
      try {
        if (cancel) {
          await recorder.cancel();
          if (context.mounted) {
            recording.value = false;
            seconds.value = 0;
          }
          return;
        }
        final path = await recorder.stop();
        if (context.mounted) {
          recording.value = false;
          seconds.value = 0;
        }
        if (path == null || path.isEmpty) return;
        final file = File(path);
        if (!await file.exists()) return;
        final size = await file.length();
        if (size <= 0 || !context.mounted) return;
        onRecorded(
          PickedFile(
            uri: path,
            name: 'voice-note-${DateTime.now().millisecondsSinceEpoch}.m4a',
            size: size,
            mimeType: 'audio/mp4',
          ),
        );
      } catch (_) {
        if (context.mounted) {
          recording.value = false;
          seconds.value = 0;
        }
        if (context.mounted) toast.error('Could not save voice note');
      } finally {
        transitioning.value = false;
      }
    }

    Future<void> start() async {
      if (!enabled || recording.value || transitioning.value) return;
      transitioning.value = true;
      try {
        final allowed = await recorder.hasPermission();
        if (!context.mounted) return;
        if (!allowed) {
          toast.error('Microphone permission is required for voice notes');
          return;
        }
        final dir = await getTemporaryDirectory();
        if (!context.mounted) return;
        final outPath = '${dir.path}/svr_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
        await recorder.start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 32000,
            sampleRate: 16000,
            numChannels: 1,
          ),
          path: outPath,
        );
        if (!context.mounted) return;
        recording.value = true;
        seconds.value = 0;
        timerRef.value = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!context.mounted) return;
          final next = seconds.value + 1;
          seconds.value = next;
          if (next >= _maxVoiceSeconds) {
            finish(cancel: false);
          }
        });
      } catch (_) {
        clearTimer();
        if (context.mounted) {
          recording.value = false;
          seconds.value = 0;
        }
        if (context.mounted) toast.error('Could not start voice recording');
      } finally {
        transitioning.value = false;
      }
    }

    if (recording.value) {
      return Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isDark ? const Color.fromRGBO(225, 29, 72, 0.2) : Palette.rose[50],
          border: Border.all(color: isDark ? const Color.fromRGBO(244, 63, 94, 0.45) : Palette.rose[200]!),
          borderRadius: BorderRadius.circular(Radii.full),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Container(width: 8, height: 8, decoration: BoxDecoration(color: Palette.rose[600], shape: BoxShape.circle)),
            AppText(
              _fmtSec(seconds.value),
              variant: TextVariant.small,
              color: isDark ? Palette.rose[200] : Palette.rose[800],
              fontWeight: FontWeight.w700,
              style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
            ),
            AppIconButton(
              label: 'Cancel voice note',
              size: 28,
              onPressed: () => finish(cancel: true),
              icon: Icon(LucideIcons.x, size: 15, color: c.mutedForeground),
            ),
            Tap(
              onTap: () => finish(cancel: false),
              semanticsLabel: 'Finish voice note',
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(color: Palette.rose[600], shape: BoxShape.circle),
                child: const Center(child: Icon(LucideIcons.square, size: 12, color: Palette.white)),
              ),
            ),
          ],
        ),
      );
    }

    if (!compact) {
      return AppButton(
        title: 'Voice note',
        size: ButtonSize.sm,
        variant: ButtonVariant.outline,
        disabled: !enabled,
        onPressed: start,
        icon: Icon(LucideIcons.mic, size: 14, color: c.foreground),
      );
    }

    final roundBtnBg = isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!;
    final roundBtnBorder = isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : Palette.slate[200]!;
    return Tap(
      onTap: enabled ? start : null,
      enabled: enabled,
      semanticsLabel: 'Record voice note',
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(color: roundBtnBg, border: Border.all(color: roundBtnBorder), shape: BoxShape.circle),
        child: Center(child: Icon(LucideIcons.mic, size: 18, color: c.foreground)),
      ),
    );
  }
}

/// Lightweight inline voice-note player. Initializes the native `AudioPlayer` only
/// when the user taps play, so scrolling long threads allocates zero audio resources.
class VoiceNotePlayer extends HookConsumerWidget {
  final String url;
  final String? name;
  final bool mine;
  final Map<String, String>? authHeaders;

  const VoiceNotePlayer({
    super.key,
    required this.url,
    this.name,
    this.mine = false,
    this.authHeaders,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);
    final playerRef = useRef<AudioPlayer?>(null);
    final subsRef = useRef<List<StreamSubscription<dynamic>>>(const []);
    final playing = useState(false);
    final loading = useState(false);
    final pos = useState(Duration.zero);
    final dur = useState(Duration.zero);

    useEffect(() {
      return () {
        for (final s in subsRef.value) {
          s.cancel();
        }
        playerRef.value?.dispose();
      };
    }, const []);

    Future<AudioPlayer> ensurePlayer() async {
      final existing = playerRef.value;
      if (existing != null) return existing;
      final p = AudioPlayer();
      playerRef.value = p;
      subsRef.value = [
        p.onPlayerStateChanged.listen((s) {
          if (context.mounted) playing.value = s == PlayerState.playing;
        }),
        p.onPositionChanged.listen((d) {
          if (context.mounted) pos.value = d;
        }),
        p.onDurationChanged.listen((d) {
          if (context.mounted) dur.value = d;
        }),
        p.onPlayerComplete.listen((_) {
          if (context.mounted) {
            playing.value = false;
            pos.value = Duration.zero;
          }
        }),
      ];
      return p;
    }

    Future<void> toggle() async {
      if (loading.value) return;
      try {
        final p = await ensurePlayer();
        if (playing.value) {
          await p.pause();
          return;
        }
        if (pos.value > Duration.zero && dur.value > Duration.zero && pos.value < dur.value) {
          await p.resume();
          return;
        }
        loading.value = true;
        final resolved = absoluteApiUrl(url);
        if (isApiOrigin(resolved) && authHeaders != null && authHeaders!.isNotEmpty) {
          final resp = await http.get(Uri.parse(resolved), headers: authHeaders);
          if (resp.statusCode < 200 || resp.statusCode >= 300) {
            throw Exception('HTTP ${resp.statusCode}');
          }
          final dir = await getTemporaryDirectory();
          final ext = (name ?? resolved).split('?').first.split('.').last.toLowerCase();
          final safeExt = const {'m4a', 'webm', 'ogg', 'mp3', 'wav'}.contains(ext) ? ext : 'm4a';
          final file = File('${dir.path}/svr_play_${resolved.hashCode.abs()}.$safeExt');
          await file.writeAsBytes(resp.bodyBytes, flush: true);
          await p.play(DeviceFileSource(file.path));
        } else {
          await p.play(UrlSource(resolved));
        }
      } catch (_) {
        toast.error('Could not play voice note');
      } finally {
        if (context.mounted) loading.value = false;
      }
    }

    final fg = mine ? Palette.white : c.foreground;
    final muted = mine ? const Color.fromRGBO(255, 255, 255, 0.78) : c.mutedForeground;
    final bg = mine ? const Color.fromRGBO(255, 255, 255, 0.16) : (isDark ? const Color.fromRGBO(255, 255, 255, 0.06) : Palette.slate[100]!);
    final border = mine ? const Color.fromRGBO(255, 255, 255, 0.25) : c.cardBorder;
    final totalMs = dur.value.inMilliseconds;
    final curMs = pos.value.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 1);

    return Container(
      constraints: const BoxConstraints(minWidth: 190, maxWidth: 260),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: bg, border: Border.all(color: border), borderRadius: BorderRadius.circular(14)),
      child: Row(
        spacing: 8,
        children: [
          Tap(
            onTap: toggle,
            semanticsLabel: playing.value ? 'Pause voice note' : 'Play voice note',
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: mine ? Palette.white : c.primary, shape: BoxShape.circle),
              child: Center(
                child: loading.value
                    ? SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: mine ? c.primary : Palette.white))
                    : Icon(playing.value ? LucideIcons.pause : LucideIcons.play, size: 16, color: mine ? c.primary : Palette.white),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 2,
              children: [
                Text(name ?? 'Voice note', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg)),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: totalMs > 0 ? curMs / totalMs : 0,
                    minHeight: 3,
                    backgroundColor: mine ? const Color.fromRGBO(255, 255, 255, 0.25) : c.border,
                    valueColor: AlwaysStoppedAnimation<Color>(mine ? Palette.white : c.primary),
                  ),
                ),
                Text(
                  dur.value > Duration.zero ? '${_fmtSec(pos.value.inSeconds)} / ${_fmtSec(dur.value.inSeconds)}' : 'Tap play',
                  style: TextStyle(fontSize: 10, color: muted, fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
