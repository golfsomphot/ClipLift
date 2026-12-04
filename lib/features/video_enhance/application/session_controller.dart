import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/errors/engine_error.dart';
import '../data/workspace_store.dart';
import '../domain/enhance_settings.dart';
import '../domain/export_settings.dart';
import '../domain/video_asset.dart';
import 'preset_analyzer.dart';
import 'providers.dart';

/// `idle → importing → inspecting → analyzing → editing → exporting → result`
enum SessionPhase { idle, importing, inspecting, analyzing, editing, exporting, result }

class ExportResult {
  const ExportResult({required this.path, required this.metadata, this.saved = false});
  final String path;

  /// Actual metadata inspected from the produced file.
  final VideoMetadata metadata;
  final bool saved;

  ExportResult copyWith({bool? saved}) => ExportResult(path: path, metadata: metadata, saved: saved ?? this.saved);
}

class SessionState {
  const SessionState({
    this.phase = SessionPhase.idle,
    this.workspace,
    this.source,
    this.decision,
    this.recommended,
    this.enhance = EnhanceSettings.neutral,
    this.exportSettings = ExportSettings.tiktokHd,
    this.capabilities,
    this.error,
    this.result,
  });

  final SessionPhase phase;
  final SessionWorkspace? workspace;
  final VideoMetadata? source;
  final PresetDecision? decision;
  final EnhanceSettings? recommended;
  final EnhanceSettings enhance;
  final ExportSettings exportSettings;
  final ExportCapabilities? capabilities;

  /// Last user-visible error (one-shot; cleared with [SessionController.clearError]).
  final EngineException? error;
  final ExportResult? result;

  bool get isBusyImporting =>
      phase == SessionPhase.importing || phase == SessionPhase.inspecting || phase == SessionPhase.analyzing;

  /// Reject paths without a verified conversion or preservation pipeline.
  bool get hdrBlocked {
    final video = source;
    if (video == null) return false;
    if (exportSettings.colorMode == 'hlg') return !(capabilities?.canExportHdr(video) ?? false);
    return video.isHdr && !(capabilities?.hdrToneMapping ?? false);
  }

  bool get hasUnsavedEdits => recommended != null && enhance != recommended;

  SessionState copyWith({
    SessionPhase? phase,
    SessionWorkspace? Function()? workspace,
    VideoMetadata? Function()? source,
    PresetDecision? Function()? decision,
    EnhanceSettings? Function()? recommended,
    EnhanceSettings? enhance,
    ExportSettings? exportSettings,
    ExportCapabilities? Function()? capabilities,
    EngineException? Function()? error,
    ExportResult? Function()? result,
  }) =>
      SessionState(
        phase: phase ?? this.phase,
        workspace: workspace != null ? workspace() : this.workspace,
        source: source != null ? source() : this.source,
        decision: decision != null ? decision() : this.decision,
        recommended: recommended != null ? recommended() : this.recommended,
        enhance: enhance ?? this.enhance,
        exportSettings: exportSettings ?? this.exportSettings,
        capabilities: capabilities != null ? capabilities() : this.capabilities,
        error: error != null ? error() : this.error,
        result: result != null ? result() : this.result,
      );
}

class SessionController extends Notifier<SessionState> {
  /// Incremented whenever an import is superseded/cancelled; stale async
  /// completions compare against it and are dropped.
  int _generation = 0;

  @override
  SessionState build() => const SessionState();

  Future<void> pickAndImport() async {
    if (state.isBusyImporting || state.phase == SessionPhase.exporting) return;
    final gen = ++_generation;
    final store = ref.read(workspaceStoreProvider);
    final engine = ref.read(videoEngineProvider);
    final config = ref.read(appConfigProvider);

    final previous = state.workspace;
    state = const SessionState(phase: SessionPhase.importing);

    SessionWorkspace? ws;
    try {
      if (previous != null) await _safeDelete(store, previous);
      if (gen != _generation) return;
      ws = await store.create();
      if (gen != _generation) return _discard(store, ws);
      state = state.copyWith(workspace: () => ws);

      final path = await engine.pickVideo(ws.input.path);
      if (gen != _generation) return _discard(store, ws);
      if (path == null) {
        // PICK_CANCELLED: return silently.
        await _safeDelete(store, ws);
        state = const SessionState();
        return;
      }

      state = state.copyWith(phase: SessionPhase.inspecting);
      final meta = await engine.inspect(path);
      if (gen != _generation) return _discard(store, ws);
      if (meta.width <= 0 || meta.height <= 0 || meta.durationMs <= 0) {
        throw const EngineException(EngineErrorCode.invalidMedia);
      }
      if (meta.durationMs > config.maxDurationMs) {
        throw EngineException(EngineErrorCode.durationLimit, null, {'maxMs': config.maxDurationMs});
      }

      state = state.copyWith(phase: SessionPhase.analyzing, source: () => meta);
      final analyzer = ref.read(presetAnalyzerProvider);
      PresetDecision decision;
      try {
        decision = analyzer.decide(await engine.analyze(path));
      } on EngineException {
        decision = analyzer.decide(null);
      }
      if (gen != _generation) return _discard(store, ws);

      ExportCapabilities? caps;
      try {
        caps = await engine.capabilities(meta);
      } on EngineException {
        caps = null;
      }
      if (gen != _generation) return _discard(store, ws);

      final recommended = EnhanceSettings.fromPreset(decision.preset);
      state = state.copyWith(
        phase: SessionPhase.editing,
        decision: () => decision,
        recommended: () => recommended,
        enhance: recommended,
        exportSettings: ExportSettings.tiktokHd.normalizedFor(meta),
        capabilities: () => caps,
      );
    } on EngineException catch (e) {
      if (gen != _generation) return;
      if (ws != null) await _safeDelete(store, ws);
      state = SessionState(error: e.code == EngineErrorCode.pickCancelled ? null : e);
    } catch (_) {
      if (gen != _generation) return;
      if (ws != null) await _safeDelete(store, ws);
      state = const SessionState(error: EngineException(EngineErrorCode.unknown));
    }
  }

