import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme.dart';
import '../../../../core/utils/format.dart';
import '../../application/export_controller.dart';
import '../../domain/export_job.dart';

/// Progress comes from native processed timestamps (spec §4.5). No ETA and no
/// decorative animation; indeterminate when progress is unavailable.
class ExportProgressPage extends ConsumerWidget {
  const ExportProgressPage({super.key});

  Future<void> _confirmCancel(BuildContext context, WidgetRef ref) async {
    final l = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l.cancelExportConfirmTitle),
        content: Text(l.cancelExportConfirmBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.keepExporting)),
          TextButton(
            key: const Key('confirmCancelExportButton'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(l.cancelExport, style: const TextStyle(color: AppColors.error)),
          ),
        ],
      ),
    );
    if (ok == true) await ref.read(exportControllerProvider.notifier).cancel();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final job = ref.watch(exportControllerProvider);
    final progress = job.progress;
    final stageText = switch (job.stage) {
      ExportStage.encoding => l.stageEncoding,
      ExportStage.finalizing => l.stageFinalizing,
      ExportStage.verifying => l.stageVerifying,
      _ => l.stagePreparing,
    };
    final percent = progress == null ? null : (progress * 100).floor();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmCancel(context, ref);
      },
      child: Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpace.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(l.exportingTitle, style: theme.textTheme.titleLarge),
                  const SizedBox(height: AppSpace.xxl),
                  Semantics(
                    label: stageText,
                    value: percent == null ? null : '$percent%',
                    child: SizedBox(
                      width: 140,
                      height: 140,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CircularProgressIndicator(
                            key: const Key('exportProgressIndicator'),
                            value: progress,
                            strokeWidth: 6,
                            backgroundColor: AppColors.surfaceRaised,
                          ),
                          if (percent != null) Center(child: Text('$percent%', style: theme.textTheme.headlineMedium)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.xl),
                  Text(stageText, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
                  const SizedBox(height: AppSpace.sm),
                  if (job.durationMs > 0)
                    Text(
                      '${formatDuration(job.processedMs)} / ${formatDuration(job.durationMs)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  const SizedBox(height: AppSpace.xxl),
                  Text(l.keepAppOpen, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
                  const SizedBox(height: AppSpace.lg),
                  OutlinedButton(
                    key: const Key('cancelExportButton'),
                    onPressed: job.cancelling ? null : () => _confirmCancel(context, ref),
                    child: Text(l.cancelExport),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
