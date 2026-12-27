import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../i18n.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/markdown_view.dart' show kMonoFallback;

/// Full-page manager for unattended scheduled tasks.
class ScheduledTasksView extends StatefulWidget {
  final AppState? state;

  const ScheduledTasksView({super.key, this.state});

  @override
  State<ScheduledTasksView> createState() => _ScheduledTasksViewState();
}

class _ScheduledTasksViewState extends State<ScheduledTasksView> {
  Timer? _timer;
  bool _loading = false;
  final Set<String> _running = {};

  AppState get _state => widget.state ?? AppScope.of(context, listen: false);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refresh(silent: true);
    });
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) _refresh(silent: true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh({bool silent = false}) async {
    if (_loading) return;
    if (mounted) setState(() => _loading = true);
    try {
      await _state.loadScheduledTasks();
    } catch (e) {
      if (!silent && mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final listened = AppScope.of(context);
    final state = widget.state ?? listened;
    final c = AppColors.of(context);
    final lang = state.settings.language;
    final tasks = state.scheduledTasks;

    return Column(
      children: [
        SectionHeader(
          title: tr(lang, 'scheduledTasks'),
          subtitle: tr(lang, 'scheduledSubtitle'),
          actions: [
            OutlinedButton.icon(
              onPressed: _loading ? null : () => _refresh(),
              icon: _loading
                  ? const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh_rounded, size: 17),
              label: Text(tr(lang, 'refresh')),
            ),
            FilledButton.icon(
              onPressed: () => _openEditor(state),
              icon: const Icon(Icons.add_rounded, size: 17),
              label: Text(tr(lang, 'newTask')),
            ),
          ],
        ),
        Expanded(
          child: tasks.isEmpty
              ? (_loading
                  ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                  : EmptyState(
                      icon: Icons.schedule_rounded,
                      title: tr(lang, 'noTasksTitle'),
                      message: tr(lang, 'noTasksMessage'),
                      action: FilledButton.icon(
                        onPressed: () => _openEditor(state),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: Text(tr(lang, 'createFirstTask')),
                      ),
                    ))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
                  itemCount: tasks.length,
                  itemBuilder: (context, index) {
                    final task = tasks[index];
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: _buildTaskCard(context, state, c, lang, task),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildTaskCard(BuildContext context, AppState state, AppColors c, String lang, ScheduledTask task) {
    final project = state.projectById(task.projectId);
    final running = _running.contains(task.id);
    return CardBox(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: task.enabled ? c.accentSoft : c.card,
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(Icons.schedule_send_rounded, size: 18, color: task.enabled ? c.accent : c.faint),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          task.name,
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: task.enabled ? c.text : c.muted),
                        ),
                        Pill(
                          _modeLabel(task.mode),
                          color: c.accent,
                          icon: _modeIcon(task.mode),
                          fontSize: 10.5,
                        ),
                        if (project != null)
                          Pill(
                            project.name,
                            color: c.muted,
                            icon: Icons.folder_outlined,
                            fontSize: 10.5,
                          ),
                        if (!task.enabled) Pill(_disabledLabel(lang), color: c.warning, fontSize: 10.5),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      task.prompt,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12.8, color: c.muted, height: 1.4),
                    ),
                    const SizedBox(height: 7),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        _meta(c, Icons.event_repeat_rounded, humanSchedule(task.schedule)),
                        _meta(
                          c,
                          Icons.history_rounded,
                          '${tr(lang, 'lastRun')}: ${task.lastRunAt == null ? tr(lang, 'never') : relativeTime(task.lastRunAt)}',
                        ),
                        if (task.enabled && task.nextRunAt != null)
                          _meta(c, Icons.upcoming_rounded, '${tr(lang, 'nextRun')}: ${_relativeFuture(task.nextRunAt)}'),
                      ],
                    ),
                    if (task.lastError != null && task.lastError!.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${tr(lang, 'errorLabel')}: ${task.lastError}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: c.danger, height: 1.35),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(
                value: task.enabled,
                onChanged: (_) async {
                  try {
                    await state.toggleScheduledTask(task.id);
                  } catch (e) {
                    if (context.mounted) showToast(context, '$e', error: true);
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (task.lastStatus != null && task.lastStatus!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: _statusPill(c, lang, task.lastStatus!),
                ),
              Text(
                '${task.runCount} ${tr(lang, 'runCount')}',
                style: TextStyle(fontSize: 11.5, color: c.faint),
              ),
              const Spacer(),
              if (running)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              OutlinedButton.icon(
                onPressed: running ? null : () => _runTask(state, lang, task),
                style: _compactButtonStyle(c),
                icon: const Icon(Icons.play_arrow_rounded, size: 17),
                label: Text(tr(lang, 'runNow')),
              ),
              OutlinedButton.icon(
                onPressed: () => _openEditor(state, task: task),
                style: _compactButtonStyle(c),
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: Text(tr(lang, 'edit')),
              ),
              OutlinedButton.icon(
                onPressed: () => _showRuns(state, task),
                style: _compactButtonStyle(c),
                icon: const Icon(Icons.history_rounded, size: 15),
                label: Text(tr(lang, 'viewRuns')),
              ),
              OutlinedButton.icon(
                onPressed: () => _deleteTask(state, lang, task),
                style: _compactButtonStyle(c, danger: true),
                icon: const Icon(Icons.delete_outline_rounded, size: 15),
                label: Text(tr(lang, 'delete')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  ButtonStyle _compactButtonStyle(AppColors c, {bool danger = false}) {
    return OutlinedButton.styleFrom(
      foregroundColor: danger ? c.danger : c.text,
      side: BorderSide(color: danger ? c.danger.withValues(alpha: 0.4) : c.border),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      minimumSize: const Size(0, 32),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
    );
  }

  Widget _meta(AppColors c, IconData icon, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: c.faint),
        const SizedBox(width: 4),
        Text(text, style: TextStyle(fontSize: 11.5, color: c.faint)),
      ],
    );
  }

  Future<void> _runTask(AppState state, String lang, ScheduledTask task) async {
    if (_running.contains(task.id)) return;
    setState(() => _running.add(task.id));
    try {
      await state.runScheduledTask(task.id);
      if (mounted) showToast(context, tr(lang, 'taskStarted'));
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _running.remove(task.id));
    }
  }

  Future<void> _deleteTask(AppState state, String lang, ScheduledTask task) async {
    final c = AppColors.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr(lang, 'deleteTask', 'Delete task?')),
        content: Text('"${task.name}" and its run history will be permanently deleted.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr(lang, 'cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: c.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr(lang, 'delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await state.deleteScheduledTask(task.id);
      if (mounted) showToast(context, tr(lang, 'taskDeleted'));
    } catch (e) {
      if (mounted) showToast(context, '$e', error: true);
    }
  }

  Future<void> _openEditor(AppState state, {ScheduledTask? task}) async {
    final lang = state.settings.language;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => _TaskEditorDialog(state: state, task: task),
    );
    if (saved == true && mounted) {
      showToast(context, tr(lang, task == null ? 'taskCreated' : 'taskUpdated'));
    }
  }

  Future<void> _showRuns(AppState state, ScheduledTask task) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _RunsDialog(state: state, task: task),
    );
  }
}

