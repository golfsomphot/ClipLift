import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Playback state reported by the native (iOS AVPlayerLayer) preview player.
@immutable
class NativePlayerState {
  const NativePlayerState({
    this.positionMs = 0,
    this.durationMs = 0,
    this.playing = false,
    this.ready = false,
    this.width = 0,
    this.height = 0,
  });

  final int positionMs;
  final int durationMs;
  final bool playing;
  final bool ready;
  final int width;
  final int height;

  double get aspectRatio => height == 0 ? 0 : width / height;

  factory NativePlayerState.fromMap(Map<Object?, Object?> m) => NativePlayerState(
        positionMs: (m['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
        playing: m['playing'] as bool? ?? false,
        ready: m['ready'] as bool? ?? false,
        width: (m['width'] as num?)?.toInt() ?? 0,
        height: (m['height'] as num?)?.toInt() ?? 0,
      );
}

/// Controls one [NativePlayerView]. Calls made before the view is created are
/// applied once it attaches (last filter wins).
class NativePlayerController extends ValueNotifier<NativePlayerState> {
  NativePlayerController() : super(const NativePlayerState());

  MethodChannel? _channel;
  Map<String, Object?>? _pendingFilter;

  void _attach(int viewId) {
    _channel = MethodChannel('video_enhancer_native/player_$viewId')
      ..setMethodCallHandler((call) async {
        if (call.method == 'state' && call.arguments is Map) {
          value = NativePlayerState.fromMap(call.arguments as Map);
        }
      });
    final f = _pendingFilter;
    if (f != null) setFilter(f);
  }

  Future<void> _invoke(String method, [Map<String, Object?>? args]) async {
    try {
      await _channel?.invokeMethod<void>(method, args);
    } on PlatformException {
      // View already disposed.
    } on MissingPluginException {
      // View not attached yet.
    }
  }

  Future<void> play() => _invoke('play');
  Future<void> pause() => _invoke('pause');
  Future<void> seekTo(int positionMs) => _invoke('seekTo', {'positionMs': positionMs});

  /// Physical filter params (same map the export uses). Empty map = original.
  Future<void> setFilter(Map<String, Object?> filter) {
    _pendingFilter = filter;
    if (_channel == null) return Future.value();
    return _invoke('setFilter', {'filter': filter});
  }

  @override
  void dispose() {
    _invoke('dispose');
    _channel?.setMethodCallHandler(null);
    _channel = null;
    super.dispose();
  }
}

/// iOS-only live preview: the system draws the video (AVPlayerLayer) and the
/// enhancement runs per frame on the GPU with the export filter pipeline.
class NativePlayerView extends StatelessWidget {
  const NativePlayerView({
    super.key,
    required this.controller,
    required this.path,
    this.initialFilter = const {},
    this.initialPositionMs = 0,
  });

  final NativePlayerController controller;
  final String path;
  final Map<String, Object?> initialFilter;
  final int initialPositionMs;

  static const viewType = 'video_enhancer_native/player';

  @override
  Widget build(BuildContext context) {
    return UiKitView(
      viewType: viewType,
      creationParams: {'path': path, 'filter': initialFilter, 'positionMs': initialPositionMs},
      creationParamsCodec: const StandardMessageCodec(),
      onPlatformViewCreated: controller._attach,
    );
  }
}
