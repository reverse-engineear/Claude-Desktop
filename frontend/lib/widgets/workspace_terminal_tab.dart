import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../theme.dart';
import 'common.dart';
import 'markdown_view.dart' show kMonoFallback;
import 'workspace_common.dart';

class WorkspaceTerminalTab extends StatefulWidget {
  final String path;
  const WorkspaceTerminalTab({super.key, required this.path});

  @override
  State<WorkspaceTerminalTab> createState() => _WorkspaceTerminalTabState();
}

class _TerminalEntry {
  final String command;
  final String stdout;
  final String stderr;
  final int? exitCode;
  final int durationMs;
  final bool timedOut;
  final bool ok;
  final String? launchError;

  const _TerminalEntry({
    required this.command,
    required this.stdout,
    required this.stderr,
    required this.exitCode,
    required this.durationMs,
    required this.timedOut,
    required this.ok,
    this.launchError,
  });
}

class _WorkspaceTerminalTabState extends State<WorkspaceTerminalTab> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final List<_TerminalEntry> _entries = [];
  final List<String> _history = [];
  int _historyIndex = -1;
  String _historyDraft = '';
  bool _running = false;
  String _runningCommand = '';

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent, duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    });
  }

  Future<void> _run() async {
    if (_running) return;
    final command = _controller.text.trim();
    if (command.isEmpty) return;
    final state = AppScope.of(context, listen: false);
    _history.add(command);
    _historyIndex = -1;
    _historyDraft = '';
    _controller.clear();
    setState(() {
      _running = true;
      _runningCommand = command;
    });
    _scrollToBottom();
    try {
      final res = await state.runTerminal(command, path: widget.path, timeoutMs: 60000);
      if (!mounted) return;
      final rawExit = res['exit_code'];
      final exitCode = rawExit == null ? null : (rawExit is num ? rawExit.toInt() : int.tryParse('$rawExit'));
      setState(() {
        _entries.add(_TerminalEntry(
          command: command,
          stdout: wsStr(res['stdout']),
          stderr: wsStr(res['stderr']),
          exitCode: exitCode,
          durationMs: wsInt(res['duration_ms']),
          timedOut: wsBool(res['timed_out']),
          ok: wsBool(res['ok']),
        ));
        _running = false;
        _runningCommand = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _entries.add(_TerminalEntry(
          command: command,
          stdout: '',
          stderr: '',
          exitCode: null,
          durationMs: 0,
          timedOut: false,
          ok: false,
          launchError: '$e',
        ));
        _running = false;
        _runningCommand = '';
      });
    }
    _scrollToBottom();
  }

  void _historyUp(KeyEvent event) {
    if (_history.isEmpty) return;
    if (_historyIndex == -1) {
      _historyDraft = _controller.text;
      _historyIndex = _history.length - 1;
    } else if (_historyIndex > 0) {
      _historyIndex--;
    }
    _setInput(_history[_historyIndex]);
  }

  void _historyDown(KeyEvent event) {
    if (_historyIndex == -1) return;
    if (_historyIndex < _history.length - 1) {
      _historyIndex++;
      _setInput(_history[_historyIndex]);
    } else {
      _historyIndex = -1;
      _setInput(_historyDraft);
    }
  }

  void _setInput(String text) {
    _controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _historyUp(event);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _historyDown(event);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final folder = widget.path.isEmpty ? 'the engine working directory' : widget.path;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.border))),
          child: Row(
            children: [
              Icon(Icons.terminal_rounded, size: 14, color: c.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Tooltip(
                  message: 'Commands run in $folder',
                  child: Text(
                    widget.path.isEmpty ? 'Runs in engine working directory' : 'Runs in workspace folder · ${wsBaseName(widget.path)}',
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: c.faint),
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), minimumSize: const Size(0, 26)),
                onPressed: _entries.isEmpty || _running ? null : () => setState(_entries.clear),
                child: const Text('Clear', style: TextStyle(fontSize: 11.5)),
              ),
            ],
          ),
        ),
        Expanded(
          child: _entries.isEmpty && !_running
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.terminal_rounded, size: 28, color: c.faint),
                        const SizedBox(height: 10),
                        Text('No commands yet', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.muted)),
                        const SizedBox(height: 5),
                        Text(
                          'Run a command in the workspace folder. Use ↑/↓ to browse history.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: c.faint, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.all(10),
                  children: [
                    for (final entry in _entries) _entryCard(entry, c),
                    if (_running) _runningCard(c),
                  ],
                ),
        ),
        Container(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
          decoration: BoxDecoration(color: c.surface, border: Border(top: BorderSide(color: c.border))),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 2, right: 6),
                child: Text(r'$', style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 14, fontWeight: FontWeight.w700, color: c.accent)),
              ),
              Expanded(
                child: Focus(
                  onKeyEvent: _onKey,
                  child: TextField(
                    controller: _controller,
                    enabled: !_running,
                    onSubmitted: (_) => _run(),
                    style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.5, color: c.text),
                    decoration: const InputDecoration(
                      hintText: 'Type a command…',
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              FilledButton(
                style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9), minimumSize: const Size(0, 36), textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                onPressed: _running ? null : _run,
                child: _running
                    ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('Run'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _terminalShell(AppColors c, {required Widget child}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: c.isDark ? const Color(0xFF171614) : const Color(0xFF1F1E1B),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }

  Widget _commandHeader(String command, AppColors c) {
    return Container(
      color: const Color(0xFF262521),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(r'$ ', style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, color: Color(0xFF7EE787), fontWeight: FontWeight.w700)),
          Expanded(
            child: SelectableText(
              command,
              style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, color: Color(0xFFECEAE3), height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _entryCard(_TerminalEntry entry, AppColors c) {
    final exit = entry.exitCode;
    final statusColor = entry.launchError != null || entry.timedOut
        ? const Color(0xFFD9A441)
        : (exit == 0 && entry.ok)
            ? const Color(0xFF57B382)
            : const Color(0xFFFF7B72);
    final statusLabel = entry.launchError != null
        ? 'failed to start'
        : entry.timedOut
            ? 'timed out'
            : exit == null
                ? 'no exit code'
                : 'exit $exit';
    return _terminalShell(
      c,
      child: Container(
        constraints: const BoxConstraints(minHeight: 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _commandHeader(entry.command, c),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (entry.stdout.isNotEmpty)
                    SelectableText(
                      entry.stdout,
                      style: const TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.45, color: Colors.white),
                    ),
                  if (entry.stderr.isNotEmpty) ...[
                    if (entry.stdout.isNotEmpty) const SizedBox(height: 4),
                    SelectableText(
                      entry.stderr,
                      style: const TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.45, color: Color(0xFFFF7B72)),
                    ),
                  ],
                  if (entry.launchError != null) ...[
                    if (entry.stdout.isNotEmpty || entry.stderr.isNotEmpty) const SizedBox(height: 4),
                    SelectableText(
                      entry.launchError!,
                      style: const TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.45, color: Color(0xFFFF7B72)),
                    ),
                  ],
                  if (entry.stdout.isEmpty && entry.stderr.isEmpty && entry.launchError == null)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 2),
                      child: Text('(no output)', style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Color(0xFF8B949E))),
                    ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(20)),
                        child: Text(statusLabel, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: statusColor)),
                      ),
                      const SizedBox(width: 6),
                      if (entry.durationMs > 0)
                        Text(wsFormatDuration(entry.durationMs), style: const TextStyle(fontSize: 10.5, color: Color(0xFF8B949E))),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _runningCard(AppColors c) {
    return _terminalShell(
      c,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _commandHeader(_runningCommand, c),
          const Padding(
            padding: EdgeInsets.fromLTRB(10, 9, 10, 10),
            child: Row(
              children: [
                SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF7EE787))),
                SizedBox(width: 8),
                Text('Running…', style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: Color(0xFFB8B4AB))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
