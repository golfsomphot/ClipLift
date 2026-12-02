import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/features/video_enhance/domain/enhance_settings.dart';

void main() {
  group('EnhancePreset seeds (spec §5)', () {
    test('Auto HD (TikTok-tuned) values', () {
      const p = EnhancePreset.autoHd;
      expect([p.sharpen, p.denoise, p.clarity, p.contrast, p.saturation, p.exposure], [60, 25, 35, 8, 6, 0]);
    });
    test('Low Light favours denoise and exposure', () {
      const p = EnhancePreset.lowLight;
      expect(p.denoise, greaterThan(p.sharpen));
      expect(p.exposure, 8);
    });
    test('fromId falls back to Natural', () {
      expect(EnhancePreset.fromId('nope'), EnhancePreset.natural);
    });
  });

  group('FilterParams mapping', () {
    test('disabled bypasses all filters', () {
      final s = EnhanceSettings.fromPreset(EnhancePreset.travel).copyWith(enabled: false);
      expect(s.toFilterParams(), FilterParams.identity);
      expect(s.toFilterParams().isIdentity, isTrue);
    });

    test('intensity 0 is neutral (scales relative to neutral)', () {
      final s = EnhanceSettings.fromPreset(EnhancePreset.travel, intensity: 0);
      expect(s.toFilterParams().isIdentity, isTrue);
    });

    test('maximum values stay within physical bounds', () {
      var s = EnhanceSettings.fromPreset(EnhancePreset.natural);
      for (final c in AdjustControl.values) {
        s = s.withControl(c, 1000);
      }
      final f = s.toFilterParams();
      expect(f.sharpen, inInclusiveRange(0, FilterParams.maxSharpen));
      expect(f.denoise, 1);
      expect(f.clarity, 1);
      expect(f.contrast, closeTo(1.2, 1e-9));
      expect(f.saturation, closeTo(1.3, 1e-9));
      expect(f.exposureEv, closeTo(0.5, 1e-9));
    });

    test('minimum values stay within physical bounds', () {
      var s = EnhanceSettings.fromPreset(EnhancePreset.natural);
      for (final c in AdjustControl.values) {
        s = s.withControl(c, -1000);
      }
      final f = s.toFilterParams();
      expect(f.sharpen, 0);
      expect(f.contrast, closeTo(0.8, 1e-9));
      expect(f.saturation, closeTo(0.7, 1e-9));
      expect(f.exposureEv, closeTo(-0.5, 1e-9));
    });

    test('clarity reduces sharpen to avoid double sharpening', () {
      final base = EnhanceSettings.fromPreset(EnhancePreset.natural).withControl(AdjustControl.sharpen, 100);
      final noClarity = base.withControl(AdjustControl.clarity, 0).toFilterParams();
      final withClarity = base.withControl(AdjustControl.clarity, 100).toFilterParams();
      expect(withClarity.sharpen, lessThan(noClarity.sharpen));
    });

    test('half intensity halves the deviation from neutral', () {
      final full = EnhanceSettings.fromPreset(EnhancePreset.travel).toFilterParams();
      final half = EnhanceSettings.fromPreset(EnhancePreset.travel, intensity: 50).toFilterParams();
      expect(half.contrast - 1, closeTo((full.contrast - 1) / 2, 1e-3));
      expect(half.denoise, closeTo(full.denoise / 2, 1e-3));
    });
  });

  group('EnhanceSettings editing', () {
    test('manual change selects Custom and clamps', () {
      final s = EnhanceSettings.fromPreset(EnhancePreset.autoHd).withControl(AdjustControl.contrast, 250);
      expect(s.preset, EnhancePreset.custom);
      expect(s.contrast, 100);
      expect(s.sharpen, EnhancePreset.autoHd.sharpen);
    });

    test('toggle keeps custom values', () {
      final s = EnhanceSettings.fromPreset(EnhancePreset.autoHd).withControl(AdjustControl.sharpen, 77);
      final off = s.copyWith(enabled: false);
      expect(off.sharpen, 77);
      expect(off.copyWith(enabled: true), s);
    });
  });
}
