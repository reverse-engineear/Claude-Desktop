import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'project_knowledge_dialog.dart';

/// Opens the create/edit project dialog. Shared by the Projects page and the
/// sidebar "+" shortcut on the Projects row.
Future<void> openProjectEditor(BuildContext context, AppState state, {Project? project}) async {
  final nameCtl = TextEditingController(text: project?.name ?? '');
  final descCtl = TextEditingController(text: project?.description ?? '');
  final instrCtl = TextEditingController(text: project?.instructions ?? '');
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(project == null ? 'New project' : 'Edit project'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtl, autofocus: true, decoration: const InputDecoration(labelText: 'Name', hintText: 'e.g. Mobile app rewrite')),
              const SizedBox(height: 12),
              TextField(controller: descCtl, decoration: const InputDecoration(labelText: 'Description (optional)', hintText: 'What is this project about?')),
              const SizedBox(height: 12),
              TextField(
                controller: instrCtl,
                maxLines: 6,
                decoration: const InputDecoration(
                  labelText: 'Project instructions',
                  hintText: 'Shared context and rules the assistant should follow in every chat in this project…',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: () {
            if (nameCtl.text.trim().isEmpty) {
              showToast(ctx, 'Project name is required', error: true);
              return;
            }
            Navigator.pop(ctx, true);
          },
          child: Text(project == null ? 'Create project' : 'Save changes'),
        ),
      ],
    ),
  );
  if (saved == true) {
    try {
      if (project == null) {
        await state.createProject(name: nameCtl.text.trim(), description: descCtl.text.trim(), instructions: instrCtl.text.trim());
      } else {
        await state.updateProject(project.id, name: nameCtl.text.trim(), description: descCtl.text.trim(), instructions: instrCtl.text.trim());
      }
      if (context.mounted) showToast(context, project == null ? 'Project created' : 'Project updated');
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }
}

class ProjectsView extends StatefulWidget {
  const ProjectsView({super.key});

  @override
  State<ProjectsView> createState() => _ProjectsViewState();
}

class _ProjectsViewState extends State<ProjectsView> {
  final Set<String> _requestedFileIds = {};
  final Set<String> _loadingFileIds = {};
  final TextEditingController _searchCtl = TextEditingController();
  bool _searchOpen = false;
  bool _sortAscending = true;

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  Future<void> _loadProjectFiles(AppState state, String projectId) async {
    if (!mounted) return;
    setState(() => _loadingFileIds.add(projectId));
    try {
      await state.loadProjectFiles(projectId);
    } catch (_) {
      // Non-fatal for the grid: the knowledge dialog retries with a visible error.
    } finally {
      if (mounted) setState(() => _loadingFileIds.remove(projectId));
    }
  }

