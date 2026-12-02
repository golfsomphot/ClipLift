import 'dart:math' as math;

import 'video_asset.dart';

/// Output resolution choices. Tiers are bounding boxes (short × long edge).
enum ExportResolution {
  p480(480, 854),
  p720(720, 1280),
  p1080(1080, 1920),

  /// 2K / 1440p — capability-gated, experimental.
  p1440(1440, 2560),

  /// 4K / 2160p — capability-gated, experimental.
  p2160(2160, 3840),
  original(0, 0);

  const ExportResolution(this.shortEdge, this.longEdge);
  final int shortEdge;
  final int longEdge;

  bool get isExperimental => this == p1440 || this == p2160;
}

enum AspectMode {
  original,

  /// 9:16 with dark letterbox, no pixels removed.
  fit916,

  /// 9:16 center crop. Requires explicit user confirmation.
  crop916,
}

/// CapCut-style "code rate": low / recommended / high. `custom` is kept for an
/// explicit bitrate (clamped to capability bounds).
enum QualityPreset { low, recommended, high, custom }

enum ExportPreset { tiktokHd, tiktokHdrUltra, original }

class OutputSize {
  const OutputSize(this.width, this.height);
  final int width;
  final int height;

  int get pixels => width * height;
  String key(int fps) => '${width}x$height@$fps';

  @override
  bool operator ==(Object other) => other is OutputSize && other.width == width && other.height == height;

  @override
  int get hashCode => Object.hash(width, height);

  @override
  String toString() => '$width×$height';
}

/// Rounds to the nearest even integer ≥ 2 (H.264 4:2:0 needs even sizes).
int roundEven(num value) {
  final r = (value / 2).round() * 2;
  return math.max(2, r);
}

/// Computes output dimensions without distortion (spec §4.4).
OutputSize computeOutputSize(VideoMetadata source, ExportResolution resolution, AspectMode aspect) {
  final dw = source.displayWidth;
  final dh = source.displayHeight;
  if (dw <= 0 || dh <= 0) return const OutputSize(2, 2);

  if (aspect != AspectMode.original) {
    // Portrait 9:16 box.
    final int shortEdge;
    if (resolution == ExportResolution.original) {
      // Keep roughly the source pixel density along the short edge.
      shortEdge = math.min(dw, dh);
    } else {
      shortEdge = resolution.shortEdge;
    }
    return OutputSize(roundEven(shortEdge), roundEven(shortEdge * 16 / 9));
  }

  if (resolution == ExportResolution.original) {
    return OutputSize(roundEven(dw), roundEven(dh));
  }

  final longSrc = math.max(dw, dh);
  final shortSrc = math.min(dw, dh);
  final scale = math.min(resolution.longEdge / longSrc, resolution.shortEdge / shortSrc);
  return OutputSize(roundEven(dw * scale), roundEven(dh * scale));
}

/// Effective output frame rate: preserved source cadence unless downsampling.
double effectiveFps(VideoMetadata source, int? targetFps) {
  final src = source.nominalFps ?? 30;
  if (targetFps == null) return src;
  return math.min(src, targetFps.toDouble());
}

/// 60 FPS is only offered for ≥60 FPS sources (no interpolation).
bool canOffer60(VideoMetadata source) => (source.nominalFps ?? 0) >= 59;

/// A 30 FPS downsample is only meaningful above ~30 FPS.
bool canOffer30(VideoMetadata source) => (source.nominalFps ?? 0) > 31;

/// CapCut frame-rate stops. Only rates below the source are selectable
/// (frames are dropped, never invented); the source rate itself is "original".
const fpsStops = [24, 25, 30, 50, 60];

/// Selectable output frame rates for [source]: `null` (keep source cadence)
/// followed by lower stops, ascending.
List<int?> fpsChoices(VideoMetadata source) {
  final src = source.nominalFps ?? 30;
  return [
    for (final f in fpsStops)
      if (f < src - 0.5) f,
    null
  ];
}

