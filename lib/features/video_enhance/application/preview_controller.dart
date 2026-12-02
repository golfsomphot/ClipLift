import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/engine_error.dart';
import '../data/video_engine_repository.dart';
import '../domain/enhance_settings.dart';
import '../domain/export_settings.dart';
import 'providers.dart';
import 'session_controller.dart';

enum CompareMode { original, compare, after }

class PreviewState {
  const PreviewState({
    this.mode = CompareMode.compare,
    this.split = 0.5,
    this.positionMs = 0,
    this.original,
    this.enhanced,
    this.pending = false,
    this.failed = false,
  });

  final CompareMode mode;

  /// Compare divider position, 0..1 of preview width.
  final double split;
  final int positionMs;
  final PreviewFrame? original;
  final PreviewFrame? enhanced;
  final bool pending;
  final bool failed;

  /// Both stills exist and belong to the same timestamp.
  bool get hasMatchedFrames => original != null && enhanced != null && original!.positionMs == enhanced!.positionMs;

  PreviewState copyWith({
    CompareMode? mode,
    double? split,
    int? positionMs,
    PreviewFrame? Function()? original,
    PreviewFrame? Function()? enhanced,
    bool? pending,
    bool? failed,
  }) =>
      PreviewState(
        mode: mode ?? this.mode,
        split: split ?? this.split,
        positionMs: positionMs ?? this.positionMs,
        original: original != null ? original() : this.original,
        enhanced: enhanced != null ? enhanced() : this.enhanced,
        pending: pending ?? this.pending,
        failed: failed ?? this.failed,
      );
}

/// Debounced, generation-guarded rendering of matched preview stills.
class PreviewController extends Notifier<PreviewState> {
  Timer? _debounce;
  int _generation = 0;
  int _fileCounter = 0;
  String? _originalKey;

  /// Preview stills are rendered at most this short edge; native filter radii
  /// are resolution-normalized so the look matches the full-size export.
  static const maxPreviewShortEdge = 1080;

  @override
  PreviewState build() {
    ref.onDispose(() => _debounce?.cancel());
    // Re-render when the inputs that affect pixels change.
    ref.listen(
      sessionControllerProvider.select((s) =>
          (s.source?.localPath, s.enhance.toFilterParams(), s.exportSettings.aspectMode, s.exportSettings.resolution)),
      (prev, next) {
        if (next.$1 == null) {
          _reset();
        } else {
          schedule();
        }
      },
    );
    return const PreviewState();
  }

  void _reset() {
    _generation++;
    _debounce?.cancel();
    _originalKey = null;
    state = const PreviewState();
  }

  void setMode(CompareMode mode) => state = state.copyWith(mode: mode);

  void setSplit(double split) => state = state.copyWith(split: split.clamp(0.0, 1.0));

  /// Called when playback pauses or the user scrubs.
  void setPosition(int positionMs) {
    if (positionMs == state.positionMs && state.hasMatchedFrames) return;
    state = state.copyWith(positionMs: positionMs);
    schedule();
  }

  void schedule() {
    _debounce?.cancel();
    final gen = ++_generation;
    state = state.copyWith(pending: true, failed: false);
    _debounce = Timer(ref.read(appConfigProvider).previewDebounce, () => _render(gen));
  }

  Future<void> _render(int gen) async {
    final session = ref.read(sessionControllerProvider);
    final source = session.source;
    final ws = session.workspace;
    if (source == null || ws == null) return;

    final engine = ref.read(videoEngineProvider);
    final aspect = session.exportSettings.aspectMode;
    final out = session.exportSettings.outputSize(source);
    final scale = math.min(1.0, maxPreviewShortEdge / math.min(out.width, out.height));
    final w = roundEven(out.width * scale);
    final h = roundEven(out.height * scale);
    final position = state.positionMs.clamp(0, math.max(0, source.durationMs - 1)).toInt();
    final filter = session.enhance.toFilterParams();

    PreviewFrameRequest request(String name, FilterParams f) => PreviewFrameRequest(
          sourcePath: source.localPath,
          positionMs: position,
          width: w,
          height: h,
          aspectMode: aspect,
          filter: f.toMap(),
          outputPath: ws.previewPath('${name}_${++_fileCounter}'),
        );

    try {
      final originalKey = '$position|$w|$h|${aspect.name}';
      final needOriginal = _originalKey != originalKey || state.original?.positionMs != position;
      final results = await Future.wait([
        needOriginal ? engine.renderFrame(request('orig', FilterParams.identity)) : Future.value(state.original!),
        filter.isIdentity && needOriginal
            ? Future<PreviewFrame?>.value(null)
            : engine.renderFrame(request('enh', filter)),
      ]);
      if (gen != _generation) {
        // Superseded: discard files we just produced.
        for (final r in results) {
          if (r != null && r != state.original && r != state.enhanced) _deleteQuietly(r.path);
        }
        return;
      }
      final original = results[0]!;
      final enhanced = results[1] ?? original;
      final oldOriginal = state.original;
      final oldEnhanced = state.enhanced;
      _originalKey = originalKey;
      state = state.copyWith(
        original: () => original,
        enhanced: () => enhanced,
        pending: false,
        failed: false,
      );
      for (final old in [oldOriginal, oldEnhanced]) {
        if (old != null && old.path != original.path && old.path != enhanced.path) _deleteQuietly(old.path);
      }
    } on EngineException {
      if (gen == _generation) state = state.copyWith(pending: false, failed: true);
    }
  }

  void _deleteQuietly(String path) {
    File(path).delete().then((_) {}, onError: (_) {});
  }
}

final previewControllerProvider = NotifierProvider<PreviewController, PreviewState>(PreviewController.new);
