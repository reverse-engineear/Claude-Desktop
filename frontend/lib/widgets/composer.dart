import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import 'common.dart';

class ChatComposer extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onSend;
  final VoidCallback onStop;

  const ChatComposer({super.key, required this.controller, required this.focusNode, required this.onSend, required this.onStop});

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  bool _showOptions = false;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final model = state.selectedModelInfo;
    final effortOptions = (model?.effortLevels.isNotEmpty ?? false) ? model!.effortLevels : kEffortLevels;
    final supportsThinking = model == null || model.capabilities.contains('thinking') || model.effortLevels.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.chatError != null) _errorBanner(context, state, c),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: c.border, width: 1.1),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.05), blurRadius: 18, offset: const Offset(0, 4))],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.attachments.isNotEmpty || state.selectedSkillIds.isNotEmpty || state.isIncognito || (state.sessionMode != 'chat' && state.workspacePath.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (state.isIncognito)
                          _chip(context, c, icon: Icons.visibility_off_outlined, label: 'Incognito · not saved', color: c.muted, onRemove: null),
                        if (state.sessionMode != 'chat')
                          _chip(context, c, icon: Icons.folder_outlined, label: state.workspacePath.isEmpty ? 'No workspace selected' : _shortPath(state.workspacePath), color: state.workspacePath.isEmpty ? c.warning : c.muted, onRemove: null),
                        ...state.attachments.asMap().entries.map((e) => _chip(context, c, icon: Icons.attach_file_rounded, label: e.value.name, color: c.muted, onRemove: () => state.removeAttachment(e.key))),
                        ...state.selectedSkillIds.map((id) {
                          final skill = state.skills.where((s) => s.id == id || s.name == id).firstOrNull;
                          return _chip(context, c, icon: Icons.extension_outlined, label: skill?.name ?? id, color: c.accent, onRemove: () => state.toggleSkill(id));
                        }),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 10, 4),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 26, maxHeight: 220),
                    child: CallbackShortcuts(
                      bindings: {
                        // Plain Enter sends; Shift+Enter falls through to the
                        // text field's newline handling.
                        const SingleActivator(LogicalKeyboardKey.enter): () {
                          if (state.settings.sendOnEnter && !state.sending) {
                            widget.onSend(widget.controller.text);
                          }
                        },
                        const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
                          if (state.settings.sendOnEnter && !state.sending) {
                            widget.onSend(widget.controller.text);
                          }
                        },
                      },
                      child: TextField(
                        controller: widget.controller,
                        focusNode: widget.focusNode,
                        enabled: !state.sending,
                        maxLines: null,
                        minLines: 1,
                        style: TextStyle(fontSize: 14.8, color: c.text, height: 1.5),
                        decoration: InputDecoration(
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(vertical: 4),
                          hintText: _hint(state),
                          hintStyle: TextStyle(color: c.faint, fontSize: 14.8),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
                  child: Row(
                    children: [
                      _iconButton(context, icon: Icons.add_rounded, tooltip: 'Attach', onTap: () => _attachMenu(context, state)),
                      _modelButton(context, state, c, model),
                      const SizedBox(width: 4),
                      if (supportsThinking)
                        _smallToggle(
                          context,
                          c,
                          label: 'Thinking',
                          icon: Icons.psychology_outlined,
                          selected: state.thinking,
                          onTap: () => state.setThinking(!state.thinking),
                        ),
                      if (supportsThinking && state.thinking) ...[
                        const SizedBox(width: 2),
                        PopupMenuButton<String>(
                          tooltip: 'Thinking effort',
                          padding: EdgeInsets.zero,
                          onSelected: state.setEffort,
                          itemBuilder: (ctx) => effortOptions
                              .map((e) => PopupMenuItem(
                                    value: e,
                                    height: 34,
                                    child: Row(
                                      children: [
                                        SizedBox(width: 18, child: state.effort == e ? Icon(Icons.check_rounded, size: 15, color: c.accent) : null),
                                        Text(kEffortLabels[e] ?? e, style: TextStyle(fontSize: 13, color: c.text)),
                                      ],
                                    ),
                                  ))
                              .toList(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
                            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(7)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(kEffortLabels[state.effort] ?? state.effort, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.muted)),
                                Icon(Icons.arrow_drop_down_rounded, size: 16, color: c.muted),
                              ],
                            ),
                          ),
                        ),
                      ],
                      const Spacer(),
                      _pubIconButton(context, icon: Icons.tune_rounded, tooltip: 'Chat options', active: _showOptions, onTap: () => setState(() => _showOptions = !_showOptions)),
                      const SizedBox(width: 2),
                      if (!state.isIncognito && state.activeConversation == null)
                        _pubIconButton(
                          context,
                          icon: Icons.visibility_off_outlined,
                          tooltip: 'Incognito chat (not saved)',
                          active: false,
                          onTap: () {
                            state.incognitoDraft = !state.incognitoDraft;
                            state.refresh();
                          },
                        ),
                      const SizedBox(width: 4),
                      _sendButton(context, state, c),
                    ],
                  ),
                ),
                if (_showOptions)
                  Container(
                    decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (state.sessionMode != 'chat') ...[
                          _optionChip(context, c, icon: Icons.folder_outlined, label: state.workspacePath.isEmpty ? 'Choose workspace…' : _shortPath(state.workspacePath), onTap: () => pickWorkspace(context, state)),
                          if (state.workspacePath.isNotEmpty)
                            _optionChip(context, c, icon: Icons.lock_outline_rounded, label: _permissionLabel(state.permissionMode), onTap: () => _pickPermission(context, state)),
                        ],
                        _optionChip(context, c, icon: Icons.extension_outlined, label: state.selectedSkillIds.isEmpty ? 'Skills' : 'Skills (${state.selectedSkillIds.length})', onTap: () => pickSkills(context, state)),
                        _optionChip(
                          context,
                          c,
                          icon: Icons.hub_outlined,
                          label: 'MCP: ${state.connectedMcpCount} connected · ${state.totalMcpTools} tools',
                          onTap: () => state.setSection('customize'),
                        ),
                        if (state.activeConversation != null)
                          _optionChip(context, c, icon: Icons.tune_rounded, label: 'Model: ${model?.name ?? state.selectedModel}', onTap: () => _showModelPicker(context, state)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (state.sessionMode == 'code')
                _hintText(c, 'Code mode can read, write, and run commands in your workspace')
              else if (state.sessionMode == 'cowork')
                _hintText(c, 'Cowork can read and edit files in your workspace')
              else
                _hintText(c, state.settings.sendOnEnter ? 'Enter to send · Shift+Enter for a new line · Responses may be inaccurate' : 'Responses may be inaccurate'),
            ],
          ),
        ],
      ),
    );
  }

  String _hint(AppState state) {
    if (state.sessionMode == 'code') return 'Describe the change, ask about the codebase, or paste an error…';
    if (state.sessionMode == 'cowork') return 'What should we work on together?';
    return 'How can I help you today?';
  }

  String _permissionLabel(String mode) => switch (mode) {
        'accept_edits' => 'Accept edits',
        'full' => 'Full access',
        _ => 'Ask before edits',
      };

  String _shortPath(String path) {
    final parts = path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).toList();
    if (parts.length <= 2) return path;
    return '…/${parts.sublist(parts.length - 2).join('/')}';
  }

  Widget _hintText(AppColors c, String text) {
    return Flexible(
      child: Text(text, style: TextStyle(fontSize: 11, color: c.faint), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }

  Widget _errorBanner(BuildContext context, AppState state, AppColors c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 9, 6, 9),
      decoration: BoxDecoration(color: c.dangerSoft, borderRadius: BorderRadius.circular(11), border: Border.all(color: c.danger.withValues(alpha: 0.35))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(Icons.error_outline_rounded, size: 16, color: c.danger)),
          const SizedBox(width: 8),
          Expanded(child: SelectableText(state.chatError ?? '', style: TextStyle(fontSize: 12.8, color: c.danger, height: 1.4))),
          InkWell(
            onTap: state.clearChatError,
            child: Padding(padding: const EdgeInsets.all(3), child: Icon(Icons.close_rounded, size: 15, color: c.danger)),
          ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, AppColors c, {required IconData icon, required String label, required Color color, VoidCallback? onRemove}) {
    return Container(
      padding: EdgeInsets.fromLTRB(8, 4, onRemove == null ? 9 : 3, 4),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 200), child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text, fontWeight: FontWeight.w500))),
          if (onRemove != null) ...[
            const SizedBox(width: 3),
            InkWell(
              onTap: onRemove,
              borderRadius: BorderRadius.circular(8),
              child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.close_rounded, size: 13, color: c.faint)),
            ),
          ],
        ],
      ),
    );
  }

  Widget _iconButton(BuildContext context, {required IconData icon, required String tooltip, required VoidCallback onTap}) {
    final c = AppColors.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(padding: const EdgeInsets.all(6), child: Icon(icon, size: 19, color: c.muted)),
      ),
    );
  }

  Widget _pubIconButton(BuildContext context, {required IconData icon, required String tooltip, required bool active, required VoidCallback onTap}) {
    final c = AppColors.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(color: active ? c.cardHover : Colors.transparent, borderRadius: BorderRadius.circular(8)),
          child: Icon(icon, size: 18, color: active ? c.text : c.muted),
        ),
      ),
    );
  }

  Widget _smallToggle(BuildContext context, AppColors c, {required String label, required IconData icon, required bool selected, required VoidCallback onTap}) {
    return Tooltip(
      message: 'Extended thinking',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(color: selected ? c.accentSoft : Colors.transparent, borderRadius: BorderRadius.circular(8), border: Border.all(color: selected ? c.accent.withValues(alpha: 0.4) : Colors.transparent)),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: selected ? c.accent : c.muted),
              const SizedBox(width: 4),
              Text(label, style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? c.accent : c.muted)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modelButton(BuildContext context, AppState state, AppColors c, ModelInfo? model) {
    return Flexible(
      child: InkWell(
        onTap: () => _showModelPicker(context, state),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  model?.name ?? (state.selectedModel.isEmpty ? 'Select model' : state.selectedModel),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.text),
                ),
              ),
              Icon(Icons.keyboard_arrow_down_rounded, size: 17, color: c.muted),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sendButton(BuildContext context, AppState state, AppColors c) {
    if (state.sending) {
      return Tooltip(
        message: 'Stop generating',
        child: InkWell(
          onTap: widget.onStop,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: c.text, borderRadius: BorderRadius.circular(10)),
            alignment: Alignment.center,
            child: Icon(Icons.stop_rounded, size: 18, color: c.bg),
          ),
        ),
      );
    }
    return InkWell(
      onTap: () => widget.onSend(widget.controller.text),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(10)),
        alignment: Alignment.center,
        child: const Icon(Icons.arrow_upward_rounded, size: 19, color: Colors.white),
      ),
    );
  }

  Widget _optionChip(BuildContext context, AppColors c, {required IconData icon, required String label, required VoidCallback onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: c.muted),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12, color: c.text, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  Future<void> _attachMenu(BuildContext context, AppState state) async {
    final value = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.of(context).surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.insert_drive_file_outlined),
              title: const Text('Attach a file from your computer'),
              subtitle: const Text('Text, images (PNG/JPG/GIF/WebP), and PDFs up to 8 MB'),
              onTap: () => Navigator.pop(ctx, 'file'),
            ),
            ListTile(
              leading: const Icon(Icons.notes_rounded),
              title: const Text('Paste text or code'),
              subtitle: const Text('Add a text snippet as context'),
              onTap: () => Navigator.pop(ctx, 'text'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    if (value == 'file') {
      await pickAttachmentFile(context, state);
    } else if (value == 'text') {
      await addTextSnippet(context, state);
    }
  }

  Future<void> _showModelPicker(BuildContext context, AppState state) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _ModelPickerDialog(state: state),
    );
  }

  Future<void> _pickPermission(BuildContext context, AppState state) async {
    final c = AppColors.of(context);
    final options = [
      ('ask', 'Ask before edits', 'Read-only tools; the assistant asks before changing files.'),
      ('accept_edits', 'Accept edits', 'Allow writing and editing files inside the workspace.'),
      ('full', 'Full access', 'Also allow running shell commands in the workspace.'),
    ];
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Workspace permissions'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: options.map((o) {
            final selected = state.permissionMode == o.$1;
            return ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 4),
              leading: Icon(selected ? Icons.radio_button_checked_rounded : Icons.radio_button_unchecked_rounded, color: selected ? c.accent : c.muted, size: 20),
              title: Text(o.$2, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
              subtitle: Text(o.$3, style: TextStyle(fontSize: 12.5, color: c.muted)),
              onTap: () {
                state.setPermissionMode(o.$1);
                Navigator.pop(ctx);
              },
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _ModelPickerDialog extends StatefulWidget {
  final AppState state;

  const _ModelPickerDialog({required this.state});

  @override
  State<_ModelPickerDialog> createState() => _ModelPickerDialogState();
}

class _ModelPickerDialogState extends State<_ModelPickerDialog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final state = widget.state;
    final endpoints = state.endpoints;
    final q = _query.trim().toLowerCase();
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 10, 10),
              child: Row(
                children: [
                  Expanded(child: Text('Choose a model', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text))),
                  IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: TextField(
                autofocus: true,
                decoration: const InputDecoration(hintText: 'Search models and endpoints…', prefixIcon: Icon(Icons.search_rounded, size: 18)),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                children: [
                  for (final ep in endpoints) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
                      child: Row(
                        children: [
                          Pill(ep.isAnthropic ? 'Anthropic' : 'OpenAI-compatible', color: ep.isAnthropic ? c.accent : c.success),
                          const SizedBox(width: 7),
                          Text(ep.name, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.muted)),
                        ],
                      ),
                    ),
                    ...state.models.where((m) => m.endpointId == ep.id && (q.isEmpty || m.name.toLowerCase().contains(q) || m.id.toLowerCase().contains(q))).map((m) {
                      final selected = state.selectedEndpointId == m.endpointId && state.selectedModel == m.id;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: HoverBuilder(
                          onTap: () {
                            state.selectModel(m);
                            Navigator.pop(context);
                            if (state.activeConversation != null && !state.sending) {
                              // Persist model choice on the active conversation.
                              state.updateActiveConversationModel();
                            }
                          },
                          builder: (context, hovering) => Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                            decoration: BoxDecoration(color: selected ? c.accentSoft : (hovering ? c.card : Colors.transparent), borderRadius: BorderRadius.circular(9)),
                            child: Row(
                              children: [
                                Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(7), border: Border.all(color: c.border)),
                                  alignment: Alignment.center,
                                  child: Text(m.name.isNotEmpty ? m.name.characters.first.toUpperCase() : '?', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.accent)),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Flexible(child: Text(m.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text))),
                                          if (m.badge.isNotEmpty) ...[
                                            const SizedBox(width: 6),
                                            Pill(m.badge, color: c.accent, fontSize: 10),
                                          ],
                                        ],
                                      ),
                                      if (m.description.isNotEmpty)
                                        Text(m.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.muted, height: 1.35)),
                                    ],
                                  ),
                                ),
                                if (m.contextWindow > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8, right: 4),
                                    child: Text('${(m.contextWindow / 1000).round()}K', style: TextStyle(fontSize: 11.5, color: c.faint)),
                                  ),
                                if (selected) Icon(Icons.check_rounded, size: 17, color: c.accent),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                  if (endpoints.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        children: [
                          Text('No endpoints configured yet.', style: TextStyle(color: c.muted, fontSize: 13.5)),
                          const SizedBox(height: 10),
                          FilledButton(
                            onPressed: () {
                              Navigator.pop(context);
                              state.setSection('customize');
                            },
                            child: const Text('Add an endpoint'),
                          ),
                        ],
                      ),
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
// Shared pickers used by the composer and code view
// ---------------------------------------------------------------------------

