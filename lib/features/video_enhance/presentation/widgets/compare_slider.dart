import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

import '../../../../app/theme.dart';

/// Before/after split view. [before] is revealed left of the divider.
/// Both children must be laid out identically (same size & framing).
class CompareSlider extends StatelessWidget {
  const CompareSlider({
    super.key,
    required this.before,
    required this.after,
    required this.split,
    required this.onChanged,
  });

  final Widget before;
  final Widget after;
  final double split;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      void update(Offset local) => onChanged((local.dx / width).clamp(0.0, 1.0));
      final percent = (split * 100).round();
      return Semantics(
        slider: true,
        label: '${l.original} / ${l.after}',
        value: '$percent%',
        increasedValue: '${(percent + 10).clamp(0, 100)}%',
        decreasedValue: '${(percent - 10).clamp(0, 100)}%',
        onIncrease: () => onChanged((split + 0.1).clamp(0.0, 1.0)),
        onDecrease: () => onChanged((split - 0.1).clamp(0.0, 1.0)),
        textDirection: Directionality.of(context),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => update(d.localPosition),
          onHorizontalDragUpdate: (d) => update(d.localPosition),
          onTapDown: (d) => update(d.localPosition),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeSemantics(child: after),
              ExcludeSemantics(
                child: ClipRect(
                  clipper: _LeftClipper(split),
                  child: before,
                ),
              ),
              Positioned(
                left: (split * width - 1).clamp(0.0, width - 2),
                top: 0,
                bottom: 0,
                child: const SizedBox(width: 2, child: ColoredBox(color: AppColors.textPrimary)),
              ),
              Positioned(
                left: (split * width - 16).clamp(0.0, width - 32),
                top: 0,
                bottom: 0,
                child: const Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: AppColors.textPrimary, shape: BoxShape.circle),
                    child: SizedBox(
                      width: 32,
                      height: 32,
                      child: Icon(Icons.compare_arrows, size: 20, color: AppColors.bg),
                    ),
                  ),
                ),
              ),
              Positioned(left: AppSpace.sm, top: AppSpace.sm, child: _Tag(l.original)),
              Positioned(right: AppSpace.sm, top: AppSpace.sm, child: _Tag(l.after)),
            ],
          ),
        ),
      );
    });
  }
}

class _LeftClipper extends CustomClipper<Rect> {
  _LeftClipper(this.fraction);
  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(_LeftClipper old) => old.fraction != fraction;
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: const Color(0x99101113), borderRadius: BorderRadius.circular(6)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
          child: Text(text, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.textPrimary)),
        ),
      );
}