// ---------------------------------------------------------------------------
// Task editor dialog
// ---------------------------------------------------------------------------

class _TaskEditorDialog extends StatefulWidget {
  final AppState state;
  final ScheduledTask? task;

  const _TaskEditorDialog({required this.state, this.task});

  @override
  State<_TaskEditorDialog> createState() => _TaskEditorDialogState();
}

class _TaskEditorDialogState extends State<_TaskEditorDialog> {
  late final TextEditingController _name;
  late final TextEditingController _prompt;
  late final TextEditingController _schedule;
  late final TextEditingController _workspace;
  late String _mode;
  late String _projectId;
  late String _permission;
  late bool _enabled;
  bool _saving = false;
  String? _error;

  static const _scheduleExamples = [
    'every:30m',
    'every:2h',
    'daily:09:00',
    'weekly:Mon,09:00',
    'once:2026-12-31T09:00:00Z',
  ];

  static const _permissions = [
    ('ask', 'Ask before edits'),
    ('accept_edits', 'Accept edits'),
    ('full', 'Full access'),
  ];

  @override
  void initState() {
    super.initState();
    final task = widget.task;
    _name = TextEditingController(text: task?.name ?? '');
    _prompt = TextEditingController(text: task?.prompt ?? '');
    _schedule = TextEditingController(text: task?.schedule ?? '');
    _workspace = TextEditingController(text: task?.workspacePath ?? widget.state.settings.defaultWorkspace);
    _mode = const ['chat', 'code', 'cowork'].contains(task?.mode) ? task!.mode : 'chat';
    _projectId = task?.projectId ?? '';
    _permission = _permissions.any((p) => p.$1 == task?.permissionMode) ? task!.permissionMode : 'ask';
    _enabled = task?.enabled ?? true;
  }

