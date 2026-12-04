import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_enhancer_native/video_enhancer_native.dart';
import 'package:video_player/video_player.dart';

import '../../../../app/theme.dart';
import '../../../../core/utils/format.dart';
import '../../application/export_controller.dart';
import '../../application/preview_controller.dart';
import '../../application/providers.dart';
import '../../application/session_controller.dart';
import '../../application/thumbnail_controller.dart';
import '../../domain/enhance_settings.dart';
import '../widgets/adjust_panel.dart';
import '../widgets/export_button.dart';
import '../widgets/export_sheet.dart';
import '../widgets/preset_strip.dart';
import '../widgets/timeline_strip.dart';
import '../widgets/video_preview.dart';

/// Editor tools shown in the bottom toolbar (CapCut layout).
enum EditorTool { enhance, adjust, compare }

/// Dark, CapCut-style editor:
/// top bar (✕ · quality ▾ · Export) → preview → controls → timeline → toolbar.
/// Choosing a tool swaps timeline + toolbar for that tool's panel (✓ closes).
class EditorPage extends ConsumerStatefulWidget {
  const EditorPage({super.key});

  @override
  ConsumerState<EditorPage> createState() => _EditorPageState();
}

class _EditorPageState extends ConsumerState<EditorPage> {
  VideoPlayerController? _player;

  /// iOS: native AVPlayerLayer preview with live filters.
  NativePlayerController? _native;
  bool _playing = false;
  int _positionMs = 0;
  EditorTool? _tool;
  bool _noticeShown = false;
  String? _notice;
  Timer? _noticeTimer;

