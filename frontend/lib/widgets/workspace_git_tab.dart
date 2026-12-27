import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import 'common.dart';
import 'markdown_view.dart' show kMonoFallback;
import 'workspace_common.dart';

class WorkspaceGitTab extends StatefulWidget {
  final String path;
  final int refreshToken;
  final ValueChanged<int>? onCountChanged;

  const WorkspaceGitTab({super.key, required this.path, this.refreshToken = 0, this.onCountChanged});

  @override
  State<WorkspaceGitTab> createState() => _WorkspaceGitTabState();
}

class _GitFile {
  final String status;
  final String path;
  const _GitFile(this.status, this.path);
}

class _CommitRequest {
  final String message;
  final bool stageAll;
  const _CommitRequest(this.message, this.stageAll);
}

class _BranchChoice {
  final String name;
  final bool create;
  const _BranchChoice(this.name, this.create);
}

class _WorkspaceGitTabState extends State<WorkspaceGitTab> {
  bool _didInit = false;
  bool _loading = false;
  bool _loaded = false;
  bool _notRepo = false;
  String? _error;
  String _branch = '';
  int _ahead = 0;
  int _behind = 0;
  bool _clean = true;
  List<_GitFile> _files = [];
  String? _diffFile;
  String _diffText = '';
  String? _diffError;
  bool _diffLoading = false;
  String? _busy;
  int _statusReq = 0;
  int _diffReq = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInit) {
      _didInit = true;
      _loadStatus();
    }
  }

  @override
  void didUpdateWidget(covariant WorkspaceGitTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) {
      _loadStatus(silent: _loaded);
    }
  }

  Future<void> _loadStatus({bool silent = false}) async {
    if (widget.path.isEmpty) return;
    final req = ++_statusReq;
    setState(() {
      _loading = true;
      if (!silent) _error = null;
    });
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.gitAction(widget.path, 'status');
      if (!mounted || req != _statusReq) return;
      if (wsBool(res['ok']) && res['parsed'] is Map) {
        final parsed = wsMap(res['parsed']);
        final files = wsMapList(parsed['files'])
            .map((m) => _GitFile(wsStr(m['status'], 'M'), wsStr(m['path'])))
            .where((f) => f.path.isNotEmpty)
            .toList();
        setState(() {
          _loading = false;
          _loaded = true;
          _notRepo = false;
          _error = null;
          _branch = wsStr(parsed['branch']);
          _ahead = wsInt(parsed['ahead']);
          _behind = wsInt(parsed['behind']);
          _clean = wsBool(parsed['clean'], files.isEmpty);
          _files = files;
          if (_diffFile != null && !files.any((f) => f.path == _diffFile)) {
            _diffFile = null;
            _diffText = '';
            _diffError = null;
          }
        });
        widget.onCountChanged?.call(files.length);
      } else {
        final msg = wsGitMessage(res, 'Could not read git status');
        final lower = msg.toLowerCase();
        final notRepo = lower.contains('not a git repository') || lower.contains('not a git repo');
        setState(() {
          _loading = false;
          _loaded = true;
          _notRepo = notRepo;
          _error = notRepo ? null : msg;
          _branch = '';
          _ahead = 0;
          _behind = 0;
          _clean = true;
          _files = [];
          _diffFile = null;
          _diffText = '';
          _diffError = null;
        });
        widget.onCountChanged?.call(0);
      }
    } catch (e) {
      if (!mounted || req != _statusReq) return;
      setState(() {
        _loading = false;
        _loaded = true;
        _error = '$e';
      });
      widget.onCountChanged?.call(0);
    }
  }

  Future<Map<String, dynamic>?> _runAction(
    String label,
    String action, [
    Map<String, dynamic>? args,
    bool showError = true,
  ]) async {
    if (_busy != null) return null;
    setState(() => _busy = label);
    try {
      final state = AppScope.of(context, listen: false);
      final res = await state.gitAction(widget.path, action, args);
      if (!mounted) return res;
      if (!wsBool(res['ok']) && showError) {
        showToast(context, wsGitMessage(res, '$label failed'), error: true);
      }
      return res;
    } catch (e) {
      if (mounted && showError) showToast(context, '$e', error: true);
      return null;
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _initRepo() async {
    final res = await _runAction('Initializing', 'init');
    if (!mounted || res == null) return;
    if (wsBool(res['ok'])) {
      showToast(context, 'Git repository initialized');
      await _loadStatus();
    }
  }

  Future<void> _stageAll() async {
    final res = await _runAction('Staging', 'stage', {'all': true});
    if (!mounted || res == null) return;
    if (wsBool(res['ok'])) {
      showToast(context, 'Staged all changes');
      await _loadStatus(silent: true);
      if (_diffFile != null) await _loadDiff(_diffFile!);
    }
  }

  Future<void> _unstageAll() async {
    if (_busy != null) return;
    final tracked = _files.where((f) => !f.status.contains('?') && !f.status.contains('U')).map((f) => f.path).toList();
    if (tracked.isEmpty) {
      showToast(context, 'Nothing is staged');
      return;
    }
    var res = await _runAction('Unstaging', 'unstage', {'files': tracked}, false);
    if (res != null && !wsBool(res['ok'])) {
      res = await _runAction('Unstaging', 'unstage', {'all': true}, false);
    }
    if (!mounted || res == null) return;
    if (wsBool(res['ok'])) {
      showToast(context, 'Unstaged changes');
      await _loadStatus(silent: true);
      if (_diffFile != null) await _loadDiff(_diffFile!);
    } else {
      showToast(context, wsGitMessage(res, 'Could not unstage changes'), error: true);
    }
  }

  Future<void> _commit() async {
    final request = await showDialog<_CommitRequest>(
      context: context,
      builder: (_) => _CommitDialog(stagedCount: _files.where((f) => !f.status.contains('?')).length),
    );
    if (!mounted || request == null) return;
    final res = await _runAction('Committing', 'commit', {
      'message': request.message,
      'stage_all': request.stageAll,
    });
    if (!mounted || res == null) return;
    if (wsBool(res['ok'])) {
      final out = wsStr(res['stdout']).trim();
      showToast(context, out.isNotEmpty ? out.split('\n').first : 'Committed changes');
      await _loadStatus(silent: true);
      setState(() {
        _diffFile = null;
        _diffText = '';
        _diffError = null;
      });
    }
  }

  Future<void> _pickBranch() async {
    final res = await _runAction('Loading branches', 'branches');
    if (!mounted || res == null || !wsBool(res['ok'])) return;
    final parsed = wsMap(res['parsed']);
    final current = wsStr(parsed['current']);
    final branches = wsMapList(parsed['branches']);
    final choice = await showDialog<_BranchChoice>(
      context: context,
      builder: (_) => _BranchDialog(current: current, branches: branches),
    );
    if (!mounted || choice == null) return;
    if (!choice.create && choice.name == current) return;
    final switchRes = await _runAction(
      choice.create ? 'Creating branch' : 'Switching branch',
      'switch',
      {'branch': choice.name, 'create': choice.create},
    );
    if (!mounted || switchRes == null) return;
    if (wsBool(switchRes['ok'])) {
      showToast(context, choice.create ? 'Created and switched to ${choice.name}' : 'Switched to ${choice.name}');
      await _loadStatus(silent: true);
    }
  }

  Future<void> _showLog() async {
    final res = await _runAction('Loading history', 'log', {'limit': 40});
    if (!mounted || res == null) return;
    if (wsBool(res['ok'])) {
      await wsShowOutputDialog(
        context,
        title: 'Recent commits',
        text: wsStr(res['stdout']),
        emptyMessage: 'No commits yet.',
      );
    } else {
      await wsShowOutputDialog(
        context,
        title: 'Commit history',
        text: wsGitMessage(res, 'Could not load commit history'),
        emptyMessage: 'No commit history.',
      );
    }
  }

  Future<void> _showRemotes() async {
    final res = await _runAction('Loading remotes', 'remotes');
    if (!mounted || res == null) return;
    if (wsBool(res['ok'])) {
      await wsShowOutputDialog(
        context,
        title: 'Git remotes',
        text: wsStr(res['stdout']),
        emptyMessage: 'No remotes configured.',
      );
    } else {
      await wsShowOutputDialog(
        context,
        title: 'Git remotes',
        text: wsGitMessage(res, 'Could not load remotes'),
        emptyMessage: 'No remotes configured.',
      );
    }
  }

  Future<void> _loadDiff(String file) async {
    final req = ++_diffReq;
    setState(() {
      _diffFile = file;
      _diffLoading = true;
      _diffError = null;
      _diffText = '';
    });
    try {
      final state = AppScope.of(context, listen: false);
      var res = await state.gitAction(widget.path, 'diff', {'file': file});
      if (!mounted || req != _diffReq) return;
      var text = wsStr(res['stdout']);
      if (!wsBool(res['ok']) && wsStr(res['stderr']).trim().isNotEmpty) {
        setState(() {
          _diffLoading = false;
          _diffError = wsGitMessage(res, 'Could not load diff');
        });
        return;
      }
      if (text.trim().isEmpty) {
        final staged = await state.gitAction(widget.path, 'diff', {'file': file, 'staged': true});
        if (!mounted || req != _diffReq) return;
        final stagedText = wsStr(staged['stdout']);
        if (wsBool(staged['ok'])) text = stagedText;
      }
      setState(() {
        _diffLoading = false;
        _diffText = text;
        _diffError = null;
      });
    } catch (e) {
      if (!mounted || req != _diffReq) return;
      setState(() {
        _diffLoading = false;
        _diffError = '$e';
      });
    }
  }

  String _badge(String status) {
    if (status.contains('?')) return '?';
    if (status.contains('U')) return 'U';
    if (status.contains('A')) return 'A';
    if (status.contains('D')) return 'D';
    if (status.contains('R')) return 'R';
    if (status.contains('C')) return 'C';
    return 'M';
  }

  Color _badgeColor(String badge, AppColors c) {
    return switch (badge) {
      'A' => c.success,
      'D' || 'U' => c.danger,
      '?' => c.faint,
      'R' || 'C' => const Color(0xFF5B8DEF),
      _ => c.warning,
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    if (widget.path.isEmpty) {
      return Center(child: Text('Choose a workspace folder to use Git.', style: TextStyle(fontSize: 12.5, color: c.faint)));
    }
    if (_loading && !_loaded) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 28, color: c.danger),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12.5, color: c.danger, height: 1.4)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _loading ? null : () => _loadStatus(),
                icon: const Icon(Icons.refresh_rounded, size: 15),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }
    if (_notRepo) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.border)),
                child: Icon(Icons.commit_rounded, size: 22, color: c.muted),
              ),
              const SizedBox(height: 12),
              Text('Not a Git repository', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.text)),
              const SizedBox(height: 6),
              Text(
                'This folder is not tracked by Git yet. Initialize a repository to track changes, create commits, and manage branches.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: c.muted, height: 1.45),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _busy != null ? null : _initRepo,
                icon: _busy == 'Initializing'
                    ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.add_rounded, size: 16),
                label: const Text('Initialize repository'),
              ),
              const SizedBox(height: 8),
              TextButton.icon(
                onPressed: _loading ? null : () => _loadStatus(),
                icon: const Icon(Icons.refresh_rounded, size: 14),
                label: const Text('Check again', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ),
      );
    }

    final busy = _busy != null || _loading;
    return Column(
      children: [
        _headerCard(c, busy),
        SizedBox(
          height: 2,
          child: _loading ? LinearProgressIndicator(minHeight: 2, backgroundColor: Colors.transparent, color: c.accent) : null,
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, box) {
              if (_diffFile == null) return _filesList(c);
              final listH = box.maxHeight < 220 ? 72.0 : (box.maxHeight * 0.36).clamp(96.0, 180.0).toDouble();
              return Column(
                children: [
                  SizedBox(height: listH, child: _filesList(c, compact: true)),
                  Divider(height: 1, color: c.border),
                  Expanded(child: _diffPane(c)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _headerCard(AppColors c, bool busy) {
    final branchLabel = _branch.isEmpty ? 'no branch' : _branch;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
      decoration: BoxDecoration(color: c.surface, border: Border(bottom: BorderSide(color: c.border))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.commit_rounded, size: 15, color: c.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  branchLabel,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.5, fontWeight: FontWeight.w700, color: c.text),
                ),
              ),
              if (_ahead > 0) ...[
                Pill('↑$_ahead', color: c.success, fontSize: 10.5),
                const SizedBox(width: 4),
              ],
              if (_behind > 0) ...[
                Pill('↓$_behind', color: c.warning, fontSize: 10.5),
                const SizedBox(width: 4),
              ],
              Pill(
                _clean ? 'Clean' : '${_files.length} changed',
                color: _clean ? c.success : c.warning,
                fontSize: 10.5,
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              _actionBtn(c, Icons.refresh_rounded, 'Refresh', busy ? null : () => _loadStatus()),
              _actionBtn(c, Icons.add_rounded, 'Stage all', busy || _files.isEmpty ? null : _stageAll),
              _actionBtn(c, Icons.remove_rounded, 'Unstage all', busy || _files.isEmpty ? null : _unstageAll),
              _actionBtn(c, Icons.check_circle_outline_rounded, 'Commit', busy || _files.isEmpty ? null : _commit),
              _actionBtn(c, Icons.call_split_rounded, 'Branches', busy ? null : _pickBranch),
              _actionBtn(c, Icons.history_rounded, 'Log', busy ? null : _showLog),
              _actionBtn(c, Icons.cloud_outlined, 'Remotes', busy ? null : _showRemotes),
            ],
          ),
        ],
      ),
    );
  }

  Widget _actionBtn(AppColors c, IconData icon, String label, VoidCallback? onPressed) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
        textStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
        side: BorderSide(color: c.border),
      ),
      onPressed: onPressed,
      icon: Icon(icon, size: 13),
      label: Text(label),
    );
  }

  Widget _filesList(AppColors c, {bool compact = false}) {
    if (_files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.check_circle_outline_rounded, size: 26, color: c.success),
              const SizedBox(height: 8),
              Text('Working tree clean', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text)),
              const SizedBox(height: 4),
              Text(
                'No uncommitted changes. You can still view commit history and branches above.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: c.faint, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: _files.length,
      itemBuilder: (context, index) {
        final file = _files[index];
        final badge = _badge(file.status);
        final color = _badgeColor(badge, c);
        final selected = _diffFile == file.path;
        return HoverBuilder(
          onTap: () => _loadDiff(file.path),
          builder: (context, hovering) => Container(
            color: selected ? c.accentSoft : (hovering ? c.card : Colors.transparent),
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: compact ? 5 : 6),
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(4), border: Border.all(color: color.withValues(alpha: 0.35))),
                  child: Text(badge, style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, fontWeight: FontWeight.w700, color: color, height: 1.1)),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    file.path,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.8, color: selected ? c.text : c.text, fontWeight: selected ? FontWeight.w600 : FontWeight.w400),
                  ),
                ),
                if (file.status.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Text(file.status, style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: c.faint)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _diffPane(AppColors c) {
    return Container(
      color: c.codeBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
            color: c.codeHeader,
            child: Row(
              children: [
                Icon(Icons.difference_outlined, size: 13, color: c.muted),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(_diffFile ?? '', overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.2, fontWeight: FontWeight.w600, color: c.text)),
                ),
                IconButton(
                  tooltip: 'Close diff',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  iconSize: 15,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () {
                    _diffReq++;
                    setState(() {
                      _diffFile = null;
                      _diffText = '';
                      _diffError = null;
                      _diffLoading = false;
                    });
                  },
                ),
              ],
            ),
          ),
          Expanded(
            child: _diffLoading
                ? const Center(child: Padding(padding: EdgeInsets.all(16), child: CircularProgressIndicator(strokeWidth: 2)))
                : _diffError != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(_diffError!, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: c.danger)),
                        ),
                      )
                    : _diffText.trim().isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text(
                                'No textual diff available.\nThe file may be untracked, binary, or unchanged in the working tree.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 12, color: c.faint, height: 1.45),
                              ),
                            ),
                          )
                        : _buildDiff(c),
          ),
        ],
      ),
    );
  }

  Widget _buildDiff(AppColors c) {
    final lines = _diffText.replaceAll('\r\n', '\n').split('\n');
    const blue = Color(0xFF5B8DEF);
    final spans = <InlineSpan>[];
    for (final line in lines) {
      TextStyle style = TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.3, height: 1.45, color: c.text);
      if (line.startsWith('@@')) {
        style = style.copyWith(color: blue, fontWeight: FontWeight.w700, backgroundColor: blue.withValues(alpha: 0.08));
      } else if (line.startsWith('+++') || line.startsWith('---')) {
        style = style.copyWith(color: c.muted, fontWeight: FontWeight.w700);
      } else if (line.startsWith('+')) {
        style = style.copyWith(color: c.success, backgroundColor: c.success.withValues(alpha: c.isDark ? 0.14 : 0.10));
      } else if (line.startsWith('-')) {
        style = style.copyWith(color: c.danger, backgroundColor: c.danger.withValues(alpha: c.isDark ? 0.14 : 0.09));
      } else if (line.startsWith('diff ') || line.startsWith('index ') || line.startsWith('new file') || line.startsWith('deleted file') || line.startsWith('rename ')) {
        style = style.copyWith(color: c.muted, fontWeight: FontWeight.w600);
      }
      spans.add(TextSpan(text: '$line\n', style: style));
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 14),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SelectableText.rich(TextSpan(children: spans)),
      ),
    );
  }
}

