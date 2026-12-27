import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../native_dialogs.dart';
import '../theme.dart';
import 'common.dart';

const int kMaxAttachments = 8;
const int kMaxAttachmentBytes = 8 * 1024 * 1024;
const Set<String> kAllowedImageMimes = {'image/png', 'image/jpeg', 'image/gif', 'image/webp'};

String guessMimeType(String nameOrPath, {String? provided}) {
  final p = (provided ?? '').trim().toLowerCase();
  if (p.isNotEmpty && p != 'application/octet-stream') return p;
  final lower = nameOrPath.toLowerCase();
  final dot = lower.lastIndexOf('.');
  final ext = dot >= 0 ? lower.substring(dot + 1) : '';
  switch (ext) {
    case 'png':
      return 'image/png';
    case 'jpg':
    case 'jpeg':
      return 'image/jpeg';
    case 'gif':
      return 'image/gif';
    case 'webp':
      return 'image/webp';
    case 'pdf':
      return 'application/pdf';
    case 'txt':
    case 'text':
    case 'log':
    case 'json':
    case 'js':
    case 'mjs':
    case 'ts':
    case 'tsx':
    case 'jsx':
    case 'dart':
    case 'py':
    case 'rs':
    case 'go':
    case 'java':
    case 'kt':
    case 'c':
    case 'h':
    case 'cpp':
    case 'cs':
    case 'rb':
    case 'php':
    case 'sh':
    case 'bash':
    case 'yaml':
    case 'yml':
    case 'toml':
    case 'xml':
    case 'sql':
    case 'ini':
    case 'cfg':
    case 'conf':
      return 'text/plain';
    case 'md':
    case 'markdown':
      return 'text/markdown';
    case 'csv':
      return 'text/csv';
    case 'html':
    case 'htm':
      return 'text/html';
    case 'css':
      return 'text/css';
    default:
      return 'application/octet-stream';
  }
}