/// Suggested video bitrate range in bits/s (spec §8).
({int low, int high}) bitrateRange(OutputSize size, double fps) {
  final high60 = fps >= 50;
  final p = size.pixels;
  const mb = 1000000;
  ({int low, int high}) base;
  if (p <= 854 * 480 * 1.2) {
    base = (low: 2500000, high: 4 * mb);
  } else if (p <= 1280 * 720 * 1.2) {
    base = (low: 5 * mb, high: 8 * mb);
  } else if (p <= 1920 * 1080 * 1.2) {
    if (high60) return (low: 18 * mb, high: 24 * mb);
    base = (low: 12 * mb, high: 15 * mb);
  } else if (p <= 2560 * 1440 * 1.2) {
    base = (low: 20 * mb, high: 30 * mb);
  } else {
    base = (low: 35 * mb, high: 50 * mb);
  }
  if (!high60) return base;
  return (low: (base.low * 1.5).round(), high: (base.high * 1.5).round());
}

/// Custom bitrate bounds in bits/s.
({int min, int max}) customBitrateBounds(OutputSize size, double fps) {
  final range = bitrateRange(size, fps);
  return (min: 2000000, max: math.min(100000000, (range.high * 1.6).round()));
}

int recommendedBitrate(OutputSize size, double fps, QualityPreset quality) {
  final r = bitrateRange(size, fps);
  return switch (quality) {
    QualityPreset.low => r.low,
    QualityPreset.recommended || QualityPreset.custom => r.high,
    QualityPreset.high => math.min(customBitrateBounds(size, fps).max, (r.high * 1.4).round()),
  };
}

/// Decimal bytes = seconds × (video + audio bits/s) / 8 (spec §8).
int estimateSizeBytes({required int durationMs, required int videoBitrate, required int audioBitrate}) {
  return (durationMs / 1000.0 * (videoBitrate + audioBitrate) / 8).round();
}

class ExportSettings {
  const ExportSettings({
    this.preset = ExportPreset.tiktokHd,
    this.resolution = ExportResolution.p1080,
    this.aspectMode = AspectMode.original,
    this.targetFps,
    this.quality = QualityPreset.recommended,
    this.customBitrate,
    this.audioBitrate = 192000,
    this.outputCodec = 'h264',
    this.colorMode = 'sdr',
    this.cropConfirmed = false,
  });

  static const tiktokHd = ExportSettings();
  static const tiktokHdrUltra = ExportSettings(
    preset: ExportPreset.tiktokHdrUltra,
    outputCodec: 'hevc',
    colorMode: 'hlg',
    quality: QualityPreset.custom,
    customBitrate: 20000000,
  );
  static const originalPreset = ExportSettings(
    preset: ExportPreset.original,
    resolution: ExportResolution.original,
  );

  final ExportPreset? preset;
  final ExportResolution resolution;
  final AspectMode aspectMode;

  /// null = preserve source cadence.
  final int? targetFps;
  final QualityPreset quality;
  final int? customBitrate;
  final int audioBitrate;
  final String outputCodec;
  final String colorMode;
  final bool cropConfirmed;

  OutputSize outputSize(VideoMetadata source) => computeOutputSize(source, resolution, aspectMode);

  double outputFps(VideoMetadata source) => effectiveFps(source, targetFps);

  int videoBitrate(VideoMetadata source) {
    final size = outputSize(source);
    final fps = outputFps(source);
    if (quality == QualityPreset.custom && customBitrate != null) {
      final b = customBitrateBounds(size, fps);
      return customBitrate!.clamp(b.min, colorMode == 'hlg' ? math.max(b.max, 30000000) : b.max);
    }
    return recommendedBitrate(size, fps, quality);
  }

  int estimatedBytes(VideoMetadata source) => estimateSizeBytes(
        durationMs: source.durationMs,
        videoBitrate: videoBitrate(source),
        audioBitrate: source.audioPresent ? audioBitrate : 0,
      );

