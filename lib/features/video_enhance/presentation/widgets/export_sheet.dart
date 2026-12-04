import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme.dart';
import '../../../../core/utils/format.dart';
import '../../application/session_controller.dart';
import '../../domain/export_settings.dart';
import '../../domain/video_asset.dart';

/// CapCut-style export panel opened from the "1080P ▾" button.
/// Changes apply immediately. Returns `true` when the user tapped Export.
Future<bool?> showExportSheet(BuildContext context) => showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: false,
      backgroundColor: AppColors.bg,
      shape: const RoundedRectangleBorder(),
      builder: (_) => const ExportSheet(),
    );

String resolutionLabel(AppLocalizations l, ExportResolution r) => switch (r) {
      ExportResolution.p480 => '480P',
      ExportResolution.p720 => '720P',
      ExportResolution.p1080 => '1080P',
      ExportResolution.p1440 => '2K',
      ExportResolution.p2160 => '4K',
      ExportResolution.original => l.original,
    };

/// Resolution stops (CapCut order) and whether each is selectable for
/// [source]: 2K/4K only when the encoder supports them and the source has
/// enough detail.
const resolutionStops = [
  ExportResolution.p480,
  ExportResolution.p720,
  ExportResolution.p1080,
  ExportResolution.p1440,
  ExportResolution.p2160,
];

bool resolutionAvailable(VideoMetadata source, ExportCapabilities? caps, ExportSettings s, ExportResolution r) {
  if (!ExportCapabilities.resolutionRelevant(source, r)) return false;
  if (!r.isExperimental) return true;
  return caps != null && caps.supports(computeOutputSize(source, r, s.aspectMode), s.outputFps(source));
}

/// Frame-rate stop that represents the source cadence ("original").
int sourceFpsStop(VideoMetadata source) {
  final src = source.nominalFps ?? 30;
  return fpsStops.reduce((a, b) => (a - src).abs() <= (b - src).abs() ? a : b);
}

/// Bitrate stops in Mbps (CapCut layout).
const bitrateStopsMbps = [5, 10, 20, 50, 100];

double _bitrateToPosition(double mbps) {
  const s = bitrateStopsMbps;
  if (mbps <= s.first) return 0;
  for (var i = 0; i < s.length - 1; i++) {
    if (mbps <= s[i + 1]) {
      final t = (math.log(mbps) - math.log(s[i])) / (math.log(s[i + 1]) - math.log(s[i]));
      return i + t;
    }
  }
  return (s.length - 1).toDouble();
}

double _positionToBitrate(double pos) {
  const s = bitrateStopsMbps;
  final i = pos.floor().clamp(0, s.length - 2);
  final t = (pos - i).clamp(0.0, 1.0);
  return math.exp(math.log(s[i]) + t * (math.log(s[i + 1]) - math.log(s[i])));
}

class ExportSheet extends ConsumerWidget {
  const ExportSheet({super.key});