Future<void> pickWorkspace(BuildContext context, AppState state) async {
  final path = await showDialog<String>(
    context: context,
    builder: (ctx) => _FolderPickerDialog(initialPath: state.workspacePath, initialMode: 'folder'),
  );
  if (path != null && path.trim().isNotEmpty) {
    state.setWorkspacePath(path.trim());
  }
}

Future<void> pickAttachmentFile(BuildContext context, AppState state) async {
  final result = await showDialog<Map<String, dynamic>>(
    context: context,
    builder: (ctx) => const _FilePickDialog(),
  );
  if (result == null) return;
  final path = result['path'] as String?;
  if (path == null || path.isEmpty) return;
  final name = path.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).lastOrNull ?? 'file';
  state.addAttachment(AttachmentDraft(name: name, path: path, size: (result['size'] as num?)?.toInt() ?? 0));
}

Future<void> addTextSnippet(BuildContext context, AppState state) async {
  final nameCtl = TextEditingController(text: 'snippet.txt');
  final contentCtl = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Attach text snippet'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 10),
            TextField(controller: contentCtl, maxLines: 10, decoration: const InputDecoration(labelText: 'Content', alignLabelWithHint: true)),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Attach')),
      ],
    ),
  );
  if (ok == true && contentCtl.text.trim().isNotEmpty) {
    state.addAttachment(AttachmentDraft(name: nameCtl.text.trim().isEmpty ? 'snippet.txt' : nameCtl.text.trim(), content: contentCtl.text, mime: 'text/plain'));
  }
}

