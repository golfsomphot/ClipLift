import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/video_enhance/application/export_controller.dart';
import '../features/video_enhance/application/providers.dart';
import '../features/video_enhance/application/session_controller.dart';
import '../features/video_enhance/presentation/pages/editor_page.dart';
import '../features/video_enhance/presentation/pages/export_progress_page.dart';
import '../features/video_enhance/presentation/pages/home_page.dart';
import '../features/video_enhance/presentation/pages/result_page.dart';
import 'theme.dart';

class VideoEnhanceApp extends ConsumerWidget {
  const VideoEnhanceApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(appPreferencesProvider.select((p) => p.locale));
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      darkTheme: buildAppTheme(),
      themeMode: ThemeMode.dark,
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const AppShell(),
    );
  }
}

/// Single-feature flow: the visible screen is a function of the session phase
/// (spec §2, §6.2). No bottom navigation.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Remove orphaned partial outputs / previews from earlier launches.
    Future.microtask(() => ref.read(workspaceStoreProvider).cleanupOrphans().catchError((_) => 0));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(exportControllerProvider.notifier).refreshStatus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final phase = ref.watch(sessionControllerProvider.select((s) => s.phase));
    final Widget page = switch (phase) {
      SessionPhase.idle ||
      SessionPhase.importing ||
      SessionPhase.inspecting ||
      SessionPhase.analyzing =>
        Theme(key: const ValueKey('home'), data: buildLightTheme(), child: const HomePage()),
      SessionPhase.editing => const EditorPage(key: ValueKey('editor')),
      SessionPhase.exporting => const ExportProgressPage(key: ValueKey('export')),
      SessionPhase.result => const ResultPage(key: ValueKey('result')),
    };
    return AnimatedSwitcher(duration: AppMotion.of(context, AppMotion.normal), child: page);
  }
}
