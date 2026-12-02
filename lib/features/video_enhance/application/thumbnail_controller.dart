import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/engine_error.dart';
import '../data/video_engine_repository.dart';
import '../domain/enhance_settings.dart';
import '../domain/export_settings.dart';
import 'providers.dart';
import 'session_controller.dart';

/// Timeline thumbnails for the current source (CapCut-style frame strip).
/// Rendered natively one by one (identity filter, small size); slots stay
/// `null` until ready or when rendering fails.
class ThumbnailStrip {
  const ThumbnailStrip({this.sourcePath, this.frames = const []});
  final String? sourcePath;
  final List<PreviewFrame?> frames;
}

class ThumbnailController extends Notifier<ThumbnailStrip> {
  int _generation = 0;

  static const thumbShortEdge = 120;

  /// Number of tiles: roughly one per 2 s, bounded.
  static int countFor(int durationMs) => ((durationMs / 2000).ceil()).clamp(8, 30);

  @override
  ThumbnailStrip build() {
    ref.listen(sessionControllerProvider.select((s) => s.source?.localPath), (prev, next) {
      if (next != prev) _generate();
    }, fireImmediately: true);
    return const ThumbnailStrip();
  }

  Future<void> _generate() async {
    final gen = ++_generation;
    final session = ref.read(sessionControllerProvider);
    final source = session.source;
    final ws = session.workspace;
    if (source == null || ws == null) {
      state = const ThumbnailStrip();
      return;
    }
    final n = countFor(source.durationMs);
    state = ThumbnailStrip(sourcePath: source.localPath, frames: List.filled(n, null));
    final aspect = source.displayAspectRatio;
    final w = aspect >= 1 ? roundEven(thumbShortEdge * aspect) : thumbShortEdge;
    final h = aspect >= 1 ? thumbShortEdge : roundEven(thumbShortEdge / aspect);
    final engine = ref.read(videoEngineProvider);
    for (var i = 0; i < n; i++) {
      if (gen != _generation) return;
      final positionMs = math.min(source.durationMs - 1, (source.durationMs * (i + 0.5) / n).round());
      try {
        final frame = await engine.renderFrame(PreviewFrameRequest(
          sourcePath: source.localPath,
          positionMs: math.max(0, positionMs),
          width: w,
          height: h,
          aspectMode: AspectMode.original,
          filter: FilterParams.identity.toMap(),
          outputPath: ws.previewPath('thumb_$i'),
        ));
        if (gen != _generation) return;
        final frames = [...state.frames];
        frames[i] = frame;
        state = ThumbnailStrip(sourcePath: source.localPath, frames: frames);
      } on EngineException {
        // Leave the placeholder; the strip still works for scrubbing.
      }
    }
  }
}

final thumbnailControllerProvider = NotifierProvider<ThumbnailController, ThumbnailStrip>(ThumbnailController.new);