  @override
  void initState() {
    super.initState();
    final source = ref.read(sessionControllerProvider).source;
    _positionMs = ref.read(previewControllerProvider).positionMs;
    if (source != null) {
      if (ref.read(useNativePreviewProvider)) {
        _native = NativePlayerController()..addListener(_onNativeTick);
      } else {
        _player = ref.read(playerFactoryProvider)(source.localPath);
        _player?.addListener(_onPlayerTick);
        _player?.initialize().then((_) {
          if (!mounted) return;
          _player?.seekTo(Duration(milliseconds: _positionMs));
          setState(() {});
        }).catchError((Object _) {
          if (mounted) setState(() => _player = null);
        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(previewControllerProvider.notifier).setPosition(_positionMs);
        _showAnalysisNotice();
      });
    }
  }

  /// Inline, non-blocking notice over the preview.
  void _showAnalysisNotice() {
    if (_noticeShown) return;
    _noticeShown = true;
    final decision = ref.read(sessionControllerProvider).decision;
    if (decision == null) return;
    final l = AppLocalizations.of(context);
    setState(() => _notice =
        decision.isFallback ? l.analysisFallbackNotice : l.recommendedNotice(presetLabel(l, decision.preset)));
    _noticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  void _onPlayerTick() {
    final p = _player;
    if (p == null || !mounted) return;
    final value = p.value;
    final playing = value.isPlaying;
    final pos = value.position.inMilliseconds;
    if (playing != _playing || (playing && (pos - _positionMs).abs() > 40)) {
      final stopped = _playing && !playing;
      setState(() {
        _playing = playing;
        _positionMs = pos;
      });
      if (stopped) ref.read(previewControllerProvider.notifier).setPosition(pos);
    }
  }

  void _onNativeTick() {
    final n = _native;
    if (n == null || !mounted) return;
    final v = n.value;
    if (v.playing != _playing || (v.playing && (v.positionMs - _positionMs).abs() > 40) || !_nativeReady && v.ready) {
      final stopped = _playing && !v.playing;
      setState(() {
        _playing = v.playing;
        _nativeReady = v.ready;
        if (v.playing || stopped) _positionMs = v.positionMs;
      });
      if (stopped) ref.read(previewControllerProvider.notifier).setPosition(v.positionMs);
    }
  }

  bool _nativeReady = false;

  /// Filter shown by the live player: none in "Original" mode.
  Map<String, Object?> _liveFilter(FilterParams params, CompareMode mode) =>
      mode == CompareMode.original ? FilterParams.identity.toMap() : params.toMap();

  Future<void> _pause() async {
    await _player?.pause();
    await _native?.pause();
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _player?.removeListener(_onPlayerTick);
    _player?.dispose();
    _native?.removeListener(_onNativeTick);
    _native?.dispose();
    super.dispose();
  }

  Future<void> _playPause() async {
    final n = _native;
    if (n != null) {
      if (n.value.playing) {
        await n.pause();
      } else {
        await n.play();
      }
      return;
    }
    final p = _player;
    if (p == null || !p.value.isInitialized) return;
    if (p.value.isPlaying) {
      await p.pause();
    } else {
      if (_positionMs >= p.value.duration.inMilliseconds - 50) await p.seekTo(Duration.zero);
      await p.play();
    }
  }

  void _scrub(int ms) {
    if (_player?.value.isPlaying ?? false) _player?.pause();
    if (_native?.value.playing ?? false) _native?.pause();
    setState(() => _positionMs = ms);
    _player?.seekTo(Duration(milliseconds: ms));
    _native?.seekTo(ms);
  }

  void _scrubEnd(int ms) {
    _scrub(ms);
    ref.read(previewControllerProvider.notifier).setPosition(ms);
  }

  /// CapCut flow: Export starts right away with the settings chosen in the
  /// quality panel (pre-checks still apply and surface as messages).
  Future<void> _export() async {
    await _pause();
    if (!mounted) return;
    await ref.read(exportControllerProvider.notifier).start();
  }

  /// Opens the CapCut-style export panel; its settings apply immediately and
  /// its own Export button starts the export.
  Future<void> _openQuality() async {
    await _pause();
    if (!mounted) return;
    final exportNow = await showExportSheet(context);
    if (exportNow == true && mounted) await _export();
  }

  Future<void> _confirmReset() async {
    final session = ref.read(sessionControllerProvider);
    final ctl = ref.read(sessionControllerProvider.notifier);
    if (!session.hasUnsavedEdits) return ctl.resetToRecommended();
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.resetConfirmTitle),
        content: Text(l.resetConfirmBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.cancel)),
          TextButton(
            key: const Key('confirmResetButton'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.reset),
          ),
        ],
      ),
    );
    if (ok == true) ctl.resetToRecommended();
  }

  void _openTool(EditorTool tool) {
    _pause();
    setState(() => _tool = tool);
  }

  Future<void> _leaveEditor() async {
    if (_tool != null) {
      setState(() => _tool = null);
      return;
    }
    final session = ref.read(sessionControllerProvider);
    if (session.hasUnsavedEdits) {
      final l = AppLocalizations.of(context);
      final leave = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(l.leaveEditorTitle),
          content: Text(l.leaveEditorBody),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.cancel)),
            TextButton(
              key: const Key('leaveEditorButton'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(l.leaveEditorAction),
            ),
          ],
        ),
      );
      if (leave != true || !mounted) return;
    }
    await _pause();
    if (mounted) await ref.read(sessionControllerProvider.notifier).closeSession();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final session = ref.watch(sessionControllerProvider);
    final source = session.source;
    final exporting = ref.watch(exportControllerProvider.select((s) => s.isActive));
    final thumbs = ref.watch(thumbnailControllerProvider);
    final sessionCtl = ref.read(sessionControllerProvider.notifier);

    ref.listen(sessionControllerProvider.select((s) => s.error), (prev, error) {
      if (error == null) return;
      sessionCtl.clearError();
      final message = errorMessage(l, error);
      if (message.isEmpty) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(message),
        action: isRetryable(error.code) ? SnackBarAction(label: l.retry, onPressed: _export) : null,
      ));
    });

    // Keep the live player's filter in sync with the settings and mode.
    ref.listen(sessionControllerProvider.select((s) => s.enhance.toFilterParams()), (_, params) {
      _native?.setFilter(_liveFilter(params, ref.read(previewControllerProvider).mode));
    });
    ref.listen(previewControllerProvider.select((p) => p.mode), (_, mode) {
      _native?.setFilter(_liveFilter(ref.read(sessionControllerProvider).enhance.toFilterParams(), mode));
    });

    if (source == null) return const Scaffold();
    final playerReady = _native != null ? _nativeReady : (_player?.value.isInitialized ?? false);
    final native = _native;
    final tool = _tool;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leaveEditor();
        },
        child: Scaffold(
          backgroundColor: AppColors.bg,
          body: SafeArea(
            child: Column(
              children: [
                _TopBar(
                  quality: outputResolutionShort(source, session.exportSettings),
                  qualityA11y: outputIndicator(l, source, session.exportSettings),
                  onClose: _leaveEditor,
                  isToolOpen: tool != null,
                  onQuality: exporting ? null : _openQuality,
                  onExport: exporting ? null : _export,
                ),
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (native != null)
                        NativeVideoPreview(
                          controller: native,
                          path: source.localPath,
                          isPlaying: _playing,
                          aspect: source.displayAspectRatio,
                          initialPositionMs: _positionMs,
                          initialFilter: _liveFilter(
                            session.enhance.toFilterParams(),
                            ref.read(previewControllerProvider).mode,
                          ),
                        )
                      else
                        VideoPreview(
                          player: _player,
                          isPlaying: _playing,
                          fallbackAspect: source.displayAspectRatio,
                        ),
                      _NoticeOverlay(text: _notice),
                    ],
                  ),
                ),
                _ControlsRow(
                  positionMs: _positionMs,
                  durationMs: source.durationMs,
                  playing: _playing,
                  onPlayPause: playerReady ? _playPause : null,
                ),
                if (tool == null) ...[
                  TimelineStrip(
                    frames: thumbs.frames,
                    durationMs: source.durationMs,
                    positionMs: _positionMs,
                    onScrub: _scrub,
                    onScrubEnd: _scrubEnd,
                  ),
                  const SizedBox(height: AppSpace.sm),
                  _Toolbar(onTool: _openTool, onReset: _confirmReset),
                ] else
                  _ToolPanel(tool: tool, onDone: () => setState(() => _tool = null)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.quality,
    required this.qualityA11y,
    required this.onClose,
    required this.isToolOpen,
    required this.onQuality,
    required this.onExport,
  });

  final String quality;
  final String qualityA11y;
  final VoidCallback onClose;
  final bool isToolOpen;
  final VoidCallback? onQuality;
  final VoidCallback? onExport;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            key: const Key('editorCloseButton'),
            tooltip: isToolOpen ? l.back : l.close,
            icon: Icon(isToolOpen ? Icons.chevron_left : Icons.close, size: 26),
            onPressed: onClose,
          ),
          const Spacer(),
          Flexible(
            child: Semantics(
              button: true,
              label: '${l.qualityButtonHint}: $qualityA11y',
              excludeSemantics: true,
              child: Material(
                color: AppColors.surfaceRaised,
                borderRadius: BorderRadius.circular(AppRadius.button),
                child: InkWell(
                  key: const Key('outputIndicator'),
                  borderRadius: BorderRadius.circular(AppRadius.button),
                  onTap: onQuality,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.xs, AppSpace.sm),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(quality,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium),
                        ),
                        const Icon(Icons.arrow_drop_down, color: AppColors.textPrimary),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          ExportButton(onPressed: onExport),
          const SizedBox(width: AppSpace.md),
        ],
      ),
    );
  }
}