  @override
  void dispose() {
    _name.dispose();
    _prompt.dispose();
    _schedule.dispose();
    _workspace.dispose();
    super.dispose();
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() => _error = message);
    showToast(context, message, error: true);
  }

  Future<void> _save() async {
    if (_saving) return;
    final lang = widget.state.settings.language;
    final name = _name.text.trim();
    final prompt = _prompt.text.trim();
    final schedule = _schedule.text.trim();
    if (name.isEmpty) {
      _fail(tr(lang, 'validationName', 'Task name is required'));
      return;
    }
    if (prompt.isEmpty) {
      _fail(tr(lang, 'validationPrompt', 'Task prompt is required'));
      return;
    }
    if (schedule.isEmpty) {
      _fail(tr(lang, 'validationSchedule', 'Schedule is required'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final body = <String, dynamic>{
      'name': name,
      'prompt': prompt,
      'schedule': schedule,
      'enabled': _enabled,
      'mode': _mode,
      'project_id': _projectId,
      'workspace_path': _workspace.text.trim(),
      'permission_mode': _permission,
    };
    try {
      final task = widget.task;
      if (task == null) {
        await widget.state.createScheduledTask(body);
      } else {
        await widget.state.updateScheduledTask(task.id, body);
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '$e';
      });
      showToast(context, '$e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final lang = widget.state.settings.language;
    final projects = widget.state.projects;
    final editing = widget.task != null;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 660, maxHeight: 760),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(8)),
                    alignment: Alignment.center,
                    child: Icon(Icons.schedule_send_rounded, size: 16, color: c.accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      editing ? tr(lang, 'editTask', 'Edit task') : tr(lang, 'newTask'),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 19),
                    onPressed: _saving ? null : () => Navigator.pop(context, false),
                  ),
                ],
              ),
            ),
            Divider(color: c.border, height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _name,
                      autofocus: !editing,
                      textInputAction: TextInputAction.next,
                      decoration: InputDecoration(
                        labelText: tr(lang, 'name'),
                        hintText: 'e.g. Morning inbox summary',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _prompt,
                      minLines: 4,
                      maxLines: 6,
                      decoration: InputDecoration(
                        labelText: tr(lang, 'prompt'),
                        hintText: 'What should Claude do when this task runs?',
                        alignLabelWithHint: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _schedule,
                      style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 13, color: c.text),
                      decoration: InputDecoration(
                        labelText: tr(lang, 'schedule'),
                        hintText: 'daily:09:00',
                        helperText: 'every:30m · every:2h · daily:09:00 · weekly:Mon,09:00 · once:2026-12-31T09:00:00Z',
                        helperMaxLines: 2,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _scheduleExamples.map((example) {
                        return ActionChip(
                          label: Text(example, style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 11.5, color: c.muted)),
                          visualDensity: VisualDensity.compact,
                          onPressed: _saving
                              ? null
                              : () {
                                  _schedule.text = example;
                                  _schedule.selection = TextSelection.collapsed(offset: example.length);
                                  setState(() {});
                                },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('task-mode-$_mode'),
                            initialValue: _mode,
                            isExpanded: true,
                            decoration: InputDecoration(labelText: tr(lang, 'mode')),
                            items: const [
                              DropdownMenuItem(value: 'chat', child: Text('Chat', style: TextStyle(fontSize: 13))),
                              DropdownMenuItem(value: 'code', child: Text('Code', style: TextStyle(fontSize: 13))),
                              DropdownMenuItem(value: 'cowork', child: Text('Cowork', style: TextStyle(fontSize: 13))),
                            ],
                            onChanged: _saving ? null : (v) => setState(() => _mode = v ?? 'chat'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: DropdownButtonFormField<String>(
                            key: ValueKey('task-permission-$_permission'),
                            initialValue: _permission,
                            isExpanded: true,
                            decoration: InputDecoration(labelText: tr(lang, 'permissions')),
                            items: _permissions
                                .map((p) => DropdownMenuItem(value: p.$1, child: Text(p.$2, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)))
                                .toList(),
                            onChanged: _saving ? null : (v) => setState(() => _permission = v ?? 'ask'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      key: ValueKey('task-project-$_projectId-${projects.length}'),
                      initialValue: projects.any((p) => p.id == _projectId) ? _projectId : '',
                      isExpanded: true,
                      decoration: InputDecoration(labelText: tr(lang, 'project')),
                      items: [
                        DropdownMenuItem(value: '', child: Text(tr(lang, 'noProject'), style: const TextStyle(fontSize: 13))),
                        ...projects.map((p) => DropdownMenuItem(value: p.id, child: Text(p.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))),
                      ],
                      onChanged: _saving ? null : (v) => setState(() => _projectId = v ?? ''),
                    ),
                    if (_mode != 'chat') ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _workspace,
                        style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12.8, color: c.text),
                        decoration: InputDecoration(
                          labelText: tr(lang, 'workspacePath'),
                          hintText: r'C:\path\to\project',
                          prefixIcon: const Icon(Icons.folder_open_rounded, size: 17),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.border)),
                      child: Row(
                        children: [
                          Icon(Icons.power_settings_new_rounded, size: 17, color: c.muted),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _enabled ? '${tr(lang, 'enabled')} — runs on schedule' : '${tr(lang, 'enabled')} — paused',
                              style: TextStyle(fontSize: 13, color: c.text),
                            ),
                          ),
                          Switch(value: _enabled, onChanged: _saving ? null : (v) => setState(() => _enabled = v)),
                        ],
                      ),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(_error!, style: TextStyle(fontSize: 12.5, color: c.danger, height: 1.4)),
                    ],
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(20, 10, 16, 12),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Tasks run in the background with your default endpoint and model.',
                      style: TextStyle(fontSize: 11.5, color: c.faint),
                    ),
                  ),
                  const SizedBox(width: 10),
                  TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context, false),
                    child: Text(tr(lang, 'cancel')),
                  ),
                  const SizedBox(width: 4),
                  FilledButton(
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text(editing ? tr(lang, 'saveChanges') : tr(lang, 'createTask')),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Run history dialog
// ---------------------------------------------------------------------------

class _RunsDialog extends StatefulWidget {
  final AppState state;
  final ScheduledTask task;

  const _RunsDialog({required this.state, required this.task});

  @override
  State<_RunsDialog> createState() => _RunsDialogState();
}

class _RunsDialogState extends State<_RunsDialog> {
  List<ScheduledRun>? _runs;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final runs = await widget.state.scheduledRuns(widget.task.id);
      if (!mounted) return;
      setState(() {
        _runs = runs;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final lang = widget.state.settings.language;
    final runs = _runs;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 740, maxHeight: 680),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 10, 10),
              child: Row(
                children: [
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(8)),
                    alignment: Alignment.center,
                    child: Icon(Icons.history_rounded, size: 16, color: c.accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.task.name,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text),
                        ),
                        Text(
                          tr(lang, 'runHistory'),
                          style: TextStyle(fontSize: 12, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr(lang, 'refresh'),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: _loading ? null : _load,
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 19),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            Divider(color: c.border, height: 1),
            Expanded(child: _body(context, c, lang, runs)),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, AppColors c, String lang, List<ScheduledRun>? runs) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 28, color: c.danger),
              const SizedBox(height: 10),
              Text(_error!, textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: c.muted, height: 1.4)),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(tr(lang, 'retry')),
              ),
            ],
          ),
        ),
      );
    }
    if (runs == null || runs.isEmpty) {
      return EmptyState(
        icon: Icons.history_toggle_off_rounded,
        title: tr(lang, 'noRuns'),
        message: tr(lang, 'noRunsMessage'),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: runs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, index) => _runTile(context, c, lang, runs[index]),
    );
  }

  Widget _runTile(BuildContext context, AppColors c, String lang, ScheduledRun run) {
    final hasOutput = run.output.trim().isNotEmpty;
    final hasError = run.error != null && run.error!.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _statusPill(c, lang, run.status),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _formatDateTime(run.startedAt),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: c.muted),
                ),
              ),
              if (run.durationMs > 0)
                Text(
                  _formatDuration(run.durationMs),
                  style: TextStyle(fontSize: 11.5, color: c.faint),
                ),
              if (run.conversationId != null && run.conversationId!.isNotEmpty) ...[
                const SizedBox(width: 6),
                TextButton.icon(
                  onPressed: () {
                    final id = run.conversationId!;
                    Navigator.of(context).pop();
                    widget.state.openConversation(id);
                  },
                  icon: const Icon(Icons.open_in_new_rounded, size: 14),
                  label: Text(tr(lang, 'openConversation')),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
              if (hasOutput || hasError)
                IconButton(
                  tooltip: tr(lang, 'copy'),
                  iconSize: 16,
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.copy_rounded, color: c.muted),
                  onPressed: () async {
                    final text = hasOutput ? run.output : (run.error ?? '');
                    await Clipboard.setData(ClipboardData(text: text));
                    if (context.mounted) showToast(context, tr(lang, 'copied'));
                  },
                ),
            ],
          ),
          if (hasError) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.danger.withValues(alpha: 0.3))),
              child: SelectableText(
                '${tr(lang, 'errorLabel')}: ${run.error!}',
                style: TextStyle(fontSize: 12.2, color: c.danger, height: 1.45),
              ),
            ),
          ],
          if (hasOutput) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: c.codeBg, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
              child: SelectableText(
                run.output.length > 4000 ? '${run.output.substring(0, 4000)}…' : run.output,
                maxLines: 14,
                style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: kMonoFallback, fontSize: 12, height: 1.45, color: c.text),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Shared helpers
