import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';

class ProjectsView extends StatelessWidget {
  const ProjectsView({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Column(
      children: [
        SectionHeader(
          title: 'Projects',
          subtitle: 'Keep chats, shared instructions, and context together around a body of work.',
          actions: [
            FilledButton.icon(
              onPressed: () => _openEditor(context, state),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('New project'),
            ),
          ],
        ),
        Expanded(
          child: state.projects.isEmpty
              ? EmptyState(
                  icon: Icons.folder_outlined,
                  title: 'No projects yet',
                  message: 'Create a project to give every chat inside it the same instructions and background knowledge.',
                  action: FilledButton.icon(
                    onPressed: () => _openEditor(context, state),
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Create a project'),
                  ),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final cols = (constraints.maxWidth / 320).floor().clamp(1, 4);
                    return GridView.builder(
                      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cols,
                        mainAxisSpacing: 14,
                        crossAxisSpacing: 14,
                        childAspectRatio: cols == 1 ? 2.4 : 1.55,
                      ),
                      itemCount: state.projects.length,
                      itemBuilder: (context, index) {
                        final p = state.projects[index];
                        return _ProjectCard(project: p);
                      },
                    );
                  },
                ),
        ),
      ],
    );
  }

  static Future<void> _openEditor(BuildContext context, AppState state, {Project? project}) async {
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
}

class _ProjectCard extends StatelessWidget {
  final Project project;

  const _ProjectCard({required this.project});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final convs = state.conversationsForProject(project.id);
    return HoverBuilder(
      onTap: () {
        state.activeProjectId = project.id;
        state.startNewChat(projectId: project.id);
      },
      builder: (context, hovering) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: hovering ? c.card : c.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: hovering ? c.accent.withValues(alpha: 0.45) : c.border),
            boxShadow: hovering ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.05), blurRadius: 16, offset: const Offset(0, 4))] : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(9)),
                    alignment: Alignment.center,
                    child: Icon(Icons.folder_special_outlined, size: 18, color: c.accent),
                  ),
                  const Spacer(),
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                    tooltip: 'Project options',
                    onSelected: (v) async {
                      if (v == 'edit') {
                        await ProjectsView._openEditor(context, state, project: project);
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
                          } catch (e) {
                            if (context.mounted) showToast(context, '$e', error: true);
                          }
                        }
                      }
                    },
                    itemBuilder: (ctx) => const [
                      PopupMenuItem(value: 'edit', height: 36, child: Text('Edit project')),
                      PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(project.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: c.text)),
              const SizedBox(height: 5),
              Expanded(
                child: Text(
                  project.description.isEmpty ? 'No description' : project.description,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.8, color: project.description.isEmpty ? c.faint : c.muted, height: 1.45),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Icon(Icons.chat_bubble_outline_rounded, size: 13, color: c.faint),
                  const SizedBox(width: 4),
                  Text('${project.conversationCount > 0 ? project.conversationCount : convs.length} chat${(project.conversationCount > 0 ? project.conversationCount : convs.length) == 1 ? '' : 's'}', style: TextStyle(fontSize: 11.5, color: c.faint)),
                  if (project.instructions.trim().isNotEmpty) ...[
                    const SizedBox(width: 10),
                    Icon(Icons.notes_rounded, size: 13, color: c.faint),
                    const SizedBox(width: 4),
                    Text('Instructions', style: TextStyle(fontSize: 11.5, color: c.faint)),
                  ],
                  const Spacer(),
                  Icon(Icons.arrow_forward_rounded, size: 15, color: hovering ? c.accent : c.faint),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
