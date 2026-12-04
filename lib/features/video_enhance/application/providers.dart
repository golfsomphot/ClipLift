import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:video_player/video_player.dart';

import '../data/gallery_repository.dart';
import '../data/video_engine_repository.dart';
import '../data/workspace_store.dart';
import 'preset_analyzer.dart';

/// App-level configuration (spec §1: 180 s MVP cap, configurable).
class AppConfig {
  const AppConfig({this.maxDurationMs = 180000, this.previewDebounce = const Duration(milliseconds: 200)});
  final int maxDurationMs;
  final Duration previewDebounce;
}

final appConfigProvider = Provider<AppConfig>((ref) => const AppConfig());

final videoEngineProvider = Provider<VideoEngine>((ref) => NativeVideoEngine());

final galleryRepositoryProvider =
    Provider<GalleryRepository>((ref) => DeviceGalleryRepository(ref.watch(videoEngineProvider)));

final workspaceStoreProvider = Provider<WorkspaceStore>((ref) => WorkspaceStore());

final sessionStorageBytesProvider = FutureProvider<int>((ref) => ref.read(workspaceStoreProvider).storageBytes());

final appVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return '${info.version} (${info.buildNumber})';
});

final presetAnalyzerProvider = Provider<PresetAnalyzer>((ref) => const PresetAnalyzer());

class AppPreferences {
  const AppPreferences({this.locale, this.keepScreenAwake = true});

  /// null = follow device.
  final Locale? locale;
  final bool keepScreenAwake;

  AppPreferences copyWith({Locale? Function()? locale, bool? keepScreenAwake}) => AppPreferences(
        locale: locale != null ? locale() : this.locale,
        keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
      );
}

class AppPreferencesController extends Notifier<AppPreferences> {
  @override
  AppPreferences build() => const AppPreferences();

  void setLocale(Locale? locale) => state = state.copyWith(locale: () => locale);
  void setKeepScreenAwake(bool value) => state = state.copyWith(keepScreenAwake: value);
}

final appPreferencesProvider = NotifierProvider<AppPreferencesController, AppPreferences>(AppPreferencesController.new);

/// Creates the playback controller for a local file. Tests override this to
/// return null (no platform video view available).
typedef PlayerFactory = VideoPlayerController? Function(String path);

final playerFactoryProvider = Provider<PlayerFactory>((ref) => (path) => VideoPlayerController.file(File(path)));

/// iOS uses the native AVPlayerLayer preview with live filters (correct
/// colour, enhanced while playing). Tests and Android use video_player.
final useNativePreviewProvider = Provider<bool>((ref) => Platform.isIOS);
