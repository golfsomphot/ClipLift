import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';

class ExportButton extends StatelessWidget {
  const ExportButton({super.key, required this.onPressed});

  /// null disables the button (e.g. export already running).
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return FilledButton(
      key: const Key('exportButton'),
      style: FilledButton.styleFrom(
        minimumSize: const Size(72, 40),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      onPressed: onPressed,
      child: FittedBox(fit: BoxFit.scaleDown, child: Text(l.export, maxLines: 1)),
    );
  }
}
