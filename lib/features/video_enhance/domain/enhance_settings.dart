/// Enhancement presets and normalized UI parameters (spec §4.3, §5).
///
/// UI values are normalized controls, not filter units. [FilterParams] is the
/// single source of truth for the bounded physical mapping that both native
/// pipelines (iOS Core Image, Android GLSL) consume, so preview and export use
/// identical numbers.
library;

enum EnhancePreset {
  autoHd('auto_hd', sharpen: 60, denoise: 25, clarity: 35, contrast: 8, saturation: 6, exposure: 0),
  natural('natural', sharpen: 35, denoise: 15, clarity: 15, contrast: 4, saturation: 4, exposure: 0),
  travel('travel', sharpen: 60, denoise: 20, clarity: 40, contrast: 12, saturation: 14, exposure: 0),
  portrait('portrait', sharpen: 30, denoise: 25, clarity: 10, contrast: 3, saturation: 3, exposure: 0),
  lowLight('low_light', sharpen: 30, denoise: 50, clarity: 15, contrast: 3, saturation: 2, exposure: 8),
  ultraSharp('ultra_sharp', sharpen: 90, denoise: 25, clarity: 50, contrast: 10, saturation: 6, exposure: 0),
  custom('custom', sharpen: 0, denoise: 0, clarity: 0, contrast: 0, saturation: 0, exposure: 0);

  const EnhancePreset(
    this.id, {
    required this.sharpen,
    required this.denoise,
    required this.clarity,
    required this.contrast,
    required this.saturation,
    required this.exposure,
  });

  final String id;
  final int sharpen;
  final int denoise;
  final int clarity;
  final int contrast;
  final int saturation;
  final int exposure;

  /// Presets shown in the strip; Ultra Sharp is advanced/opt-in so it is last.
  static const selectable = [autoHd, natural, travel, portrait, lowLight, ultraSharp];

  static EnhancePreset fromId(String? id) => values.firstWhere((p) => p.id == id, orElse: () => natural);
}

enum AdjustControl {
  sharpen(0, 100),
  denoise(0, 100),
  clarity(0, 100),
  contrast(-100, 100),
  saturation(-100, 100),
  exposure(-100, 100);

  const AdjustControl(this.min, this.max);
  final int min;
  final int max;
}

class EnhanceSettings {
  const EnhanceSettings({
    required this.presetId,
    this.enabled = true,
    this.intensity = 100,
    this.sharpen = 0,
    this.denoise = 0,
    this.clarity = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.exposure = 0,
  });

  factory EnhanceSettings.fromPreset(EnhancePreset preset, {int intensity = 100, bool enabled = true}) =>
      EnhanceSettings(
        presetId: preset.id,
        enabled: enabled,
        intensity: intensity.clamp(0, 100),
        sharpen: preset.sharpen,
        denoise: preset.denoise,
        clarity: preset.clarity,
        contrast: preset.contrast,
        saturation: preset.saturation,
        exposure: preset.exposure,
      );

  static const neutral = EnhanceSettings(presetId: 'custom');

  final String presetId;
  final bool enabled;

  /// 0..100. Scales every adjustment relative to neutral.
  final int intensity;
  final int sharpen;
  final int denoise;
  final int clarity;
  final int contrast;
  final int saturation;
  final int exposure;

  EnhancePreset get preset => EnhancePreset.fromId(presetId);

  int valueOf(AdjustControl c) => switch (c) {
        AdjustControl.sharpen => sharpen,
        AdjustControl.denoise => denoise,
        AdjustControl.clarity => clarity,
        AdjustControl.contrast => contrast,
        AdjustControl.saturation => saturation,
        AdjustControl.exposure => exposure,
      };

  /// Manual change: clamps to the control range and switches to Custom.
  EnhanceSettings withControl(AdjustControl c, int value) {
    final v = value.clamp(c.min, c.max);
    return EnhanceSettings(
      presetId: EnhancePreset.custom.id,
      enabled: enabled,
      intensity: intensity,
      sharpen: c == AdjustControl.sharpen ? v : sharpen,
      denoise: c == AdjustControl.denoise ? v : denoise,
      clarity: c == AdjustControl.clarity ? v : clarity,
      contrast: c == AdjustControl.contrast ? v : contrast,
      saturation: c == AdjustControl.saturation ? v : saturation,
      exposure: c == AdjustControl.exposure ? v : exposure,
    );
  }

