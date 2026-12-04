import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/app/app.dart';
import 'package:cliplift/features/video_enhance/application/export_controller.dart';
import 'package:cliplift/features/video_enhance/application/session_controller.dart';
import 'package:cliplift/features/video_enhance/domain/export_job.dart';
import 'package:cliplift/features/video_enhance/domain/export_settings.dart';
import 'package:cliplift/features/video_enhance/domain/video_asset.dart';

import '../support/fakes.dart';

Future<ProviderContainer> pumpApp(
  WidgetTester tester, {
  required FakeEngine engine,
  FakeGallery? gallery,
  Size size = const Size(390, 844),
  double textScale = 1.0,
  Locale locale = const Locale('en'),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.platformDispatcher.localesTestValue = [locale];
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearAllTestValues);
  final container = ProviderContainer(overrides: testOverrides(engine, gallery: gallery));
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const VideoEnhanceApp()));
  await tester.pump();
  return container;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> importVideo(WidgetTester tester) async {
  final card = find.byKey(const Key('selectVideoButton'));
  await tester.ensureVisible(card);
  await tester.pump();
  await tester.tap(find.descendant(of: card, matching: find.byIcon(Icons.add)));
  await settle(tester);
}

void main() {
  testWidgets('home shows one primary action and privacy hint', (tester) async {
    await pumpApp(tester, engine: FakeEngine());
    expect(find.text('ClipLift'), findsOneWidget);
    expect(find.text('New video'), findsOneWidget);
    expect(find.text('Works offline · videos never leave your phone'), findsOneWidget);
    // CapCut-style bottom navigation: Edit · Library · Me.
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('Me'), findsOneWidget);
    // Tools not built yet are marked, not faked.
    expect(find.text('Soon'), findsWidgets);
    await tester.tap(find.text('Me'));
    await settle(tester);
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Temporary video files'), findsOneWidget);
    expect(find.byKey(const Key('appStorageValue')), findsOneWidget);
    expect(find.text('12 MB'), findsOneWidget);
    expect(find.text('1.0.0 (1)'), findsOneWidget);
  });

  testWidgets('Me storage and version fit a compact phone with larger text', (tester) async {
    await pumpApp(tester, engine: FakeEngine(), size: const Size(320, 568), textScale: 1.3);
    await tester.tap(find.text('Me'));
    await settle(tester);
    expect(find.byKey(const Key('appStorageValue')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker cancel stays on home without error', (tester) async {
    final engine = FakeEngine()..pickResult = null;
    await pumpApp(tester, engine: engine);
    await importVideo(tester);
    expect(find.text('New video'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('duration limit shows explanation', (tester) async {
    final engine = FakeEngine()
      ..source = const VideoMetadata(localPath: '/x', width: 1080, height: 1920, durationMs: 200000, nominalFps: 30);
    await pumpApp(tester, engine: engine);
    await importVideo(tester);
    expect(find.textContaining('180 seconds'), findsOneWidget);
  });

  testWidgets('editor: output indicator, presets, adjust and reset confirmation', (tester) async {
    await pumpApp(tester, engine: FakeEngine());
    await importVideo(tester);
    expect(find.byKey(const Key('outputIndicator')), findsOneWidget);
    expect(find.text('1080P'), findsOneWidget);
    expect(find.text('Preview unavailable'), findsOneWidget); // fake engine renders nothing

    expect(find.byKey(const Key('timelineScroll')), findsOneWidget);
    expect(find.text('00:00 / 00:45'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tool_enhance')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('preset_travel')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('toolDoneButton')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('tool_adjust')));
    await settle(tester);
    expect(find.text('Sharpness'), findsOneWidget);
    expect(find.text('Exposure'), findsOneWidget);
    await tester.drag(find.byKey(const Key('adjust_sharpen')), const Offset(40, 0));
    await settle(tester);
    await tester.tap(find.byKey(const Key('toolDoneButton')));
    await settle(tester);

    await tester.tap(find.byKey(const Key('resetButton')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Reset adjustments?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirmResetButton')));
    await settle(tester);
    expect(find.text('Reset adjustments?'), findsNothing);
  });

  testWidgets('editor close returns through the tool panel and confirms unsaved edits', (tester) async {
    await pumpApp(tester, engine: FakeEngine());
    await importVideo(tester);

    await tester.tap(find.byKey(const Key('tool_enhance')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('preset_travel')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('editorCloseButton')));
    await settle(tester);
    expect(find.byKey(const Key('tool_enhance')), findsOneWidget);
    expect(find.byKey(const Key('editorCloseButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('editorCloseButton')));
    await tester.pump();
    expect(find.text('Leave this video?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await settle(tester);
    expect(find.byKey(const Key('editorCloseButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('editorCloseButton')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('leaveEditorButton')));
    await settle(tester);
    expect(find.byKey(const Key('selectVideoButton')), findsOneWidget);
  });

  testWidgets('play control has its own touch area on a compact phone', (tester) async {
    await pumpApp(tester, engine: FakeEngine(), size: const Size(320, 568), textScale: 1.3);
    await importVideo(tester);
    final play = tester.getRect(find.byKey(const Key('playPauseButton')));
    final time = tester.getRect(find.byKey(const Key('timeLabel')));
    expect(play.width, greaterThanOrEqualTo(56));
    expect(play.height, greaterThanOrEqualTo(56));
    expect(time.right, lessThanOrEqualTo(play.left));
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto enhance toggle disables strength slider', (tester) async {
    await pumpApp(tester, engine: FakeEngine());
    await importVideo(tester);
    await tester.tap(find.byKey(const Key('tool_enhance')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('autoEnhanceSwitch')));
    await tester.pump();
    final slider = tester.widget<Slider>(find.byKey(const Key('strengthSlider')));
    expect(slider.onChanged, isNull);
    await settle(tester);
  });

  for (final size in const [Size(320, 568), Size(430, 932)]) {
    testWidgets('responsive editor at ${size.width.toInt()}dp with text scale 1.3', (tester) async {
      await pumpApp(tester, engine: FakeEngine(), size: size, textScale: 1.3);
      expect(tester.takeException(), isNull);
      await importVideo(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('tool_adjust')));
      await settle(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const Key('toolDoneButton')));
      await settle(tester);
      await tester.tap(find.byKey(const Key('outputIndicator')));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('quality panel (1080P ▾): CapCut stops, fps capped at source, crop needs confirmation', (tester) async {
    final engine = FakeEngine();
    final container = await pumpApp(tester, engine: engine);
    await importVideo(tester);
    expect(find.text('1080P'), findsOneWidget);
    await tester.tap(find.byKey(const Key('outputIndicator')));
    await settle(tester);
    expect(engine.requests, isEmpty); // opening the panel never exports

    for (final label in ['480P', '720P', '2K', '4K', '24', '25', '30', '50', '60', '5', '100']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(find.text('Bitrate (Mbps)'), findsOneWidget);
    expect(find.text('Recommended for this video (15)'), findsOneWidget);
    await tester.dragUntilVisible(
      find.textContaining('Estimated file size'),
      find.byKey(const Key('exportSheetList')),
      const Offset(0, -200),
    );
    expect(find.textContaining('Estimated file size'), findsOneWidget);
    await tester.drag(find.byKey(const Key('exportSheetList')), const Offset(0, 2000));
    await settle(tester);

    // Drag resolution fully left → 480P (applies immediately).
    await tester.drag(find.descendant(of: find.byKey(const Key('resolutionSlider')), matching: find.byType(Slider)),
        const Offset(-500, 0));
    await settle(tester);
    expect(container.read(sessionControllerProvider).exportSettings.resolution, ExportResolution.p480);

    // Drag fps fully right → capped at the 30 fps source (original cadence).
    await tester.drag(
        find.descendant(of: find.byKey(const Key('fpsSlider')), matching: find.byType(Slider)), const Offset(500, 0));
    await settle(tester);
    expect(container.read(sessionControllerProvider).exportSettings.targetFps, isNull);

    await tester.dragUntilVisible(
        find.widgetWithText(ChoiceChip, '9:16 Crop'), find.byKey(const Key('exportSheetList')), const Offset(0, -150));
    await tester.drag(find.byKey(const Key('exportSheetList')), const Offset(0, -150));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '9:16 Crop'));
    await settle(tester);
    expect(find.text('Crop to 9:16?'), findsOneWidget);
    await tester.tap(find.text('Cancel').last);
    await settle(tester);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '9:16 Crop')).selected, isFalse);

    await tester.tap(find.byKey(const Key('qualityDoneButton')));
    await settle(tester);
    expect(find.text('480P'), findsOneWidget);
    expect(engine.requests, isEmpty);
  });

  testWidgets('24 fps clip: frame rate cannot go above the source and the panel explains why', (tester) async {
    final engine = FakeEngine()
      ..source = const VideoMetadata(
          localPath: '/x', width: 2160, height: 2880, durationMs: 157000, nominalFps: 24, audioPresent: true);
    final container = await pumpApp(tester, engine: engine);
    await importVideo(tester);
    await tester.tap(find.byKey(const Key('outputIndicator')));
    await settle(tester);
    expect(find.text('Original: 24 fps'), findsOneWidget);
    expect(find.byKey(const Key('fpsAboveSourceNote')), findsOneWidget);
    await tester.drag(
        find.descendant(of: find.byKey(const Key('fpsSlider')), matching: find.byType(Slider)), const Offset(500, 0));
    await settle(tester);
    expect(container.read(sessionControllerProvider).exportSettings.targetFps, isNull);
  });

  testWidgets('Export inside the quality panel starts the export', (tester) async {
    final engine = FakeEngine();
    await pumpApp(tester, engine: engine);
    await importVideo(tester);
    await tester.tap(find.byKey(const Key('outputIndicator')));
    await settle(tester);
    await tester.tap(find.byKey(const Key('sheetExportButton')));
    await settle(tester);
    expect(engine.requests, hasLength(1));
    expect(find.text('Exporting video'), findsOneWidget);
  });

  testWidgets('HDR source explains why export is unavailable before editing settings', (tester) async {
    final engine = FakeEngine()
      ..source = const VideoMetadata(
        localPath: '/x',
        width: 1080,
        height: 1920,
        durationMs: 43000,
        nominalFps: 30,
        isHdr: true,
      );
    await pumpApp(tester, engine: engine);
    await importVideo(tester);
    await tester.tap(find.byKey(const Key('outputIndicator')));
    await settle(tester);
    expect(find.byKey(const Key('hdrExportWarning')), findsOneWidget);
    expect(find.text("This version of ClipLift can't export this HDR video yet. Choose an SDR video for now."),
        findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(const Key('sheetExportButton'))).onPressed, isNull);
    expect(engine.requests, isEmpty);
  });

  testWidgets('HDR source can export verified SDR and save the result', (tester) async {
    final engine = FakeEngine()
      ..source = const VideoMetadata(
        localPath: '/x',
        width: 1080,
        height: 1920,
        durationMs: 43000,
        nominalFps: 30,
        isHdr: true,
        hdrType: 'dolbyVision',
        audioPresent: true,
      )
      ..caps = const ExportCapabilities(supportedKeys: {}, freeDiskBytes: 64000000000, hdrToneMapping: true);
    final gallery = FakeGallery();
    await pumpApp(tester, engine: engine, gallery: gallery, size: const Size(320, 568), textScale: 1.3);
    await importVideo(tester);
    await tester.tap(find.byKey(const Key('outputIndicator')));
    await settle(tester);
    expect(find.byKey(const Key('hdrToSdrNotice')), findsOneWidget);
    expect(find.text('HDR → SDR export'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.widget<FilledButton>(find.byKey(const Key('sheetExportButton'))).onPressed, isNotNull);
    await tester.tap(find.byKey(const Key('sheetExportButton')));
    await settle(tester);
    final request = engine.requests.single;
    expect(request.sourceIsHdr, isTrue);
    expect(request.outputCodec, 'h264');
    expect(request.colorMode, 'sdr');
    engine.emit(ExportEvent(
      jobId: request.jobId,
      sequence: 1,
      stage: ExportStage.completed,
      progress: 1,
      outputPath: '/ws/hdr_to_sdr.mp4',
      output: const VideoMetadata(
        localPath: '/ws/hdr_to_sdr.mp4',
        width: 1080,
        height: 1920,
        durationMs: 43000,
        nominalFps: 30,
        codec: 'h264',
        isHdr: false,
        hdrType: 'sdr',
        audioPresent: true,
      ),
    ));
    await settle(tester);
    expect(find.byKey(const Key('hdrResultSdr')), findsOneWidget);
    await tester.tap(find.byKey(const Key('saveButton')));
    await settle(tester);
    expect(gallery.saved, ['/ws/hdr_to_sdr.mp4']);
    expect(find.text('Saved to gallery'), findsOneWidget);
  });

  testWidgets('export → progress → cancel returns to editor', (tester) async {
    final engine = FakeEngine();
    final container = await pumpApp(tester, engine: engine);
    await importVideo(tester);
    // CapCut flow: Export starts immediately.
    await tester.tap(find.byKey(const Key('exportButton')));
    await settle(tester);
    expect(engine.requests, hasLength(1));
    expect(find.text('Exporting video'), findsOneWidget);

    final id = engine.requests.single.jobId;
    engine.emit(ExportEvent(jobId: id, sequence: 1, stage: ExportStage.encoding, progress: 0.64, processedMs: 29000));
    await tester.pump();
    expect(find.text('64%'), findsOneWidget);
    expect(find.text('00:29 / 00:45'), findsOneWidget);
    expect(find.text('Enhancing and encoding'), findsOneWidget);

    engine.statusSnapshot = ExportEvent(jobId: id, sequence: 2, stage: ExportStage.cancelled);
    await tester.tap(find.byKey(const Key('cancelExportButton')));
    await settle(tester);
    expect(find.text('Cancel export?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('confirmCancelExportButton')));
    await settle(tester);
    expect(engine.cancelled, [id]);
    expect(container.read(sessionControllerProvider).phase, SessionPhase.editing);
    expect(find.byKey(const Key('exportButton')), findsOneWidget);
  });

  testWidgets('result shows actual output metadata, save waits for OS confirmation', (tester) async {
    final engine = FakeEngine();
    final gallery = FakeGallery();
    final container = await pumpApp(tester, engine: engine, gallery: gallery);
    await importVideo(tester);
    await container.read(exportControllerProvider.notifier).start();
    final id = engine.requests.single.jobId;
    engine.emit(ExportEvent(
      jobId: id,
      sequence: 1,
      stage: ExportStage.completed,
      progress: 1,
      outputPath: '/ws/out.mp4',
      output: const VideoMetadata(
          localPath: '/ws/out.mp4', width: 1080, height: 1920, durationMs: 45000, nominalFps: 30, byteSize: 84000000),
    ));
    await settle(tester);
    expect(find.text('Done'), findsOneWidget);
    expect(find.text('1080 × 1920 · 30fps · 84 MB'), findsOneWidget);
    await tester.tap(find.byKey(const Key('saveButton')));
    await settle(tester);
    expect(gallery.saved, ['/ws/out.mp4']);
    expect(find.text('Saved to gallery'), findsOneWidget); // button label after OS confirmation
    await tester.tap(find.byKey(const Key('shareButton')));
    await settle(tester);
    expect(gallery.shared, ['/ws/out.mp4']);

    await tester.tap(find.byKey(const Key('enhanceAnotherButton')));
    await settle(tester);
    expect(find.text('New video'), findsOneWidget);
  });

  testWidgets('Thai locale', (tester) async {
    await pumpApp(tester, engine: FakeEngine(), locale: const Locale('th'));
    expect(find.text('วิดีโอใหม่'), findsOneWidget);
    await importVideo(tester);
    expect(find.text('ปรับคม'), findsOneWidget);
    await tester.tap(find.byKey(const Key('tool_enhance')));
    await settle(tester);
    expect(find.text('ปรับอัตโนมัติ'), findsOneWidget);
  });
}