  Future<void> _selectAspect(BuildContext context, WidgetRef ref, ExportSettings s, AspectMode mode) async {
    final ctl = ref.read(sessionControllerProvider.notifier);
    if (mode == AspectMode.crop916 && !s.cropConfirmed) {
      final l = AppLocalizations.of(context);
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.cropConfirmTitle),
          content: Text(l.cropConfirmBody),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.cancel)),
            TextButton(onPressed: () => Navigator.pop(context, true), child: Text(l.crop)),
          ],
        ),
      );
      if (ok != true) return;
      ctl.updateExportSettings(s.copyWith(aspectMode: mode, cropConfirmed: true, preset: () => null));
      return;
    }
    ctl.updateExportSettings(s.copyWith(
      aspectMode: mode,
      cropConfirmed: mode == AspectMode.crop916 ? s.cropConfirmed : false,
      preset: () => null,
    ));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final session = ref.watch(sessionControllerProvider);
    final ctl = ref.read(sessionControllerProvider.notifier);
    final source = session.source!;
    final s = session.exportSettings;
    final caps = session.capabilities;
    final size = s.outputSize(source);
    final fps = s.outputFps(source);
    final estimate = s.estimatedBytes(source);
    final free = caps?.freeDiskBytes;
    final needed = requiredFreeBytes(estimate);
    final lowSpace = free != null && free < needed;
    final supported = caps == null || caps.supportedKeys.isEmpty || caps.supports(size, fps);
    final recommendedMbps = (recommendedBitrate(size, fps, QualityPreset.recommended) / 1e6).round();
    final bounds = customBitrateBounds(size, fps);
    final currentMbps = s.videoBitrate(source) / 1e6;

    void update(ExportSettings next) => ctl.updateExportSettings(next.copyWith(preset: () => null));

    // Resolution
    final resEnabled = [for (final r in resolutionStops) resolutionAvailable(source, caps, s, r)];
    final resIndex = math.max(
        0, resolutionStops.indexOf(s.resolution == ExportResolution.original ? ExportResolution.p1080 : s.resolution));

    // Frame rate
    final srcStop = sourceFpsStop(source);
    final fpsEnabled = [for (final f in fpsStops) f == srcStop || fpsChoices(source).contains(f)];
    final fpsIndex = fpsStops.indexOf(s.targetFps ?? srcStop).clamp(0, fpsStops.length - 1);

    final warning = theme.textTheme.bodyMedium?.copyWith(color: AppColors.error);

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.92,
      child: Column(
        children: [
          // Header: tab · quality pill (closes) · Export
          SizedBox(
            height: 64,
            child: Row(
              children: [
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(l.videoTab, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 4),
                      Container(width: 36, height: 3, color: AppColors.textPrimary),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Flexible(
                  child: Material(
                    color: AppColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(AppRadius.button),
                    child: InkWell(
                      key: const Key('qualityDoneButton'),
                      borderRadius: BorderRadius.circular(AppRadius.button),
                      onTap: () => Navigator.pop(context, false),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.xs, AppSpace.sm),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: Text(outputResolutionShort(source, s),
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                              ),
                              const Icon(Icons.arrow_drop_up, color: AppColors.textPrimary),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                FilledButton(
                  key: const Key('sheetExportButton'),
                  style: FilledButton.styleFrom(minimumSize: const Size(72, 48)),
                  onPressed: lowSpace || !supported || session.hdrBlocked ? null : () => Navigator.pop(context, true),
                  child: FittedBox(fit: BoxFit.scaleDown, child: Text(l.export, maxLines: 1)),
                ),
                const SizedBox(width: AppSpace.md),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              key: const Key('exportSheetList'),
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.lg),
              children: [
                if (session.hdrBlocked)
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      key: const Key('hdrExportWarning'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(AppSpace.md),
                      margin: const EdgeInsets.only(bottom: AppSpace.lg),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceRaised,
                        border: Border.all(color: AppColors.error),
                        borderRadius: BorderRadius.circular(AppRadius.button),
                      ),
                      child: Text(l.errHdrUnsupported, style: warning),
                    ),
                  ),
                if (source.isHdr && !session.hdrBlocked && s.colorMode == 'sdr')
                  Semantics(
                    liveRegion: true,
                    child: Container(
                      key: const Key('hdrToSdrNotice'),
                      width: double.infinity,
                      padding: const EdgeInsets.all(AppSpace.md),
                      margin: const EdgeInsets.only(bottom: AppSpace.lg),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(AppRadius.button),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.hdr_on_outlined, color: AppColors.textPrimary),
                          const SizedBox(width: AppSpace.md),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l.hdrConversionTitle, style: theme.textTheme.titleMedium),
                                const SizedBox(height: AppSpace.xs),
                                Text(l.hdrNotice, style: theme.textTheme.bodySmall),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Auto enhance toggle (our own, on-device; no AI claims).
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(l.exportAutoEnhanceTitle, style: theme.textTheme.titleMedium?.copyWith(fontSize: 18)),
                          const SizedBox(height: AppSpace.xs),
                          Text(l.exportAutoEnhanceBody, style: theme.textTheme.bodySmall?.copyWith(fontSize: 13)),
                        ],
                      ),
                    ),
                    Switch(
                      key: const Key('exportEnhanceSwitch'),
                      value: session.enhance.enabled,
                      onChanged: ctl.setEnabled,
                    ),
                  ],
                ),
                _StopSlider(
                  key: const Key('resolutionSlider'),
                  title: l.resolution,
                  hint: l.resolutionHint,
                  labels: [for (final r in resolutionStops) resolutionLabel(l, r)],
                  enabled: resEnabled,
                  index: resIndex,
                  onChanged: (i) => update(s.copyWith(resolution: resolutionStops[i])),
                ),
                _StopSlider(
                  key: const Key('fpsSlider'),
                  title: l.frameRate,
                  hint: l.frameRateSourceHint(formatFps(source.nominalFps)),
                  labels: [for (final f in fpsStops) '$f'],
                  enabled: fpsEnabled,
                  index: fpsIndex,
                  onChanged: (i) => update(s.copyWith(targetFps: () => fpsStops[i] == srcStop ? null : fpsStops[i])),
                ),
                if (!fpsEnabled.last)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.sm),
                    child: Text(
                      l.fpsAboveSourceNote(formatFps(source.nominalFps)),
                      key: const Key('fpsAboveSourceNote'),
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 13),
                    ),
                  ),
                // Bitrate (Mbps), continuous over log-spaced stops.
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.xl),
                  child: Row(
                    children: [
                      Expanded(child: Text(l.bitrateTitle, style: theme.textTheme.titleMedium?.copyWith(fontSize: 18))),
                      Flexible(
                        child: Text(
                          l.bitrateRecommended('$recommendedMbps'),
                          textAlign: TextAlign.end,
                          style: theme.textTheme.bodySmall?.copyWith(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
                Slider(
                  key: const Key('bitrateSlider'),
                  min: 0,
                  max: (bitrateStopsMbps.length - 1).toDouble(),
                  value: _bitrateToPosition(currentMbps).clamp(0, (bitrateStopsMbps.length - 1).toDouble()),
                  label: l.bitrateValue(currentMbps.toStringAsFixed(currentMbps < 10 ? 1 : 0)),
                  semanticFormatterCallback: (v) => l.bitrateValue(_positionToBitrate(v).round().toString()),
                  onChanged: (v) {
                    final bps = (_positionToBitrate(v) * 1e6).round().clamp(bounds.min, bounds.max);
                    update(s.copyWith(quality: QualityPreset.custom, customBitrate: () => bps));
                  },
                ),
                _StopLabels(labels: [for (final m in bitrateStopsMbps) '$m'], enabled: List.filled(5, true), index: -1),
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.xs),
                  child: Text(
                    l.bitrateValue(currentMbps.toStringAsFixed(currentMbps < 10 ? 1 : 0)),
                    style: theme.textTheme.bodySmall,
                  ),
                ),
                // Aspect ratio
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.xl, bottom: AppSpace.sm),
                  child: Text(l.aspectRatio, style: theme.textTheme.titleMedium?.copyWith(fontSize: 18)),
                ),
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: [
                    for (final a in AspectMode.values)
                      ChoiceChip(
                        label: Text(switch (a) {
                          AspectMode.original => l.original,
                          AspectMode.fit916 => l.aspectFit,
                          AspectMode.crop916 => l.aspectCrop,
                        }),
                        selected: s.aspectMode == a,
                        labelStyle: TextStyle(color: s.aspectMode == a ? AppColors.onPrimary : AppColors.textPrimary),
                        onSelected: (_) => _selectAspect(context, ref, s, a),
                      ),
                  ],
                ),
                if (!source.audioPresent)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.md),
                    child: Text(l.noAudio, style: theme.textTheme.bodySmall),
                  ),
                if (lowSpace)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.md),
                    child: Text(l.storageWarning(formatBytes(l, needed), formatBytes(l, free)), style: warning),
                  ),
                if (!supported)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.md),
                    child: Text(l.errEncoderUnavailable, style: warning),
                  ),
                const SizedBox(height: AppSpace.xl),
                const Divider(),
                const SizedBox(height: AppSpace.md),
                Text(
                  '${l.estimatedFileSize(formatBytes(l, estimate))} · MP4 H.264 ${size.width}×${size.height}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Discrete slider showing every stop; disabled stops are greyed and the
/// thumb cannot move onto them.
class _StopSlider extends StatelessWidget {
  const _StopSlider({
    super.key,
    required this.title,
    required this.hint,
    required this.labels,
    required this.enabled,
    required this.index,
    required this.onChanged,
  });

  final String title;
  final String hint;
  final List<String> labels;
  final List<bool> enabled;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final maxEnabled = enabled.lastIndexWhere((e) => e);
    final minEnabled = enabled.indexWhere((e) => e);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: theme.textTheme.titleMedium?.copyWith(fontSize: 18))),
              Flexible(
                child: Text(hint, textAlign: TextAlign.end, style: theme.textTheme.bodySmall?.copyWith(fontSize: 13)),
              ),
            ],
          ),
          Slider(
            min: 0,
            max: (labels.length - 1).toDouble(),
            divisions: labels.length - 1,
            value: index.toDouble(),
            label: labels[index],
            semanticFormatterCallback: (v) => labels[v.round()],
            onChanged: (v) {
              var i = v.round().clamp(minEnabled < 0 ? 0 : minEnabled, maxEnabled < 0 ? 0 : maxEnabled);
              if (!enabled[i]) return;
              if (i != index) onChanged(i);
            },
          ),
          _StopLabels(labels: labels, enabled: enabled, index: index),
        ],
      ),
    );
  }
}

