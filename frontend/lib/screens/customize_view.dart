import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart' show kMonoFallback;
import 'connectors_tab.dart';
import 'models_tab.dart';
import 'plugins_tab.dart';
import 'styles_tab.dart';

class CustomizeView extends StatefulWidget {
  const CustomizeView({super.key});

  @override
  State<CustomizeView> createState() => _CustomizeViewState();
}

class _CustomizeViewState extends State<CustomizeView> {
  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final activeTab = state.customizeTab.clamp(0, 5);
    final tabs = [
      ('Skills', Icons.extension_outlined, state.skills.length),
      ('Connectors', Icons.hub_outlined, state.mcpServers.length),
      ('Plugins', Icons.widgets_outlined, state.plugins.length),
      ('Models & endpoints', Icons.memory_rounded, state.endpoints.length),
      ('Styles', Icons.palette_outlined, state.styles.length),
      ('Memories', Icons.psychology_alt_outlined, state.memories.length),
    ];
    return Column(
      children: [
        SectionHeader(
          title: 'Customize',
          subtitle: 'Skills, MCP connectors, plugins, model endpoints, styles, and memories shared across all your chats.',
        ),
        Container(
          margin: const EdgeInsets.fromLTRB(28, 0, 28, 12),
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(11), border: Border.all(color: c.border)),
          child: Row(
            children: List.generate(tabs.length, (i) {
              final t = tabs[i];
              final sel = activeTab == i;
              return Expanded(
                child: HoverBuilder(
                  onTap: () => state.setCustomizeTab(i),
                  builder: (context, hovering) => AnimatedContainer(
                    duration: const Duration(milliseconds: 130),
                    padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                    decoration: BoxDecoration(
                      color: sel ? c.surface : (hovering ? c.cardHover : Colors.transparent),
                      borderRadius: BorderRadius.circular(8),
                      boxShadow: sel ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.07), blurRadius: 4, offset: const Offset(0, 1))] : null,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(t.$2, size: 15, color: sel ? c.accent : c.muted),
                        const SizedBox(width: 6),
                        Flexible(child: Text(t.$1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, fontWeight: sel ? FontWeight.w600 : FontWeight.w500, color: sel ? c.text : c.muted))),
                        const SizedBox(width: 5),
                        Text('${t.$3}', style: TextStyle(fontSize: 11, color: c.faint, fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
        Expanded(
          child: switch (activeTab) {
            1 => const ConnectorsTab(),
            2 => PluginsTab(state: state),
            3 => ModelsTab(onEditEndpoint: (state, {endpoint}) => showEndpointEditor(context, state, endpoint: endpoint)),
            4 => StylesTab(state: state),
            5 => const _MemoriesTab(),
            _ => _SkillsTab(onEditSkill: (state, {skill}) => _showSkillEditor(context, state, skill: skill)),
          },
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Skills
// ---------------------------------------------------------------------------

class _SkillsTab extends StatelessWidget {
  const _SkillsTab({required this.onEditSkill});

  final void Function(AppState state, {Skill? skill}) onEditSkill;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(
                'Skills are folders of instructions, scripts, and resources that Claude loads when relevant. Toggle them on or off, attach them to a chat from the composer, or import a .skill / .zip / SKILL.md file.',
                style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
              ),
            ),
            const SizedBox(width: 12),
            OutlinedButton.icon(
              onPressed: () => _importSkill(context, state),
              icon: const Icon(Icons.file_upload_outlined, size: 16),
              label: const Text('Import'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () => onEditSkill(state),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New skill'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (state.skills.isEmpty)
          CardBox(
            child: EmptyState(
              icon: Icons.extension_outlined,
              title: 'No skills installed',
              message: 'Create a skill with reusable instructions, or import a packaged .skill archive.',
              action: FilledButton.icon(onPressed: () => onEditSkill(state), icon: const Icon(Icons.add_rounded, size: 17), label: const Text('New skill')),
            ),
          ),
        ...state.skills.map((s) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: CardBox(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: s.enabled ? c.accentSoft : c.card, borderRadius: BorderRadius.circular(9)),
                      alignment: Alignment.center,
                      child: Icon(Icons.auto_stories_outlined, size: 17, color: s.enabled ? c.accent : c.faint),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(child: Text(s.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: s.enabled ? c.text : c.muted))),
                              const SizedBox(width: 7),
                              Pill(s.source, color: c.faint, fontSize: 10.5),
                              if (!s.enabled) ...[
                                const SizedBox(width: 6),
                                Pill('Disabled', color: c.warning, fontSize: 10.5),
                              ],
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(s.description.isEmpty ? 'No description' : s.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4)),
                          const SizedBox(height: 5),
                          Text('${s.content.split('\n').length} lines · updated ${relativeTime(s.updatedAt)}', style: TextStyle(fontSize: 11, color: c.faint)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Switch(
                      value: s.enabled,
                      onChanged: (v) async {
                        try {
                          await state.toggleSkillEnabled(s.id);
                        } catch (e) {
                          if (context.mounted) showToast(context, '$e', error: true);
                        }
                      },
                    ),
                    PopupMenuButton<String>(
                      icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                      tooltip: 'Skill options',
                      onSelected: (v) async {
                        if (v == 'view') {
                          await _viewSkill(context, s);
                        } else if (v == 'edit') {
                          onEditSkill(state, skill: s);
                        } else if (v == 'delete') {
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Delete skill?'),
                              content: Text('Delete "${s.name}"? This cannot be undone.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                FilledButton(style: FilledButton.styleFrom(backgroundColor: c.danger), onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                              ],
                            ),
                          );
                          if (ok == true) {
                            try {
                              await state.deleteSkill(s.id);
                              if (context.mounted) showToast(context, 'Skill deleted');
                            } catch (e) {
                              if (context.mounted) showToast(context, '$e', error: true);
                            }
                          }
                        }
                      },
                      itemBuilder: (ctx) => const [
                        PopupMenuItem(value: 'view', height: 36, child: Text('View instructions')),
                        PopupMenuItem(value: 'edit', height: 36, child: Text('Edit')),
                        PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                      ],
                    ),
                  ],
                ),
              ),
            )),
      ],
    );
  }

  static Future<void> _importSkill(BuildContext context, AppState state) async {
    final pathCtl = TextEditingController();
    final nameCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import a skill'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Enter the path to a .skill or .zip archive (containing SKILL.md), or a plain Markdown file with a name/description frontmatter.', style: TextStyle(fontSize: 12.5, color: AppColors.of(ctx).muted, height: 1.4)),
              const SizedBox(height: 12),
              TextField(controller: pathCtl, autofocus: true, decoration: const InputDecoration(labelText: 'File path', hintText: '/path/to/my-skill.skill or ~/skills/SKILL.md', prefixIcon: Icon(Icons.folder_open_rounded, size: 17))),
              const SizedBox(height: 12),
              TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Fallback name (optional)', hintText: 'Used when the file has no frontmatter')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import skill')),
        ],
      ),
    );
    if (ok == true && pathCtl.text.trim().isNotEmpty) {
      try {
        final skill = await state.importSkillFile(pathCtl.text.trim(), name: nameCtl.text.trim().isEmpty ? null : nameCtl.text.trim());
        if (context.mounted) showToast(context, 'Imported skill "${skill.name}"');
      } catch (e) {
        if (context.mounted) showToast(context, '$e', error: true);
      }
    }
  }

  static Future<void> _viewSkill(BuildContext context, Skill s) async {
    final c = AppColors.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720, maxHeight: 680),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 10, 10),
                child: Row(
                  children: [
                    Icon(Icons.auto_stories_outlined, size: 19, color: c.accent),
                    const SizedBox(width: 8),
                    Expanded(child: Text(s.name, style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
              ),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                decoration: BoxDecoration(color: c.card, border: Border.symmetric(horizontal: BorderSide(color: c.border))),
                child: Text(s.description.isEmpty ? 'No description' : s.description, style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(18),
                  child: SizedBox(
                    width: double.infinity,
                    child: SelectableText(s.content, style: TextStyle(fontSize: 13.2, height: 1.55, color: c.text)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> _showSkillEditor(BuildContext context, AppState state, {Skill? skill}) async {
  final nameCtl = TextEditingController(text: skill?.name ?? '');
  final descCtl = TextEditingController(text: skill?.description ?? '');
  final contentCtl = TextEditingController(text: skill?.content ?? '');
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      final c = AppColors.of(ctx);
      return Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 720),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                child: Row(
                  children: [
                    Expanded(child: Text(skill == null ? 'New skill' : 'Edit skill', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text))),
                    IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(ctx, false)),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(controller: nameCtl, autofocus: skill == null, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. release-notes-writer')),
                      const SizedBox(height: 12),
                      TextField(controller: descCtl, decoration: const InputDecoration(labelText: 'Description', hintText: 'When should Claude use this skill?')),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Text('Instructions', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.muted)),
                          const Spacer(),
                          Text('Markdown', style: TextStyle(fontSize: 11.5, color: c.faint)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      TextField(
                        controller: contentCtl,
                        maxLines: 16,
                        minLines: 10,
                        style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.8, height: 1.5, color: c.text),
                        decoration: const InputDecoration(hintText: '# My skill\n\nStep-by-step instructions Claude should follow when this skill is active…'),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                child: Row(
                  children: [
                    Expanded(child: Text('Skills are injected into the system prompt when enabled and attached to a chat.', style: TextStyle(fontSize: 11.5, color: c.faint))),
                    const SizedBox(width: 10),
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () {
                        if (nameCtl.text.trim().isEmpty) {
                          showToast(ctx, 'Skill name is required', error: true);
                          return;
                        }
                        if (contentCtl.text.trim().isEmpty) {
                          showToast(ctx, 'Skill instructions are required', error: true);
                          return;
                        }
                        Navigator.pop(ctx, true);
                      },
                      child: Text(skill == null ? 'Create skill' : 'Save changes'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (saved == true) {
    try {
      await state.saveSkill(id: skill?.id, name: nameCtl.text.trim(), description: descCtl.text.trim(), content: contentCtl.text, enabled: skill?.enabled ?? true);
      if (context.mounted) showToast(context, skill == null ? 'Skill created' : 'Skill updated');
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }
}

// ---------------------------------------------------------------------------
// Memories
// ---------------------------------------------------------------------------

class _MemoriesTab extends StatefulWidget {
  const _MemoriesTab();

  @override
  State<_MemoriesTab> createState() => _MemoriesTabState();
}

class _MemoriesTabState extends State<_MemoriesTab> {
  final TextEditingController _ctl = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  Future<void> _add(AppState state) async {
    final text = _ctl.text.trim();
    if (text.isEmpty) return;
    setState(() => _saving = true);
    try {
      await state.addMemory(text);
      _ctl.clear();
      if (mounted) showToast(context, 'Memory saved');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      children: [
        Text(
          'Memories are facts and preferences Claude can carry across chats. The assistant can also save them with the remember tool when memory is enabled in Settings.',
          style: TextStyle(fontSize: 13.5, color: c.muted, height: 1.45),
        ),
        const SizedBox(height: 14),
        CardBox(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _ctl,
                maxLines: 3,
                minLines: 2,
                decoration: const InputDecoration(labelText: 'Add a memory', hintText: 'e.g. I prefer concise answers with TypeScript examples.'),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    state.settings.memoryEnabled ? 'Memory is enabled in Settings' : 'Memory is disabled in Settings — existing memories are shown but not injected',
                    style: TextStyle(fontSize: 11.5, color: state.settings.memoryEnabled ? c.faint : c.warning),
                  ),
                  const Spacer(),
                  FilledButton.icon(
                    onPressed: _saving ? null : () => _add(state),
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Save memory'),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (state.memories.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 30),
            child: Center(child: Text('No memories yet. Add one above or ask Claude to remember something in a chat.', style: TextStyle(fontSize: 13, color: c.faint))),
          ),
        ...state.memories.map((m) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: CardBox(
                padding: const EdgeInsets.fromLTRB(14, 11, 6, 11),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.psychology_alt_outlined, size: 17, color: c.accent)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(m.content, style: TextStyle(fontSize: 13.5, color: c.text, height: 1.45)),
                          const SizedBox(height: 3),
                          Text('Saved ${relativeTime(m.createdAt)}', style: TextStyle(fontSize: 11, color: c.faint)),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Forget',
                      iconSize: 17,
                      icon: const Icon(Icons.delete_outline_rounded),
                      onPressed: () async {
                        try {
                          await state.deleteMemory(m.id);
                          if (context.mounted) showToast(context, 'Memory removed');
                        } catch (e) {
                          if (context.mounted) showToast(context, '$e', error: true);
                        }
                      },
                    ),
                  ],
                ),
              ),
            )),
      ],
    );
  }
}
