import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/engine_error.dart';
import '../domain/export_job.dart';
import '../domain/export_settings.dart';
import 'providers.dart';
import 'session_controller.dart';

class ExportState {
  const ExportState({
    this.jobId,
    this.stage,
    this.progress,
    this.processedMs = 0,
    this.durationMs = 0,
    this.cancelling = false,
    this.lastSequence = -1,
  });

  final String? jobId;
  final ExportStage? stage;
  final double? progress;
  final int processedMs;
  final int durationMs;
  final bool cancelling;
  final int lastSequence;

  bool get isActive => jobId != null && !(stage?.isTerminal ?? false);

  ExportState copyWith({
    ExportStage? stage,
    double? Function()? progress,
    int? processedMs,
    bool? cancelling,
    int? lastSequence,
  }) =>
      ExportState(
        jobId: jobId,
        stage: stage ?? this.stage,
        progress: progress != null ? progress() : this.progress,
        processedMs: processedMs ?? this.processedMs,
        durationMs: durationMs,
        cancelling: cancelling ?? this.cancelling,
        lastSequence: lastSequence ?? this.lastSequence,
      );
}

/// Validation failures surfaced before a job is started.
class ExportPrecheck {
  const ExportPrecheck._(this.error, {this.requiredBytes, this.freeBytes});
  const ExportPrecheck.ok() : this._(null);

  final EngineErrorCode? error;
  final int? requiredBytes;
  final int? freeBytes;

  bool get ok => error == null;
}

class ExportController extends Notifier<ExportState> {
  StreamSubscription<ExportEvent>? _sub;
  bool _starting = false;
  int _jobCounter = 0;

  @override
  ExportState build() {
    ref.onDispose(() => _sub?.cancel());
    return const ExportState();
  }

  ExportPrecheck precheck(SessionState session) {
    final source = session.source;
    if (source == null) return const ExportPrecheck._(EngineErrorCode.invalidMedia);
    if (session.hdrBlocked) return const ExportPrecheck._(EngineErrorCode.hdrUnsupported);
    final settings = session.exportSettings;
    final caps = session.capabilities;
    if (caps != null && caps.supportedKeys.isNotEmpty) {
      final size = settings.outputSize(source);
      if (!caps.supports(size, settings.outputFps(source))) {
        return const ExportPrecheck._(EngineErrorCode.encoderUnavailable);
      }
    }
    final free = caps?.freeDiskBytes;
    if (free != null) {
      final needed = requiredFreeBytes(settings.estimatedBytes(source));
      if (free < needed) {
        return ExportPrecheck._(EngineErrorCode.storageFull, requiredBytes: needed, freeBytes: free);
      }
    }
    return const ExportPrecheck.ok();
  }

  /// Starts an export from an immutable snapshot of the session.
  Future<void> start() async {
    if (_starting || state.isActive) return; // double-export guard (UI side)
    final session = ref.read(sessionControllerProvider);
    final source = session.source;
    final ws = session.workspace;
    if (source == null || ws == null) return;
    if (session.phase != SessionPhase.editing && session.phase != SessionPhase.result) return;

    final sessionCtl = ref.read(sessionControllerProvider.notifier);
    final check = precheck(session);
    if (!check.ok) {
      sessionCtl.reportError(EngineException(check.error!, null, {
        if (check.requiredBytes != null) 'requiredBytes': check.requiredBytes,
        if (check.freeBytes != null) 'freeBytes': check.freeBytes,
      }));
      return;
    }

    _starting = true;
    final engine = ref.read(videoEngineProvider);
    final settings = session.exportSettings;
    final size = settings.outputSize(source);
    final jobId = '${ws.id}_${++_jobCounter}';
    final request = ExportRequest(
      jobId: jobId,
      sourcePath: source.localPath,
      partialPath: ws.partialOutputPath(jobId),
      finalPath: ws.finalOutputPath(jobId),
      width: size.width,
      height: size.height,
      aspectMode: settings.aspectMode.name,
      targetFps: settings.targetFps,
      videoBitrate: settings.videoBitrate(source),
      audioBitrate: settings.audioBitrate,
      filter: session.enhance.toFilterParams().toMap(),
      sourceIsHdr: source.isHdr,
      sourceDurationMs: source.durationMs,
      outputCodec: settings.outputCodec,
      colorMode: settings.colorMode,
    );

    state = ExportState(jobId: jobId, stage: ExportStage.preparing, durationMs: source.durationMs);
    sessionCtl.markExporting();

    // Subscribe before starting (spec §6.1).
    await _sub?.cancel();
    _sub = engine.events.listen(_onEvent, onError: (_) {});

    if (ref.read(appPreferencesProvider).keepScreenAwake) {
      unawaited(engine.setKeepScreenOn(true).catchError((_) {}));
    }

    try {
      await engine.startExport(request);
      // Race recovery: pick up anything emitted before our listener attached.
      final snapshot = await engine.getJobStatus(jobId);
      if (snapshot != null) _onEvent(snapshot);
    } on EngineException catch (e) {
      _finish(error: e);
    } finally {
      _starting = false;
    }
  }

