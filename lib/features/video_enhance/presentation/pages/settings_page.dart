import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme.dart';
import '../../../../core/utils/format.dart';
import '../../application/providers.dart';

/// Local app information and settings for the Me tab.
class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key, this.embedded = false});

  /// Shown as the "Me" tab (no app bar back button).
  final bool embedded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final prefs = ref.watch(appPreferencesProvider);
    final storage = ref.watch(sessionStorageBytesProvider);
    final version = ref.watch(appVersionProvider);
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
        _Header(l.appStorage),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          child: Card(
            color: LightColors.surface,
            elevation: 0,
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.folder_outlined),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(child: Text(l.appStorageUsed, style: theme.textTheme.titleMedium)),
                      IconButton(
                        key: const Key('refreshStorageButton'),
                        tooltip: l.refresh,
                        onPressed: () => ref.invalidate(sessionStorageBytesProvider),
                        icon: const Icon(Icons.refresh),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.sm),
                  storage.when(
                    data: (bytes) => Text(
                      formatBytes(l, bytes),
                      key: const Key('appStorageValue'),
                      style: theme.textTheme.headlineMedium,
                    ),
                    loading: () => const SizedBox(height: 28, width: 28, child: CircularProgressIndicator()),
                    error: (_, __) => Text(l.infoUnavailable, style: theme.textTheme.bodyMedium),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Text(l.appStorageHint, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ),
        ),
        const Divider(),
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
        ListTile(
          key: const Key('appVersionTile'),
          title: Text(l.appVersion),
          trailing: version.when(
            data: (value) => Text(value),
            loading: () => const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            error: (_, __) => TextButton(
              onPressed: () => ref.invalidate(appVersionProvider),
              child: Text(l.retry),
            ),
          ),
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
