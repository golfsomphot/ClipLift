// Test-only fakes. Production code always uses NativeVideoEngine (spec §10:
// mock engine permitted in tests only).
import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cliplift/core/errors/engine_error.dart';
import 'package:cliplift/features/video_enhance/application/providers.dart';
import 'package:cliplift/features/video_enhance/data/gallery_repository.dart';
import 'package:cliplift/features/video_enhance/data/video_engine_repository.dart';
import 'package:cliplift/features/video_enhance/data/workspace_store.dart';
import 'package:cliplift/features/video_enhance/domain/analysis.dart';
import 'package:cliplift/features/video_enhance/domain/export_job.dart';
import 'package:cliplift/features/video_enhance/domain/export_settings.dart';
import 'package:cliplift/features/video_enhance/domain/video_asset.dart';

const portrait1080 = VideoMetadata(
  localPath: '/ws/input/source.mov',
  width: 1920,
  height: 1080,
  displayRotation: 90,
  durationMs: 45000,
  nominalFps: 30,
  codec: 'hevc',
  audioPresent: true,
  byteSize: 50000000,
);

const brightFrame = FrameStats(
  lumaMean: 0.5,
  lumaP5: 0.1,
  lumaP95: 0.9,
  clippedHighlights: 0.01,
  clippedShadows: 0.01,
  laplacianVariance: 300,
  noiseSigma: 2,
);

class FakeEngine implements VideoEngine {
  FakeEngine({this.source = portrait1080});

  VideoMetadata source;
  String? pickResult = '/ws/input/source.mov';
  EngineException? inspectError;
  Object? pickError;
  bool analyzeFails = false;
  List<FrameStats> frames = const [brightFrame, brightFrame, brightFrame];
  bool renderFails = true;
  Completer<String?>? pickCompleter;
  ExportCapabilities caps = const ExportCapabilities(supportedKeys: {}, freeDiskBytes: 64000000000);

  final requests = <ExportRequest>[];
  final cancelled = <String>[];
  final saved = <String>[];
  final keepScreenOn = <bool>[];
  final rendered = <PreviewFrameRequest>[];
  final eventsController = StreamController<ExportEvent>.broadcast();
  ExportEvent? statusSnapshot;
  EngineException? startError;

  void emit(ExportEvent e) => eventsController.add(e);

  @override
  Future<String?> pickVideo(String destinationDir) async {
    if (pickError != null) throw pickError!;
    return pickCompleter != null ? pickCompleter!.future : pickResult;
  }

  @override
  Future<VideoMetadata> inspect(String sourcePath) async {
    if (inspectError != null) throw inspectError!;
    return source;
  }

  @override
  Future<AnalysisResult> analyze(String sourcePath) async {
    if (analyzeFails) throw const EngineException(EngineErrorCode.invalidMedia);
    return AnalysisResult(frames: frames);
  }

  @override
  Future<PreviewFrame> renderFrame(PreviewFrameRequest request) async {
    rendered.add(request);
    if (renderFails) throw const EngineException(EngineErrorCode.invalidMedia);
    return PreviewFrame(
        path: request.outputPath, width: request.width, height: request.height, positionMs: request.positionMs);
  }

  @override
  Future<ExportCapabilities> capabilities(VideoMetadata source) async => caps;

  @override
  Future<String> startExport(ExportRequest request) async {
    if (startError != null) throw startError!;
    requests.add(request);
    return request.jobId;
  }

  @override
  Stream<ExportEvent> get events => eventsController.stream;

  @override
  Future<ExportEvent?> getJobStatus(String jobId) async => statusSnapshot;

  @override
  Future<void> cancelExport(String jobId) async => cancelled.add(jobId);

  @override
  Future<void> saveToGallery(String path) async => saved.add(path);

  @override
  Future<void> setKeepScreenOn(bool enabled) async => keepScreenOn.add(enabled);
}

/// No file IO: works inside widget tests' fake async zone.
class FakeWorkspaceStore extends WorkspaceStore {
  var _n = 0;
  final deleted = <String>[];

  @override
  Future<SessionWorkspace> create() async => SessionWorkspace('s${++_n}', Directory('/ws/s$_n'));

  @override
  Future<void> delete(SessionWorkspace ws) async => deleted.add(ws.id);

  @override
  Future<int> cleanupOrphans({String? keepId}) async => 0;
}

class FakeGallery implements GalleryRepository {
  final saved = <String>[];
  final shared = <String>[];
  EngineException? saveError;

  @override
  Future<void> save(String path) async {
    if (saveError != null) throw saveError!;
    saved.add(path);
  }

  @override
  Future<ShareOutcome> share(String path) async {
    shared.add(path);
    return ShareOutcome.shared;
  }
}

List<Override> testOverrides(FakeEngine engine, {FakeWorkspaceStore? store, FakeGallery? gallery}) => [
      videoEngineProvider.overrideWithValue(engine),
      workspaceStoreProvider.overrideWithValue(store ?? FakeWorkspaceStore()),
      sessionStorageBytesProvider.overrideWith((ref) async => 12300000),
      appVersionProvider.overrideWith((ref) async => '1.0.0 (1)'),
      galleryRepositoryProvider.overrideWithValue(gallery ?? FakeGallery()),
      playerFactoryProvider.overrideWithValue((_) => null),
      useNativePreviewProvider.overrideWithValue(false),
      appConfigProvider.overrideWithValue(const AppConfig(previewDebounce: Duration(milliseconds: 10))),
    ];
