import 'package:flutter_gen/gen_l10n/app_localizations.dart';

import '../errors/engine_error.dart';

String formatDuration(int ms) {
  final totalSeconds = (ms / 1000).floor();
  final m = totalSeconds ~/ 60;
  final s = totalSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

/// Decimal megabytes, as used by the size estimate (spec §8).
String formatMegabytes(int bytes) {
  final mb = bytes / 1000000;
  if (mb >= 100) return mb.round().toString();
  if (mb >= 10) return mb.toStringAsFixed(0);
  return mb.toStringAsFixed(1);
}

String formatBytes(AppLocalizations l, int bytes) {
  if (bytes >= 1000000000) return '${(bytes / 1000000000).toStringAsFixed(1)} GB';
  return l.sizeMb(formatMegabytes(bytes));
}

String formatFps(double? fps) {
  if (fps == null || fps <= 0) return '–';
  final rounded = fps.roundToDouble();
  return (fps - rounded).abs() < 0.05 ? rounded.toInt().toString() : fps.toStringAsFixed(2);
}

String errorMessage(AppLocalizations l, EngineException e) => switch (e.code) {
      EngineErrorCode.unsupportedCodec => l.errUnsupportedCodec,
      EngineErrorCode.durationLimit =>
        l.errDurationLimit((((e.details?['maxMs'] as int?) ?? 180000) ~/ 1000).toString()),
      EngineErrorCode.invalidMedia => l.errInvalidMedia,
      EngineErrorCode.hdrUnsupported => l.errHdrUnsupported,
      EngineErrorCode.hdrExportValidationFailed => l.errExportFailed,
      EngineErrorCode.storageFull => (e.details?['requiredBytes'] is int && e.details?['freeBytes'] is int)
          ? l.storageWarning(
              formatBytes(l, e.details!['requiredBytes'] as int), formatBytes(l, e.details!['freeBytes'] as int))
          : l.errStorageFull,
      EngineErrorCode.encoderUnavailable => l.errEncoderUnavailable,
      EngineErrorCode.permissionDenied => l.errPermissionDenied,
      EngineErrorCode.exportInterrupted => l.errExportInterrupted,
      EngineErrorCode.exportFailed => l.errExportFailed,
      EngineErrorCode.exportBusy => l.errExportBusy,
      EngineErrorCode.pickCancelled || EngineErrorCode.cancelled => '',
      EngineErrorCode.unknown => l.errGeneric,
    };

/// Whether the error should offer Retry in the editor.
bool isRetryable(EngineErrorCode code) =>
    code == EngineErrorCode.exportInterrupted ||
    code == EngineErrorCode.exportFailed ||
    code == EngineErrorCode.hdrExportValidationFailed ||
    code == EngineErrorCode.storageFull;