class _CommitDialog extends StatefulWidget {
  final int stagedCount;
  const _CommitDialog({required this.stagedCount});

  @override
  State<_CommitDialog> createState() => _CommitDialogState();
}

class _CommitDialogState extends State<_CommitDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _stageAll = true;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final msg = _controller.text.trim();
    if (msg.isEmpty) {
      setState(() => _error = 'Enter a commit message.');
      return;
    }
    Navigator.pop(context, _CommitRequest(msg, _stageAll));
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return AlertDialog(
      title: const Text('Commit changes'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              maxLines: 3,
              minLines: 2,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: 'Commit message',
                hintText: 'Describe your changes…',
                errorText: _error,
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _stageAll = !_stageAll),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Checkbox(value: _stageAll, onChanged: (v) => setState(() => _stageAll = v == true)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Stage all changes first', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text)),
                          Text(
                            widget.stagedCount == 0 ? 'No staged files detected; staging all is recommended.' : '${widget.stagedCount} tracked change(s) in working tree',
                            style: TextStyle(fontSize: 11, color: c.muted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _submit, child: const Text('Commit')),
      ],
    );
  }
}

class _BranchDialog extends StatefulWidget {
  final String current;
  final List<Map<String, dynamic>> branches;
  const _BranchDialog({required this.current, required this.branches});