class _StopLabels extends StatelessWidget {
  const _StopLabels({required this.labels, required this.enabled, required this.index});
  final List<String> labels;
  final List<bool> enabled;
  final int index;

  @override
  Widget build(BuildContext context) {
    // Slider track has ~24 px horizontal padding on each side.
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Text(
                labels[i],
                textAlign: i == 0 ? TextAlign.start : (i == labels.length - 1 ? TextAlign.end : TextAlign.center),
                maxLines: 1,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: i == index ? FontWeight.w600 : FontWeight.w400,
                  color:
                      !enabled[i] ? AppColors.divider : (i == index ? AppColors.textPrimary : AppColors.textSecondary),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Short label for the top-bar button, from the actual output size (e.g. "1080P").
String outputResolutionShort(VideoMetadata source, ExportSettings s) {
  final size = s.outputSize(source);
  final shortEdge = size.width < size.height ? size.width : size.height;
  return switch (shortEdge) {
    2160 => '4K',
    1440 => '2K',
    _ => '${shortEdge}P',
  };
}

/// Long label "1080P · 30fps" (accessibility).
String outputIndicator(AppLocalizations l, VideoMetadata source, ExportSettings s) =>
    l.outputIndicator(outputResolutionShort(source, s), formatFps(s.outputFps(source)));