// ---------------------------------------------------------------------------

Widget _statusPill(AppColors c, String lang, String status) {
  final s = status.toLowerCase();
  Color color;
  IconData icon;
  String label;
  if (s == 'completed' || s == 'success' || s == 'succeeded' || s == 'done') {
    color = c.success;
    icon = Icons.check_circle_outline_rounded;
    label = tr(lang, 'statusCompleted');
  } else if (s == 'failed' || s == 'error') {
    color = c.danger;
    icon = Icons.error_outline_rounded;
    label = tr(lang, 'statusFailed');
  } else if (s == 'running' || s == 'queued' || s == 'pending') {
    color = c.warning;
    icon = Icons.autorenew_rounded;
    label = tr(lang, 'statusRunning');
  } else {
    color = c.muted;
    icon = Icons.circle_outlined;
    label = s.isEmpty ? 'unknown' : s;
  }
  return Pill(label, color: color, icon: icon, fontSize: 11);
}

String _modeLabel(String mode) => switch (mode) {
      'code' => 'Code',
      'cowork' => 'Cowork',
      _ => 'Chat',
    };

IconData _modeIcon(String mode) => switch (mode) {
      'code' => Icons.terminal_rounded,
      'cowork' => Icons.work_outline_rounded,
      _ => Icons.chat_bubble_outline_rounded,
    };

