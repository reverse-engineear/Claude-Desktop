import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../native_dialogs.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart';

Future<void> showProjectKnowledgeDialog(BuildContext context, Project project) {
  return showDialog<void>(
    context: context,
    builder: (_) => ProjectKnowledgeDialog(projectId: project.id),
  );
}

class ProjectKnowledgeDialog extends StatefulWidget {
  final String projectId;

  const ProjectKnowledgeDialog({super.key, required this.projectId});

  @override
  State<ProjectKnowledgeDialog> createState() => _ProjectKnowledgeDialogState();
}

class _ProjectKnowledgeDialogState extends State<ProjectKnowledgeDialog> {
  bool _loading = true;
  bool _adding = false;
  String? _error;
  bool _didInit = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_didInit) return;
    _didInit = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _reload(AppScope.of(context, listen: false));
    });
  }

  Future<void> _reload(AppState state) async {
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      await state.loadProjectFiles(widget.projectId);
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final project = state.projectById(widget.projectId);
    final files = state.projectFiles[widget.projectId] ?? const <ProjectFile>[];
    final convs = state.conversationsForProject(widget.projectId);
    final screen = MediaQuery.sizeOf(context);
    final dialogWidth = (screen.width - 72).clamp(240.0, 760.0).toDouble();
    final dialogHeight = (screen.height - 120).clamp(280.0, 680.0).toDouble();

    return Dialog(
      backgroundColor: c.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: c.border)),
      insetPadding: const EdgeInsets.all(24),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 14),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(10)),
                    alignment: Alignment.center,
                    child: Icon(Icons.folder_special_outlined, size: 19, color: c.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project?.name ?? 'Project',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${files.length} knowledge file${files.length == 1 ? '' : 's'} · ${convs.length} chat${convs.length == 1 ? '' : 's'}',
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh files',
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                    onPressed: _loading ? null : () => _reload(state),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            if (_adding || (_loading && files.isNotEmpty))
              LinearProgressIndicator(minHeight: 2, color: c.accent, backgroundColor: c.border),
            Divider(height: 1, color: c.border),
            Expanded(
              child: project == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'This project no longer exists.',
                          style: TextStyle(fontSize: 13.5, color: c.muted),
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (project.description.trim().isNotEmpty) ...[
                            Text(
                              project.description.trim(),
                              style: TextStyle(fontSize: 13, color: c.muted, height: 1.45),
                            ),
                            const SizedBox(height: 14),
                          ],
                          if (project.instructions.trim().isNotEmpty) ...[
                            _sectionTitle(c, Icons.notes_rounded, 'Instructions'),
                            const SizedBox(height: 8),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: c.card,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: c.border),
                              ),
                              child: SelectableText(
                                project.instructions,
                                style: TextStyle(fontSize: 12.8, color: c.text, height: 1.5),
                              ),
                            ),
                            const SizedBox(height: 18),
                          ],
                          Row(
                            children: [
                              Expanded(child: _sectionTitle(c, Icons.attach_file_rounded, 'Knowledge files')),
                              Pill('${files.length}', color: c.muted, background: c.card, fontSize: 10.5),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: _adding ? null : () => _addFromPath(state),
                                icon: const Icon(Icons.add_rounded, size: 16),
                                label: const Text('Add from file path'),
                              ),
                              OutlinedButton.icon(
                                onPressed: _adding ? null : () => _pasteText(state),
                                icon: const Icon(Icons.content_paste_rounded, size: 15),
                                label: const Text('Paste text'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (_error != null && files.isEmpty)
                            _errorCard(c, _error!, onRetry: () => _reload(state))
                          else if (_loading && files.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 22),
                              child: Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                                ),
                              ),
                            )
                          else if (files.isEmpty)
                            _noteCard(
                              c,
                              Icons.note_add_outlined,
                              'No knowledge files yet',
                              'Add reference docs, notes, or specs to give every chat in this project more context.',
                            )
                          else ...[
                            if (_error != null) ...[
                              _errorCard(c, _error!, onRetry: () => _reload(state)),
                              const SizedBox(height: 8),
                            ],
                            ...files.map((f) => _fileTile(context, state, c, f)),
                          ],
                          const SizedBox(height: 18),
                          Row(
                            children: [
                              Expanded(child: _sectionTitle(c, Icons.chat_bubble_outline_rounded, 'Project chats')),
                              Pill('${convs.length}', color: c.muted, background: c.card, fontSize: 10.5),
                              const SizedBox(width: 6),
                              TextButton.icon(
                                onPressed: () => _newChat(state),
                                icon: const Icon(Icons.add_comment_outlined, size: 15),
                                label: const Text('New chat in project'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (convs.isEmpty)
                            _noteCard(
                              c,
                              Icons.forum_outlined,
                              'No chats in this project yet',
                              "Start a chat to use this project's instructions and knowledge.",
                            )
                          else
                            ...convs.map((conv) => _conversationTile(context, c, conv)),
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(AppColors c, IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: c.accent),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text)),
      ],
    );
  }

  Widget _noteCard(AppColors c, IconData icon, String title, String message) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: c.faint),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: c.text)),
                const SizedBox(height: 3),
                Text(message, style: TextStyle(fontSize: 12.2, color: c.muted, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorCard(AppColors c, String message, {required VoidCallback onRetry}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.dangerSoft,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 18, color: c.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(message, style: TextStyle(fontSize: 12.3, color: c.text, height: 1.4)),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(foregroundColor: c.danger, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4)),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _fileTile(BuildContext context, AppState state, AppColors c, ProjectFile file) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border),
            ),
            alignment: Alignment.center,
            child: Icon(_iconForFile(file), size: 16, color: c.accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  file.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.4, fontWeight: FontWeight.w600, color: c.text),
                ),
                const SizedBox(height: 2),
                Text(
                  '${file.mime} · ${_formatBytes(file.size)} · ${formatDate(file.createdAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: c.muted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'View content',
            icon: const Icon(Icons.visibility_outlined, size: 19),
            onPressed: () => _showFilePreview(context, file),
          ),
          IconButton(
            tooltip: 'Delete file',
            icon: Icon(Icons.delete_outline_rounded, size: 19, color: c.danger),
            onPressed: _adding ? null : () => _deleteFile(state, file),
          ),
        ],
      ),
    );
  }

  Widget _conversationTile(BuildContext context, AppColors c, Conversation conv) {
    return HoverBuilder(
      onTap: () => _openConversation(context, conv),
      builder: (context, hovering) => Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: hovering ? c.card : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: hovering ? c.border : Colors.transparent),
        ),
        child: Row(
          children: [
            Icon(Icons.chat_bubble_outline_rounded, size: 16, color: hovering ? c.accent : c.muted),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    conv.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w500, color: c.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${conv.messageCount} message${conv.messageCount == 1 ? '' : 's'} · ${relativeTime(conv.updatedAt)}',
                    style: TextStyle(fontSize: 11.5, color: c.faint),
                  ),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_rounded, size: 16, color: hovering ? c.accent : c.faint),
          ],
        ),
      ),
    );
  }

  Future<void> _openConversation(BuildContext context, Conversation conv) async {
    final state = AppScope.of(context, listen: false);
    Navigator.of(context).pop();
    await state.openConversation(conv.id);
  }

  void _newChat(AppState state) {
    Navigator.of(context).pop();
    state.activeProjectId = widget.projectId;
    state.startNewChat(projectId: widget.projectId);
  }

  Future<void> _addFromPath(AppState state) async {
    String? path;
    if (NativeDialogs.isSupported) {
      try {
        path = await NativeDialogs.pickFile(
          title: 'Add project file',
          filters: const [
            'Documents|*.md;*.txt;*.pdf;*.csv;*.json;*.doc;*.docx',
            'All files|*.*',
          ],
        );
        if (path == null || path.trim().isEmpty) return;
      } on MissingPluginException {
        path = null;
      } catch (e) {
        if (mounted) showToast(context, 'Could not open file picker: $e', error: true);
        return;
      }
    }
    if (!mounted) return;
    if (path == null) {
    final pathCtl = TextEditingController();
    path = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: const Text('Add from file path'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The engine reads the file from disk and attaches it as project knowledge (max 2 MB).',
                  style: TextStyle(fontSize: 13.2, color: c.muted, height: 1.45),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pathCtl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'File path',
                    hintText: r'e.g. C:\notes\spec.md or ~/docs/spec.md',
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Use the absolute path on the machine running the engine.',
                  style: TextStyle(fontSize: 11.8, color: c.faint),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final p = pathCtl.text.trim();
                if (p.isEmpty) {
                  showToast(ctx, 'File path is required', error: true);
                  return;
                }
                Navigator.pop(ctx, p);
              },
              child: const Text('Add file'),
            ),
          ],
        );
      },
    );
    }
    if (path == null || !mounted) return;
    setState(() => _adding = true);
    try {
      await state.addProjectFile(widget.projectId, {'path': path});
      if (mounted) showToast(context, 'Added file from path');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _pasteText(AppState state) async {
    final nameCtl = TextEditingController();
    final contentCtl = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return AlertDialog(
          title: const Text('Paste text as knowledge'),
          content: SizedBox(
            width: 560,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Paste notes, requirements, or reference material. It becomes available to every chat in this project.',
                  style: TextStyle(fontSize: 13.2, color: c.muted, height: 1.45),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: nameCtl,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'File name', hintText: 'e.g. notes.md'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: contentCtl,
                  minLines: 6,
                  maxLines: 10,
                  decoration: const InputDecoration(
                    labelText: 'Content',
                    hintText: 'Paste knowledge here…',
                    alignLabelWithHint: true,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final content = contentCtl.text;
                if (content.trim().isEmpty) {
                  showToast(ctx, 'Content is required', error: true);
                  return;
                }
                final name = nameCtl.text.trim().isEmpty ? 'knowledge.md' : nameCtl.text.trim();
                Navigator.pop(ctx, {'name': name, 'content': content});
              },
              child: const Text('Add file'),
            ),
          ],
        );
      },
    );
    if (result == null || !mounted) return;
    setState(() => _adding = true);
    try {
      await state.addProjectFile(widget.projectId, {
        'name': result['name'] ?? 'knowledge.md',
        'content': result['content'] ?? '',
      });
      if (mounted) showToast(context, 'Text added to project knowledge');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _deleteFile(AppState state, ProjectFile file) async {
    final c = AppColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete file?'),
        content: Text('Remove "${file.name}" from project knowledge? This cannot be undone.'),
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
    if (ok != true || !mounted) return;
    setState(() => _adding = true);
    try {
      await state.deleteProjectFile(widget.projectId, file.id);
      if (mounted) showToast(context, 'File deleted');
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _showFilePreview(BuildContext context, ProjectFile file) async {
    final c = AppColors.of(context);
    final isMarkdown = file.mime.toLowerCase().contains('markdown') || file.name.toLowerCase().endsWith('.md');
    final isBinary = file.mime.toLowerCase().startsWith('image/') || file.mime.toLowerCase() == 'application/pdf';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(_iconForFile(file), size: 20, color: c.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(file.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        content: SizedBox(
          width: 720,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${file.mime} · ${_formatBytes(file.size)} · ${formatDate(file.createdAt)}',
                style: TextStyle(fontSize: 12, color: c.muted),
              ),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 440),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: c.codeBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: c.border),
                  ),
                  child: SingleChildScrollView(
                    child: isBinary
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Binary file stored as base64 content. Preview is not rendered inline.',
                                style: TextStyle(fontSize: 12.5, color: c.muted),
                              ),
                              const SizedBox(height: 8),
                              SelectableText(
                                file.content,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontFamilyFallback: kMonoFallback,
                                  fontSize: 12.2,
                                  height: 1.5,
                                  color: c.text,
                                ),
                              ),
                            ],
                          )
                        : isMarkdown
                            ? MarkdownView(file.content)
                            : SelectableText(
                                file.content.isEmpty ? '(empty file)' : file.content,
                                style: TextStyle(
                                  fontFamily: 'monospace',
                                  fontFamilyFallback: kMonoFallback,
                                  fontSize: 12.5,
                                  height: 1.5,
                                  color: c.text,
                                ),
                              ),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: file.content));
              showToast(ctx, 'File content copied');
            },
            icon: const Icon(Icons.content_copy_rounded, size: 15),
            label: const Text('Copy content'),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  IconData _iconForFile(ProjectFile file) {
    final mime = file.mime.toLowerCase();
    final name = file.name.toLowerCase();
    if (mime.startsWith('image/') || name.endsWith('.png') || name.endsWith('.jpg') || name.endsWith('.jpeg') || name.endsWith('.svg')) {
      return Icons.image_outlined;
    }
    if (mime == 'application/pdf' || name.endsWith('.pdf')) return Icons.picture_as_pdf_outlined;
    if (mime.contains('json') || name.endsWith('.json')) return Icons.data_object_rounded;
    if (mime.contains('markdown') || name.endsWith('.md')) return Icons.article_outlined;
    if (name.endsWith('.dart') || name.endsWith('.rs') || name.endsWith('.py') || name.endsWith('.js') || name.endsWith('.ts')) {
      return Icons.code_rounded;
    }
    if (mime.contains('csv') || name.endsWith('.csv')) return Icons.table_chart_outlined;
    return Icons.description_outlined;
  }

  String _formatBytes(int size) {
    if (size < 1024) return '$size B';
    if (size < 1024 * 1024) return '${(size / 1024).toStringAsFixed(1)} KB';
    return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
}
