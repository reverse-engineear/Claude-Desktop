import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../theme.dart';
import 'common.dart';
import 'composer.dart' show pickWorkspace;
import 'markdown_view.dart' show kMonoFallback;
import 'workspace_common.dart';
import 'workspace_git_tab.dart';
import 'workspace_preview_tab.dart';
import 'workspace_terminal_tab.dart';

enum _WorkspaceTab { files, changes, terminal, preview, tasks, plan }

enum _FileDialogAction { closed, saved, renamed, deleted }

class _FileDialogResult {
  final _FileDialogAction action;
  final String? path;
  const _FileDialogResult(this.action, {this.path});
}

class WorkspacePanel extends StatefulWidget {
  const WorkspacePanel({super.key});

  @override
  State<WorkspacePanel> createState() => _WorkspacePanelState();
}

class _WorkspacePanelState extends State<WorkspacePanel> {
  _WorkspaceTab _tab = _WorkspaceTab.files;

  // Files / tree
  Map<String, dynamic>? _tree;
  List<String> _treeFiles = const [];
  String? _error;
  bool _loading = false;
  final Set<String> _expanded = {};
  String? _loadedPath;
  int _treeReq = 0;
  bool _fsBusy = false;

  // File search
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;
  String _searchQuery = '';
  bool _searchRegex = false;
  bool _searchLoading = false;
  String? _searchError;
  List<Map<String, dynamic>> _searchResults = [];
  bool _searchTruncated = false;
  int _searchScanned = 0;
  int _searchToken = 0;

  // Shared selection / refresh
  String? _selectedFilePath;
  int _gitChangeCount = 0;
  int _refreshToken = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (state.workspacePath != _loadedPath) {
      final newPath = state.workspacePath;
      _resetWorkspace(newPath);
      if (newPath.isNotEmpty) {
        _loadTree(newPath, expandTop: true);
      }
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _resetWorkspace(String path) {
    _treeReq++;
    _searchToken++;
    _searchDebounce?.cancel();
    _loadedPath = path;
    _tree = null;
    _treeFiles = const [];
    _error = null;
    _loading = false;
    _expanded.clear();
    _fsBusy = false;
    _searchController.clear();
    _searchQuery = '';
    _searchResults = [];
    _searchError = null;
    _searchLoading = false;
    _searchTruncated = false;
    _searchScanned = 0;
    _selectedFilePath = null;
    _gitChangeCount = 0;
    _refreshToken = 0;
  }

  Future<void> _loadTree(String path, {bool expandTop = false}) async {
    if (path.isEmpty) return;
    final req = ++_treeReq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.fsTree(path);
      if (!mounted || req != _treeReq || _loadedPath != path) return;
      setState(() {
        _tree = res;
        _treeFiles = _collectFiles(res);
        _loading = false;
        _error = null;
        if (expandTop) {
          final children = res['children'];
          if (children is List) {
            for (final ch in children.take(12)) {
              if (ch is Map && ch['is_dir'] == true && ch['path'] is String) {
                _expanded.add(ch['path'] as String);
              }
            }
          }
        }
      });
    } catch (e) {
      if (!mounted || req != _treeReq || _loadedPath != path) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  List<String> _collectFiles(dynamic tree) {
    final out = <String>[];
    void walk(dynamic nodes) {
      if (nodes is! List) return;
      for (final raw in nodes) {
        if (raw is! Map) continue;
        if (raw['is_dir'] == true) {
          walk(raw['children']);
        } else {
          final p = raw['path'];
          if (p is String && p.isNotEmpty) out.add(p);
        }
      }
    }
    if (tree is Map) walk(tree['children']);
    return out;
  }

  Future<void> _pickWorkspace() async {
    final state = AppScope.of(context, listen: false);
    await pickWorkspace(context, state);
    if (!mounted) return;
    final newPath = state.workspacePath;
    if (newPath.isEmpty) return;
    if (newPath != _loadedPath) {
      setState(() => _resetWorkspace(newPath));
      await _loadTree(newPath, expandTop: true);
    } else {
      await _loadTree(newPath);
    }
    if (!mounted) return;
    state.syncActiveConversationOptions();
  }

  Future<void> _refreshAll() async {
    final state = AppScope.of(context, listen: false);
    final path = state.workspacePath;
    if (path.isEmpty) return;
    setState(() => _refreshToken++);
    await _loadTree(path);
  }

  // ---------------------------------------------------------------------------
  // Search
  // ---------------------------------------------------------------------------

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    final q = value.trim();
    final token = ++_searchToken;
    setState(() {
      _searchQuery = q;
      if (q.isEmpty) {
        _searchResults = [];
        _searchLoading = false;
        _searchError = null;
        _searchTruncated = false;
        _searchScanned = 0;
      }
    });
    if (q.isEmpty) return;
    _searchDebounce = Timer(const Duration(milliseconds: 320), () => _runSearch(q, token));
  }

  Future<void> _runSearch(String query, int token) async {
    final root = _loadedPath ?? '';
    if (root.isEmpty) return;
    setState(() {
      _searchLoading = true;
      _searchError = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.workspaceSearch(root, query, regex: _searchRegex);
      if (!mounted || token != _searchToken) return;
      setState(() {
        _searchResults = wsMapList(res['matches']);
        _searchTruncated = wsBool(res['truncated']);
        _searchScanned = wsInt(res['scanned_files']);
        _searchLoading = false;
        _searchError = null;
      });
    } catch (e) {
      if (!mounted || token != _searchToken) return;
      setState(() {
        _searchLoading = false;
        _searchError = '$e';
        _searchResults = [];
      });
    }
  }

  void _toggleSearchRegex() {
    setState(() => _searchRegex = !_searchRegex);
    if (_searchQuery.isNotEmpty) {
      _searchDebounce?.cancel();
      final token = ++_searchToken;
      _runSearch(_searchQuery, token);
    }
  }

  void _clearSearch() {
    _searchDebounce?.cancel();
    _searchToken++;
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _searchResults = [];
      _searchError = null;
      _searchLoading = false;
      _searchTruncated = false;
      _searchScanned = 0;
    });
  }

