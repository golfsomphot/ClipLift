import '../../../core/errors/engine_error.dart';
import 'video_asset.dart';

enum ExportStage {
  preparing,
  encoding,
  finalizing,
  verifying,
  completed,
  cancelled,
  failed;

  bool get isTerminal => this == completed || this == cancelled || this == failed;

  static ExportStage fromWire(String? s) => values.firstWhere((v) => v.name == s, orElse: () => ExportStage.preparing);
}

class ExportEvent {
  const ExportEvent({
    required this.jobId,
    required this.sequence,
    required this.stage,
    this.progress,
    this.processedMs = 0,
    this.outputPath,
    this.errorCode,
    this.output,
  });

  final String jobId;
  final int sequence;
  final ExportStage stage;

  /// 0..1, null when indeterminate.
  final double? progress;
  final int processedMs;
  final String? outputPath;
  final EngineErrorCode? errorCode;

  /// Verified metadata of the final file (completed only).
  final VideoMetadata? output;

  factory ExportEvent.fromMap(Map<String, Object?> m) {
    final out = m['output'];
    return ExportEvent(
      jobId: m['jobId'] as String? ?? '',
      sequence: (m['sequence'] as num?)?.toInt() ?? 0,
      stage: ExportStage.fromWire(m['stage'] as String?),
      progress: (m['progress'] as num?)?.toDouble().clamp(0.0, 1.0),
      processedMs: (m['processedMs'] as num?)?.toInt() ?? 0,
      outputPath: m['outputPath'] as String?,
      errorCode: m['errorCode'] == null ? null : EngineErrorCode.fromWire(m['errorCode'] as String?),
      output: out is Map<String, Object?> ? VideoMetadata.fromMap(out) : null,
    );
  }
}

/// Immutable request handed to the engine (spec §6.2: later UI changes cannot
/// affect a running job).
class ExportRequest {
  const ExportRequest({
    required this.jobId,
    required this.sourcePath,
    required this.partialPath,
    required this.finalPath,
    required this.width,
    required this.height,
    required this.aspectMode,
    required this.targetFps,
    required this.videoBitrate,
    required this.audioBitrate,
    required this.filter,
    required this.sourceIsHdr,
    required this.sourceDurationMs,
    this.outputCodec = 'h264',
    this.colorMode = 'sdr',
  });

  final String jobId;
  final String sourcePath;
  final String partialPath;
  final String finalPath;
  final int width;
  final int height;
  final String aspectMode;
  final int? targetFps;
  final int videoBitrate;
  final int audioBitrate;
  final Map<String, Object?> filter;
  final bool sourceIsHdr;
  final int sourceDurationMs;
  final String outputCodec;
  final String colorMode;

  Map<String, Object?> toMap() => {
        'jobId': jobId,
        'sourcePath': sourcePath,
        'partialPath': partialPath,
        'finalPath': finalPath,
        'width': width,
        'height': height,
        'aspectMode': aspectMode,
        'targetFps': targetFps,
        'videoBitrate': videoBitrate,
        'audioBitrate': audioBitrate,
        'filter': filter,
        'sourceIsHdr': sourceIsHdr,
        'sourceDurationMs': sourceDurationMs,
        'outputCodec': outputCodec,
        'colorMode': colorMode,
      };
}
