import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme.dart';
import '../../application/providers.dart';

/// Settings only provides language, privacy and about (spec §4.1).
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, this.embedded = false});

  /// Shown as the "Me" tab (no app bar back button).
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final prefs = ref.watch(appPreferencesProvider);
    final ctl = ref.read(appPreferencesProvider.notifier);
    final current = prefs.locale?.languageCode;

    Widget languageTile(String? code, String label) => RadioListTile<String?>(
          value: code,
          groupValue: current,
          title: Text(label),
          onChanged: (v) => ctl.setLocale(v == null ? null : Locale(v)),
        );

    final list = ListView(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
      children: [
        _Header(l.settingsLanguage),
        languageTile(null, l.languageSystem),
        languageTile('th', 'ไทย'),
        languageTile('en', 'English'),
        const Divider(),
        SwitchListTile(
          title: Text(l.settingsKeepAwake),
          value: prefs.keepScreenAwake,
          onChanged: ctl.setKeepScreenAwake,
        ),
        const Divider(),
        _Header(l.settingsPrivacy),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
          child: Text(l.privacyBody, style: theme.textTheme.bodyMedium),
        ),
        const Divider(),
        _Header(l.settingsAbout),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
          child: Text(l.aboutBody, style: theme.textTheme.bodyMedium),
        ),
      ],
    );
    if (embedded) {
      return SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, 0),
              child: Text(l.navMe, style: theme.textTheme.headlineMedium),
            ),
            Expanded(child: list),
          ],
        ),
      );
    }
    return Scaffold(appBar: AppBar(title: Text(l.settings)), body: list);
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xs),
        child: Text(text,
            style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Theme.of(context).colorScheme.secondary)),
      );
}
