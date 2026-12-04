import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme.dart';
import '../../../../core/utils/format.dart';
import '../../application/providers.dart';
import '../../application/session_controller.dart';
import 'settings_page.dart';

/// Light, CapCut-style home with a bottom navigation bar:
/// Edit (hero, two big cards, tools grid) · Library · Me.
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final session = ref.watch(sessionControllerProvider);
    final controller = ref.read(sessionControllerProvider.notifier);

    ref.listen(sessionControllerProvider.select((s) => s.error), (prev, error) {
      if (error == null) return;
      final message = errorMessage(l, error);
      controller.clearError();
      if (message.isEmpty) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          content: Text(message),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(l.ok))],
        ),
      );
    });

    final busy = session.isBusyImporting;
    final pages = [
      _EditTab(onImport: busy ? null : controller.pickAndImport),
      const _LibraryTab(),
      const SettingsPage(embedded: true),
    ];

    // Edit tab starts with the dark hero → light status bar; Library/Me are white.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: _tab == 0 ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: Stack(
          children: [
            IndexedStack(index: _tab, children: pages),
            if (busy)
              _ImportOverlay(
                message: session.phase == SessionPhase.analyzing ? l.analyzingVideo : l.preparingVideo,
                onCancel: controller.cancelImport,
              ),
          ],
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: const BoxDecoration(border: Border(top: BorderSide(color: LightColors.divider))),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: busy
                ? null
                : (i) {
                    if (i == 2) ref.invalidate(sessionStorageBytesProvider);
                    setState(() => _tab = i);
                  },
            destinations: [
              NavigationDestination(
                  icon: const Icon(Icons.content_cut_outlined),
                  selectedIcon: const Icon(Icons.content_cut),
                  label: l.navEdit),
              NavigationDestination(
                  icon: const Icon(Icons.folder_outlined), selectedIcon: const Icon(Icons.folder), label: l.navLibrary),
              NavigationDestination(
                  icon: const Icon(Icons.person_outline), selectedIcon: const Icon(Icons.person), label: l.navMe),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditTab extends StatelessWidget {
  const _EditTab({required this.onImport});
  final VoidCallback? onImport;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final tools = <(_Tool, bool)>[
      (_Tool(Icons.auto_fix_high, l.toolAutoEnhance), true),
      (_Tool(Icons.content_cut, l.toolTrim), false),
      (_Tool(Icons.speed, l.toolSpeed), false),
      (_Tool(Icons.filter_vintage_outlined, l.toolFilters), false),
      (_Tool(Icons.crop, l.toolCrop), false),
      (_Tool(Icons.text_fields, l.toolText), false),
      (_Tool(Icons.closed_caption_outlined, l.toolCaptions), false),
      (_Tool(Icons.person_remove_outlined, l.toolRemoveBg), false),
      (_Tool(Icons.music_note_outlined, l.toolAudio), false),
    ];
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(child: _Hero(l: l)),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, 0),
          sliver: SliverToBoxAdapter(
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 3,
                    child: _BigCard(
                      key: const Key('selectVideoButton'),
                      icon: Icons.add,
                      label: l.newVideo,
                      onTap: onImport,
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    flex: 2,
                    child: _BigCard(
                      key: const Key('enhanceCard'),
                      icon: Icons.auto_fix_high,
                      label: l.enhanceVideo,
                      onTap: onImport,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(AppSpace.sm, AppSpace.xl, AppSpace.sm, AppSpace.xl),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 160,
              mainAxisExtent: 96,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, i) => _ToolTile(tool: tools[i].$1, enabled: tools[i].$2, onTap: onImport),
              childCount: tools.length,
            ),
          ),
        ),
      ],
    );
  }
}

class _Tool {
  const _Tool(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// Top banner: our own monochrome artwork (no third-party branding).
class _Hero extends StatelessWidget {
  const _Hero({required this.l});
  final AppLocalizations l;

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    // Keep the main actions above the fold on short screens (e.g. iPhone SE).
    final compact = MediaQuery.sizeOf(context).height < 720;
    return Container(
      padding:
          EdgeInsets.fromLTRB(AppSpace.lg + 4, top + AppSpace.lg, AppSpace.lg, compact ? AppSpace.md : AppSpace.xl),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF000000), Color(0xFF2A2A2A), Color(0xFFFFFFFF)],
          stops: [0, 0.7, 1],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.play_circle_outline, color: Colors.white, size: 28),
              const SizedBox(width: AppSpace.sm),
              Text(l.appTitle, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
              const Spacer(),
            ],
          ),
          SizedBox(height: compact ? AppSpace.lg : 56),
          Text(l.heroTitle,
              style: TextStyle(
                  color: Colors.white, fontSize: compact ? 20 : 26, fontWeight: FontWeight.w700, height: 1.2)),
          const SizedBox(height: AppSpace.sm),
          Text(l.heroBody, style: const TextStyle(color: Color(0xCCFFFFFF), fontSize: 14)),
          if (!compact) const SizedBox(height: AppSpace.lg),
        ],
      ),
    );
  }
}

class _BigCard extends StatelessWidget {
  const _BigCard({super.key, required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: LightColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xl, horizontal: AppSpace.md),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, color: Colors.white, size: 26),
                ),
                const SizedBox(height: AppSpace.md),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 17),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ToolTile extends StatelessWidget {
  const _ToolTile({required this.tool, required this.enabled, required this.onTap});
  final _Tool tool;
  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final color = enabled ? LightColors.textPrimary : LightColors.disabled;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.button),
      onTap: enabled
          ? onTap
          : () => ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(l.comingSoonMessage))),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: enabled ? tool.label : '${tool.label} (${l.comingSoon})',
        excludeSemantics: true,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(tool.icon, size: 30, color: color),
                if (!enabled)
                  Positioned(
                    right: -26,
                    top: -8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(
                        color: LightColors.surfaceRaised,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(l.comingSoon, style: const TextStyle(fontSize: 9, color: LightColors.textSecondary)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            Text(
              tool.label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _LibraryTab extends StatelessWidget {
  const _LibraryTab();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, 0),
            child: Text(l.navLibrary, style: theme.textTheme.headlineMedium),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.video_library_outlined, size: 56, color: LightColors.disabled),
                    const SizedBox(height: AppSpace.lg),
                    Text(l.libraryEmptyTitle, style: theme.textTheme.titleMedium),
                    const SizedBox(height: AppSpace.sm),
                    Text(l.libraryEmptyBody, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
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

class _ImportOverlay extends StatelessWidget {
  const _ImportOverlay({required this.message, required this.onCancel});
  final String message;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xE6FFFFFF),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Colors.black),
              const SizedBox(height: AppSpace.lg),
              Text(message, key: const Key('importProgressMessage')),
              const SizedBox(height: AppSpace.lg),
              OutlinedButton(onPressed: onCancel, child: Text(l.cancel)),
            ],
          ),
        ),
      ),
    );
  }
}
