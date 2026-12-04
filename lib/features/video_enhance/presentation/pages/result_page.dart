import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';

import '../../../../app/theme.dart';
import '../../../../core/errors/engine_error.dart';
import '../../../../core/utils/format.dart';
import '../../application/providers.dart';
import '../../application/session_controller.dart';
import '../../data/gallery_repository.dart';

class ResultPage extends ConsumerStatefulWidget {
  const ResultPage({super.key});

  @override
  ConsumerState<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends ConsumerState<ResultPage> {
  VideoPlayerController? _player;
  bool _saving = false;
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    final result = ref.read(sessionControllerProvider).result;
    if (result != null) {
      _player = ref.read(playerFactoryProvider)(result.path);
      _player?.setLooping(true);
      _player?.initialize().then((_) {
        if (mounted) setState(() {});
      }).catchError((Object _) {
        if (mounted) setState(() => _player = null);
      });
      _player?.addListener(_tick);
    }
  }

  void _tick() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _player?.removeListener(_tick);
    _player?.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final result = ref.read(sessionControllerProvider).result;
    if (result == null || _saving) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _saving = true);
    try {
      await ref.read(galleryRepositoryProvider).save(result.path);
      // Success only after OS confirmation; the button itself shows "Saved".
      ref.read(sessionControllerProvider.notifier).markSaved();
    } on EngineException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(errorMessage(l, e))));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _share() async {
    final result = ref.read(sessionControllerProvider).result;
    if (result == null || _sharing) return;
    final l = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _sharing = true);
    try {
      final outcome = await ref.read(galleryRepositoryProvider).share(result.path);
      if (outcome == ShareOutcome.unavailable) {
        messenger.showSnackBar(SnackBar(content: Text(l.shareHint)));
      }
    } catch (_) {
      messenger.showSnackBar(SnackBar(content: Text(l.shareHint)));
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final session = ref.watch(sessionControllerProvider);
    final result = session.result;
    final ctl = ref.read(sessionControllerProvider.notifier);
    if (result == null) return const Scaffold();
    final m = result.metadata;
    final player = _player;
    final ready = player != null && player.value.isInitialized;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ctl.backToEditor();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 56,
                child: Row(
                  children: [
                    IconButton(
                        tooltip: l.back, icon: const Icon(Icons.chevron_left, size: 28), onPressed: ctl.backToEditor),
                    Expanded(
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.check_circle, color: AppColors.primary),
                          const SizedBox(width: AppSpace.sm),
                          Text(l.done, style: theme.textTheme.titleLarge),
                        ],
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    child: ColoredBox(
                      color: Colors.black,
                      child: Center(
                        child: ready
                            ? GestureDetector(
                                onTap: () => player.value.isPlaying ? player.pause() : player.play(),
                                child: AspectRatio(
                                  aspectRatio: player.value.aspectRatio,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      VideoPlayer(player),
                                      if (!player.value.isPlaying)
                                        Center(
                                          child: Semantics(
                                            button: true,
                                            label: l.play,
                                            child: const Icon(Icons.play_circle_fill, size: 64, color: Colors.white70),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              )
                            : AspectRatio(
                                aspectRatio: m.displayHeight == 0 ? 1 : m.displayAspectRatio,
                                child: const ColoredBox(color: AppColors.surface),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.md),
              Text(
                l.resultMeta(
                  '${m.displayWidth}',
                  '${m.displayHeight}',
                  formatFps(m.nominalFps),
                  m.byteSize == null ? '–' : formatBytes(l, m.byteSize!),
                ),
                key: const Key('resultMeta'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
              ),
              if (session.source?.isHdr == true && !m.isHdr)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
                  child: Text(
                    l.hdrResultSdr,
                    key: const Key('hdrResultSdr'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(AppSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      key: const Key('saveButton'),
                      onPressed: _saving || result.saved ? null : _save,
                      icon: Icon(result.saved ? Icons.check : Icons.download),
                      label: Text(_saving ? l.saving : (result.saved ? l.saved : l.saveVideo)),
                    ),
                    const SizedBox(height: AppSpace.md),
                    OutlinedButton.icon(
                      key: const Key('shareButton'),
                      onPressed: _sharing ? null : _share,
                      icon: const Icon(Icons.ios_share),
                      label: Text(l.share),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    TextButton(
                      key: const Key('enhanceAnotherButton'),
                      onPressed: ctl.closeSession,
                      child: Text(l.enhanceAnother),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