bool isAllowedAttachmentMime(String mime) {
  final m = mime.toLowerCase();
  return kAllowedImageMimes.contains(m) || m == 'application/pdf' || m.startsWith('text/');
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String? validateAttachmentDraft(AppState state, AttachmentDraft draft) {
  if (state.attachments.length >= kMaxAttachments) {
    return 'You can attach up to $kMaxAttachments files per message.';
  }
  final mime = guessMimeType(draft.name, provided: draft.mime);
  if (!isAllowedAttachmentMime(mime)) {
    return 'Unsupported file type for "${draft.name}". Attach images (PNG, JPG, GIF, WebP), PDFs, or text files.';
  }
  if (draft.size > kMaxAttachmentBytes) {
    return '"${draft.name}" is ${formatBytes(draft.size)} — the limit is 8 MB per attachment.';
  }
  return null;
}

bool addAttachmentChecked(BuildContext context, AppState state, AttachmentDraft draft) {
  final error = validateAttachmentDraft(state, draft);
  if (error != null) {
    showToast(context, error, error: true);
    return false;
  }
  state.addAttachment(draft);
  return true;
}

int _attachmentSizeFromDisk(String path) {
  if (kIsWeb) return 0;
  try {
    final file = File(path);
    if (file.existsSync()) return file.lengthSync();
  } catch (_) {
    // File stats are unavailable (e.g. sandboxed paths); fall back to 0.
  }
  return 0;
}

class _SlashCommand {
  final String command;
  final String label;
  final String description;
  final IconData icon;

  const _SlashCommand(this.command, this.label, this.description, this.icon);
}

const List<_SlashCommand> _kSlashCommands = [
  _SlashCommand('/new', 'New chat', 'Start a fresh conversation', Icons.add_comment_outlined),
  _SlashCommand('/search', 'Toggle web search', 'Turn web search on or off for the next message', Icons.travel_explore_rounded),
  _SlashCommand('/research', 'Toggle deep research', 'Turn deep research on or off', Icons.science_outlined),
  _SlashCommand('/model', 'Choose model', 'Open the model and endpoint picker', Icons.smart_toy_outlined),
  _SlashCommand('/clear', 'Clear input', 'Clear the composer text', Icons.backspace_outlined),
  _SlashCommand('/code', 'Code mode', 'Work with files and commands in a workspace', Icons.code_rounded),
  _SlashCommand('/cowork', 'Cowork mode', 'Work alongside the assistant on files', Icons.groups_outlined),
  _SlashCommand('/chat', 'Chat mode', 'Standard conversation mode', Icons.chat_bubble_outline_rounded),
];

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
  bool _listening = false;
  bool _slashVisible = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    final text = widget.controller.text;
    _slashVisible = text.startsWith('/') && !text.contains('\n') && !RegExp(r'\s').hasMatch(text);
  }

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    final text = widget.controller.text;
    final show = text.startsWith('/') && !text.contains('\n') && !RegExp(r'\s').hasMatch(text);
    setState(() => _slashVisible = show);
  }

  void _handleSend(AppState state) {
    if (state.sending) return;
    final text = widget.controller.text;
    if (text.trim().isEmpty && state.attachments.isEmpty) return;
    widget.onSend(text);
  }

  List<_SlashCommand> _filteredSlashCommands() {
    final text = widget.controller.text;
    if (!text.startsWith('/') || text.contains('\n') || RegExp(r'\s').hasMatch(text)) return const [];
    final query = text.toLowerCase();
    final labelQuery = query.substring(1);
    return _kSlashCommands.where((cmd) {
      return cmd.command.startsWith(query) || (labelQuery.isNotEmpty && cmd.label.toLowerCase().contains(labelQuery));
    }).toList();
  }

  void _executeSlash(BuildContext context, AppState state, _SlashCommand cmd) {
    widget.controller.clear();
    if (mounted) setState(() => _slashVisible = false);
    switch (cmd.command) {
      case '/new':
        state.startNewChat();
        showToast(context, 'Started a new chat');
        break;
      case '/search':
        state.setWebSearchEnabled(!state.webSearchEnabled);
        showToast(context, state.webSearchEnabled ? 'Web search on' : 'Web search off');
        break;
      case '/research':
        state.setDeepResearchEnabled(!state.deepResearchEnabled);
        showToast(context, state.deepResearchEnabled ? 'Deep research on' : 'Deep research off');
        break;
      case '/model':
        _showModelPicker(context, state);
        break;
      case '/clear':
        break;
      case '/code':
      case '/cowork':
      case '/chat':
        final mode = cmd.command.substring(1);
        if (state.sessionMode != mode) {
          state.setSessionMode(mode);
          showToast(context, '${cmd.label} enabled');
        }
        break;
    }
    widget.focusNode.requestFocus();
  }

  Future<void> _startDictation(AppState state) async {
    if (_listening) return;
    setState(() => _listening = true);
    try {
      final res = await state.listenDictation(seconds: 6);
      if (!mounted) return;
      final ok = res['ok'] != false;
      final text = (res['text'] ?? res['transcript'] ?? res['result'] ?? '').toString().trim();
      final err = res['error'] ?? res['message'];
      if (!ok || text.isEmpty) {
        showToast(context, '${err ?? 'No speech detected. Check your microphone and try again.'}', error: true);
        return;
      }
      final existing = widget.controller.text;
      final needsSpace = existing.isNotEmpty && !RegExp(r'\s$').hasMatch(existing);
      final next = '$existing${needsSpace ? ' ' : ''}$text';
      widget.controller.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
      widget.focusNode.requestFocus();
      showToast(context, 'Dictation added');
    } catch (e) {
      if (mounted) showToast(context, 'Dictation failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _listening = false);
    }
  }

  String _modelLabel(AppState state, ModelInfo? model) {
    final name = model?.name ?? (state.selectedModel.isEmpty ? 'Select model' : state.selectedModel);
    final effortLabel = kEffortLabels[state.effort] ?? state.effort;
    if (model != null && model.effortLevels.isEmpty) return name;
    return state.selectedModel.isEmpty ? name : '$name $effortLabel';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);
    final model = state.selectedModelInfo;
    final effortOptions = (model?.effortLevels.isNotEmpty ?? false) ? model!.effortLevels : kEffortLevels;
    final supportsThinking = model == null || model.capabilities.contains('thinking') || model.effortLevels.isNotEmpty;
    final slashMatches = _slashVisible ? _filteredSlashCommands() : const <_SlashCommand>[];
    final inConversation = state.activeConversation != null && state.messages.isNotEmpty;
    final canGo = widget.controller.text.trim().isNotEmpty || state.attachments.isNotEmpty;
    final folderMode = state.sessionMode == 'cowork' || state.sessionMode == 'code';

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 6, 16, inConversation ? 4 : 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.chatError != null) _errorBanner(context, state, c),
          if (slashMatches.isNotEmpty) _slashMenu(context, state, c, slashMatches),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(inConversation ? 24 : 20),
              border: Border.all(color: c.border.withValues(alpha: 0.85), width: 1),
              boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.045), blurRadius: 20, offset: const Offset(0, 4))],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.attachments.isNotEmpty || state.selectedSkillIds.isNotEmpty || state.isIncognito || (folderMode && state.workspacePath.isNotEmpty))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (state.isIncognito)
                          _chip(context, c, icon: Icons.visibility_off_outlined, label: 'Incognito · not saved', color: c.muted, onRemove: null),
                        if (folderMode)
                          _chip(context, c, icon: Icons.folder_outlined, label: state.workspacePath.isEmpty ? 'No workspace selected' : _shortPath(state.workspacePath), color: state.workspacePath.isEmpty ? c.warning : c.muted, onRemove: null),
                        ...state.attachments.asMap().entries.map((e) {
                          final a = e.value;
                          final mime = guessMimeType(a.name, provided: a.mime);
                          final icon = mime.startsWith('image/')
                              ? Icons.image_outlined
                              : mime == 'application/pdf'
                                  ? Icons.picture_as_pdf_outlined
                                  : mime.startsWith('text/')
                                      ? Icons.description_outlined
                                      : Icons.attach_file_rounded;
                          final sizeLabel = a.size > 0 ? ' ? ${formatBytes(a.size)}' : '';
                          return _chip(
                            context,
                            c,
                            icon: icon,
                            label: '${a.name}$sizeLabel',
                            color: c.muted,
                            tooltip: '${a.name} ($mime${a.size > 0 ? ', ${formatBytes(a.size)}' : ''})',
                            onRemove: () => state.removeAttachment(e.key),
                          );
                        }),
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
                        const SingleActivator(LogicalKeyboardKey.enter): () {
                          if (state.settings.sendOnEnter) _handleSend(state);
                        },
                        const SingleActivator(LogicalKeyboardKey.numpadEnter): () {
                          if (state.settings.sendOnEnter) _handleSend(state);
                        },
                        const SingleActivator(LogicalKeyboardKey.enter, control: true): () => _handleSend(state),
                        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () => _handleSend(state),
                        const SingleActivator(LogicalKeyboardKey.numpadEnter, control: true): () => _handleSend(state),
                        const SingleActivator(LogicalKeyboardKey.numpadEnter, meta: true): () => _handleSend(state),
                        const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true): () => pasteClipboardAttachment(context, state),
                        const SingleActivator(LogicalKeyboardKey.keyV, meta: true, shift: true): () => pasteClipboardAttachment(context, state),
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
                          hintText: inConversation ? 'Write a message...' : _hint(state),
                          hintStyle: TextStyle(color: c.faint, fontSize: 14.8),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 520;
                      return Row(
                        children: [
                          Builder(
                            builder: (btnCtx) => _iconButton(btnCtx, icon: Icons.add_rounded, tooltip: 'Attach', onTap: () => _showPlusMenu(btnCtx, state)),
                          ),
                          const SizedBox(width: 2),
                          if (!inConversation && state.sessionMode != 'code') _modePill(context, state, c, compact: compact),
                          if (folderMode) ...[
                            const SizedBox(width: 4),
                            _folderChip(context, state, c, compact: compact),
                          ],
                          const Spacer(),
                          if (state.sessionMode == 'code') ...[
                            if (!compact)
                              _pubIconButton(context, icon: Icons.tune_rounded, tooltip: 'Chat options', active: _showOptions, onTap: () => setState(() => _showOptions = !_showOptions)),
                            if (!compact) const SizedBox(width: 2),
                            _modelButton(context, state, c, model, compact: compact),
                            const SizedBox(width: 2),
                          ] else if (!inConversation && !compact) ...[
                            _modelButton(context, state, c, model, compact: compact),
                            const SizedBox(width: 2),
                          ],
                          if (state.sending)
                            _sendButton(context, state, c)
                          else if (canGo) ...[
                            const SizedBox(width: 4),
                            _sendButton(context, state, c),
                          ] else if (state.sessionMode != 'code') ...[
                            _dictationButton(context, state),
                            const SizedBox(width: 2),
                            _waveformButton(context, state),
                          ],
                        ],
                      );
                    },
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
                        if (state.sessionMode == 'code') ...[
                          _optionChip(context, c, icon: Icons.folder_outlined, label: state.workspacePath.isEmpty ? 'Choose workspace?' : _shortPath(state.workspacePath), onTap: () => pickWorkspace(context, state)),
                          if (state.workspacePath.isNotEmpty)
                            _optionChip(context, c, icon: Icons.lock_outline_rounded, label: _permissionLabel(state.permissionMode), onTap: () => _pickPermission(context, state)),
                        ],
                        _optionChip(context, c, icon: Icons.extension_outlined, label: state.selectedSkillIds.isEmpty ? 'Skills' : 'Skills (${state.selectedSkillIds.length})', onTap: () => pickSkills(context, state)),
                        _optionChip(
                          context,
                          c,
                          icon: Icons.hub_outlined,
                          label: 'MCP: ${state.connectedMcpCount} connected ? ${state.totalMcpTools} tools',
                          onTap: () => state.setSection('customize'),
                        ),
                        _smallToggle(
                          context,
                          c,
                          label: 'Search',
                          icon: Icons.travel_explore_rounded,
                          tooltip: state.webSearchEnabled ? 'Web search on ? click to turn off' : 'Web search off ? click to turn on',
                          selected: state.webSearchEnabled,
                          onTap: () => state.setWebSearchEnabled(!state.webSearchEnabled),
                        ),
                        if (state.settings.deepResearchEnabled)
                          _smallToggle(
                            context,
                            c,
                            label: 'Research',
                            icon: Icons.science_outlined,
                            tooltip: state.deepResearchEnabled ? 'Deep research on ? click to turn off' : 'Deep research off ? click to turn on',
                            selected: state.deepResearchEnabled,
                            onTap: () => state.setDeepResearchEnabled(!state.deepResearchEnabled),
                          ),
                        if (supportsThinking)
                          _smallToggle(
                            context,
                            c,
                            label: 'Thinking',
                            icon: Icons.psychology_outlined,
                            tooltip: state.thinking ? 'Extended thinking on' : 'Extended thinking off',
                            selected: state.thinking,
                            onTap: () => state.setThinking(!state.thinking),
                          ),
                        if (supportsThinking && state.thinking)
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
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text('Effort: ${kEffortLabels[state.effort] ?? state.effort}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.text)),
                                  Icon(Icons.arrow_drop_down_rounded, size: 16, color: c.muted),
                                ],
                              ),
                            ),
                          ),
                        if (!state.isIncognito && state.activeConversation == null)
                          _optionChip(
                            context,
                            c,
                            icon: Icons.visibility_off_outlined,
                            label: state.incognitoDraft ? 'Incognito: on' : 'Incognito',
                            onTap: () {
                              state.incognitoDraft = !state.incognitoDraft;
                              state.refresh();
                            },
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (inConversation && state.sessionMode != 'code')
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Claude is AI and can make mistakes. Please double-check responses.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: c.muted),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(_modelLabel(state, model), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: c.muted)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _hint(AppState state) {
    if (state.sessionMode == 'code') return 'Type / for commands';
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

  Widget _slashMenu(BuildContext context, AppState state, AppColors c, List<_SlashCommand> commands) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Container(
        constraints: const BoxConstraints(maxHeight: 250),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: c.border),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08), blurRadius: 18, offset: const Offset(0, 6))],
        ),
        clipBehavior: Clip.antiAlias,
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 4),
          itemCount: commands.length,
          itemBuilder: (ctx, index) {
            final cmd = commands[index];
            return HoverBuilder(
              onTap: () => _executeSlash(context, state, cmd),
              builder: (context, hovering) => Container(
                color: hovering ? c.card : Colors.transparent,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                child: Row(
                  children: [
                    Icon(cmd.icon, size: 16, color: c.accent),
                    const SizedBox(width: 9),
                    Container(
                      width: 74,
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(6), border: Border.all(color: c.border)),
                      child: Text(
                        cmd.command,
                        style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, fontWeight: FontWeight.w600, color: c.text),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(cmd.label, style: TextStyle(fontSize: 12.8, fontWeight: FontWeight.w600, color: c.text)),
                          Text(cmd.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.muted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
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

  Widget _chip(BuildContext context, AppColors c, {required IconData icon, required String label, required Color color, VoidCallback? onRemove, String? tooltip}) {
    final content = Container(
      padding: EdgeInsets.fromLTRB(8, 4, onRemove == null ? 9 : 3, 4),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: c.text, fontWeight: FontWeight.w500))),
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
    if (tooltip == null || tooltip.isEmpty) return content;
    return Tooltip(message: tooltip, child: content);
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

  Widget _folderChip(BuildContext context, AppState state, AppColors c, {bool compact = false}) {
    final hasFolder = state.workspacePath.trim().isNotEmpty;
    return Tooltip(
      message: hasFolder ? state.workspacePath : 'Choose a folder to work in',
      child: InkWell(
        onTap: () => pickWorkspace(context, state),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 8, vertical: 5),
          decoration: BoxDecoration(
            color: hasFolder ? const Color(0xFFE8F2E8) : c.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: hasFolder ? const Color(0xFFB9D4B9) : c.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.folder_outlined, size: 14, color: hasFolder ? const Color(0xFF3D7A48) : c.muted),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: compact ? 46 : 112),
                child: Text(
                  hasFolder ? _shortPath(state.workspacePath) : (compact ? 'Folder' : 'Work in a folder'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: hasFolder ? const Color(0xFF2F5F38) : c.text),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modePill(BuildContext context, AppState state, AppColors c, {bool compact = false}) {
    Widget segment(String mode, String label) {
      final selected = state.sessionMode == mode;
      return HoverBuilder(
        onTap: () => _selectMode(context, state, mode),
        builder: (context, hovering) => AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 12, vertical: 5),
          decoration: BoxDecoration(
            color: selected ? c.surface : (hovering ? c.cardHover.withValues(alpha: 0.6) : Colors.transparent),
            borderRadius: BorderRadius.circular(7),
            boxShadow: selected ? [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.3 : 0.08), blurRadius: 3, offset: const Offset(0, 1))] : null,
          ),
          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, color: selected ? c.text : c.muted)),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border.withValues(alpha: 0.7)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          segment('chat', 'Chat'),
          segment('cowork', 'Cowork'),
        ],
      ),
    );
  }

  Future<void> _selectMode(BuildContext context, AppState state, String mode) async {
    if (state.sessionMode == mode) return;
    state.setSessionMode(mode);
  }

  Widget _smallToggle(BuildContext context, AppColors c, {required String label, required IconData icon, required bool selected, required VoidCallback onTap, String? tooltip}) {
    return Tooltip(
      message: tooltip ?? label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: selected ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: selected ? c.accent.withValues(alpha: 0.35) : Colors.transparent),
          ),
          alignment: Alignment.center,
          child: Icon(icon, size: 16, color: selected ? c.accent : c.muted),
        ),
      ),
    );
  }

  Widget _modelButton(BuildContext context, AppState state, AppColors c, ModelInfo? model, {bool compact = false}) {
    final label = _modelLabel(state, model);
    return Builder(
      builder: (btnCtx) => InkWell(
        onTap: () => _showModelMenu(btnCtx, state),
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: compact ? 3 : 5, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: compact ? 132 : 180),
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _waveformButton(BuildContext context, AppState state) {
    final c = AppColors.of(context);
    return Tooltip(
      message: _listening ? 'Listening?' : 'Voice mode',
      child: InkWell(
        onTap: _listening ? null : () => _startDictation(state),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: _listening ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.graphic_eq_rounded, size: 19, color: _listening ? c.accent : c.muted),
        ),
      ),
    );
  }

  RelativeRect? _menuPosition(BuildContext btnCtx) {
    final box = btnCtx.findRenderObject() as RenderBox?;
    final overlayBox = Overlay.of(btnCtx).context.findRenderObject() as RenderBox?;
    if (box == null || overlayBox == null) return null;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlayBox);
    final bottomRight = box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlayBox);
    return RelativeRect.fromRect(Rect.fromPoints(topLeft, bottomRight), Offset.zero & overlayBox.size);
  }

  Widget _menuRow(AppColors c, IconData icon, String label, {String? hint, Widget? trailing}) {
    return Row(
      children: [
        Icon(icon, size: 17, color: c.muted),
        const SizedBox(width: 10),
        Expanded(child: Text(label, style: TextStyle(fontSize: 13.5, color: c.text))),
        if (hint != null) Text(hint, style: TextStyle(fontSize: 11.5, color: c.faint)),
        if (trailing != null) Padding(padding: const EdgeInsets.only(left: 6), child: trailing),
      ],
    );
  }

  Future<void> _showPlusMenu(BuildContext btnCtx, AppState state) async {
    final c = AppColors.of(btnCtx);
    final pos = _menuPosition(btnCtx);
    if (pos == null) return;
    final picked = await showMenu<String>(
      context: btnCtx,
      position: pos,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      constraints: const BoxConstraints(minWidth: 236),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.border.withValues(alpha: 0.7))),
      items: [
        PopupMenuItem(value: 'upload', height: 36, child: _menuRow(c, Icons.file_upload_outlined, 'Upload', hint: 'Ctrl+U')),
        PopupMenuItem(value: 'paste', height: 36, child: _menuRow(c, Icons.notes_rounded, 'Paste text or code')),
        PopupMenuItem(value: 'artifacts', height: 36, child: _menuRow(c, Icons.collections_bookmark_outlined, 'Your artifacts')),
        PopupMenuItem(value: 'project', height: 36, child: _menuRow(c, Icons.folder_outlined, 'Add to project', trailing: Icon(Icons.chevron_right_rounded, size: 17, color: c.faint))),
        PopupMenuItem(value: 'design', height: 36, child: _menuRow(c, Icons.palette_outlined, 'Design system', trailing: Icon(Icons.chevron_right_rounded, size: 17, color: c.faint))),
        PopupMenuItem(value: 'plugins', height: 36, child: _menuRow(c, Icons.extension_outlined, 'Plugins', trailing: Icon(Icons.chevron_right_rounded, size: 17, color: c.faint))),
        const PopupMenuDivider(height: 10),
        PopupMenuItem(
          value: 'search',
          height: 36,
          child: _menuRow(c, Icons.public_rounded, 'Web search', trailing: state.webSearchEnabled ? Icon(Icons.check_rounded, size: 16, color: c.accent) : null),
        ),
        PopupMenuItem(
          value: 'memory',
          height: 36,
          child: _menuRow(c, Icons.psychology_alt_outlined, 'Memory', trailing: state.settings.memoryEnabled ? Icon(Icons.check_rounded, size: 16, color: c.accent) : null),
        ),
        const PopupMenuDivider(height: 10),
        PopupMenuItem(value: 'skills', height: 36, child: _menuRow(c, Icons.extension_outlined, 'Skills', trailing: Icon(Icons.chevron_right_rounded, size: 17, color: c.faint))),
        PopupMenuItem(
          value: 'thinking',
          height: 36,
          child: _menuRow(c, Icons.psychology_outlined, 'Extended thinking', trailing: state.thinking ? Icon(Icons.check_rounded, size: 16, color: c.accent) : null),
        ),
        if (!state.isIncognito && state.activeConversation == null)
          PopupMenuItem(
            value: 'incognito',
            height: 36,
            child: _menuRow(c, Icons.visibility_off_outlined, 'Incognito', trailing: state.incognitoDraft ? Icon(Icons.check_rounded, size: 16, color: c.accent) : null),
          ),
      ],
    );
    if (!mounted || picked == null) return;
    switch (picked) {
      case 'upload':
        await pickAttachmentFile(context, state);
        break;
      case 'paste':
        await addTextSnippet(context, state);
        break;
      case 'artifacts':
        if (state.section != 'chat') state.setSection('chat');
        state.openChatPanel();
        break;
      case 'project':
        if (state.projects.isEmpty) {
          showToast(context, 'No projects yet. Create one from Projects to group related chats.');
        } else {
          final pid = await showDialog<String>(
            context: context,
            builder: (ctx) => SimpleDialog(
              title: const Text('Add to project'),
              children: [
                for (final p in state.projects)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, p.id),
                    child: Row(
                      children: [
                        Icon(Icons.folder_outlined, size: 17, color: c.muted),
                        const SizedBox(width: 9),
                        Expanded(child: Text(p.name, style: TextStyle(fontSize: 13.5, color: c.text))),
                      ],
                    ),
                  ),
              ],
            ),
          );
          if (pid != null) state.startNewChat(projectId: pid);
        }
        break;
      case 'design':
        state.setCustomizeTab(4);
        break;
      case 'plugins':
        state.setSection('plugins');
        break;
      case 'search':
        final next = !state.webSearchEnabled;
        state.setWebSearchEnabled(next);
        try {
          await state.updateSettings({'web_search_enabled': next});
        } catch (e) {
          if (mounted) showToast(context, '$e', error: true);
        }
        break;
      case 'memory':
        final next = !state.settings.memoryEnabled;
        try {
          await state.updateSettings({'memory_enabled': next});
        } catch (e) {
          if (mounted) showToast(context, '$e', error: true);
        }
        break;
      case 'skills':
        await pickSkills(context, state);
        break;
      case 'thinking':
        state.setThinking(!state.thinking);
        break;
      case 'incognito':
        state.incognitoDraft = !state.incognitoDraft;
        state.refresh();
        break;
    }
  }

  Future<void> _showModelMenu(BuildContext btnCtx, AppState state) async {
    final c = AppColors.of(btnCtx);
    final pos = _menuPosition(btnCtx);
    if (pos == null) return;
    final epModels = state.modelsForSelectedEndpoint;
    final pool = epModels.isNotEmpty ? epModels : state.models;
    ModelInfo? byId(String id) =>
        pool.where((m) => m.id == id).firstOrNull ?? state.models.where((m) => m.id == id).firstOrNull;
    var top = <ModelInfo>[];
    for (final id in const ['claude-fable-5-2', 'claude-opus-5-6', 'claude-sonnet-5-6', 'claude-haiku-5-5']) {
      final m = byId(id);
      if (m != null) top.add(m);
    }
    if (top.isEmpty) top = pool.take(4).toList();
    final picked = await showMenu<String>(
      context: btnCtx,
      position: pos,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      constraints: const BoxConstraints(minWidth: 360, maxWidth: 400),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.border.withValues(alpha: 0.7))),
      items: [
        for (final m in top)
          PopupMenuItem<String>(
            value: 'model:${m.id}',
            height: 56,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.name, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
                      const SizedBox(height: 2),
                      Text(m.description, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.8, color: c.muted)),
                    ],
                  ),
                ),
                if (state.selectedModel == m.id) Icon(Icons.check_rounded, size: 17, color: c.accent),
              ],
            ),
          ),
        const PopupMenuDivider(height: 8),
        PopupMenuItem<String>(
          value: 'effort',
          height: 36,
          child: Row(
            children: [
              Expanded(child: Text('Effort', style: TextStyle(fontSize: 13, color: c.text))),
              Text(kEffortLabels[state.effort] ?? state.effort, style: TextStyle(fontSize: 12.5, color: c.muted)),
              const SizedBox(width: 4),
              Icon(Icons.chevron_right_rounded, size: 17, color: c.faint),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'more',
          height: 36,
          child: Row(
            children: [
              Expanded(child: Text('More models', style: TextStyle(fontSize: 13, color: c.text))),
              Icon(Icons.chevron_right_rounded, size: 17, color: c.faint),
            ],
          ),
        ),
        const PopupMenuDivider(height: 8),
        PopupMenuItem<String>(
          enabled: false,
          height: 42,
          child: SizedBox(
            width: 340,
            child: Text('Choose the model and effort that fit the task. All models are unlocked in this local clone.', style: TextStyle(fontSize: 11.5, color: c.faint, height: 1.35)),
          ),
        ),
      ],
    );
    if (!mounted || picked == null) return;
    if (picked.startsWith('model:')) {
      final m = byId(picked.substring(6));
      if (m != null) state.selectModel(m);
    } else if (picked == 'effort') {
      if (!btnCtx.mounted) return;
      await _showEffortMenu(btnCtx, state);
    } else if (picked == 'more') {
      if (!btnCtx.mounted) return;
      await _showModelPicker(btnCtx, state);
    }
  }

  Future<void> _showEffortMenu(BuildContext btnCtx, AppState state) async {
    final c = AppColors.of(btnCtx);
    final pos = _menuPosition(btnCtx);
    if (pos == null) return;
    const descriptions = <String, String>{
      'low': 'Quick replies to simple questions',
      'medium': 'Balanced for everyday work',
      'high': 'More thorough responses for harder tasks',
      'xhigh': 'Extended reasoning for complex work',
      'max': 'The hardest problems. Takes longest.',
    };
    final picked = await showMenu<String>(
      context: btnCtx,
      position: pos,
      color: c.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 12,
      constraints: const BoxConstraints(minWidth: 270),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: BorderSide(color: c.border.withValues(alpha: 0.7))),
      items: [
        for (final e in kEffortLevels)
          PopupMenuItem<String>(
            value: e,
            height: 44,
            child: Row(
              children: [
                SizedBox(width: 20, child: state.effort == e ? Icon(Icons.check_rounded, size: 15, color: c.accent) : null),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(kEffortLabels[e] ?? e, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.text)),
                      Text(descriptions[e] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.2, color: c.muted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
    if (!mounted || picked == null) return;
    state.setEffort(picked);
  }

  Widget _dictationButton(BuildContext context, AppState state) {
    final c = AppColors.of(context);
    return Tooltip(
      message: _listening ? 'Listening…' : 'Dictate (voice input)',
      child: InkWell(
        onTap: _listening ? null : () => _startDictation(state),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: _listening ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: _listening
              ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 1.8, color: c.accent))
              : Icon(Icons.mic_none_rounded, size: 18, color: c.muted),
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
          borderRadius: BorderRadius.circular(16),
          child: Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: c.text, shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(Icons.stop_rounded, size: 16, color: c.bg),
          ),
        ),
      );
    }
    final canGo = widget.controller.text.trim().isNotEmpty || state.attachments.isNotEmpty;
    if (state.sessionMode == 'cowork' && canGo) {
      return InkWell(
        onTap: () => widget.onSend(widget.controller.text),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(9)),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text("Let's go", style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)),
              SizedBox(width: 4),
              Icon(Icons.arrow_forward_rounded, size: 14, color: Colors.white),
            ],
          ),
        ),
      );
    }
    if (state.sessionMode == 'code' && canGo) {
      return Tooltip(
        message: 'Send',
        child: InkWell(
          onTap: () => widget.onSend(widget.controller.text),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.border)),
            alignment: Alignment.center,
            child: Icon(Icons.arrow_upward_rounded, size: 16, color: c.text),
          ),
        ),
      );
    }
    return Tooltip(
      message: 'Send',
      child: InkWell(
        onTap: () => widget.onSend(widget.controller.text),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: const Icon(Icons.arrow_upward_rounded, size: 18, color: Colors.white),
        ),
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
  String? path;
  if (NativeDialogs.isSupported) {
    try {
      path = await NativeDialogs.pickFolder(
        title: 'Select a folder',
        initialPath: state.workspacePath.trim().isNotEmpty ? state.workspacePath : null,
      );
      if (path != null && path.trim().isNotEmpty) {
        state.setWorkspacePath(path.trim());
      }
      return;
    } on MissingPluginException {
      path = null;
    } catch (e) {
      if (context.mounted) showToast(context, 'Could not open folder picker: $e', error: true);
      return;
    }
  }
  if (!context.mounted) return;
  path = await showDialog<String>(
    context: context,
    builder: (ctx) => _FolderPickerDialog(initialPath: state.workspacePath, initialMode: 'folder'),
  );
  if (path != null && path.trim().isNotEmpty) {
    state.setWorkspacePath(path.trim());
  }
}