  /// Cancels an in-flight import/inspect/analyze.
  Future<void> cancelImport() async {
    if (!state.isBusyImporting) return;
    _generation++;
    final ws = state.workspace;
    state = const SessionState();
    if (ws != null) await _safeDelete(ref.read(workspaceStoreProvider), ws);
  }

  Future<void> _discard(WorkspaceStore store, SessionWorkspace ws) async {
    if (state.workspace?.id != ws.id) await _safeDelete(store, ws);
  }

  Future<void> _safeDelete(WorkspaceStore store, SessionWorkspace ws) async {
    try {
      await store.delete(ws);
    } catch (_) {}
  }

  // --- Editor ---------------------------------------------------------------

  bool get _editable => state.phase == SessionPhase.editing || state.phase == SessionPhase.result;

  void selectPreset(EnhancePreset preset) {
    if (!_editable) return;
    state = state.copyWith(enhance: EnhanceSettings.fromPreset(preset, intensity: state.enhance.intensity));
  }

  void setIntensity(int value) {
    if (!_editable) return;
    state = state.copyWith(enhance: state.enhance.copyWith(intensity: value));
  }

  /// Off bypasses filters but keeps custom values and export settings.
  void setEnabled(bool enabled) {
    if (!_editable) return;
    state = state.copyWith(enhance: state.enhance.copyWith(enabled: enabled));
  }

  void setControl(AdjustControl control, int value) {
    if (!_editable) return;
    state = state.copyWith(enhance: state.enhance.withControl(control, value));
  }

  void resetControl(AdjustControl control) {
    if (!_editable) return;
    final base = state.recommended ?? EnhanceSettings.fromPreset(EnhancePreset.natural);
    state = state.copyWith(enhance: state.enhance.withControl(control, base.valueOf(control)));
  }

  void resetToRecommended() {
    if (!_editable) return;
    final rec = state.recommended;
    if (rec != null) state = state.copyWith(enhance: rec);
  }

  void updateExportSettings(ExportSettings settings) {
    final source = state.source;
    if (source == null || state.phase == SessionPhase.exporting) return;
    state = state.copyWith(exportSettings: settings.normalizedFor(source));
  }

  void clearError() => state = state.copyWith(error: () => null);

  void reportError(EngineException e) => state = state.copyWith(error: () => e);

  // --- Export / result transitions (driven by ExportController) -------------

  void markExporting() {
    if (state.phase == SessionPhase.editing || state.phase == SessionPhase.result) {
      state = state.copyWith(phase: SessionPhase.exporting, result: () => null);
    }
  }

  void exportFinished(ExportResult result) {
    if (state.phase != SessionPhase.exporting) return;
    state = state.copyWith(phase: SessionPhase.result, result: () => result);
  }

  void exportStopped({EngineException? error}) {
    if (state.phase != SessionPhase.exporting) return;
    state = state.copyWith(phase: SessionPhase.editing, error: () => error);
  }

  void markSaved() {
    final r = state.result;
    if (r != null) state = state.copyWith(result: () => r.copyWith(saved: true));
  }

  /// Result → editor, keeping source and settings.
  void backToEditor() {
    if (state.phase == SessionPhase.result) state = state.copyWith(phase: SessionPhase.editing);
  }

  /// Leaves the session ("Enhance another" / back from editor).
  Future<void> closeSession() async {
    if (state.phase == SessionPhase.exporting) return;
    _generation++;
    final ws = state.workspace;
    state = const SessionState();
    if (ws != null) await _safeDelete(ref.read(workspaceStoreProvider), ws);
  }
}

final sessionControllerProvider = NotifierProvider<SessionController, SessionState>(SessionController.new);