Future<void> pickSkills(BuildContext context, AppState state) async {
  if (state.skills.isEmpty) {
    showToast(context, 'No skills available yet');
    return;
  }
  final c = AppColors.of(context);
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        return AlertDialog(
          title: const Text('Use skills for this chat'),
          content: SizedBox(
            width: 480,
            height: 380,
            child: ListView(
              children: state.skills.map((s) {
                final selected = state.selectedSkillIds.contains(s.id);
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                  enabled: s.enabled,
                  leading: Checkbox(value: selected, onChanged: s.enabled ? (_) {
                    state.toggleSkill(s.id);
                    setLocal(() {});
                  } : null),
                  title: Row(
                    children: [
                      Flexible(child: Text(s.name, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: s.enabled ? c.text : c.faint))),
                      const SizedBox(width: 6),
                      Pill(s.source, color: c.faint, fontSize: 10),
                    ],
                  ),
                  subtitle: Text(s.description.isEmpty ? 'No description' : s.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.muted)),
                  onTap: s.enabled
                      ? () {
                          state.toggleSkill(s.id);
                          setLocal(() {});
                        }
                      : null,
                );
              }).toList(),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                state.setSection('customize');
              },
              child: const Text('Manage skills'),
            ),
          ],
        );
      },
    ),
  );
}

