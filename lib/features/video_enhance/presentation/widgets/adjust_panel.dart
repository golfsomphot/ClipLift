import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

import '../../../../app/theme.dart';
import '../../domain/enhance_settings.dart';

String controlLabel(AppLocalizations l, AdjustControl c) => switch (c) {
      AdjustControl.sharpen => l.adjSharpen,
      AdjustControl.denoise => l.adjDenoise,
      AdjustControl.clarity => l.adjClarity,
      AdjustControl.contrast => l.adjContrast,
      AdjustControl.saturation => l.adjSaturation,
      AdjustControl.exposure => l.adjExposure,
    };

String formatControlValue(AdjustControl c, int v) => c.min < 0 && v > 0 ? '+$v' : '$v';

/// List of sliders; long-press or the accessibility action resets a control.
class AdjustPanel extends StatelessWidget {
  const AdjustPanel({
    super.key,
    required this.settings,
    required this.enabled,
    required this.onChanged,
    required this.onReset,
  });

  final EnhanceSettings settings;
  final bool enabled;
  final void Function(AdjustControl control, int value) onChanged;
  final ValueChanged<AdjustControl> onReset;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final c in AdjustControl.values)
          Semantics(
            customSemanticsActions: {
              CustomSemanticsAction(label: l.resetControlAction): () => onReset(c),
            },
            child: GestureDetector(
              onLongPress: enabled ? () => onReset(c) : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                child: Row(
                  children: [
                    SizedBox(
                      width: 92,
                      child: Text(controlLabel(l, c), style: textTheme.bodyMedium, maxLines: 2),
                    ),
                    Expanded(
                      child: Slider(
                        key: Key('adjust_${c.name}'),
                        min: c.min.toDouble(),
                        max: c.max.toDouble(),
                        divisions: c.max - c.min,
                        value: settings.valueOf(c).toDouble(),
                        label: formatControlValue(c, settings.valueOf(c)),
                        semanticFormatterCallback: (v) => formatControlValue(c, v.round()),
                        onChanged: enabled ? (v) => onChanged(c, v.round()) : null,
                      ),
                    ),
                    SizedBox(
                      width: 40,
                      child: Text(
                        formatControlValue(c, settings.valueOf(c)),
                        textAlign: TextAlign.end,
                        style: textTheme.bodyMedium?.copyWith(color: AppColors.textSecondary),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}
