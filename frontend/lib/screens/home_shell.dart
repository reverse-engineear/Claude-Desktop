import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../i18n.dart';
import '../theme.dart';
import '../widgets/command_palette.dart';
import '../widgets/common.dart';
import '../widgets/quick_entry.dart';
import '../widgets/sidebar.dart';
import 'artifacts_view.dart';
import 'chat_view.dart';
import 'customize_view.dart';
import 'explore_view.dart';
import 'library_view.dart';
import 'plugins_view.dart';
import 'projects_view.dart';
import 'scheduled_view.dart';
import 'settings_view.dart';

class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final codeSection = state.section == 'code';
    final c = codeSection ? AppColors.dark : AppColors.of(context);

    if (state.booting) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                child: const ClaudeMark(size: 44),
              ),
              const SizedBox(height: 18),
              Text('Claude Desktop Clone', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text)),
              const SizedBox(height: 6),
              Text('Connecting to your local engine…', style: TextStyle(fontSize: 13, color: c.muted)),
              const SizedBox(height: 18),
              const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
        ),
      );
    }

    if (state.bootError != null && !state.booted) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 54,
                    height: 54,
                    decoration: BoxDecoration(color: c.dangerSoft, shape: BoxShape.circle, border: Border.all(color: c.danger.withValues(alpha: 0.35))),
                    child: Icon(Icons.cloud_off_rounded, color: c.danger, size: 25),
                  ),
                  const SizedBox(height: 16),
                  Text('Cannot reach the engine', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.text)),
                  const SizedBox(height: 8),
                  Text(
                    'The Rust engine at ${state.api.baseUrl} is not responding. Start it from the project folder with:',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
                    child: SelectableText('cd engine && cargo run --release', style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: c.text)),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10)),
                    child: SelectableText('${state.bootError}', style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted)),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: () => state.bootstrap(),
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Retry connection'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final settings = state.settings;
    final baseScale = switch (settings.fontSize) {
      'small' => 0.90,
      'large' => 1.15,
      _ => 1.0,
    };
    final zoom = settings.zoomLevel.clamp(60, 200) / 100.0;
    final textScale = baseScale * zoom;
    final media = MediaQuery.of(context);
    final baseTheme = Theme.of(context);
    final densityTheme = baseTheme.copyWith(
      visualDensity: settings.density == 'compact' ? VisualDensity.compact : VisualDensity.standard,
    );

    final shell = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => state.startNewChat(),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => state.startNewChat(),
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () => state.startNewChat(),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () => state.startNewChat(),
        const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () => state.setSidebarVisible(!state.sidebarVisible),
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () => state.setSidebarVisible(!state.sidebarVisible),
        const SingleActivator(LogicalKeyboardKey.comma, meta: true): () => state.openSettings(),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () => state.openSettings(),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true, shift: true): () => state.toggleCommandPalette(),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true, shift: true): () => state.toggleCommandPalette(),
        const SingleActivator(LogicalKeyboardKey.keyP, meta: true, shift: true): () => state.toggleCommandPalette(),
        const SingleActivator(LogicalKeyboardKey.keyP, control: true, shift: true): () => state.toggleCommandPalette(),
        const SingleActivator(LogicalKeyboardKey.keyO, control: true, shift: true): () {
          if (state.section == 'code') {
            state.workspacePanelOpen = !state.workspacePanelOpen;
            state.refresh();
          } else {
            state.toggleChatPanel();
          }
        },
        const SingleActivator(LogicalKeyboardKey.keyO, meta: true, shift: true): () {
          if (state.section == 'code') {
            state.workspacePanelOpen = !state.workspacePanelOpen;
            state.refresh();
          } else {
            state.toggleChatPanel();
          }
        },
        const SingleActivator(LogicalKeyboardKey.space, control: true, alt: true): () => state.toggleQuickEntry(),
        const SingleActivator(LogicalKeyboardKey.space, meta: true, alt: true): () => state.toggleQuickEntry(),
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true, shift: true, alt: true): () => state.toggleQuickEntry(),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true, shift: true, alt: true): () => state.toggleQuickEntry(),
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true, shift: true): () => state.toggleSideChat(),
        const SingleActivator(LogicalKeyboardKey.keyS, control: true, shift: true): () => state.toggleSideChat(),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (state.commandPaletteOpen) {
            state.toggleCommandPalette();
          } else if (state.quickEntryOpen) {
            state.toggleQuickEntry();
          } else if (state.section != 'chat' && !state.sending) {
            state.setSection('chat');
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 860;
            final showSidebar = wide && state.sidebarVisible;
            final contentRaw = switch (state.section) {
              'projects' => const ProjectsView(),
              'artifacts' => const LibraryView(),
              'artifact_manager' => const ArtifactsView(),
              'explore' => const ExploreView(),
              'plugins' => const PluginsView(),
              'code' => const ChatView(),
              'customize' => const CustomizeView(),
              'scheduled' => ScheduledTasksView(state: state),
              'settings' => const ChatView(),
              _ => const ChatView(),
            };
            final content = AnimatedSwitcher(
              duration: const Duration(milliseconds: 210),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: KeyedSubtree(
                key: ValueKey('${state.section}:${state.sessionMode}'),
                child: contentRaw,
              ),
            );

            final pageSection = !const ['chat', 'code', 'settings'].contains(state.section);
            final pageContent = pageSection
                ? Column(
                    children: [
                      Container(
                        height: 48,
                        padding: const EdgeInsets.only(left: 14),
                        alignment: Alignment.centerLeft,
                        child: const MainModeSwitch(active: 'chat'),
                      ),
                      Expanded(child: content),
                    ],
                  )
                : content;

            final Widget baseRaw;
            if (wide) {
              baseRaw = Scaffold(
                backgroundColor: c.sidebar,
                body: Row(
                  children: [
                    if (showSidebar) const Sidebar(),
                    Expanded(
                      child: Container(
                        margin: const EdgeInsets.only(top: 0),
                        decoration: BoxDecoration(
                          color: c.surface,
                          borderRadius: const BorderRadius.only(topLeft: Radius.circular(14)),
                          border: Border(left: BorderSide(color: c.border.withValues(alpha: 0.7))),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: showSidebar ? pageContent : Padding(padding: const EdgeInsets.only(left: 42), child: pageContent),
                            ),
                            if (!showSidebar && pageSection)
                              Positioned(
                                top: 12,
                                left: 9,
                                child: _SidebarRevealButton(
                                  tooltip: 'Show sidebar (Ctrl+B)',
                                  onTap: () => state.setSidebarVisible(true),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            } else {
              baseRaw = Scaffold(
                backgroundColor: c.bg,
                drawer: const Drawer(
                  width: 282,
                  backgroundColor: Colors.transparent,
                  child: Sidebar(),
                ),
                appBar: AppBar(
                  backgroundColor: c.bg,
                  surfaceTintColor: Colors.transparent,
                  elevation: 0,
                  titleSpacing: 0,
                  title: Row(
                    children: [
                      Builder(
                        builder: (ctx) => IconButton(
                          icon: const Icon(Icons.menu_rounded, size: 21),
                          onPressed: () => Scaffold.of(ctx).openDrawer(),
                        ),
                      ),
                      Text(
                        _titleFor(state.section, state.sessionMode, settings.language),
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text),
                      ),
                    ],
                  ),
                ),
                body: content,
              );
            }

            final base = codeSection ? Theme(data: buildTheme(AppColors.dark), child: baseRaw) : baseRaw;

            return Stack(
              children: [
                Positioned.fill(child: base),
                if (state.section == 'settings') const Positioned.fill(child: _SettingsOverlay()),
                if (state.quickEntryOpen)
                  Positioned.fill(
                    child: QuickEntryOverlay(
                      state: state,
                      onClose: () => state.toggleQuickEntry(),
                    ),
                  ),
                if (state.commandPaletteOpen)
                  Positioned.fill(
                    child: CommandPalette(
                      state: state,
                      onClose: () => state.toggleCommandPalette(),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );

    return MediaQuery(
      data: media.copyWith(textScaler: TextScaler.linear(textScale)),
      child: Theme(data: densityTheme, child: shell),
    );
  }

  String _titleFor(String section, String mode, String lang) => switch (section) {
        'projects' => tr(lang, 'projects'),
        'artifacts' => tr(lang, 'artifacts'),
        'code' => tr(lang, 'code'),
        'customize' => tr(lang, 'customize'),
        'scheduled' => tr(lang, 'scheduledTasks'),
        'settings' => tr(lang, 'settings'),
        _ => switch (mode) {
            'code' => tr(lang, 'code'),
            'cowork' => tr(lang, 'cowork'),
            _ => tr(lang, 'chat'),
          },
      };
}

class _SettingsOverlay extends StatelessWidget {
  const _SettingsOverlay();

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return ColoredBox(
      color: Colors.black.withValues(alpha: c.isDark ? 0.55 : 0.34),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxW = (constraints.maxWidth - 32).clamp(320.0, 1020.0);
          final maxH = (constraints.maxHeight - 24).clamp(320.0, 640.0);
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
                child: Material(
                  color: c.surface,
                  elevation: 18,
                  shadowColor: Colors.black.withValues(alpha: 0.38),
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: c.border.withValues(alpha: 0.55)),
                    ),
                    child: const SettingsView(),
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

class _SidebarRevealButton extends StatelessWidget {
  final VoidCallback onTap;
  final String tooltip;

  const _SidebarRevealButton({required this.onTap, required this.tooltip});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Tooltip(
      message: tooltip,
      child: HoverBuilder(
        onTap: onTap,
        builder: (context, hovering) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: hovering ? c.cardHover : c.surface,
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: c.border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          alignment: Alignment.center,
          child: Icon(Icons.view_sidebar_outlined, size: 18, color: hovering ? c.text : c.muted),
        ),
      ),
    );
  }
}
