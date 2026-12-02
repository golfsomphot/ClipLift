import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

import '../../../../app/theme.dart';
import '../../domain/enhance_settings.dart';

String presetLabel(AppLocalizations l, EnhancePreset p) => switch (p) {
      EnhancePreset.autoHd => l.presetAutoHd,
      EnhancePreset.natural => l.presetNatural,
      EnhancePreset.travel => l.presetTravel,
      EnhancePreset.portrait => l.presetPortrait,
      EnhancePreset.lowLight => l.presetLowLight,
      EnhancePreset.ultraSharp => l.presetUltraSharp,
      EnhancePreset.custom => l.presetCustom,
    };

IconData _presetIcon(EnhancePreset p) => switch (p) {
      EnhancePreset.autoHd => Icons.auto_awesome,
      EnhancePreset.natural => Icons.eco_outlined,
      EnhancePreset.travel => Icons.landscape_outlined,
      EnhancePreset.portrait => Icons.person_outline,
      EnhancePreset.lowLight => Icons.nightlight_outlined,
      EnhancePreset.ultraSharp => Icons.details,
      EnhancePreset.custom => Icons.tune,
    };

class PresetStrip extends StatelessWidget {
  const PresetStrip({super.key, required this.selected, required this.enabled, required this.onSelected});

  final EnhancePreset selected;
  final bool enabled;
  final ValueChanged<EnhancePreset> onSelected;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final presets = [...EnhancePreset.selectable, if (selected == EnhancePreset.custom) EnhancePreset.custom];
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return SizedBox(
      height: 72 + 20 * (textScale - 1).clamp(0, 1),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
        itemCount: presets.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, i) {
          final p = presets[i];
          final isSelected = p == selected;
          return Semantics(
            selected: isSelected,
            button: true,
            child: SizedBox(
              width: 96,
              child: Material(
                color: isSelected ? AppColors.primary.withOpacity(0.14) : AppColors.surfaceRaised,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppRadius.button),
                  side: BorderSide(color: isSelected ? AppColors.primary : Colors.transparent, width: 1.5),
                ),
                child: InkWell(
                  key: Key('preset_${p.id}'),
                  borderRadius: BorderRadius.circular(AppRadius.button),
                  onTap: !enabled || p == EnhancePreset.custom ? null : () => onSelected(p),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.sm),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(_presetIcon(p), size: 22, color: isSelected ? AppColors.primary : AppColors.textSecondary),
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          presetLabel(l, p),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: isSelected ? AppColors.textPrimary : AppColors.textSecondary,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
