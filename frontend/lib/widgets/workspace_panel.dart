import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../theme.dart';
import 'common.dart';
import 'composer.dart' show pickWorkspace;

class WorkspacePanel extends StatefulWidget {
  const WorkspacePanel({super.key});

  @override
  State<WorkspacePanel> createState() => _WorkspacePanelState();
}

class _WorkspacePanelState extends State<WorkspacePanel> {
  Map<String, dynamic>? _tree;
  String? _error;
  bool _loading = false;
  final Set<String> _expanded = {};
  String? _loadedPath;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (state.workspacePath != _loadedPath) {
      _loadedPath = state.workspacePath;
      _tree = null;
      _error = null;
      if (state.workspacePath.isNotEmpty) {
        _load(state.workspacePath, expandTop: true);
      }
    }
  }

  Future<void> _load(String path, {bool expandTop = false}) async {
    final state = AppScope.of(context, listen: false);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await state.fsTree(path);
      if (!mounted) return;
      setState(() {
        _tree = res;
        _loading = false;
        if (expandTop) {
          final children = res['children'];
          if (children is List) {
            for (final ch in children.take(12)) {
              if (ch is Map && ch['is_dir'] == true) {
                _expanded.add(ch['path'] as String);
              }
            }
          }
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _openFile(String path, String name) async {
    final state = AppScope.of(context, listen: false);
    try {
      final res = await state.fsReadFile(path);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => _FileViewerDialog(path: path, name: name, initialContent: res['content'] as String? ?? ''),
      );
      if (mounted) _load(state.workspacePath);
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final hasWorkspace = state.workspacePath.isNotEmpty;

    return Container(
      width: 320,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(14, 14, 8, 10),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.folder_open_rounded, size: 17, color: c.accent),
                    const SizedBox(width: 7),
                    Expanded(child: Text('Workspace', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text))),
                    IconButton(tooltip: 'Refresh files', iconSize: 17, icon: const Icon(Icons.refresh_rounded), onPressed: hasWorkspace ? () => _load(state.workspacePath) : null),
                    IconButton(
                      tooltip: 'Close panel',
                      iconSize: 17,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        state.workspacePanelOpen = false;
                        state.refresh();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                if (hasWorkspace)
                  Text(state.workspacePath, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted))
                else
                  Text('No folder selected', style: TextStyle(fontSize: 12.5, color: c.faint)),
                const SizedBox(height: 9),
                Row(
                  children: [
                    Expanded(child: _permissionChip(context, state, c)),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), minimumSize: const Size(0, 32)),
                      onPressed: () async {
                        await pickWorkspace(context, state);
                        if (!context.mounted) return;
                        final newPath = state.workspacePath;
                        _loadedPath = newPath;
                        _tree = null;
                        _expanded.clear();
                        if (newPath.isNotEmpty) _load(newPath, expandTop: true);
                        state.syncActiveConversationOptions();
                      },
                      child: Text(hasWorkspace ? 'Change' : 'Choose', style: const TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(child: _treeBody(context, state, c)),
          if (hasWorkspace)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
              child: Row(
                children: [
                  Icon(Icons.shield_outlined, size: 13, color: c.faint),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      switch (state.permissionMode) {
                        'accept_edits' => 'Edits allowed in workspace',
                        'full' => 'Edits + commands allowed',
                        _ => 'Read-only until you accept edits',
                      },
                      style: TextStyle(fontSize: 11, color: c.faint),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _permissionChip(BuildContext context, AppState state, AppColors c) {
    final label = switch (state.permissionMode) {
      'accept_edits' => 'Accept edits',
      'full' => 'Full access',
      _ => 'Ask first',
    };
    final color = switch (state.permissionMode) {
      'accept_edits' => c.warning,
      'full' => c.danger,
      _ => c.success,
    };
    return PopupMenuButton<String>(
      tooltip: 'Workspace permission mode',
      onSelected: (v) {
        state.setPermissionMode(v);
        state.syncActiveConversationOptions();
      },
      itemBuilder: (ctx) => [
        const PopupMenuItem(value: 'ask', height: 42, child: ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('Ask before edits', style: TextStyle(fontSize: 13)), subtitle: Text('Read-only tools', style: TextStyle(fontSize: 11.5)))),
        const PopupMenuItem(value: 'accept_edits', height: 42, child: ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('Accept edits', style: TextStyle(fontSize: 13)), subtitle: Text('Write files in workspace', style: TextStyle(fontSize: 11.5)))),
        const PopupMenuItem(value: 'full', height: 42, child: ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('Full access', style: TextStyle(fontSize: 13)), subtitle: Text('Also run shell commands', style: TextStyle(fontSize: 11.5)))),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withValues(alpha: 0.3))),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined, size: 14, color: color),
            const SizedBox(width: 5),
            Flexible(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color))),
            Icon(Icons.arrow_drop_down_rounded, size: 16, color: color),
          ],
        ),
      ),
    );
  }

  Widget _treeBody(BuildContext context, AppState state, AppColors c) {
    if (state.workspacePath.isEmpty) {
      return EmptyState(
        icon: Icons.folder_open_rounded,
        title: 'Open a folder',
        message: 'Choose a folder to give the assistant read access. You stay in control of edits and commands.',
        action: FilledButton.icon(
          onPressed: () async {
            await pickWorkspace(context, state);
            final newPath = state.workspacePath;
            _loadedPath = newPath;
            _tree = null;
            _expanded.clear();
            if (newPath.isNotEmpty) _load(newPath, expandTop: true);
            state.syncActiveConversationOptions();
          },
          icon: const Icon(Icons.folder_open_rounded, size: 16),
          label: const Text('Choose folder'),
        ),
      );
    }
    if (_loading && _tree == null) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(_error!, style: TextStyle(color: c.danger, fontSize: 12.5)),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: () => _load(state.workspacePath), child: const Text('Retry')),
          ],
        ),
      );
    }
    final children = (_tree?['children'] as List?) ?? const [];
    if (children.isEmpty) {
      return Center(child: Text('This folder is empty.', style: TextStyle(color: c.faint, fontSize: 12.5)));
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      children: _flatten(children, c, 0),
    );
  }

  List<Widget> _flatten(List<dynamic> nodes, AppColors c, int depth) {
    final out = <Widget>[];
    for (final raw in nodes) {
      if (raw is! Map) continue;
      final name = raw['name'] as String? ?? '';
      final path = raw['path'] as String? ?? '';
      final isDir = raw['is_dir'] == true;
      final children = (raw['children'] as List?) ?? const [];
      final expanded = _expanded.contains(path);
      out.add(HoverBuilder(
        onTap: () {
          if (isDir) {
            setState(() {
              if (expanded) {
                _expanded.remove(path);
              } else {
                _expanded.add(path);
              }
            });
          } else {
            _openFile(path, name);
          }
        },
        builder: (context, hovering) => Container(
          padding: EdgeInsets.only(left: 10.0 + depth * 14, right: 8, top: 5, bottom: 5),
          color: hovering ? c.card : Colors.transparent,
          child: Row(
            children: [
              if (isDir)
                RotatingChevron(expanded: expanded, color: c.faint)
              else
                const SizedBox(width: 18),
              Icon(
                isDir ? (expanded ? Icons.folder_open_rounded : Icons.folder_rounded) : _fileIcon(name),
                size: 15,
                color: isDir ? c.warning : c.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.text, fontWeight: isDir ? FontWeight.w600 : FontWeight.w400)),
              ),
            ],
          ),
        ),
      ));
      if (isDir && expanded && children.isNotEmpty) {
        out.addAll(_flatten(children, c, depth + 1));
      }
    }
    return out;
  }

  IconData _fileIcon(String name) {
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    return switch (ext) {
      'dart' || 'rs' || 'py' || 'js' || 'ts' || 'tsx' || 'jsx' || 'go' || 'java' || 'c' || 'cpp' || 'h' || 'rb' || 'php' || 'swift' || 'kt' => Icons.code_rounded,
      'md' || 'txt' || 'rst' => Icons.article_outlined,
      'json' || 'yaml' || 'yml' || 'toml' || 'xml' || 'lock' => Icons.data_object_rounded,
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'svg' || 'ico' => Icons.image_outlined,
      'html' || 'htm' || 'css' || 'scss' => Icons.language_rounded,
      'sh' || 'bash' || 'zsh' || 'fish' => Icons.terminal_rounded,
      _ => Icons.insert_drive_file_outlined,
    };
  }
}