class _FilePickDialog extends StatefulWidget {
  const _FilePickDialog();

  @override
  State<_FilePickDialog> createState() => _FilePickDialogState();
}

class _FilePickDialogState extends State<_FilePickDialog> {
  String _path = '';
  List<Map<String, dynamic>> _entries = [];
  String? _parent;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final state = AppScope.of(context, listen: false);
    try {
      final roots = await state.fsRoots();
      final start = (roots['cwd'] as String?)?.isNotEmpty == true ? roots['cwd'] as String : (roots['home'] as String? ?? '/');
      await _open(start);
    } catch (e) {
      setState(() {
        _error = '$e';
        _loading = false;
      });
    }
  }

  Future<void> _open(String path) async {
    final state = AppScope.of(context, listen: false);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await state.fsList(path);
      if (!mounted) return;
      setState(() {
        _path = res['path'] as String? ?? path;
        _parent = res['parent'] as String?;
        _entries = (res['entries'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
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
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Choose a file', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                  IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
              child: Row(
                children: [
                  IconButton(icon: const Icon(Icons.arrow_upward_rounded, size: 17), tooltip: 'Parent folder', onPressed: _parent == null ? null : () => _open(_parent!)),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                      child: Text(_path, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: c.muted)),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: c.danger, fontSize: 12.5))),
            Flexible(
              child: _loading
                  ? const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator(strokeWidth: 2))
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      children: _entries.map((e) {
                        final isDir = e['is_dir'] == true;
                        return ListTile(
                          dense: true,
                          leading: Icon(isDir ? Icons.folder_rounded : Icons.insert_drive_file_outlined, size: 20, color: isDir ? c.warning : c.muted),
                          title: Text(e['name'] as String? ?? '', style: TextStyle(fontSize: 13.5, color: c.text)),
                          onTap: () {
                            final p = e['path'] as String? ?? '';
                            if (isDir) {
                              _open(p);
                            } else {
                              Navigator.pop(context, {'path': p});
                            }
                          },
                        );
                      }).toList(),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FolderPickerDialog extends StatefulWidget {
  final String initialPath;
  final String initialMode;

  const _FolderPickerDialog({required this.initialPath, this.initialMode = 'folder'});

  @override
  State<_FolderPickerDialog> createState() => _FolderPickerDialogState();
}

class _FolderPickerDialogState extends State<_FolderPickerDialog> {
  String _path = '';
  List<Map<String, dynamic>> _entries = [];
  String? _parent;
  String? _error;
  bool _loading = true;
  final TextEditingController _manual = TextEditingController();

  @override
  void initState() {
    super.initState();
    _manual.text = widget.initialPath;
    _init();
  }

  Future<void> _init() async {
    final state = AppScope.of(context, listen: false);
    String start = widget.initialPath;
    if (start.isEmpty) {
      try {
        final roots = await state.fsRoots();
        start = (roots['home'] as String?) ?? '/';
      } catch (_) {
        start = '/';
      }
    }
    await _open(start);
  }

  Future<void> _open(String path) async {
    final state = AppScope.of(context, listen: false);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await state.fsList(path);
      if (!mounted) return;
      setState(() {
        _path = res['path'] as String? ?? path;
        _manual.text = _path;
        _parent = res['parent'] as String?;
        _entries = (res['entries'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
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
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 620),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Choose a workspace folder', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700, color: c.text))),
                  IconButton(icon: const Icon(Icons.close_rounded, size: 19), onPressed: () => Navigator.pop(context)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
              child: Text('The assistant will be able to read files here, and write or run commands depending on the permission mode you choose.', style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 8),
              child: Row(
                children: [
                  IconButton(icon: const Icon(Icons.arrow_upward_rounded, size: 17), tooltip: 'Parent folder', onPressed: _parent == null ? null : () => _open(_parent!)),
                  Expanded(
                    child: TextField(
                      controller: _manual,
                      decoration: const InputDecoration(hintText: '/path/to/folder'),
                      style: TextStyle(fontFamily: 'monospace', fontSize: 12.5, color: c.text),
                      onSubmitted: (v) {
                        if (v.trim().isNotEmpty) _open(v.trim());
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  OutlinedButton(onPressed: () => _open(_manual.text.trim()), child: const Text('Go')),
                ],
              ),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.all(12), child: Text(_error!, style: TextStyle(color: c.danger, fontSize: 12.5))),
            Flexible(
              child: _loading
                  ? const Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator(strokeWidth: 2))
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      children: _entries.where((e) => e['is_dir'] == true).map((e) {
                        return ListTile(
                          dense: true,
                          leading: Icon(Icons.folder_rounded, size: 20, color: c.warning),
                          title: Text(e['name'] as String? ?? '', style: TextStyle(fontSize: 13.5, color: c.text)),
                          onTap: () => _open(e['path'] as String? ?? ''),
                        );
                      }).toList(),
                    ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: c.border))),
              child: Row(
                children: [
                  Expanded(child: Text(_path, overflow: TextOverflow.ellipsis, style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: c.faint))),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: _path.isEmpty ? null : () => Navigator.pop(context, _path),
                    child: const Text('Use this folder'),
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
