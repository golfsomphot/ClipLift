/// Per-frame statistics computed natively on ≤360p sampled frames (spec §5).
class FrameStats {
  const FrameStats({
    required this.lumaMean,
    required this.lumaP5,
    required this.lumaP95,
    required this.clippedHighlights,
    required this.clippedShadows,
    required this.laplacianVariance,
    required this.noiseSigma,
  });

  /// Luma values are normalized 0..1.
  final double lumaMean;
  final double lumaP5;
  final double lumaP95;

  /// Fraction of pixels ≥ 0.98 / ≤ 0.02.
  final double clippedHighlights;
  final double clippedShadows;

  /// Variance of the 3×3 Laplacian on 8-bit luma (focus proxy).
  final double laplacianVariance;

  /// Immerkær noise sigma estimate on 8-bit luma (flat-region noise proxy).
  final double noiseSigma;

  factory FrameStats.fromMap(Map<String, Object?> m) {
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    return FrameStats(
      lumaMean: d('lumaMean'),
      lumaP5: d('lumaP5'),
      lumaP95: d('lumaP95'),
      clippedHighlights: d('clippedHighlights'),
      clippedShadows: d('clippedShadows'),
      laplacianVariance: d('laplacianVariance'),
      noiseSigma: d('noiseSigma'),
    );
  }
}

class AnalysisResult {
  const AnalysisResult({required this.frames, this.sourceShortEdge});

  final List<FrameStats> frames;
  final int? sourceShortEdge;

  factory AnalysisResult.fromMap(Map<String, Object?> m) {
    final frames = (m['frames'] as List?) ?? const [];
    return AnalysisResult(
      frames: [
        for (final f in frames)
          if (f is Map<String, Object?>) FrameStats.fromMap(f),
      ],
      sourceShortEdge: (m['sourceShortEdge'] as num?)?.toInt(),
    );
  }
}
