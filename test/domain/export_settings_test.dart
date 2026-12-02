import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/features/video_enhance/domain/export_settings.dart';
import 'package:cliplift/features/video_enhance/domain/video_asset.dart';

VideoMetadata meta(int w, int h, {int rotation = 0, double fps = 30, int durationMs = 60000, bool audio = true}) =>
    VideoMetadata(
      localPath: '/x',
      width: w,
      height: h,
      displayRotation: rotation,
      durationMs: durationMs,
      nominalFps: fps,
      audioPresent: audio,
    );

void main() {
  group('computeOutputSize (spec §4.4)', () {
    test('9:16 source → 1080×1920', () {
      expect(computeOutputSize(meta(720, 1280), ExportResolution.p1080, AspectMode.original),
          const OutputSize(1080, 1920));
    });
    test('16:9 source → 1920×1080', () {
      expect(computeOutputSize(meta(3840, 2160), ExportResolution.p1080, AspectMode.original),
          const OutputSize(1920, 1080));
    });
    test('rotated metadata uses display orientation', () {
      expect(computeOutputSize(meta(1920, 1080, rotation: 90), ExportResolution.p1080, AspectMode.original),
          const OutputSize(1080, 1920));
    });
    test('4:3 fits within long/short limits without distortion', () {
      final s = computeOutputSize(meta(640, 480), ExportResolution.p1080, AspectMode.original);
      expect(s, const OutputSize(1440, 1080));
    });
    test('odd ratios round to even dimensions', () {
      final s = computeOutputSize(meta(1001, 777), ExportResolution.p720, AspectMode.original);
      expect(s.width.isEven && s.height.isEven, isTrue);
      expect(s.width / s.height, closeTo(1001 / 777, 0.01));
    });
    test('720p tier', () {
      expect(
          computeOutputSize(meta(1080, 1920), ExportResolution.p720, AspectMode.original), const OutputSize(720, 1280));
    });
    test('original keeps (even) source size', () {
      expect(computeOutputSize(meta(1279, 721), ExportResolution.original, AspectMode.original),
          const OutputSize(1280, 722));
    });
    test('9:16 fit/crop from landscape', () {
      expect(
          computeOutputSize(meta(1920, 1080), ExportResolution.p1080, AspectMode.fit916), const OutputSize(1080, 1920));
      expect(computeOutputSize(meta(1920, 1080), ExportResolution.p1080, AspectMode.crop916),
          const OutputSize(1080, 1920));
    });
    test('4K tier', () {
      expect(computeOutputSize(meta(3840, 2160), ExportResolution.p2160, AspectMode.original),
          const OutputSize(3840, 2160));
    });
  });

  group('bitrate & size estimate (spec §8)', () {
    test('60 s × (15 + 0.192) Mbps ≈ 114 MB', () {
      final bytes = estimateSizeBytes(durationMs: 60000, videoBitrate: 15000000, audioBitrate: 192000);
      expect(bytes / 1e6, closeTo(113.94, 0.01));
    });
    test('quality tiers', () {
      expect(bitrateRange(const OutputSize(1080, 1920), 30), (low: 12000000, high: 15000000));
      expect(bitrateRange(const OutputSize(1080, 1920), 60), (low: 18000000, high: 24000000));
      expect(bitrateRange(const OutputSize(720, 1280), 30), (low: 5000000, high: 8000000));
      expect(bitrateRange(const OutputSize(3840, 2160), 30), (low: 35000000, high: 50000000));
    });
    test('default TikTok HD uses high quality', () {
      const s = ExportSettings.tiktokHd;
      expect(s.videoBitrate(meta(1080, 1920)), 15000000);
      expect(s.estimatedBytes(meta(1080, 1920, durationMs: 60000)),
          estimateSizeBytes(durationMs: 60000, videoBitrate: 15000000, audioBitrate: 192000));
    });
    test('silent source excludes audio from estimate', () {
      expect(ExportSettings.tiktokHd.estimatedBytes(meta(1080, 1920, audio: false)),
          estimateSizeBytes(durationMs: 60000, videoBitrate: 15000000, audioBitrate: 0));
    });
    test('custom bitrate is clamped to capability bounds', () {
      const s = ExportSettings(quality: QualityPreset.custom, customBitrate: 999000000);
      final bounds = customBitrateBounds(const OutputSize(1080, 1920), 30);
      expect(s.videoBitrate(meta(1080, 1920)), bounds.max);
      const low = ExportSettings(quality: QualityPreset.custom, customBitrate: 1);
      expect(low.videoBitrate(meta(1080, 1920)), bounds.min);
    });
    test('free space requirement includes margin', () {
      expect(requiredFreeBytes(100000000), greaterThan(100000000));
    });
  });

  group('frame rate policy', () {
    test('60 FPS disabled below 60 FPS source (no interpolation)', () {
      expect(canOffer60(meta(1080, 1920, fps: 30)), isFalse);
      expect(canOffer60(meta(1080, 1920, fps: 59.94)), isTrue);
      final s = const ExportSettings(targetFps: 60).normalizedFor(meta(1080, 1920, fps: 30));
      expect(s.targetFps, isNull);
    });
    test('30 FPS downsample only when meaningful', () {
      expect(canOffer30(meta(1080, 1920, fps: 30)), isFalse);
      expect(canOffer30(meta(1080, 1920, fps: 60)), isTrue);
    });
    test('effective fps never exceeds source', () {
      expect(effectiveFps(meta(1080, 1920, fps: 24), 30), 24);
      expect(effectiveFps(meta(1080, 1920, fps: 60), 30), 30);
      expect(effectiveFps(meta(1080, 1920, fps: 60), null), 60);
    });
  });

  group('CapCut-style stops', () {
    test('fps choices stay below the source, original last', () {
      expect(fpsChoices(meta(1080, 1920, fps: 30)), [24, 25, null]);
      expect(fpsChoices(meta(1080, 1920, fps: 60)), [24, 25, 30, 50, null]);
      expect(fpsChoices(meta(1080, 1920, fps: 24)), [null]);
    });
    test('fps at or above the source normalizes to original', () {
      expect(const ExportSettings(targetFps: 30).normalizedFor(meta(1080, 1920, fps: 30)).targetFps, isNull);
      expect(const ExportSettings(targetFps: 25).normalizedFor(meta(1080, 1920, fps: 30)).targetFps, 25);
    });
    test('code rate low < recommended < high, high capped', () {
      const size = OutputSize(1080, 1920);
      final low = recommendedBitrate(size, 30, QualityPreset.low);
      final rec = recommendedBitrate(size, 30, QualityPreset.recommended);
      final high = recommendedBitrate(size, 30, QualityPreset.high);
      expect(low, 12000000);
      expect(rec, 15000000);
      expect(high, 21000000);
      expect(high, lessThanOrEqualTo(customBitrateBounds(size, 30).max));
    });
  });

  group('capabilities', () {
    test('HDR stays unavailable until the complete pipeline is verified', () {
      final source = VideoMetadata.fromMap({
        'localPath': '/x',
        'width': 1080,
        'height': 1920,
        'durationMs': 25000,
        'isHdr': true,
        'hdrType': 'hlg',
        'codecProfile': 'main10',
        'bitDepth': 10,
        'colorRange': 'limited',
      });
      expect(source.bitDepth, 10);
      expect(source.hdrType, 'hlg');
      expect(source.codecProfile, 'main10');
      expect(source.toMap()['colorRange'], 'limited');
      const candidateOnly = ExportCapabilities(supportedKeys: {}, hdrEncoderCandidate: true);
      expect(candidateOnly.canExportHdr(source), isFalse);
      const complete = ExportCapabilities(
        supportedKeys: {},
        hdrEncoderCandidate: true,
        hdrPipelineReady: true,
      );
      expect(complete.canExportHdr(source), isTrue);
      expect(complete.canExportHdr(meta(1080, 1920)), isFalse);
    });
    test('HDR preset uses HEVC HLG and 20 Mbps at 1080p', () {
      const settings = ExportSettings.tiktokHdrUltra;
      expect(settings.outputCodec, 'hevc');
      expect(settings.colorMode, 'hlg');
      expect(settings.videoBitrate(meta(1080, 1920)), 20000000);
      expect(settings.copyWith(colorMode: 'sdr'), isNot(settings));
    });
    test('supports() matches candidate keys', () {
      const caps = ExportCapabilities(supportedKeys: {'1080x1920@30'});
      expect(caps.supports(const OutputSize(1080, 1920), 30), isTrue);
      expect(caps.supports(const OutputSize(2160, 3840), 30), isFalse);
    });
    test('experimental tiers need enough source detail', () {
      expect(ExportCapabilities.resolutionRelevant(meta(1280, 720), ExportResolution.p2160), isFalse);
      expect(ExportCapabilities.resolutionRelevant(meta(3840, 2160), ExportResolution.p2160), isTrue);
      expect(ExportCapabilities.resolutionRelevant(meta(640, 360), ExportResolution.p1080), isTrue);
    });
    test('candidates include the default output', () {
      final c = ExportCapabilities.candidatesFor(meta(1080, 1920));
      expect(c.any((e) => e.size == const OutputSize(1080, 1920) && e.fps == 30), isTrue);
    });
  });
}
