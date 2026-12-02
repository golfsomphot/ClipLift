import '../domain/analysis.dart';
import '../domain/enhance_settings.dart';

enum AnalysisReason {
  /// Analysis failed or produced no usable frames → conservative Natural.
  unavailable,
  lowLight,
  noisy,
  alreadySharp,
  soft,
  standard,
}

class PresetDecision {
  const PresetDecision(this.preset, this.reason);
  final EnhancePreset preset;
  final AnalysisReason reason;

  bool get isFallback => reason == AnalysisReason.unavailable;
}

/// Chooses one stable preset per clip from sampled frame statistics.
///
/// Thresholds are initial heuristics and must be calibrated against the
/// fixture corpus (spec §5, §10); they are deliberately conservative.
class PresetAnalyzer {
  const PresetAnalyzer({
    this.darkMeanThreshold = 0.28,
    this.darkP95Threshold = 0.55,
    this.noisySigmaThreshold = 5.0,
    this.sharpLaplacianThreshold = 900,
    this.softLaplacianThreshold = 120,
  });

  final double darkMeanThreshold;
  final double darkP95Threshold;
  final double noisySigmaThreshold;
  final double sharpLaplacianThreshold;
  final double softLaplacianThreshold;

  PresetDecision decide(AnalysisResult? result) {
    if (result == null || result.frames.isEmpty) {
      return const PresetDecision(EnhancePreset.natural, AnalysisReason.unavailable);
    }
    final frames = result.frames;
    final mean = _median(frames.map((f) => f.lumaMean));
    final p95 = _median(frames.map((f) => f.lumaP95));
    final noise = _median(frames.map((f) => f.noiseSigma));
    final lap = _median(frames.map((f) => f.laplacianVariance));

    if ([mean, p95, noise, lap].any((v) => v.isNaN || v.isInfinite)) {
      return const PresetDecision(EnhancePreset.natural, AnalysisReason.unavailable);
    }

    if (mean < darkMeanThreshold || (p95 < darkP95Threshold && noise >= noisySigmaThreshold * 0.6)) {
      return const PresetDecision(EnhancePreset.lowLight, AnalysisReason.lowLight);
    }
    if (noise >= noisySigmaThreshold) {
      // High noise in decent light: restrained sharpening.
      return const PresetDecision(EnhancePreset.natural, AnalysisReason.noisy);
    }
    if (lap >= sharpLaplacianThreshold) {
      return const PresetDecision(EnhancePreset.natural, AnalysisReason.alreadySharp);
    }
    if (lap < softLaplacianThreshold) {
      return const PresetDecision(EnhancePreset.autoHd, AnalysisReason.soft);
    }
    return const PresetDecision(EnhancePreset.autoHd, AnalysisReason.standard);
  }

  static double _median(Iterable<double> values) {
    final list = values.toList()..sort();
    if (list.isEmpty) return double.nan;
    final mid = list.length ~/ 2;
    return list.length.isOdd ? list[mid] : (list[mid - 1] + list[mid]) / 2;
  }
}