  void _scheduleMissingLoads(AppState state) {
    for (final project in state.projects) {
      if (_requestedFileIds.add(project.id)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _loadProjectFiles(state, project.id);
        });
      }
    }
  }

  void _newProjectDialog(BuildContext context, AppState state) => openProjectEditor(context, state);

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    _scheduleMissingLoads(state);

    final query = _searchCtl.text.trim().toLowerCase();
    final projects = state.projects.where((p) {
      if (query.isEmpty) return true;
      return p.name.toLowerCase().contains(query) || p.description.toLowerCase().contains(query) || p.instructions.toLowerCase().contains(query);
    }).toList();
    projects.sort((a, b) {
      final cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      return _sortAscending ? cmp : -cmp;
    });

    final buttonBg = c.isDark ? c.accent : const Color(0xFF141413);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(30, 24, 30, 18),
          child: Row(
            children: [
              Text(
                'Projects',
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.5),
              ),
              const Spacer(),
              if (_searchOpen)
                SizedBox(
                  width: 220,
                  height: 34,
                  child: TextField(
                    controller: _searchCtl,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(fontSize: 13, color: c.text),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search projects',
                      hintStyle: TextStyle(fontSize: 13, color: c.faint),
                      prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.muted),
                      prefixIconConstraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      suffixIcon: IconButton(
                        padding: EdgeInsets.zero,
                        icon: Icon(Icons.close_rounded, size: 15, color: c.faint),
                        onPressed: () {
                          _searchCtl.clear();
                          setState(() => _searchOpen = false);
                        },
                      ),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      fillColor: c.card,
                    ),
                  ),
                )
              else
                _headerIcon(
                  c,
                  icon: Icons.search_rounded,
                  tooltip: 'Search projects',
                  onTap: () => setState(() => _searchOpen = true),
                ),
              const SizedBox(width: 4),
              _headerIcon(
                c,
                icon: Icons.swap_vert_rounded,
                tooltip: _sortAscending ? 'Sort A–Z' : 'Sort Z–A',
                onTap: () => setState(() => _sortAscending = !_sortAscending),
              ),
              const SizedBox(width: 10),
              HoverBuilder(
                onTap: () => _newProjectDialog(context, state),
                builder: (context, hovering) => AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: buttonBg.withValues(alpha: hovering ? 0.86 : 1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  alignment: Alignment.center,
                  child: Text('New project', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.isDark ? Colors.white : Colors.white)),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: state.projects.isEmpty
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.folder_outlined, size: 34, color: c.faint),
                      const SizedBox(height: 10),
                      Text('No projects yet', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.text)),
                      const SizedBox(height: 4),
                      Text('Upload materials, set custom instructions, and organize conversations in one space.', style: TextStyle(fontSize: 13, color: c.muted)),
                      const SizedBox(height: 14),
                      FilledButton.icon(
                        onPressed: () => _newProjectDialog(context, state),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('Create a project'),
                      ),
                    ],
                  ),
                )
              : projects.isEmpty
                  ? Center(child: Text('No projects match "${_searchCtl.text.trim()}".', style: TextStyle(fontSize: 13.5, color: c.muted)))
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        const pad = 30.0;
                        const gap = 14.0;
                        final width = constraints.maxWidth - pad * 2;
                        final cols = width >= 760 ? 2 : 1;
                        final maxW = 980.0;
                        final contentWidth = (cols == 2 && width > maxW) ? maxW : width;
                        final effectiveCardWidth = cols == 2 ? (contentWidth - gap) / 2 : contentWidth;
                        return ListView(
                          padding: const EdgeInsets.fromLTRB(pad, 0, pad, 28),
                          children: [
                            Center(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxWidth: maxW),
                                child: Wrap(
                                  spacing: gap,
                                  runSpacing: gap,
                                  children: [
                                    for (final p in projects)
                                      SizedBox(
                                        width: effectiveCardWidth,
                                        child: _ProjectCard(
                                          project: p,
                                          filesLoading: _loadingFileIds.contains(p.id),
                                          onEdit: () => openProjectEditor(context, state, project: p),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
        ),
      ],
    );
  }

  Widget _headerIcon(AppColors c, {required IconData icon, required String tooltip, required VoidCallback onTap}) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(icon, size: 19, color: c.muted),
        ),
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  final Project project;
  final bool filesLoading;
  final VoidCallback onEdit;

  const _ProjectCard({required this.project, required this.filesLoading, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final isActive = state.activeProjectId == project.id;

    return HoverBuilder(
      onTap: () {
        state.activeProjectId = project.id;
        state.startNewChat(projectId: project.id);
      },
      builder: (context, hovering) {
        final bg = c.isDark ? c.card : const Color(0xFFF4F1EA);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 76,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            color: hovering ? (c.isDark ? c.cardHover : const Color(0xFFEFEBE2)) : bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isActive ? c.accent.withValues(alpha: 0.55) : (hovering ? c.border : Colors.transparent),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: c.isDark ? c.surface : const Color(0xFFF9F7F2),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: c.border.withValues(alpha: 0.6)),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.inbox_outlined, size: 18, color: c.text.withValues(alpha: 0.78)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _formatProjectDate(project.updatedAt.isNotEmpty ? project.updatedAt : project.createdAt),
                      style: TextStyle(fontSize: 12, color: c.muted),
                    ),
                  ],
                ),
              ),
              if (hovering)
                PopupMenuButton<String>(
                  tooltip: 'Project options',
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                  onSelected: (v) async {
                    if (v == 'knowledge') {
                      await showProjectKnowledgeDialog(context, project);
                    } else if (v == 'chat') {
                      state.activeProjectId = project.id;
                      state.startNewChat(projectId: project.id);
                    } else if (v == 'edit') {
                      onEdit();
                    } else if (v == 'delete') {
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('Delete project?'),
                          content: Text('Delete "${project.name}"? Chats inside it will be kept but no longer belong to a project.'),
                          actions: [
                            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                            FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: c.danger),
                              onPressed: () => Navigator.pop(ctx, true),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      );
                      if (ok == true) {
                        try {
                          await state.deleteProject(project.id);
                          if (state.activeProjectId == project.id) {
                            state.activeProjectId = null;
                            state.refresh();
                          }
                          if (context.mounted) showToast(context, 'Project deleted');
                        } catch (e) {
                          if (context.mounted) showToast(context, '$e', error: true);
                        }
                      }
                    }
                  },
                  itemBuilder: (ctx) => [
                    const PopupMenuItem(
                      value: 'knowledge',
                      height: 36,
                      child: Row(children: [Icon(Icons.attach_file_rounded, size: 16), SizedBox(width: 8), Text('Knowledge files')]),
                    ),
                    const PopupMenuItem(
                      value: 'chat',
                      height: 36,
                      child: Row(children: [Icon(Icons.chat_bubble_outline_rounded, size: 16), SizedBox(width: 8), Text('Open project chat')]),
                    ),
                    const PopupMenuItem(
                      value: 'edit',
                      height: 36,
                      child: Row(children: [Icon(Icons.edit_outlined, size: 16), SizedBox(width: 8), Text('Edit project')]),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      height: 36,
                      child: Row(children: [Icon(Icons.delete_outline_rounded, size: 16), SizedBox(width: 8), Text('Delete')]),
                    ),
                    if (filesLoading)
                      const PopupMenuItem(enabled: false, height: 28, child: Text('Loading files…', style: TextStyle(fontSize: 11.5))),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

String _formatProjectDate(String raw) {
  final dt = DateTime.tryParse(raw)?.toLocal();
  if (dt == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final now = DateTime.now();
  if (dt.year == now.year) return '${months[dt.month - 1]} ${dt.day}';
  return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
}