  // ---------------------------------------------------------------------------
  // File create / open
  // ---------------------------------------------------------------------------

  Future<void> _newFile() async {
    final state = AppScope.of(context, listen: false);
    final root = state.workspacePath;
    if (root.isEmpty || _fsBusy) return;
    final input = await wsPromptText(
      context,
      title: 'New file',
      helper: 'Enter a file path relative to the workspace root.',
      hint: 'e.g. src/notes.md',
      label: 'File path',
      confirmLabel: 'Create',
    );
    if (!mounted || input == null || input.trim().isEmpty) return;
    final abs = wsResolvePath(root, input);
    setState(() => _fsBusy = true);
    try {
      await state.workspaceFs('write', {'path': abs, 'content': ''});
      if (!mounted) return;
      showToast(context, 'Created ${wsBaseName(abs)}');
      await _loadTree(root);
      if (!mounted) return;
      setState(() => _fsBusy = false);
      await _openFile(abs, wsBaseName(abs));
    } catch (e) {
      if (!mounted) return;
      setState(() => _fsBusy = false);
      showToast(context, '$e', error: true);
    }
  }

  Future<void> _newFolder() async {
    final state = AppScope.of(context, listen: false);
    final root = state.workspacePath;
    if (root.isEmpty || _fsBusy) return;
    final input = await wsPromptText(
      context,
      title: 'New folder',
      helper: 'Enter a folder path relative to the workspace root.',
      hint: 'e.g. assets/images',
      label: 'Folder path',
      confirmLabel: 'Create',
    );
    if (!mounted || input == null || input.trim().isEmpty) return;
    final abs = wsResolvePath(root, input);
    setState(() => _fsBusy = true);
    try {
      await state.workspaceFs('mkdir', {'path': abs});
      if (!mounted) return;
      showToast(context, 'Created folder ${wsBaseName(abs)}');
      setState(() => _fsBusy = false);
      await _loadTree(root);
    } catch (e) {
      if (!mounted) return;
      setState(() => _fsBusy = false);
      showToast(context, '$e', error: true);
    }
  }

  Future<void> _openFile(String path, String name, {int? line}) async {
    final state = AppScope.of(context, listen: false);
    setState(() {
      _selectedFilePath = path;
    });
    String initial = '';
    final ext = wsExt(path);
    final special = wsIsRasterImage(path) || ext == 'pdf';
    if (!special) {
      try {
        final res = await state.fsReadFile(path);
        initial = wsStr(res['content']);
      } catch (e) {
        if (mounted) showToast(context, '$e', error: true);
        return;
      }
    }
    if (!mounted) return;
    final result = await showDialog<_FileDialogResult>(
      context: context,
      builder: (_) => _FileViewerDialog(
        path: path,
        name: name,
        initialContent: initial,
        initialLine: line,
      ),
    );
    if (!mounted) return;
    if (result != null) {
      switch (result.action) {
        case _FileDialogAction.deleted:
          if (_selectedFilePath == path) {
            setState(() => _selectedFilePath = null);
          }
          showToast(context, 'Deleted $name');
          break;
        case _FileDialogAction.renamed:
          final newPath = result.path ?? path;
          if (_selectedFilePath == path) {
            setState(() => _selectedFilePath = newPath);
          }
          showToast(context, 'Renamed to ${wsBaseName(newPath)}');
          break;
        case _FileDialogAction.saved:
        case _FileDialogAction.closed:
          break;
      }
    }
    if (!mounted) return;
    await _loadTree(state.workspacePath);
    if (!mounted) return;
    setState(() => _refreshToken++);
  }

  // ---------------------------------------------------------------------------
  // Build
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final hasWorkspace = state.workspacePath.isNotEmpty;
    final desiredTab = state.workspaceTab.clamp(0, _WorkspaceTab.values.length - 1);
    if (desiredTab != _tab.index) {
      _tab = _WorkspaceTab.values[desiredTab];
    }

