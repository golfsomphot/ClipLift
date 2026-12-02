import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/core/errors/engine_error.dart';
import 'package:cliplift/features/video_enhance/application/export_controller.dart';
import 'package:cliplift/features/video_enhance/application/session_controller.dart';
import 'package:cliplift/features/video_enhance/domain/export_job.dart';
import 'package:cliplift/features/video_enhance/domain/export_settings.dart';

import '../support/fakes.dart';

void main() {
  late FakeEngine engine;
  late ProviderContainer container;
  ExportController export() => container.read(exportControllerProvider.notifier);
  ExportState job() => container.read(exportControllerProvider);
  SessionState session() => container.read(sessionControllerProvider);

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  setUp(() async {
    engine = FakeEngine();
    container = ProviderContainer(overrides: testOverrides(engine));
    container.listen(exportControllerProvider, (_, __) {});
    await container.read(sessionControllerProvider.notifier).pickAndImport();
  });
  tearDown(() => container.dispose());

  ExportEvent ev(int seq, ExportStage stage, {double? p, String? id, String? out, EngineErrorCode? err}) => ExportEvent(
        jobId: id ?? job().jobId!,
        sequence: seq,
        stage: stage,
        progress: p,
        processedMs: ((p ?? 0) * 45000).round(),
        outputPath: out,
        output: out == null ? null : portrait1080,
        errorCode: err,
      );

  test('start sends an immutable snapshot request', () async {
    await export().start();
    expect(engine.requests, hasLength(1));
    final r = engine.requests.single;
    expect([r.width, r.height], [1080, 1920]);
    expect(r.videoBitrate, 15000000);
    expect(r.partialPath, endsWith('.partial.mp4'));
    expect(r.finalPath, isNot(r.partialPath));
    expect(r.sourcePath, portrait1080.localPath);
    expect(session().phase, SessionPhase.exporting);
    expect(engine.keepScreenOn, [true]);
  });

  test('double start is ignored while active', () async {
    await export().start();
    await export().start();
    expect(engine.requests, hasLength(1));
  });

  test('progress is monotonic; stale and foreign events are ignored', () async {
    await export().start();
    engine.emit(ev(1, ExportStage.encoding, p: 0.2));
    engine.emit(ev(3, ExportStage.encoding, p: 0.5));
    engine.emit(ev(2, ExportStage.encoding, p: 0.3)); // out of order
    engine.emit(ev(4, ExportStage.encoding, p: 0.4)); // regression within stage
    engine.emit(ev(5, ExportStage.encoding, p: 0.9, id: 'other-job'));
    await flush();
    expect(job().progress, 0.5);
    expect(job().lastSequence, 4);
  });

  test('completed → result with verified output metadata', () async {
    await export().start();
    engine.emit(ev(1, ExportStage.encoding, p: 0.5));
    engine.emit(ev(2, ExportStage.completed, p: 1, out: '/ws/out.mp4'));
    await flush();
    expect(session().phase, SessionPhase.result);
    expect(session().result!.path, '/ws/out.mp4');
    expect(engine.keepScreenOn.last, isFalse);
    // Late events after terminal are ignored.
    engine.emit(ev(3, ExportStage.failed, err: EngineErrorCode.exportFailed));
    await flush();
    expect(session().phase, SessionPhase.result);
  });

  test('failure returns to editor with retryable error', () async {
    await export().start();
    engine.emit(ev(1, ExportStage.failed, err: EngineErrorCode.exportInterrupted));
    await flush();
    expect(session().phase, SessionPhase.editing);
    expect(session().error?.code, EngineErrorCode.exportInterrupted);
  });

  test('cancellation is idempotent and returns to editing', () async {
    await export().start();
    final id = job().jobId!;
    engine.statusSnapshot = ExportEvent(jobId: id, sequence: 9, stage: ExportStage.cancelled);
    await Future.wait([export().cancel(), export().cancel()]);
    expect(engine.cancelled, [id]);
    expect(session().phase, SessionPhase.editing);
    expect(session().error, isNull);
  });

  test('race recovery: terminal snapshot right after start', () async {
    engine.statusSnapshot = const ExportEvent(jobId: 'x', sequence: 1, stage: ExportStage.encoding);
    await export().start();
    // snapshot belongs to another job → ignored
    expect(job().isActive, isTrue);
  });

  test('native EXPORT_BUSY lock is reported', () async {
    engine.startError = const EngineException(EngineErrorCode.exportBusy);
    await export().start();
    expect(session().phase, SessionPhase.editing);
    expect(session().error?.code, EngineErrorCode.exportBusy);
  });

  test('precheck blocks low storage with numbers', () async {
    engine.caps = const ExportCapabilities(supportedKeys: {}, freeDiskBytes: 1000);
    await container.read(sessionControllerProvider.notifier).closeSession();
    await container.read(sessionControllerProvider.notifier).pickAndImport();
    await export().start();
    expect(engine.requests, isEmpty);
    expect(session().error?.code, EngineErrorCode.storageFull);
    expect(session().error?.details?['freeBytes'], 1000);
  });

  test('precheck blocks unsupported encoder configuration', () async {
    engine.caps = const ExportCapabilities(supportedKeys: {'720x1280@30'}, freeDiskBytes: 64000000000);
    await container.read(sessionControllerProvider.notifier).closeSession();
    await container.read(sessionControllerProvider.notifier).pickAndImport();
    await export().start();
    expect(engine.requests, isEmpty);
    expect(session().error?.code, EngineErrorCode.encoderUnavailable);
  });

  test('later UI edits do not affect the running job', () async {
    await export().start();
    container
        .read(sessionControllerProvider.notifier)
        .updateExportSettings(const ExportSettings(resolution: ExportResolution.p720));
    expect(session().exportSettings.resolution, ExportResolution.p1080);
    expect(engine.requests.single.width, 1080);
  });
}
