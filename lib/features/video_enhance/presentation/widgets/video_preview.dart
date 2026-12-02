import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_enhancer_native/video_enhancer_native.dart';
import 'package:video_player/video_player.dart';

import '../../../../app/theme.dart';
import '../../application/preview_controller.dart';
import '../../data/video_engine_repository.dart';
import 'compare_slider.dart';

/// Preview area. While playing it shows the original via video_player and
/// says so; when paused it shows natively rendered stills at the same
/// timestamp (synchronized-still compare strategy, spec §4.2).
class VideoPreview extends ConsumerWidget {
  const VideoPreview({super.key, required this.player, required this.isPlaying, required this.fallbackAspect});

  final VideoPlayerController? player;
  final bool isPlaying;
  final double fallbackAspect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final preview = ref.watch(previewControllerProvider);
    final ctl = ref.read(previewControllerProvider.notifier);

    Widget content;
    String? banner;
    final p = player;
    if (isPlaying && p != null && p.value.isInitialized) {
      content = AspectRatio(aspectRatio: p.value.aspectRatio, child: VideoPlayer(p));
      banner = l.playingOriginal;
    } else if (preview.original != null && preview.enhanced != null) {
      final o = preview.original!;
      final e = preview.enhanced!;
      final aspect = o.height == 0 ? fallbackAspect : o.width / o.height;
      Widget still(PreviewFrame f, String key) =>
          Image.file(File(f.path), key: ValueKey(key + f.path), fit: BoxFit.contain, gaplessPlayback: true);
      content = AspectRatio(
        aspectRatio: aspect,
        child: switch (preview.mode) {
          CompareMode.original => still(o, 'o'),
          CompareMode.after => still(e, 'e'),
          CompareMode.compare => CompareSlider(
              key: const Key('compareSlider'),
              before: still(o, 'o'),
              after: still(e, 'e'),
              split: preview.split,
              onChanged: ctl.setSplit,
            ),
        },
      );
    } else if (p != null && p.value.isInitialized) {
      content = AspectRatio(aspectRatio: p.value.aspectRatio, child: VideoPlayer(p));
    } else {
      content = AspectRatio(aspectRatio: fallbackAspect, child: const ColoredBox(color: AppColors.surface));
    }

    if (!isPlaying) {
      if (preview.pending) {
        banner = l.updatingPreview;
      } else if (preview.failed) {
        banner = l.previewFailed;
      }
    }

    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(child: content),
          if (banner != null)
            Positioned(
              bottom: AppSpace.sm,
              left: 0,
              right: 0,
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: const Color(0xCC1B1D20),
                      borderRadius: BorderRadius.circular(AppRadius.button),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (preview.pending && !isPlaying) ...[
                            const SizedBox(
                              width: 12,
                              height: 12,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                            const SizedBox(width: AppSpace.sm),
                          ],
                          Flexible(child: Text(banner, style: Theme.of(context).textTheme.bodySmall)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// iOS live preview: the native player shows the original or the enhanced
/// video (filters applied per frame, also while playing). When paused in
/// Compare mode, matched stills are overlaid with the split slider.
class NativeVideoPreview extends ConsumerWidget {
  const NativeVideoPreview({
    super.key,
    required this.controller,
    required this.path,
    required this.isPlaying,
    required this.aspect,
    required this.initialFilter,
    required this.initialPositionMs,
  });

  final NativePlayerController controller;
  final String path;
  final bool isPlaying;
  final double aspect;
  final Map<String, Object?> initialFilter;
  final int initialPositionMs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final preview = ref.watch(previewControllerProvider);
    final ctl = ref.read(previewControllerProvider.notifier);
    final showSplit = !isPlaying && preview.mode == CompareMode.compare && preview.hasMatchedFrames;

    String? banner;
    if (isPlaying && preview.mode == CompareMode.compare) banner = l.playingEnhanced;
    if (!isPlaying && preview.mode == CompareMode.compare && preview.pending) banner = l.updatingPreview;

    final tag = switch (preview.mode) {
      CompareMode.original => l.original,
      CompareMode.after => l.after,
      CompareMode.compare => showSplit ? null : l.after,
    };

    Widget still(PreviewFrame f) => Image.file(File(f.path), fit: BoxFit.contain, gaplessPlayback: true);

    return ColoredBox(
      color: Colors.black,
      child: Center(
        child: AspectRatio(
          aspectRatio: aspect <= 0 ? 9 / 16 : aspect,
          child: Stack(
            fit: StackFit.expand,
            children: [
              NativePlayerView(
                key: const Key('nativePlayerView'),
                controller: controller,
                path: path,
                initialFilter: initialFilter,
                initialPositionMs: initialPositionMs,
              ),
              if (showSplit)
                CompareSlider(
                  key: const Key('compareSlider'),
                  before: still(preview.original!),
                  after: still(preview.enhanced!),
                  split: preview.split,
                  onChanged: ctl.setSplit,
                ),
              if (tag != null)
                Positioned(
                  left: AppSpace.sm,
                  top: AppSpace.sm,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: const Color(0x99000000), borderRadius: BorderRadius.circular(6)),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
                      child: Text(tag, style: const TextStyle(color: Colors.white, fontSize: 12)),
                    ),
                  ),
                ),
              if (banner != null)
                Positioned(
                  bottom: AppSpace.sm,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                          color: const Color(0xCC1A1A1A), borderRadius: BorderRadius.circular(AppRadius.button)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs),
                        child: Text(banner, style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