class _ControlsRow extends StatelessWidget {
  const _ControlsRow({
    required this.positionMs,
    required this.durationMs,
    required this.playing,
    required this.onPlayPause,
  });

  final int positionMs;
  final int durationMs;
  final bool playing;
  final VoidCallback? onPlayPause;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final small = Theme.of(context).textTheme.bodySmall;
    return SizedBox(
      height: 64,
      child: Row(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: AppSpace.lg),
              child: Text.rich(
                TextSpan(children: [
                  TextSpan(text: formatDuration(positionMs), style: small?.copyWith(color: AppColors.textPrimary)),
                  TextSpan(text: ' / ${formatDuration(durationMs)}', style: small),
                ]),
                key: const Key('timeLabel'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Material(
            color: AppColors.surfaceRaised,
            shape: const CircleBorder(),
            child: IconButton(
              key: const Key('playPauseButton'),
              tooltip: playing ? l.pause : l.play,
              onPressed: onPlayPause,
              icon: Icon(playing ? Icons.pause : Icons.play_arrow, size: 30),
              iconSize: 30,
              constraints: const BoxConstraints.tightFor(width: 56, height: 56),
            ),
          ),
          const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.onTool, required this.onReset});
  final ValueChanged<EditorTool> onTool;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final items = [
      (const Key('tool_enhance'), Icons.auto_fix_high, l.toolEnhance, () => onTool(EditorTool.enhance)),
      (const Key('tool_adjust'), Icons.tune, l.toolAdjust, () => onTool(EditorTool.adjust)),
      (const Key('tool_compare'), Icons.compare, l.toolCompare, () => onTool(EditorTool.compare)),
      (const Key('resetButton'), Icons.restart_alt, l.reset, onReset),
    ];
    return Container(
      height: 72,
      decoration: const BoxDecoration(border: Border(top: BorderSide(color: AppColors.divider))),
      child: Row(
        children: [
          for (final it in items)
            Expanded(
              child: InkWell(
                key: it.$1,
                onTap: it.$4,
                child: Semantics(
                  button: true,
                  label: it.$3,
                  excludeSemantics: true,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(it.$2, size: 26, color: AppColors.textPrimary),
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        it.$3,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: AppColors.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Bottom panel for the selected tool, with a ✓ to return to the timeline.
class _ToolPanel extends ConsumerWidget {
  const _ToolPanel({required this.tool, required this.onDone});
  final EditorTool tool;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final enhance = ref.watch(sessionControllerProvider.select((s) => s.enhance));
    final mode = ref.watch(previewControllerProvider.select((s) => s.mode));
    final ctl = ref.read(sessionControllerProvider.notifier);
    final previewCtl = ref.read(previewControllerProvider.notifier);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.38;

    final (String title, Widget body) = switch (tool) {
      EditorTool.enhance => (
          l.toolEnhance,
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SwitchListTile(
                key: const Key('autoEnhanceSwitch'),
                title: Text(l.autoEnhance, style: theme.textTheme.titleMedium),
                value: enhance.enabled,
                onChanged: ctl.setEnabled,
                dense: true,
              ),
              PresetStrip(selected: enhance.preset, enabled: true, onSelected: ctl.selectPreset),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                child: Row(
                  children: [
                    Text(l.strength, style: theme.textTheme.bodyMedium),
                    Expanded(
                      child: Slider(
                        key: const Key('strengthSlider'),
                        max: 100,
                        divisions: 100,
                        value: enhance.intensity.toDouble(),
                        label: '${enhance.intensity}%',
                        semanticFormatterCallback: (v) => '${v.round()}%',
                        onChanged: enhance.enabled ? (v) => ctl.setIntensity(v.round()) : null,
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text('${enhance.intensity}%', textAlign: TextAlign.end, style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      EditorTool.adjust => (
          l.toolAdjust,
          AdjustPanel(
              settings: enhance, enabled: enhance.enabled, onChanged: ctl.setControl, onReset: ctl.resetControl),
        ),
      EditorTool.compare => (
          l.toolCompare,
          Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<CompareMode>(
                key: const Key('compareModeSelector'),
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(value: CompareMode.original, label: Text(l.original, maxLines: 1)),
                  ButtonSegment(value: CompareMode.compare, label: Text(l.compare, maxLines: 1)),
                  ButtonSegment(value: CompareMode.after, label: Text(l.after, maxLines: 1)),
                ],
                selected: {mode},
                onSelectionChanged: (s) => previewCtl.setMode(s.first),
              ),
            ),
          ),
        ),
    };

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 48,
            child: Row(
              children: [
                const SizedBox(width: AppSpace.lg),
                Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
                IconButton(
                  key: const Key('toolDoneButton'),
                  tooltip: l.apply,
                  icon: const Icon(Icons.check, size: 26),
                  onPressed: onDone,
                ),
              ],
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(child: body),
          ),
          const SizedBox(height: AppSpace.sm),
        ],
      ),
    );
  }
}

class _NoticeOverlay extends StatelessWidget {
  const _NoticeOverlay({required this.text});
  final String? text;

  @override
  Widget build(BuildContext context) {
    final t = text;
    return Positioned(
      top: AppSpace.sm,
      left: AppSpace.lg,
      right: AppSpace.lg,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: t == null ? 0 : 1,
          duration: AppMotion.of(context, AppMotion.normal),
          child: t == null
              ? const SizedBox.shrink()
              : Center(
                  child: Semantics(
                    liveRegion: true,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xE6262626),
                        borderRadius: BorderRadius.circular(AppRadius.button),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
                        child: Text(
                          t,
                          key: const Key('analysisNotice'),
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: AppColors.textPrimary),
                        ),
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}
