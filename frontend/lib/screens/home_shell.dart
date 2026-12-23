import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/sidebar.dart';
import 'artifacts_view.dart';
import 'chat_view.dart';
import 'customize_view.dart';
import 'projects_view.dart';
import 'settings_view.dart';

class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);

    if (state.booting) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(16)),
                alignment: Alignment.center,
                child: const Icon(Icons.auto_awesome_rounded, size: 28, color: Colors.white),
              ),
              const SizedBox(height: 18),
              Text('Claude Desktop Clone', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.text)),
              const SizedBox(height: 6),
              Text('Connecting to your local backend…', style: TextStyle(fontSize: 13, color: c.muted)),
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
                  Text('Cannot reach the backend', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: c.text)),
                  const SizedBox(height: 8),
                  Text(
                    'The Rust backend at ${state.api.baseUrl} is not responding. Start it from the project folder with:',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.5),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
                    child: SelectableText('cd backend && cargo run --release', style: TextStyle(fontFamily: 'monospace', fontSize: 13, color: c.text)),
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

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyK, meta: true): () => state.startNewChat(),
        const SingleActivator(LogicalKeyboardKey.keyK, control: true): () => state.startNewChat(),
        const SingleActivator(LogicalKeyboardKey.keyB, meta: true): () {
          state.sidebarOpen = !state.sidebarOpen;
          state.refresh();
        },
        const SingleActivator(LogicalKeyboardKey.keyB, control: true): () {
          state.sidebarOpen = !state.sidebarOpen;
          state.refresh();
        },
        const SingleActivator(LogicalKeyboardKey.comma, meta: true): () => state.setSection('settings'),
        const SingleActivator(LogicalKeyboardKey.comma, control: true): () => state.setSection('settings'),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (state.section != 'chat' && !state.sending) state.setSection('chat');
        },
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 860;
            final showSidebar = wide && state.sidebarOpen;
            final content = switch (state.section) {
              'projects' => const ProjectsView(),
              'artifacts' => const ArtifactsView(),
              'customize' => const CustomizeView(),
              'settings' => const SettingsView(),
              _ => const ChatView(),
            };
            if (wide) {
              return Scaffold(
                backgroundColor: c.bg,
                body: Row(
                  children: [
                    if (showSidebar) const Sidebar(),
                    Expanded(child: content),
                  ],
                ),
              );
            }
            return Scaffold(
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
                    Text(_titleFor(state.section, state.sessionMode), style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
                  ],
                ),
              ),
              body: content,
            );
          },
        ),
      ),
    );
  }

  String _titleFor(String section, String mode) => switch (section) {
        'projects' => 'Projects',
        'artifacts' => 'Artifacts',
        'customize' => 'Customize',
        'settings' => 'Settings',
        _ => switch (mode) { 'code' => 'Code', 'cowork' => 'Cowork', _ => 'Chat' },
      };
}
