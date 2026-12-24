import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/composer.dart';
import '../widgets/message_view.dart';
import '../widgets/workspace_panel.dart';

class ChatView extends StatefulWidget {
  const ChatView({super.key});

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  String _lastFingerprint = '';

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    final state = AppScope.of(context, listen: false);
    if (state.sending) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty && state.attachments.isEmpty) return;
    _controller.clear();
    await state.sendMessage(trimmed);
    if (state.activeConversation != null && !state.sending) {
      state.syncActiveConversationOptions();
    }
    _focusNode.requestFocus();
  }

  void _ensureVisible() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final pos = _scroll.position;
      final nearBottom = pos.maxScrollExtent - pos.pixels < 260;
      if (nearBottom && pos.maxScrollExtent > 0) {
        _scroll.animateTo(pos.maxScrollExtent, duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final c = AppColors.of(context);

    final fingerprint = '${state.messages.length}:${state.messages.isEmpty ? '' : state.messages.last.id}:${state.live.blocks.map((b) => b.text.length + b.thinking.length + b.partialJson.length).fold(0, (a, b) => a + b)}:${state.sending}:${state.activeConversation?.id}';
    if (fingerprint != _lastFingerprint) {
      _lastFingerprint = fingerprint;
      _ensureVisible();
    }

    final showWorkspace = state.sessionMode != 'chat' && state.workspacePanelOpen;

    return Row(
      children: [
        Expanded(
          child: Column(
            children: [
              _topBar(context, state, c),
              Expanded(
                child: state.loadingConversation
                    ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
                    : (state.messages.isEmpty && !state.sending && !state.live.active)
                        ? _welcome(context, state, c)
                        : _messages(context, state, c),
              ),
              if (state.statusNotice != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.stop_circle_outlined, size: 13, color: c.faint),
                      const SizedBox(width: 5),
                      Flexible(child: Text(state.statusNotice!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: c.faint))),
                      const SizedBox(width: 2),
                      InkWell(
                        onTap: state.clearStatusNotice,
                        borderRadius: BorderRadius.circular(6),
                        child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.close_rounded, size: 12, color: c.faint)),
                      ),
                    ],
                  ),
                ),
              ChatComposer(
                controller: _controller,
                focusNode: _focusNode,
                onSend: _send,
                onStop: () {
                  state.stopGeneration();
                },
              ),
            ],
          ),
        ),
        if (showWorkspace) const WorkspacePanel(),
      ],
    );
  }

  Widget _topBar(BuildContext context, AppState state, AppColors c) {
    final conv = state.activeConversation;
    final project = state.projectById(state.activeProjectId ?? conv?.projectId);
    final title = conv?.title ?? (project != null ? 'New chat in ${project.name}' : 'New chat');
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: c.bg.withValues(alpha: 0.92),
        border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.6))),
      ),
      child: Row(
        children: [
          if (state.isIncognito)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Pill('Incognito', color: c.muted, icon: Icons.visibility_off_outlined),
            ),
          if (project != null) ...[
            Icon(Icons.folder_outlined, size: 15, color: c.muted),
            const SizedBox(width: 5),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Text(project.name, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.muted, fontWeight: FontWeight.w500)),
            ),
            const SizedBox(width: 8),
            Text('/', style: TextStyle(fontSize: 13, color: c.faint)),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: c.text)),
          ),
          if (state.section == 'chat' && state.sessionMode != 'chat' && !state.workspacePanelOpen)
            _topAction(
              context,
              icon: Icons.folder_open_rounded,
              tooltip: 'Show workspace panel',
              onTap: () {
                state.workspacePanelOpen = true;
                state.refresh();
              },
            ),
          if (conv != null && !conv.incognito)
            _topAction(
              context,
              icon: Icons.ios_share_rounded,
              tooltip: 'Copy chat as Markdown',
              onTap: () async {
                try {
                  final md = await state.exportConversationMarkdown(conv.id);
                  await Clipboard.setData(ClipboardData(text: md));
                  if (context.mounted) showToast(context, 'Chat copied as Markdown');
                } catch (e) {
                  if (context.mounted) showToast(context, '$e', error: true);
                }
              },
            ),
          _topAction(
            context,
            icon: Icons.add_comment_outlined,
            tooltip: 'New chat',
            onTap: () => state.startNewChat(),
          ),
        ],
      ),
    );
  }

  Widget _topAction(BuildContext context, {required IconData icon, required String tooltip, required VoidCallback onTap}) {
    final c = AppColors.of(context);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(padding: const EdgeInsets.all(6), child: Icon(icon, size: 18, color: c.muted)),
      ),
    );
  }

  Widget _messages(BuildContext context, AppState state, AppColors c) {
    final msgs = state.messages;
    int? lastAssistantIndex;
    for (var i = msgs.length - 1; i >= 0; i--) {
      if (msgs[i].role == 'assistant') {
        lastAssistantIndex = i;
        break;
      }
      if (msgs[i].role == 'user') break;
    }
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < msgs.length; i++)
                  if (msgs[i].role == 'user')
                    UserMessageView(message: msgs[i])
                  else if (msgs[i].role == 'assistant')
                    AssistantMessageView(
                      message: msgs[i],
                      isLast: i == lastAssistantIndex && !state.sending && state.activeConversation != null,
                      onRegenerate: i == lastAssistantIndex && !state.sending && state.activeConversation != null ? () => state.regenerateLast() : null,
                    )
                  else if (msgs[i].role == 'tool')
                    ToolResultMessageView(message: msgs[i]),
                if (state.sending || state.live.active) LiveMessageView(live: state.live),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _welcome(BuildContext context, AppState state, AppColors c) {
    final project = state.projectById(state.activeProjectId);
    final suggestions = switch (state.sessionMode) {
      'code' => [
        ('Explain this codebase', 'Give me a tour of the project structure and the main entry points.'),
        ('Find and fix a bug', 'Look through the workspace for likely bugs and propose fixes.'),
        ('Write tests', 'Add tests for the most important module in this workspace.'),
        ('Refactor a file', 'Pick the largest file and suggest a cleaner structure.'),
      ],
      'cowork' => [
        ('Review a document', 'Read the README in my workspace and summarize it.'),
        ('Draft a plan', 'Help me turn my rough notes into a clear project plan.'),
        ('Edit files with me', 'Suggest edits to the main file in my workspace.'),
        ('Research a topic', 'Research a topic and save notes to my workspace.'),
      ],
      _ => [
        ('Write', 'Help me draft a clear, well-structured piece of writing.'),
        ('Learn', 'Explain a concept step by step, with examples.'),
        ('Code', 'Build a small app or debug a tricky problem.'),
        ('Analyze', 'Break down data or a document and pull out the key insights.'),
      ],
    };
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(15), boxShadow: [BoxShadow(color: c.accent.withValues(alpha: 0.28), blurRadius: 20, offset: const Offset(0, 6))]),
                alignment: Alignment.center,
                child: const Icon(Icons.auto_awesome_rounded, size: 26, color: Colors.white),
              ),
              const SizedBox(height: 18),
              Text(
                project != null ? 'What should we build in ${project.name}?' : _greeting(state),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 27, fontWeight: FontWeight.w700, color: c.text, letterSpacing: -0.5, height: 1.2),
              ),
              const SizedBox(height: 8),
              Text(
                state.isIncognito
                    ? 'This chat is incognito. Messages stay in memory only and vanish when the backend stops.'
                    : state.sessionMode == 'code'
                        ? 'Code mode reads, edits, and runs inside your workspace — with your permission.'
                        : state.sessionMode == 'cowork'
                            ? 'Cowork works alongside you on files in a shared folder.'
                            : 'Ask anything. Use tools, skills, MCP connectors, and artifacts.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: c.muted),
              ),
              if (state.selectedEndpoint == null || state.selectedModel.isEmpty) ...[
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: c.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12), border: Border.all(color: c.warning.withValues(alpha: 0.35))),
                  child: Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: 18, color: c.warning),
                      const SizedBox(width: 9),
                      Expanded(child: Text('No model selected. Add an endpoint and pick a model to start chatting.', style: TextStyle(fontSize: 13, color: c.text))),
                      TextButton(onPressed: () => state.setSection('customize'), child: const Text('Set up')),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 26),
              LayoutBuilder(
                builder: (context, constraints) {
                  final twoCol = constraints.maxWidth > 560;
                  final width = twoCol ? (constraints.maxWidth - 12) / 2 : constraints.maxWidth;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: suggestions.map((s) {
                      return SizedBox(
                        width: width,
                        child: HoverBuilder(
                          onTap: () => _send(s.$2),
                          builder: (context, hovering) => AnimatedContainer(
                            duration: const Duration(milliseconds: 130),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: hovering ? c.card : c.surface,
                              borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: hovering ? c.accent.withValues(alpha: 0.45) : c.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(s.$1, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text)),
                                const SizedBox(height: 4),
                                Text(s.$2, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.45)),
                              ],
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  _featureChip(c, Icons.psychology_outlined, 'Thinking + effort'),
                  _featureChip(c, Icons.extension_outlined, 'Skills (${state.enabledSkills.length})'),
                  _featureChip(c, Icons.hub_outlined, 'MCP (${state.connectedMcpCount} connected)'),
                  _featureChip(c, Icons.widgets_outlined, 'Artifacts'),
                  _featureChip(c, Icons.folder_outlined, 'Workspace'),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _featureChip(AppColors c, IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(20), border: Border.all(color: c.border)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: c.muted),
          const SizedBox(width: 5),
          Text(label, style: TextStyle(fontSize: 11.5, color: c.muted, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }

  String _greeting(AppState state) {
    final name = state.settings.displayName.trim();
    final hour = DateTime.now().hour;
    final part = hour < 5 ? 'Good evening' : (hour < 12 ? 'Good morning' : (hour < 18 ? 'Good afternoon' : 'Good evening'));
    if (name.isEmpty || name == 'there') return '$part. How can I help?';
    return '$part, $name';
  }
}
