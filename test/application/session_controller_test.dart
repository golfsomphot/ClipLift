import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/core/errors/engine_error.dart';
import 'package:cliplift/features/video_enhance/application/session_controller.dart';
import 'package:cliplift/features/video_enhance/domain/enhance_settings.dart';
import 'package:cliplift/features/video_enhance/domain/export_settings.dart';
import 'package:cliplift/features/video_enhance/domain/video_asset.dart';

import '../support/fakes.dart';

void main() {
  late FakeEngine engine;
  late FakeWorkspaceStore store;
  late ProviderContainer container;
  SessionController ctl() => container.read(sessionControllerProvider.notifier);
  SessionState state() => container.read(sessionControllerProvider);

  setUp(() {
    engine = FakeEngine();
    store = FakeWorkspaceStore();
    container = ProviderContainer(overrides: testOverrides(engine, store: store));
  });
  tearDown(() => container.dispose());

  test('import → inspect → analyze → editing with recommended preset', () async {
    final phases = <SessionPhase>[];
    container.listen(sessionControllerProvider.select((s) => s.phase), (_, p) => phases.add(p), fireImmediately: true);
    await ctl().pickAndImport();
    expect(phases, [
      SessionPhase.idle,
      SessionPhase.importing,
      SessionPhase.inspecting,
      SessionPhase.analyzing,
      SessionPhase.editing,
    ]);
    expect(state().source, portrait1080);
    expect(state().enhance.preset, EnhancePreset.autoHd);
    expect(state().recommended, state().enhance);
    expect(state().exportSettings.outputSize(portrait1080), const OutputSize(1080, 1920));
  });

  test('picker cancel returns silently to idle and cleans workspace', () async {
    engine.pickResult = null;
    await ctl().pickAndImport();
    expect(state().phase, SessionPhase.idle);
    expect(state().error, isNull);
    expect(store.deleted, ['s1']);
  });

  test('unexpected picker failure leaves loading state and cleans workspace', () async {
    engine.pickError = StateError('temporary picker failure');
    await ctl().pickAndImport();
    expect(state().phase, SessionPhase.idle);
    expect(state().error?.code, EngineErrorCode.unknown);
    expect(store.deleted, ['s1']);
  });

  test('duration over 180 s is rejected with DURATION_LIMIT', () async {
    engine.source = const VideoMetadata(localPath: '/x', width: 1080, height: 1920, durationMs: 181000);
    await ctl().pickAndImport();
    expect(state().phase, SessionPhase.idle);
    expect(state().error?.code, EngineErrorCode.durationLimit);
  });

  test('inspect error surfaces typed error', () async {
    engine.inspectError = const EngineException(EngineErrorCode.unsupportedCodec);
    await ctl().pickAndImport();
    expect(state().error?.code, EngineErrorCode.unsupportedCodec);
  });

  test('analysis failure falls back to Natural', () async {
    engine.analyzeFails = true;
    await ctl().pickAndImport();
    expect(state().phase, SessionPhase.editing);
    expect(state().enhance.preset, EnhancePreset.natural);
    expect(state().decision!.isFallback, isTrue);
  });

  test('cancelImport drops the stale completion', () async {
    engine.pickCompleter = Completer<String?>();
    final future = ctl().pickAndImport();
    await Future<void>.delayed(Duration.zero);
    expect(state().phase, SessionPhase.importing);
    await ctl().cancelImport();
    engine.pickCompleter!.complete('/ws/input/source.mov');
    await future;
    expect(state().phase, SessionPhase.idle);
    expect(state().source, isNull);
  });

  test('edits switch to custom; reset restores recommendation', () async {
    await ctl().pickAndImport();
    ctl().setControl(AdjustControl.sharpen, 90);
    expect(state().enhance.preset, EnhancePreset.custom);
    expect(state().hasUnsavedEdits, isTrue);
    ctl().resetToRecommended();
    expect(state().enhance, state().recommended);
    expect(state().hasUnsavedEdits, isFalse);
  });

  test('preset switch keeps intensity; toggle keeps values', () async {
    await ctl().pickAndImport();
    ctl().setIntensity(40);
    ctl().selectPreset(EnhancePreset.travel);
    expect(state().enhance.intensity, 40);
    expect(state().enhance.sharpen, EnhancePreset.travel.sharpen);
    ctl().setEnabled(false);
    expect(state().enhance.toFilterParams().isIdentity, isTrue);
    expect(state().enhance.sharpen, EnhancePreset.travel.sharpen);
  });

  test('60 FPS export setting is normalized for 30 FPS source', () async {
    await ctl().pickAndImport();
    ctl().updateExportSettings(const ExportSettings(targetFps: 60));
    expect(state().exportSettings.targetFps, isNull);
  });

  test('HDR source without tone mapping blocks export', () async {
    engine.source = const VideoMetadata(localPath: '/x', width: 1080, height: 1920, durationMs: 1000, isHdr: true);
    await ctl().pickAndImport();
    expect(state().hdrBlocked, isTrue);
  });

  test('closeSession disposes workspace', () async {
    await ctl().pickAndImport();
    await ctl().closeSession();
    expect(state().phase, SessionPhase.idle);
    expect(store.deleted, contains('s1'));
  });
}
