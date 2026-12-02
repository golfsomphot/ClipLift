/// Thin, typed-at-the-edges MethodChannel/EventChannel protocol for the native
/// video engine. Values are plain maps so the app's data layer owns the
/// domain models; no raw video frames ever cross this boundary.
library video_enhancer_native;

export 'native_player.dart';

import 'package:flutter/services.dart';

class VideoEnhancerNative {
  VideoEnhancerNative({MethodChannel? methods, EventChannel? events})
      : _methods = methods ?? const MethodChannel(methodChannelName),
        _events = events ?? const EventChannel(eventChannelName);

  static const methodChannelName = 'video_enhancer_native/methods';
  static const eventChannelName = 'video_enhancer_native/events';

  final MethodChannel _methods;
  final EventChannel _events;
  Stream<Map<String, Object?>>? _eventStream;

  /// Broadcast stream of export events. Subscribe before [startExport].
  Stream<Map<String, Object?>> get events =>
      _eventStream ??= _events.receiveBroadcastStream().map(_asMap).asBroadcastStream();

  /// Opens the system video picker and copies the selected item into
  /// [destinationDir]. Returns `null` when the user cancels.
  Future<String?> pickVideo(String destinationDir) =>
      _methods.invokeMethod<String>('pickVideo', {'destinationDir': destinationDir});

  Future<Map<String, Object?>> inspect(String path) => _invokeMap('inspect', {'path': path});

  Future<Map<String, Object?>> analyze(String path, {int maxFrames = 8, int maxEdge = 360}) =>
      _invokeMap('analyze', {'path': path, 'maxFrames': maxFrames, 'maxEdge': maxEdge});

  /// Renders one frame at [positionMs] through the export filter pipeline and
  /// writes a JPEG to [outputPath]. Returns `{path, width, height, positionMs}`.
  Future<Map<String, Object?>> renderFrame(Map<String, Object?> request) => _invokeMap('renderFrame', request);

  Future<Map<String, Object?>> capabilities(Map<String, Object?> source) => _invokeMap('capabilities', source);

  /// Starts an export and returns its job id. Throws `PlatformException` with
  /// code `EXPORT_BUSY` if another job is active (atomic native lock).
  Future<String> startExport(Map<String, Object?> request) async =>
      (await _methods.invokeMethod<String>('startExport', request))!;

  Future<Map<String, Object?>?> getJobStatus(String jobId) async {
    final result = await _methods.invokeMethod<Object?>('getJobStatus', {'jobId': jobId});
    return result == null ? null : _asMap(result);
  }

  /// Idempotent.
  Future<void> cancelExport(String jobId) => _methods.invokeMethod<void>('cancelExport', {'jobId': jobId});

  /// Saves [path] to Photos / MediaStore. Completes only after the OS confirms.
  Future<void> saveToGallery(String path) => _methods.invokeMethod<void>('saveToGallery', {'path': path});

  Future<void> setKeepScreenOn(bool enabled) => _methods.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});

  Future<Map<String, Object?>> _invokeMap(String method, Map<String, Object?> args) async {
    final result = await _methods.invokeMethod<Object?>(method, args);
    return _asMap(result);
  }

  static Map<String, Object?> _asMap(Object? value) {
    if (value is Map) {
      return value.map((key, v) => MapEntry(key.toString(), _normalize(v)));
    }
    throw const FormatException('Expected a map from the native engine');
  }

  static Object? _normalize(Object? v) {
    if (v is Map) return _asMap(v);
    if (v is List) return v.map(_normalize).toList();
    return v;
  }
}