    return Container(
      width: 390,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(left: BorderSide(color: c.border)),
      ),
      child: Column(
        children: [
          _header(context, state, c, hasWorkspace),
          _tabBar(c, hasWorkspace),
          Expanded(
            child: _tab == _WorkspaceTab.tasks
                ? _tasksTab(context, state, c)
                : _tab == _WorkspaceTab.plan
                    ? _planTab(context, state, c)
                    : hasWorkspace
                        ? IndexedStack(
                            index: _tab.index.clamp(0, 3),
                            sizing: StackFit.expand,
                            children: [
                              _filesTab(context, state, c),
                              WorkspaceGitTab(
                                key: ValueKey('git:${state.workspacePath}'),
                                path: state.workspacePath,
                                refreshToken: _refreshToken,
                                onCountChanged: (count) {
                                  if (mounted && count != _gitChangeCount) {
                                    setState(() => _gitChangeCount = count);
                                  }
                                },
                              ),
                              WorkspaceTerminalTab(
                                key: ValueKey('term:${state.workspacePath}'),
                                path: state.workspacePath,
                              ),
                              WorkspacePreviewTab(
                                key: ValueKey('preview:${state.workspacePath}'),
                                path: state.workspacePath,
                                files: _treeFiles,
                                selectedPath: _selectedFilePath,
                                refreshToken: _refreshToken,
                              ),
                            ],
                          )
                        : _noWorkspace(context, state, c, _tab),
          ),
          if (hasWorkspace) _permissionFooter(state, c),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, AppState state, AppColors c, bool hasWorkspace) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 11, 6, 9),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.folder_open_rounded, size: 17, color: c.accent),
              const SizedBox(width: 7),
              Expanded(
                child: Text('Workspace', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text)),
              ),
              IconButton(
                tooltip: 'Refresh workspace',
                padding: const EdgeInsets.all(5),
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                iconSize: 17,
                icon: const Icon(Icons.refresh_rounded),
                onPressed: hasWorkspace ? _refreshAll : null,
              ),
              IconButton(
                tooltip: 'Close panel',
                padding: const EdgeInsets.all(5),
                constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                iconSize: 17,
                icon: const Icon(Icons.close_rounded),
                onPressed: () {
                  state.workspacePanelOpen = false;
                  state.refresh();
                },
              ),
            ],
          ),
          const SizedBox(height: 1),
          if (hasWorkspace)
            Tooltip(
              message: state.workspacePath,
              child: Text(
                state.workspacePath,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11, color: c.muted),
              ),
            )
          else
            Text('No folder selected', style: TextStyle(fontSize: 12, color: c.faint)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: _permissionChip(context, state, c)),
              const SizedBox(width: 6),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  minimumSize: const Size(0, 32),
                  textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
                onPressed: _pickWorkspace,
                child: Text(hasWorkspace ? 'Change' : 'Choose'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tabBar(AppColors c, bool hasWorkspace) {
    Widget tabButton(_WorkspaceTab tab, IconData icon, String label, {int? badge}) {
      final active = _tab == tab;
      final enabled = hasWorkspace || tab == _WorkspaceTab.tasks || tab == _WorkspaceTab.plan;
      return Expanded(
        child: InkWell(
          borderRadius: BorderRadius.circular(7),
          onTap: enabled
              ? () {
                  final state = AppScope.of(context, listen: false);
                  state.workspaceTab = tab.index;
                  setState(() => _tab = tab);
                }
              : null,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 130),
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 3),
            decoration: BoxDecoration(
              color: active ? c.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: active ? c.accent.withValues(alpha: 0.35) : Colors.transparent),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 13.5, color: active ? c.accent : (enabled ? c.muted : c.faint)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10, fontWeight: active ? FontWeight.w700 : FontWeight.w500, color: active ? c.accent : (enabled ? c.muted : c.faint)),
                  ),
                ),
                if (badge != null && badge > 0) ...[
                  const SizedBox(width: 3),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(20)),
                    child: Text(
                      badge > 99 ? '99+' : '$badge',
                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: Colors.white, height: 1.1),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 7),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
      child: Row(
        children: [
          tabButton(_WorkspaceTab.files, Icons.folder_outlined, 'Files'),
          const SizedBox(width: 2),
          tabButton(_WorkspaceTab.changes, Icons.difference_outlined, 'Diff', badge: _gitChangeCount),
          const SizedBox(width: 2),
          tabButton(_WorkspaceTab.terminal, Icons.terminal_rounded, 'Term'),
          const SizedBox(width: 2),
          tabButton(_WorkspaceTab.preview, Icons.visibility_outlined, 'Preview'),
          const SizedBox(width: 2),
          tabButton(_WorkspaceTab.tasks, Icons.task_alt_rounded, 'Tasks'),
          const SizedBox(width: 2),
          tabButton(_WorkspaceTab.plan, Icons.checklist_rounded, 'Plan'),
        ],
      ),
    );
  }

  Widget _tasksTab(BuildContext context, AppState state, AppColors c) {
    final results = <String, bool>{};
    for (final m in state.messages) {
      for (final b in m.blocks) {
        if (b.type == 'tool_result' && b.toolUseId != null) {
          results[b.toolUseId!] = b.isError;
        }
      }
    }
    final tasks = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final m in state.messages) {
      for (final b in m.blocks) {
        if (b.type == 'tool_use' && b.id != null) {
          if (!seen.add(b.id!)) continue;
          tasks.add({
            'id': b.id,
            'name': b.name ?? 'tool',
            'input': b.input,
            'done': results.containsKey(b.id),
            'error': results[b.id] ?? false,
            'running': false,
          });
        }
      }
    }
    if (state.live.runningTool != null) {
      tasks.add({
        'id': state.live.runningToolId ?? 'live',
        'name': state.live.runningTool,
        'input': const {},
        'done': false,
        'error': false,
        'running': true,
      });
    }
    final running = tasks.where((t) => t['running'] == true || !(t['done'] == true)).toList();
    final completed = tasks.where((t) => t['done'] == true && t['running'] != true).toList();

    String summary(dynamic input) {
      if (input is Map) {
        for (final k in ['path', 'command', 'query', 'url', 'name', 'pattern']) {
          final v = input[k];
          if (v is String && v.trim().isNotEmpty) return v.trim();
        }
      }
      return '';
    }

    Widget row(Map<String, dynamic> t, {required bool isRunning}) {
      final name = '${t['name']}';
      final isError = t['error'] == true;
      final sub = summary(t['input']);
      final badge = switch (name) {
        'run_command' => 'Bash',
        'web_search' || 'deep_research' || 'fetch_url' => 'Web',
        'read_file' || 'write_file' || 'edit_file' || 'list_directory' || 'search_files' => 'File',
        _ => name.startsWith('mcp__') ? 'Agent' : 'Tool',
      };
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border.withValues(alpha: 0.7))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: isRunning
                  ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent))
                  : Icon(isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded, size: 15, color: isError ? c.danger : c.success),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name.replaceAll('_', ' '), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                  if (sub.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.muted, fontFamily: 'monospace')),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(6), border: Border.all(color: c.border)),
              child: Text(badge, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600, color: c.muted)),
            ),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      children: [
        Row(
          children: [
            Icon(Icons.task_alt_rounded, size: 16, color: c.accent),
            const SizedBox(width: 6),
            Text('Tasks', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text)),
            const Spacer(),
            Text('${completed.length} completed', style: TextStyle(fontSize: 11, color: c.faint)),
          ],
        ),
        const SizedBox(height: 10),
        if (tasks.isEmpty)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border.withValues(alpha: 0.7))),
            child: Text('No tasks yet. Tool runs and background commands appear here as Claude works.', style: TextStyle(fontSize: 12, color: c.muted, height: 1.4)),
          ),
        if (running.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 2, 2, 6),
            child: Text('Running', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.muted)),
          ),
          ...running.map((t) => row(t, isRunning: true)),
        ],
        if (completed.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 4, 2, 6),
            child: Text('Completed', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.muted)),
          ),
          ...completed.map((t) => row(t, isRunning: false)),
        ],
      ],
    );
  }

  Widget _planTab(BuildContext context, AppState state, AppColors c) {
    var toolCalls = 0;
    var edits = 0;
    var ranShell = false;
    for (final m in state.messages) {
      for (final b in m.blocks) {
        if (b.type == 'tool_use') {
          toolCalls++;
          final n = b.name ?? '';
          if (n == 'write_file' || n == 'edit_file') edits++;
          if (n == 'run_command') ranShell = true;
        }
      }
      for (final b in m.blocks) {
        if (b.type == 'tool_result' && (b.name == 'run_command')) ranShell = true;
      }
    }
    final working = state.sending || state.live.active;
    final hasMessages = state.messages.isNotEmpty;
    final hasAssistant = state.messages.any((m) => m.role == 'assistant');
    final steps = <(String, String, bool)>[
      ('Understand the request', 'Read the prompt and plan the approach', hasMessages),
      ('Explore the codebase', toolCalls > 0 ? '$toolCalls tool call${toolCalls == 1 ? '' : 's'}' : 'Read files and search', toolCalls > 0),
      ('Make changes', edits > 0 ? '$edits file edit${edits == 1 ? '' : 's'}' : 'Write and edit files', edits > 0),
      ('Verify the work', ranShell ? 'Commands completed' : 'Run checks and tests', ranShell),
      ('Summarize', 'Report what changed', hasAssistant && !working),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
      children: [
        Row(
          children: [
            Icon(Icons.checklist_rounded, size: 16, color: c.accent),
            const SizedBox(width: 6),
            Text('Plan', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text)),
            const Spacer(),
            if (working)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 1.6, color: c.accent)),
                  const SizedBox(width: 5),
                  Text('In progress', style: TextStyle(fontSize: 10.5, color: c.muted)),
                ],
              ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border.withValues(alpha: 0.7))),
          child: Column(
            children: [
              for (var i = 0; i < steps.length; i++)
                Padding(
                  padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: steps[i].$3 ? c.accent : c.surface,
                          shape: BoxShape.circle,
                          border: Border.all(color: steps[i].$3 ? c.accent : c.border, width: 1.3),
                        ),
                        alignment: Alignment.center,
                        child: steps[i].$3
                            ? const Icon(Icons.check_rounded, size: 12, color: Colors.white)
                            : Text('${i + 1}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: c.muted)),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(steps[i].$1, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                            const SizedBox(height: 1),
                            Text(steps[i].$2, style: TextStyle(fontSize: 11.2, color: c.muted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (state.live.runningTool != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Row(
              children: [
                SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.7, color: c.accent)),
                const SizedBox(width: 7),
                Expanded(child: Text('Running ${state.live.runningTool}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.muted))),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text('Select any text to leave a comment for Claude', style: TextStyle(fontSize: 11, color: c.faint)),
      ],
    );
  }

  Widget _noWorkspace(BuildContext context, AppState state, AppColors c, _WorkspaceTab tab) {
    return EmptyState(
      icon: switch (tab) {
        _WorkspaceTab.changes => Icons.commit_rounded,
        _WorkspaceTab.terminal => Icons.terminal_rounded,
        _WorkspaceTab.preview => Icons.visibility_outlined,
        _WorkspaceTab.tasks => Icons.task_alt_rounded,
        _WorkspaceTab.plan => Icons.checklist_rounded,
        _ => Icons.folder_open_rounded,
      },
      title: 'Open a folder',
      message: 'Choose a folder to give the assistant read access. You stay in control of edits and commands.',
      action: FilledButton.icon(
        onPressed: _pickWorkspace,
        icon: const Icon(Icons.folder_open_rounded, size: 16),
        label: const Text('Choose folder'),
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
      itemBuilder: (ctx) => const [
        PopupMenuItem(
          value: 'ask',
          height: 42,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('Ask before edits', style: TextStyle(fontSize: 13)),
            subtitle: Text('Read-only tools', style: TextStyle(fontSize: 11.5)),
          ),
        ),
        PopupMenuItem(
          value: 'accept_edits',
          height: 42,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('Accept edits', style: TextStyle(fontSize: 13)),
            subtitle: Text('Write files in workspace', style: TextStyle(fontSize: 11.5)),
          ),
        ),
        PopupMenuItem(
          value: 'full',
          height: 42,
          child: ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('Full access', style: TextStyle(fontSize: 13)),
            subtitle: Text('Also run shell commands', style: TextStyle(fontSize: 11.5)),
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.shield_outlined, size: 14, color: color),
            const SizedBox(width: 5),
            Flexible(
              child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color)),
            ),
            Icon(Icons.arrow_drop_down_rounded, size: 16, color: color),
          ],
        ),
      ),
    );
  }

  Widget _permissionFooter(AppState state, AppColors c) {
    final summary = switch (state.permissionMode) {
      'accept_edits' => 'Edits allowed in workspace',
      'full' => 'Edits + commands allowed',
      _ => 'Read-only until you accept edits',
    };
    final hint = switch (state.permissionMode) {
      'accept_edits' => 'Assistant can write files here · switch to Full access to allow commands',
      'full' => 'Assistant can edit files and run terminal commands in this folder',
      _ => 'Assistant can read files · use the pill above to allow edits or commands',
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, size: 13, color: c.faint),
              const SizedBox(width: 6),
              Expanded(child: Text(summary, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.muted))),
            ],
          ),
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 19),
            child: Text(hint, style: TextStyle(fontSize: 10.3, color: c.faint, height: 1.3)),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Files tab
  // ---------------------------------------------------------------------------

  Widget _filesTab(BuildContext context, AppState state, AppColors c) {
    return Column(
      children: [
        _filesToolbar(c),
        if (_loading && _tree != null) LinearProgressIndicator(minHeight: 2, backgroundColor: Colors.transparent, color: c.accent),
        Expanded(
          child: _searchQuery.isNotEmpty ? _searchResultsBody(c) : _treeBody(context, state, c),
        ),
      ],
    );
  }

  Widget _filesToolbar(AppColors c) {
    final canEdit = !_fsBusy && !_loading;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            style: TextStyle(fontSize: 12.5, color: c.text),
            decoration: InputDecoration(
              hintText: 'Search in workspace…',
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 9, vertical: 9),
              prefixIcon: Icon(Icons.search_rounded, size: 16, color: c.muted),
              prefixIconConstraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_searchLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8)),
                    ),
                  Tooltip(
                    message: 'Use regular expression',
                    child: InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: _toggleSearchRegex,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                        decoration: BoxDecoration(
                          color: _searchRegex ? c.accentSoft : Colors.transparent,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          '.*',
                          style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.w700, color: _searchRegex ? c.accent : c.faint),
                        ),
                      ),
                    ),
                  ),
                  if (_searchController.text.isNotEmpty)
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: _clearSearch,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded, size: 14, color: c.muted),
                      ),
                    ),
                  const SizedBox(width: 6),
                ],
              ),
            ),
          ),
          const SizedBox(height: 7),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: _smallButtonStyle(c),
                  onPressed: canEdit ? _newFile : null,
                  icon: const Icon(Icons.note_add_outlined, size: 14),
                  label: const Text('New file'),
                ),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: OutlinedButton.icon(
                  style: _smallButtonStyle(c),
                  onPressed: canEdit ? _newFolder : null,
                  icon: const Icon(Icons.create_new_folder_outlined, size: 14),
                  label: const Text('New folder'),
                ),
              ),
              const SizedBox(width: 5),
              OutlinedButton(
                style: _smallButtonStyle(c),
                onPressed: _loading || _fsBusy ? null : () {
                  final root = _loadedPath ?? '';
                  if (root.isNotEmpty) _loadTree(root);
                },
                child: const Icon(Icons.refresh_rounded, size: 15),
              ),
            ],
          ),
        ],
      ),
    );
  }

  ButtonStyle _smallButtonStyle(AppColors c) {
    return OutlinedButton.styleFrom(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
      minimumSize: const Size(0, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
      textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
      side: BorderSide(color: c.border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
    );
  }

  Widget _searchResultsBody(AppColors c) {
    final root = _loadedPath ?? '';
    if (_searchError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 24, color: c.danger),
              const SizedBox(height: 8),
              Text(_searchError!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.danger, height: 1.4)),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  final token = ++_searchToken;
                  _runSearch(_searchQuery, token);
                },
                icon: const Icon(Icons.refresh_rounded, size: 14),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (_searchLoading && _searchResults.isEmpty) {
      return const Center(child: Padding(padding: EdgeInsets.all(20), child: CircularProgressIndicator(strokeWidth: 2)));
    }
    final fileCount = _searchResults.map((m) => wsStr(m['path'])).toSet().length;
    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          color: c.card,
          child: Text(
            _searchResults.isEmpty
                ? (_searchLoading ? 'Searching…' : 'No matches · $_searchScanned files scanned')
                : '${_searchResults.length} match${_searchResults.length == 1 ? '' : 'es'} in $fileCount file${fileCount == 1 ? '' : 's'}'
                    '${_searchTruncated ? ' · truncated' : ''}',
            style: TextStyle(fontSize: 10.8, color: c.muted),
          ),
        ),
        Expanded(
          child: _searchResults.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      _searchLoading ? '' : 'No results for “$_searchQuery”.',
                      style: TextStyle(fontSize: 12.5, color: c.faint),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  itemCount: _searchResults.length,
                  itemBuilder: (context, index) {
                    final m = _searchResults[index];
                    final path = wsStr(m['path']);
                    final line = wsInt(m['line'], 1);
                    final snippet = wsStr(m['text']).trim();
                    final rel = wsRelPath(root, path);
                    return HoverBuilder(
                      onTap: () => _openFile(path, wsBaseName(path), line: line),
                      builder: (context, hovering) => Container(
                        color: hovering ? c.card : Colors.transparent,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(_fileIcon(wsBaseName(path)), size: 13, color: c.muted),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    rel,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.2, fontWeight: FontWeight.w600, color: c.text),
                                  ),
                                ),
                                Text(':$line', style: TextStyle(fontFamily: 'monospace', fontSize: 11, fontWeight: FontWeight.w700, color: c.accent)),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Padding(
                              padding: const EdgeInsets.only(left: 18),
                              child: Text(
                                snippet.isEmpty ? '(blank line)' : snippet,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11, color: c.muted, height: 1.35),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _treeBody(BuildContext context, AppState state, AppColors c) {
    if (state.workspacePath.isEmpty) {
      return _noWorkspace(context, state, c, _tab);
    }
    if (_loading && _tree == null) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (_error != null && _tree == null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Text(_error!, style: TextStyle(color: c.danger, fontSize: 12.5)),
            const SizedBox(height: 10),
            OutlinedButton(onPressed: () => _loadTree(state.workspacePath), child: const Text('Retry')),
          ],
        ),
      );
    }
    final children = (_tree?['children'] as List?) ?? const [];
    if (children.isEmpty) {
      return Center(
        child: Text(_loading ? 'Loading…' : 'This folder is empty.', style: TextStyle(color: c.faint, fontSize: 12.5)),
      );
    }
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 5),
      children: _flatten(children, c, 0),
    );
  }

  List<Widget> _flatten(List<dynamic> nodes, AppColors c, int depth) {
    final out = <Widget>[];
    for (final raw in nodes) {
      if (raw is! Map) continue;
      final name = wsStr(raw['name']);
      final path = wsStr(raw['path']);
      final isDir = raw['is_dir'] == true;
      final children = (raw['children'] as List?) ?? const [];
      final expanded = _expanded.contains(path);
      final selected = !isDir && _selectedFilePath == path;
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
          color: selected ? c.accentSoft : (hovering ? c.card : Colors.transparent),
          child: Row(
            children: [
              if (isDir) RotatingChevron(expanded: expanded, color: c.faint) else const SizedBox(width: 18),
              Icon(
                isDir ? (expanded ? Icons.folder_open_rounded : Icons.folder_rounded) : _fileIcon(name),
                size: 15,
                color: isDir ? c.warning : c.muted,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: c.text, fontWeight: isDir || selected ? FontWeight.w600 : FontWeight.w400),
                ),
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
    final ext = wsExt(name);
    return switch (ext) {
      'dart' || 'rs' || 'py' || 'js' || 'ts' || 'tsx' || 'jsx' || 'go' || 'java' || 'c' || 'cpp' || 'h' || 'rb' || 'php' || 'swift' || 'kt' => Icons.code_rounded,
      'md' || 'txt' || 'rst' => Icons.article_outlined,
      'json' || 'yaml' || 'yml' || 'toml' || 'xml' || 'lock' => Icons.data_object_rounded,
      'png' || 'jpg' || 'jpeg' || 'gif' || 'webp' || 'svg' || 'ico' => Icons.image_outlined,
      'html' || 'htm' || 'css' || 'scss' => Icons.language_rounded,
      'sh' || 'bash' || 'zsh' || 'fish' => Icons.terminal_rounded,
      'pdf' => Icons.picture_as_pdf_outlined,
      _ => Icons.insert_drive_file_outlined,
    };
  }
}

// -----------------------------------------------------------------------------
// File viewer / editor dialog
// -----------------------------------------------------------------------------

class _FileViewerDialog extends StatefulWidget {
  final String path;
  final String name;
  final String initialContent;
  final int? initialLine;

  const _FileViewerDialog({
    required this.path,
    required this.name,
    required this.initialContent,
    this.initialLine,
  });

  @override
  State<_FileViewerDialog> createState() => _FileViewerDialogState();
}

class _FileViewerDialogState extends State<_FileViewerDialog> {
  late final TextEditingController _controller = TextEditingController(text: widget.initialContent);
  final ScrollController _scroll = ScrollController();
  late String _content = widget.initialContent;
  bool _editing = false;
  bool _saving = false;
  bool _wrapping = true;
  bool _showLineNumbers = true;
  bool _opening = false;
  bool _renaming = false;
  bool _deleting = false;

  bool _loadingImage = false;
  String? _imageError;
  Uint8List? _imageBytes;
  bool _didInit = false;

  bool get _isImage => wsIsRasterImage(widget.path);
  bool get _isPdf => wsExt(widget.path) == 'pdf';

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onControllerChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.initialLine != null && !_isImage && !_isPdf) _jumpToInitialLine();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInit) {
      _didInit = true;
      if (_isImage) _loadImage();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  void _jumpToInitialLine() {
    final line = widget.initialLine ?? 1;
    final offset = ((line - 1) * 19.2) - 48;
    if (offset <= 0 || !_scroll.hasClients) return;
    final max = _scroll.position.maxScrollExtent;
    _scroll.jumpTo(offset.clamp(0.0, max).toDouble());
  }

  Future<void> _loadImage() async {
    setState(() {
      _loadingImage = true;
      _imageError = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.workspacePreview(widget.path);
      if (!mounted) return;
      if (wsStr(res['kind']) != 'image') {
        setState(() {
          _loadingImage = false;
          _imageError = 'This file could not be loaded as an image.';
        });
        return;
      }
      final bytes = base64Decode(wsStr(res['data_base64']));
      setState(() {
        _imageBytes = bytes;
        _loadingImage = false;
        _imageError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingImage = false;
        _imageError = '$e';
      });
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final state = AppScope.of(context, listen: false);
    final text = _controller.text;
    setState(() => _saving = true);
    try {
      await state.fsWriteFile(widget.path, text);
      if (!mounted) return;
      setState(() {
        _content = text;
        _editing = false;
        _saving = false;
      });
      showToast(context, 'Saved ${widget.name}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, '$e', error: true);
    }
  }

  void _copy() {
    final text = _isImage || _isPdf ? widget.path : (_editing ? _controller.text : _content);
    Clipboard.setData(ClipboardData(text: text));
    showToast(context, _isImage || _isPdf ? 'Copied file path' : 'Copied file contents');
  }

  Future<void> _openExternal() async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final state = AppScope.of(context, listen: false);
      try {
        await state.workspacePreview(widget.path);
      } catch (_) {
        // Still attempt to open the file externally below.
      }
      final res = await state.openPreview(path: widget.path);
      if (!mounted) return;
      setState(() => _opening = false);
      final opened = wsBool(res['opened']);
      final path = wsStr(res['file_path']);
      showToast(context, opened ? (path.isEmpty ? 'Opened in default app' : 'Opened $path') : 'Saved preview, but could not auto-open');
    } catch (e) {
      if (!mounted) return;
      setState(() => _opening = false);
      showToast(context, '$e', error: true);
    }
  }

  Future<void> _rename() async {
    if (_renaming) return;
    final state = AppScope.of(context, listen: false);
    final root = state.workspacePath;
    final initial = root.isEmpty ? widget.path : wsRelPath(root, widget.path);
    final input = await wsPromptText(
      context,
      title: 'Rename',
      helper: 'Enter a new path relative to the workspace root, or an absolute path.',
      label: 'New path',
      initial: initial,
      confirmLabel: 'Rename',
    );
    if (!mounted || input == null || input.trim().isEmpty) return;
    final to = root.isEmpty ? input.trim() : wsResolvePath(root, input);
    if (to == widget.path) return;
    setState(() => _renaming = true);
    try {
      final res = await state.workspaceFs('rename', {'from': widget.path, 'to': to});
      if (!mounted) return;
      final newPath = wsStr(res['to'], to);
      Navigator.pop(context, _FileDialogResult(_FileDialogAction.renamed, path: newPath));
    } catch (e) {
      if (!mounted) return;
      setState(() => _renaming = false);
      showToast(context, '$e', error: true);
    }
  }

  Future<void> _delete() async {
    if (_deleting) return;
    final ok = await wsConfirm(
      context,
      title: 'Delete file',
      message: 'Delete "${widget.name}"?\n\n${widget.path}\n\nThis cannot be undone.',
      confirmLabel: 'Delete',
    );
    if (!mounted || !ok) return;
    final state = AppScope.of(context, listen: false);
    setState(() => _deleting = true);
    try {
      await state.workspaceFs('delete', {'path': widget.path});
      if (!mounted) return;
      Navigator.pop(context, const _FileDialogResult(_FileDialogAction.deleted));
    } catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final textMode = !_isImage && !_isPdf;
    final displayText = _editing ? _controller.text : _content;
    final lineCount = displayText.isEmpty ? 0 : '\n'.allMatches(displayText).length + 1;
    return Dialog(
      insetPadding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 900, maxHeight: 760),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 8),
              child: Row(
                children: [
                  Icon(
                    _isImage ? Icons.image_outlined : (_isPdf ? Icons.picture_as_pdf_outlined : Icons.insert_drive_file_outlined),
                    size: 18,
                    color: c.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(widget.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text)),
                  ),
                  IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(context, const _FileDialogResult(_FileDialogAction.closed))),
                ],
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: c.card, border: Border(top: BorderSide(color: c.border), bottom: BorderSide(color: c.border))),
              child: Wrap(
                spacing: 1,
                runSpacing: 1,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (textMode) ...[
                    if (!_editing)
                      _toolBtn(c, Icons.edit_outlined, 'Edit', () => setState(() {
                            _controller.text = _content;
                            _editing = true;
                          })),
                    if (_editing) ...[
                      _toolBtn(c, Icons.close_rounded, 'Cancel', () {
                        setState(() {
                          _controller.text = _content;
                          _editing = false;
                        });
                      }),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            minimumSize: const Size(0, 30),
                            textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                          onPressed: _saving ? null : _save,
                          icon: _saving
                              ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.save_outlined, size: 14),
                          label: Text(_saving ? 'Saving…' : 'Save'),
                        ),
                      ),
                    ],
                    _toolBtn(c, Icons.content_copy_rounded, 'Copy', _copy),
                    _toolToggle(c, Icons.format_list_numbered_rounded, 'Line numbers', _showLineNumbers, () => setState(() => _showLineNumbers = !_showLineNumbers)),
                    _toolToggle(c, Icons.wrap_text_rounded, 'Wrap lines', _wrapping, () => setState(() => _wrapping = !_wrapping)),
                  ] else
                    _toolBtn(c, Icons.content_copy_rounded, 'Copy path', _copy),
                  _toolBtn(c, Icons.open_in_new_rounded, _isPdf ? 'Open PDF' : 'Open external', _opening ? null : _openExternal),
                  _toolBtn(c, Icons.drive_file_rename_outline_rounded, 'Rename', _renaming || _deleting ? null : _rename),
                  _toolBtn(c, Icons.delete_outline_rounded, 'Delete', _renaming || _deleting ? null : _delete, color: c.danger),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.path,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.2, color: c.muted),
                    ),
                  ),
                  if (widget.initialLine != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Pill('Line ${widget.initialLine}', color: c.accent, fontSize: 10),
                    ),
                  if (textMode) ...[
                    const SizedBox(width: 8),
                    Text('$lineCount ln · ${displayText.length} chars', style: TextStyle(fontSize: 10.8, color: c.faint)),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _isImage
                  ? _imageBody(c)
                  : (_isPdf
                      ? _pdfBody(c)
                      : (_editing
                          ? Padding(
                              padding: const EdgeInsets.all(12),
                              child: TextField(
                                controller: _controller,
                                maxLines: null,
                                expands: true,
                                style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.8, height: 1.5, color: c.text),
                                decoration: const InputDecoration(border: OutlineInputBorder(), contentPadding: EdgeInsets.all(12)),
                              ),
                            )
                          : _textBody(c))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _toolBtn(AppColors c, IconData icon, String label, VoidCallback? onPressed, {Color? color}) {
    return TextButton.icon(
      style: TextButton.styleFrom(
        foregroundColor: color ?? c.text,
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color ?? c.text),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 14, color: onPressed == null ? c.faint : (color ?? c.muted)),
      label: Text(label),
    );
  }

  Widget _toolToggle(AppColors c, IconData icon, String tooltip, bool active, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(7),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
          decoration: BoxDecoration(
            color: active ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Icon(icon, size: 15, color: active ? c.accent : c.faint),
        ),
      ),
    );
  }

  Widget _imageBody(AppColors c) {
    return Container(
      width: double.infinity,
      color: c.codeBg,
      child: _loadingImage
          ? const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(strokeWidth: 2)))
          : _imageError != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.broken_image_outlined, size: 30, color: c.danger),
                        const SizedBox(height: 8),
                        Text(_imageError!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.danger)),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: _opening ? null : _openExternal,
                          icon: const Icon(Icons.open_in_new_rounded, size: 14),
                          label: const Text('Open external'),
                        ),
                      ],
                    ),
                  ),
                )
              : _imageBytes == null
                  ? Center(child: Text('No image data available', style: TextStyle(fontSize: 12, color: c.faint)))
                  : Center(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: InteractiveViewer(
                          minScale: 0.25,
                          maxScale: 6,
                          child: Image.memory(
                            _imageBytes!,
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stack) => Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.broken_image_outlined, size: 30, color: c.danger),
                                const SizedBox(height: 8),
                                Text('Could not decode this image', style: TextStyle(fontSize: 12, color: c.danger)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
    );
  }

  Widget _pdfBody(AppColors c) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.border)),
              child: Icon(Icons.picture_as_pdf_outlined, size: 26, color: c.danger),
            ),
            const SizedBox(height: 12),
            Text(widget.name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
            const SizedBox(height: 5),
            Text('PDF documents open in your default viewer.', style: TextStyle(fontSize: 12, color: c.muted)),
            const SizedBox(height: 14),
            FilledButton.icon(
              onPressed: _opening ? null : _openExternal,
              icon: _opening
                  ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.open_in_new_rounded, size: 15),
              label: const Text('Open PDF'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _textBody(AppColors c) {
    if (_content.isEmpty) {
      return Container(
        width: double.infinity,
        color: c.codeBg,
        alignment: Alignment.center,
        child: Text('(empty file)', style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: c.faint)),
      );
    }
    final baseStyle = TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.8, height: 1.5, color: c.text);
    final lines = _content.replaceAll('\r\n', '\n').split('\n');
    final numberWidth = lines.length.toString().length;
    final spans = <InlineSpan>[];
    final highlightLine = widget.initialLine;
    for (var i = 0; i < lines.length; i++) {
      final lineNo = i + 1;
      final highlighted = highlightLine != null && lineNo == highlightLine;
      final bg = highlighted ? c.accent.withValues(alpha: 0.16) : null;
      if (_showLineNumbers) {
        spans.add(TextSpan(
          text: '${lineNo.toString().padLeft(numberWidth)}  ',
          style: baseStyle.copyWith(color: highlighted ? c.accent : c.faint, fontWeight: highlighted ? FontWeight.w700 : FontWeight.w400, backgroundColor: bg),
        ));
      }
      spans.add(TextSpan(
        text: i == lines.length - 1 ? lines[i] : '${lines[i]}\n',
        style: baseStyle.copyWith(backgroundColor: bg, fontWeight: highlighted ? FontWeight.w600 : FontWeight.w400),
      ));
    }
    final content = SelectableText.rich(TextSpan(children: spans));
    return Container(
      width: double.infinity,
      color: c.codeBg,
      child: SingleChildScrollView(
        controller: _scroll,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
        child: _wrapping
            ? SizedBox(width: double.infinity, child: content)
            : SingleChildScrollView(scrollDirection: Axis.horizontal, child: content),
      ),
    );
  }
}
