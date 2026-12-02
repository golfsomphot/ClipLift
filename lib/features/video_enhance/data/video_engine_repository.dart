import 'package:flutter/services.dart';
import 'package:video_enhancer_native/video_enhancer_native.dart';

import '../../../core/errors/engine_error.dart';
import '../domain/analysis.dart';
import '../domain/export_job.dart';
import '../domain/export_settings.dart';
import '../domain/video_asset.dart';

class PreviewFrameRequest {
  const PreviewFrameRequest({
    required this.sourcePath,
    required this.positionMs,
    required this.width,
    required this.height,
    required this.aspectMode,
    required this.filter,
    required this.outputPath,
  });

  final String sourcePath;
  final int positionMs;

  /// Render size: equals the export output size so filter radii match export.
  final int width;
  final int height;
  final AspectMode aspectMode;
  final Map<String, Object?> filter;
  final String outputPath;

  Map<String, Object?> toMap() => {
        'sourcePath': sourcePath,
        'positionMs': positionMs,
        'width': width,
        'height': height,
        'aspectMode': aspectMode.name,
        'filter': filter,
        'outputPath': outputPath,
      };
}

class PreviewFrame {
  const PreviewFrame({required this.path, required this.width, required this.height, required this.positionMs});
  final String path;
  final int width;
  final int height;
  final int positionMs;
}

/// Engine contract (spec §6.1). Preview uses the synchronized-still strategy:
/// each still is rendered natively through the export filter pipeline at the
/// same timestamp, so Original/After share time, crop, rotation and colour.
abstract interface class VideoEngine {
  Future<String?> pickVideo(String destinationDir);
  Future<VideoMetadata> inspect(String sourcePath);
  Future<AnalysisResult> analyze(String sourcePath);
  Future<PreviewFrame> renderFrame(PreviewFrameRequest request);
  Future<ExportCapabilities> capabilities(VideoMetadata source);
  Future<String> startExport(ExportRequest request);
  Stream<ExportEvent> get events;
  Future<ExportEvent?> getJobStatus(String jobId);
  Future<void> cancelExport(String jobId);
  Future<void> saveToGallery(String path);
  Future<void> setKeepScreenOn(bool enabled);
}

/// Production engine backed by the local native plugin.
class NativeVideoEngine implements VideoEngine {
  NativeVideoEngine([VideoEnhancerNative? native]) : _native = native ?? VideoEnhancerNative();

  final VideoEnhancerNative _native;

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on PlatformException catch (e) {
      throw EngineException(EngineErrorCode.fromWire(e.code), e.message);
    } on MissingPluginException catch (e) {
      throw EngineException(EngineErrorCode.unknown, e.message);
    }
  }

  @override
  Future<String?> pickVideo(String destinationDir) => _guard(() => _native.pickVideo(destinationDir));

  @override
  Future<VideoMetadata> inspect(String sourcePath) =>
      _guard(() async => VideoMetadata.fromMap(await _native.inspect(sourcePath)));

  @override
  Future<AnalysisResult> analyze(String sourcePath) =>
      _guard(() async => AnalysisResult.fromMap(await _native.analyze(sourcePath)));

  @override
  Future<PreviewFrame> renderFrame(PreviewFrameRequest request) => _guard(() async {
        final m = await _native.renderFrame(request.toMap());
        return PreviewFrame(
          path: m['path'] as String,
          width: (m['width'] as num).toInt(),
          height: (m['height'] as num).toInt(),
          positionMs: (m['positionMs'] as num?)?.toInt() ?? request.positionMs,
        );
      });

  @override
  Future<ExportCapabilities> capabilities(VideoMetadata source) => _guard(() async {
        final candidates = ExportCapabilities.candidatesFor(source);
        final m = await _native.capabilities({
          'source': source.toMap(),
          'candidates': [
            for (final c in candidates) {'width': c.size.width, 'height': c.size.height, 'fps': c.fps},
          ],
        });
        final supported = (m['supported'] as List?) ?? const [];
        final keys = <String>{
          for (var i = 0; i < candidates.length && i < supported.length; i++)
            if (supported[i] == true) candidates[i].size.key(candidates[i].fps),
        };
        return ExportCapabilities(
          supportedKeys: keys,
          freeDiskBytes: (m['freeDiskBytes'] as num?)?.toInt(),
          hdrToneMapping: m['hdrToneMapping'] as bool? ?? false,
          hdrEncoderCandidate: m['hdrEncoderCandidate'] as bool? ?? false,
          hdrPipelineReady: m['hdrPipelineReady'] as bool? ?? false,
        );
      });

  @override
  Future<String> startExport(ExportRequest request) => _guard(() => _native.startExport(request.toMap()));

  @override
  Stream<ExportEvent> get events => _native.events.map(ExportEvent.fromMap);

  @override
  Future<ExportEvent?> getJobStatus(String jobId) => _guard(() async {
        final m = await _native.getJobStatus(jobId);
        return m == null ? null : ExportEvent.fromMap(m);
      });

  @override
  Future<void> cancelExport(String jobId) => _guard(() => _native.cancelExport(jobId));

  @override
  Future<void> saveToGallery(String path) => _guard(() => _native.saveToGallery(path));

  @override
  Future<void> setKeepScreenOn(bool enabled) => _guard(() => _native.setKeepScreenOn(enabled));
}