class _FileViewerDialog extends StatefulWidget {
  final String path;
  final String name;
  final String initialContent;

  const _FileViewerDialog({required this.path, required this.name, required this.initialContent});

  @override
  State<_FileViewerDialog> createState() => _FileViewerDialogState();
}

class _FileViewerDialogState extends State<_FileViewerDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialContent);
  bool _editing = false;
  bool _saving = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final state = AppScope.of(context, listen: false);
    setState(() => _saving = true);
    try {
      await state.fsWriteFile(widget.path, _controller.text);
      if (!mounted) return;
      setState(() {
        _saving = false;
        _editing = false;
      });
      showToast(context, 'Saved ${widget.name}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860, maxHeight: 720),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
              child: Row(
                children: [
                  Icon(Icons.insert_drive_file_outlined, size: 18, color: c.muted),
                  const SizedBox(width: 8),
                  Expanded(child: Text(widget.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text))),
                  TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _controller.text));
                      showToast(context, 'Copied file contents');
                    },
                    icon: const Icon(Icons.content_copy_rounded, size: 15),
                    label: const Text('Copy'),
                  ),
                  if (!_editing)
                    TextButton.icon(
                      onPressed: () => setState(() => _editing = true),
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Edit'),
                    )
                  else ...[
                    TextButton(onPressed: () => setState(() => _editing = false), child: const Text('Cancel')),
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'Saving…' : 'Save'),
                    ),
                  ],
                  IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border), bottom: BorderSide(color: c.border))),
              child: Row(
                children: [
                  Expanded(child: Text(widget.path, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.muted))),
                  Text('${_controller.text.length} chars', style: TextStyle(fontSize: 11, color: c.faint)),
                ],
              ),
            ),
            Expanded(
              child: _editing
                  ? Padding(
                      padding: const EdgeInsets.all(12),
                      child: TextField(
                        controller: _controller,
                        maxLines: null,
                        expands: true,
                        style: TextStyle(fontFamily: 'monospace', fontSize: 12.8, height: 1.5, color: c.text),
                        decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.all(12)),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: SizedBox(
                        width: double.infinity,
                        child: SelectableText(
                          widget.initialContent.isEmpty ? '(empty file)' : widget.initialContent,
                          style: TextStyle(fontFamily: 'monospace', fontSize: 12.8, height: 1.55, color: c.text),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