  /// Settings that are invalid for [source] are normalized (e.g. 60 FPS on a
  /// 30 FPS clip falls back to preserving the source cadence).
  ExportSettings normalizedFor(VideoMetadata source) {
    int? fps = targetFps;
    // Never above (or equal to) the source rate: that is "original".
    if (fps != null && fps >= (source.nominalFps ?? 30) - 0.5) fps = null;
    return copyWith(targetFps: () => fps);
  }

  ExportSettings copyWith({
    ExportPreset? Function()? preset,
    ExportResolution? resolution,
    AspectMode? aspectMode,
    int? Function()? targetFps,
    QualityPreset? quality,
    int? Function()? customBitrate,
    String? outputCodec,
    String? colorMode,
    bool? cropConfirmed,
  }) =>
      ExportSettings(
        preset: preset != null ? preset() : this.preset,
        resolution: resolution ?? this.resolution,
        aspectMode: aspectMode ?? this.aspectMode,
        targetFps: targetFps != null ? targetFps() : this.targetFps,
        quality: quality ?? this.quality,
        customBitrate: customBitrate != null ? customBitrate() : this.customBitrate,
        audioBitrate: audioBitrate,
        outputCodec: outputCodec ?? this.outputCodec,
        colorMode: colorMode ?? this.colorMode,
        cropConfirmed: cropConfirmed ?? this.cropConfirmed,
      );

  @override
  bool operator ==(Object other) =>
      other is ExportSettings &&
      other.preset == preset &&
      other.resolution == resolution &&
      other.aspectMode == aspectMode &&
      other.targetFps == targetFps &&
      other.quality == quality &&
      other.customBitrate == customBitrate &&
      other.audioBitrate == audioBitrate &&
      other.outputCodec == outputCodec &&
      other.colorMode == colorMode &&
      other.cropConfirmed == cropConfirmed;

  @override
  int get hashCode => Object.hash(preset, resolution, aspectMode, targetFps, quality, customBitrate, audioBitrate,
      outputCodec, colorMode, cropConfirmed);
}

/// What the device/encoder can do for a given source (queried natively).
class ExportCapabilities {
  const ExportCapabilities({
    required this.supportedKeys,
    this.freeDiskBytes,
    this.hdrToneMapping = false,
    this.hdrEncoderCandidate = false,
    this.hdrPipelineReady = false,
  });

  /// Keys produced by [OutputSize.key].
  final Set<String> supportedKeys;
  final int? freeDiskBytes;
  final bool hdrToneMapping;

  /// A writer settings probe; successful hardware encoding is not proven.
  final bool hdrEncoderCandidate;

  /// Only true after the complete native 10-bit path has been implemented.
  final bool hdrPipelineReady;

  bool canExportHdr(VideoMetadata source) => source.hdrType == 'hlg' && hdrEncoderCandidate && hdrPipelineReady;

  bool supports(OutputSize size, double fps) => supportedKeys.contains(size.key(fps.round()));

  /// Candidate configurations to probe natively.
  static List<({OutputSize size, int fps})> candidatesFor(VideoMetadata source) {
    final fpsSet = <int>{
      (source.nominalFps ?? 30).round(),
      for (final f in fpsChoices(source))
        if (f != null) f
    };
    final sizes = <OutputSize>{
      for (final r in ExportResolution.values)
        for (final a in AspectMode.values) computeOutputSize(source, r, a),
    };
    return [
      for (final s in sizes)
        for (final f in fpsSet) (size: s, fps: f),
    ];
  }

  /// Experimental tiers are only offered when the source has enough detail.
  static bool resolutionRelevant(VideoMetadata source, ExportResolution r) {
    if (!r.isExperimental) return true;
    return source.shortEdge >= r.shortEdge * 0.75;
  }
}

/// Space needed for output + safety margin (spec §8).
int requiredFreeBytes(int estimatedOutputBytes) => (estimatedOutputBytes * 1.2).round() + 200 * 1000 * 1000;