Future<void> pickAttachmentFile(BuildContext context, AppState state) async {
  String? path;
  if (NativeDialogs.isSupported) {
    try {
      path = await NativeDialogs.pickFile(
        title: 'Upload file',
        filters: const [
          'Supported files|*.png;*.jpg;*.jpeg;*.gif;*.webp;*.pdf;*.txt;*.md;*.markdown;*.csv;*.json;*.html;*.htm;*.css;*.js;*.ts;*.tsx;*.jsx;*.dart;*.py;*.rs;*.go;*.java;*.kt;*.c;*.h;*.cpp;*.cs;*.rb;*.php;*.sh;*.yaml;*.yml;*.toml;*.xml;*.sql',
          'Images|*.png;*.jpg;*.jpeg;*.gif;*.webp',
          'Documents|*.pdf;*.txt;*.md;*.markdown;*.csv;*.json',
          'All files|*.*',
        ],
      );
      if (path == null || path.isEmpty) return;
    } on MissingPluginException {
      path = null;
    } catch (e) {
      if (context.mounted) showToast(context, 'Could not open file picker: $e', error: true);
      return;
    }
  }
  int fallbackSize = 0;
  String? fallbackMime;
  if (path == null) {
    if (!context.mounted) return;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => const _FilePickDialog(),
    );
    if (result == null) return;
    path = result['path'] as String?;
    fallbackSize = (result['size'] as num?)?.toInt() ?? 0;
    fallbackMime = result['mime'] as String?;
  }
  if (path == null || path.isEmpty) return;
  final filePath = path;
  final name = filePath.split(RegExp(r'[\\/]')).where((s) => s.isNotEmpty).lastOrNull ?? 'file';
  var size = fallbackSize;
  if (size <= 0) size = _attachmentSizeFromDisk(filePath);
  final mime = guessMimeType(name, provided: fallbackMime);
  if (!context.mounted) return;
  final draft = AttachmentDraft(name: name, path: filePath, mime: mime, size: size);
  if (addAttachmentChecked(context, state, draft)) {
    showToast(context, 'Attached $name (${formatBytes(size)})');
  }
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
  final name = nameCtl.text.trim().isEmpty ? 'snippet.txt' : nameCtl.text.trim();
  final content = contentCtl.text;
  nameCtl.dispose();
  contentCtl.dispose();
  if (ok != true || content.trim().isEmpty) return;
  if (!context.mounted) return;
  final size = utf8.encode(content).length;
  final mime = guessMimeType(name);
  final draft = AttachmentDraft(name: name, content: content, mime: mime, size: size);
  if (addAttachmentChecked(context, state, draft)) {
    showToast(context, 'Attached $name (${formatBytes(size)})');
  }
}

Future<void> pasteClipboardAttachment(BuildContext context, AppState state) async {
  final ClipboardData? data;
  try {
    data = await Clipboard.getData(Clipboard.kTextPlain);
  } catch (e) {
    if (context.mounted) showToast(context, 'Could not read clipboard: $e', error: true);
    return;
  }
  final text = data?.text;
  if (text == null || text.trim().isEmpty) {
    if (context.mounted) showToast(context, 'Clipboard has no text to attach', error: true);
    return;
  }
  final trimmed = text.trim();
  if (RegExp(r'^data:(image|application)/', caseSensitive: false).hasMatch(trimmed)) {
    if (context.mounted) showToast(context, 'Clipboard contains image or binary data — use Attach → file instead.', error: true);
    return;
  }
  if (!context.mounted) return;
  final size = utf8.encode(text).length;
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final draft = AttachmentDraft(
    name: 'clipboard-$stamp.txt',
    content: text,
    mime: 'text/plain',
    size: size,
  );
  if (addAttachmentChecked(context, state, draft)) {
    showToast(context, 'Pasted text attached (${formatBytes(size)})');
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
                              Navigator.pop(context, {'path': p, 'size': e['size'] ?? 0, 'mime': e['mime']});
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