  EnhanceSettings copyWith({bool? enabled, int? intensity}) => EnhanceSettings(
        presetId: presetId,
        enabled: enabled ?? this.enabled,
        intensity: (intensity ?? this.intensity).clamp(0, 100),
        sharpen: sharpen,
        denoise: denoise,
        clarity: clarity,
        contrast: contrast,
        saturation: saturation,
        exposure: exposure,
      );

  FilterParams toFilterParams() => FilterParams.fromSettings(this);

  Map<String, Object?> toMap() => {
        'presetId': presetId,
        'enabled': enabled,
        'intensity': intensity,
        'sharpen': sharpen,
        'denoise': denoise,
        'clarity': clarity,
        'contrast': contrast,
        'saturation': saturation,
        'exposure': exposure,
      };

  @override
  bool operator ==(Object other) =>
      other is EnhanceSettings &&
      other.presetId == presetId &&
      other.enabled == enabled &&
      other.intensity == intensity &&
      other.sharpen == sharpen &&
      other.denoise == denoise &&
      other.clarity == clarity &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.exposure == exposure;

  @override
  int get hashCode =>
      Object.hash(presetId, enabled, intensity, sharpen, denoise, clarity, contrast, saturation, exposure);
}

/// Bounded physical filter parameters sent to native code.
///
/// * sharpen: 0..1.5 (luminance sharpen amount; tuned strong so detail
///   survives TikTok/Reels recompression)
/// * denoise: 0..1 (algorithm-specific strength, mapped per platform)
/// * clarity: 0..1 (large-radius local contrast)
/// * contrast: multiplier 0.8..1.2
/// * saturation: multiplier 0.7..1.3
/// * exposureEv: -0.5..+0.5 EV
class FilterParams {
  const FilterParams({
    this.sharpen = 0,
    this.denoise = 0,
    this.clarity = 0,
    this.contrast = 1,
    this.saturation = 1,
    this.exposureEv = 0,
  });

  static const identity = FilterParams();

  static const maxSharpen = 1.5;
  static const contrastRange = 0.2;
  static const saturationRange = 0.3;
  static const maxExposureEv = 0.5;

  factory FilterParams.fromSettings(EnhanceSettings s) {
    if (!s.enabled) return identity;
    final k = s.intensity.clamp(0, 100) / 100.0;
    double unit(int v) => (v.clamp(0, 100) / 100.0) * k;
    double signed(int v) => (v.clamp(-100, 100) / 100.0) * k;

    final clarity = unit(s.clarity);
    // Avoid double sharpening: clarity already adds edge contrast.
    final sharpen = (unit(s.sharpen) * maxSharpen * (1 - 0.2 * clarity)).clamp(0.0, maxSharpen);
    return FilterParams(
      sharpen: _round(sharpen),
      denoise: _round(unit(s.denoise)),
      clarity: _round(clarity),
      contrast: _round(1 + contrastRange * signed(s.contrast)),
      saturation: _round(1 + saturationRange * signed(s.saturation)),
      exposureEv: _round(maxExposureEv * signed(s.exposure)),
    );
  }

  final double sharpen;
  final double denoise;
  final double clarity;
  final double contrast;
  final double saturation;
  final double exposureEv;

  bool get isIdentity =>
      sharpen == 0 && denoise == 0 && clarity == 0 && contrast == 1 && saturation == 1 && exposureEv == 0;

  static double _round(double v) => (v * 10000).roundToDouble() / 10000;

  Map<String, Object?> toMap() => {
        'sharpen': sharpen,
        'denoise': denoise,
        'clarity': clarity,
        'contrast': contrast,
        'saturation': saturation,
        'exposureEv': exposureEv,
      };

  @override
  bool operator ==(Object other) =>
      other is FilterParams &&
      other.sharpen == sharpen &&
      other.denoise == denoise &&
      other.clarity == clarity &&
      other.contrast == contrast &&
      other.saturation == saturation &&
      other.exposureEv == exposureEv;

  @override
  int get hashCode => Object.hash(sharpen, denoise, clarity, contrast, saturation, exposureEv);

  @override
  String toString() => 'FilterParams(${toMap()})';
}