String _disabledLabel(String lang) => tr(lang, 'disabled', 'Disabled');

String humanSchedule(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return 'Not scheduled';
  if (s.startsWith('every:')) {
    final value = s.substring(6).trim().toLowerCase();
    final m = RegExp(r'^(\d+)\s*([smhd])$').firstMatch(value);
    if (m != null) {
      final n = int.tryParse(m.group(1)!) ?? 0;
      final unit = switch (m.group(2)) {
        's' => 'second',
        'm' => 'minute',
        'h' => 'hour',
        _ => 'day',
      };
      return 'Every $n $unit${n == 1 ? '' : 's'}';
    }
    return 'Every $value';
  }
  if (s.startsWith('daily:')) {
    return 'Daily at ${s.substring(6).trim()}';
  }
  if (s.startsWith('weekly:')) {
    final body = s.substring(7).trim();
    final parts = body.split(',');
    if (parts.length >= 2) {
      return 'Weekly on ${parts[0].trim()} at ${parts.sublist(1).join(',').trim()}';
    }
    return 'Weekly at $body';
  }
  if (s.startsWith('once:')) {
    final iso = s.substring(5).trim();
    final formatted = _formatDateTime(iso);
    return 'Once at ${formatted.isEmpty ? iso : formatted}';
  }
  final minutes = int.tryParse(s);
  if (minutes != null) {
    return 'Every $minutes minute${minutes == 1 ? '' : 's'}';
  }
  return s;
}

String _formatDateTime(String? iso) {
  final t = parseTime(iso);
  if (t == null) return '';
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final now = DateTime.now();
  final hh = t.hour.toString().padLeft(2, '0');
  final mm = t.minute.toString().padLeft(2, '0');
  final year = t.year == now.year ? '' : ', ${t.year}';
  return '${months[t.month - 1]} ${t.day}$year, $hh:$mm';
}

String _formatDuration(int ms) {
  if (ms < 1000) return '${ms}ms';
  if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)}s';
  final minutes = ms ~/ 60000;
  final seconds = (ms % 60000) ~/ 1000;
  return '${minutes}m ${seconds}s';
}

String _relativeFuture(String? iso) {
  final t = parseTime(iso);
  if (t == null) return '';
  final diff = t.difference(DateTime.now());
  if (diff.isNegative) return 'due now';
  if (diff.inSeconds < 60) return 'in <1m';
  if (diff.inMinutes < 60) return 'in ${diff.inMinutes}m';
  if (diff.inHours < 24) return 'in ${diff.inHours}h';
  return 'in ${diff.inDays}d';
}