  /// Re-syncs with the native job (e.g. after the app returns to foreground).
  Future<void> refreshStatus() async {
    final id = state.jobId;
    if (id == null || !state.isActive) return;
    try {
      final snapshot = await ref.read(videoEngineProvider).getJobStatus(id);
      if (snapshot != null) _onEvent(snapshot);
    } on EngineException {
      // keep waiting for events
    }
  }

  void _onEvent(ExportEvent e) {
    final current = state;
    if (e.jobId != current.jobId) return; // stale job
    if (current.stage?.isTerminal ?? true) return; // already finished
    if (e.sequence <= current.lastSequence) return; // stale/out-of-order event

    switch (e.stage) {
      case ExportStage.completed:
        state = current.copyWith(stage: e.stage, progress: () => 1, lastSequence: e.sequence);
        final path = e.outputPath;
        final meta = e.output;
        if (path == null || meta == null) {
          _finish(error: const EngineException(EngineErrorCode.exportFailed, 'missing output'));
        } else {
          _finish(result: ExportResult(path: path, metadata: meta));
        }
      case ExportStage.cancelled:
        state = current.copyWith(stage: e.stage, lastSequence: e.sequence);
        _finish();
      case ExportStage.failed:
        state = current.copyWith(stage: e.stage, lastSequence: e.sequence);
        _finish(error: EngineException(e.errorCode ?? EngineErrorCode.exportFailed));
      default:
        // Progress is monotonic within a stage; a new stage may restart.
        final sameStage = e.stage == current.stage;
        double? progress = e.progress;
        if (sameStage && progress != null && current.progress != null && progress < current.progress!) {
          progress = current.progress;
        }
        state = current.copyWith(
          stage: e.stage,
          progress: () => progress,
          processedMs: e.processedMs,
          lastSequence: e.sequence,
        );
    }
  }

  void _finish({ExportResult? result, EngineException? error}) {
    unawaited(_sub?.cancel());
    _sub = null;
    unawaited(ref.read(videoEngineProvider).setKeepScreenOn(false).catchError((_) {}));
    final sessionCtl = ref.read(sessionControllerProvider.notifier);
    if (!(state.stage?.isTerminal ?? false)) {
      state = state.copyWith(stage: error == null ? ExportStage.cancelled : ExportStage.failed);
    }
    if (result != null) {
      sessionCtl.exportFinished(result);
    } else {
      sessionCtl.exportStopped(error: error);
    }
  }

  /// Idempotent cancellation. Partial output is removed by native code once
  /// cancellation completes; we also remove any leftover defensively.
  Future<void> cancel() async {
    final id = state.jobId;
    if (id == null || !state.isActive || state.cancelling) return;
    state = state.copyWith(cancelling: true);
    try {
      await ref.read(videoEngineProvider).cancelExport(id);
    } on EngineException {
      // ignore: native reports the terminal state via events / status
    }
    await refreshStatus();
    final ws = ref.read(sessionControllerProvider).workspace;
    if (ws != null && !state.isActive) {
      final partial = File(ws.partialOutputPath(id));
      if (await partial.exists()) await partial.delete();
    }
  }
}

final exportControllerProvider = NotifierProvider<ExportController, ExportState>(ExportController.new);
