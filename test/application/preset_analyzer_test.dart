import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/features/video_enhance/application/preset_analyzer.dart';
import 'package:cliplift/features/video_enhance/domain/analysis.dart';
import 'package:cliplift/features/video_enhance/domain/enhance_settings.dart';

FrameStats f({double mean = 0.5, double p95 = 0.9, double noise = 2, double lap = 300}) => FrameStats(
      lumaMean: mean,
      lumaP5: 0.05,
      lumaP95: p95,
      clippedHighlights: 0,
      clippedShadows: 0,
      laplacianVariance: lap,
      noiseSigma: noise,
    );

void main() {
  const analyzer = PresetAnalyzer();

  test('no analysis → Natural fallback with notice', () {
    final d = analyzer.decide(null);
    expect(d.preset, EnhancePreset.natural);
    expect(d.isFallback, isTrue);
    expect(analyzer.decide(const AnalysisResult(frames: [])).isFallback, isTrue);
  });

  test('dark clip → Low Light', () {
    final d = analyzer.decide(AnalysisResult(frames: [f(mean: 0.15, p95: 0.4, noise: 6)]));
    expect(d.preset, EnhancePreset.lowLight);
  });

  test('noisy daylight → restrained Natural', () {
    final d = analyzer.decide(AnalysisResult(frames: [f(noise: 8)]));
    expect(d.preset, EnhancePreset.natural);
    expect(d.reason, AnalysisReason.noisy);
  });

  test('already sharp → minimal adjustment', () {
    expect(analyzer.decide(AnalysisResult(frames: [f(lap: 2000)])).reason, AnalysisReason.alreadySharp);
  });

  test('soft or standard daylight → Auto HD', () {
    expect(analyzer.decide(AnalysisResult(frames: [f(lap: 50)])).preset, EnhancePreset.autoHd);
    expect(analyzer.decide(AnalysisResult(frames: [f()])).preset, EnhancePreset.autoHd);
  });

  test('uses the median so one outlier frame does not flip the decision', () {
    final d = analyzer.decide(AnalysisResult(frames: [f(), f(), f(mean: 0.05)]));
    expect(d.preset, EnhancePreset.autoHd);
  });

  test('NaN statistics fall back to Natural', () {
    expect(analyzer.decide(AnalysisResult(frames: [f(lap: double.nan)])).isFallback, isTrue);
  });
}