  @override
  State<_BranchDialog> createState() => _BranchDialogState();
}

class _BranchDialogState extends State<_BranchDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _create() {
    final name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a branch name.');
      return;
    }
    if (name.contains(RegExp(r'\s'))) {
      setState(() => _error = 'Branch names cannot contain spaces.');
      return;
    }
    Navigator.pop(context, _BranchChoice(name, true));
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final branches = widget.branches;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 10),
              child: Row(
                children: [
                  Icon(Icons.call_split_rounded, size: 17, color: c.accent),
                  const SizedBox(width: 7),
                  Expanded(child: Text('Branches', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.text))),
                  IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Divider(height: 1, color: c.border),
            Flexible(
              child: branches.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text('No branches found yet. Create the first branch below.', style: TextStyle(fontSize: 12.5, color: c.faint)),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      itemCount: branches.length,
                      itemBuilder: (context, index) {
                        final b = branches[index];
                        final name = wsStr(b['name']);
                        final isCurrent = wsBool(b['current']) || name == widget.current;
                        final info = wsStr(b['info']);
                        return HoverBuilder(
                          onTap: isCurrent ? null : () => Navigator.pop(context, _BranchChoice(name, false)),
                          builder: (context, hovering) => Container(
                            color: hovering && !isCurrent ? c.card : Colors.transparent,
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                            child: Row(
                              children: [
                                Icon(isCurrent ? Icons.check_circle_rounded : Icons.circle_outlined, size: 15, color: isCurrent ? c.success : c.faint),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.5, fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500, color: c.text),
                                      ),
                                      if (info.isNotEmpty)
                                        Text(info, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: c.faint)),
                                    ],
                                  ),
                                ),
                                if (isCurrent) Pill('current', color: c.success, fontSize: 10),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Divider(height: 1, color: c.border),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          onSubmitted: (_) => _create(),
                          onChanged: (_) {
                            if (_error != null) setState(() => _error = null);
                          },
                          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
                          decoration: InputDecoration(
                            hintText: 'new-branch-name',
                            errorText: _error,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), minimumSize: const Size(0, 36), textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                        onPressed: _create,
                        child: const Text('Create'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('Creates a new branch and switches to it.', style: TextStyle(fontSize: 10.5, color: c.faint)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
