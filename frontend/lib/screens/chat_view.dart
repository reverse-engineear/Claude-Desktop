import 'dart:math' as math;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../app_state.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets/chat_right_panel.dart';
import '../widgets/chat_side_panel.dart';
import '../widgets/common.dart';
import '../widgets/composer.dart';
import '../widgets/cowork_panel.dart';
import '../widgets/markdown_view.dart' show kMonoFallback;
import '../widgets/message_view.dart';
import '../widgets/workspace_panel.dart';

class ChatView extends StatefulWidget {
  final AppState? state;

  const ChatView({super.key, this.state});

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final ScrollController _scroll = ScrollController();
  late final AnimationController _bgController;
  String _lastFingerprint = '';
  String? _lastConvId;
  bool _approvalBusy = false;

  @override
  void initState() {
    super.initState();
    _bgController = AnimationController(vsync: this, duration: const Duration(seconds: 16))..repeat();
  }

  @override
  void dispose() {
    _bgController.dispose();
    _controller.dispose();
    _focusNode.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send(String text) async {
    final state = widget.state ?? AppScope.of(context, listen: false);
    if (state.sending) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty && state.attachments.isEmpty) return;
    _controller.clear();
    await state.sendMessage(trimmed);
    if (state.activeConversation != null && !state.sending) {
      state.syncActiveConversationOptions();
    }
    if (mounted) _focusNode.requestFocus();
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
    final passed = widget.state;
    if (passed != null) {
      return AnimatedBuilder(
        animation: passed,
        builder: (context, _) => _buildChat(context, passed),
      );
    }
    final state = AppScope.of(context);
    return _buildChat(context, state);
  }

  Widget _buildChat(BuildContext context, AppState state) {
    final c = AppColors.of(context);

    final fingerprint =
        '${state.messages.length}:${state.messages.isEmpty ? '' : state.messages.last.id}:${state.live.blocks.map((b) => b.text.length + b.thinking.length + b.partialJson.length).fold(0, (a, b) => a + b)}:${state.sending}:${state.activeConversation?.id}:${state.pendingApproval?['id'] ?? ''}';
    if (fingerprint != _lastFingerprint) {
      _lastFingerprint = fingerprint;
      _ensureVisible();
    }
    final idNow = state.activeConversation?.id;
    if (idNow != _lastConvId) {
      _lastConvId = idNow;
      if (_controller.text.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _controller.clear();
        });
      }
    }

    final showWorkspace = state.sessionMode == 'code' && state.workspacePanelOpen;
    final showChatPanel = state.sessionMode != 'code' && state.chatPanelOpen;
    final showCoworkPanel = state.sessionMode == 'cowork' && state.coworkPanelOpen;
    final isEmpty = state.messages.isEmpty && !state.sending && !state.live.active && !state.loadingConversation;

    final mainColumn = Column(
      children: [
        if (!isEmpty || state.sessionMode == 'code') _topBar(context, state, c),
        Expanded(
          child: state.loadingConversation
              ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
              : isEmpty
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
        if (state.pendingApproval != null) _approvalPrompt(context, state, c),
        if (!isEmpty)
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 800),
              child: ChatComposer(
                controller: _controller,
                focusNode: _focusNode,
                onSend: _send,
                onStop: () {
                  state.stopGeneration();
                },
              ),
            ),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final total = constraints.maxWidth;
        final panelW = total >= 700 ? (total * 0.5).clamp(320.0, total - 340) : total * 0.55;
        return Row(
          children: [
            Expanded(child: mainColumn),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: showWorkspace ? const WorkspacePanel() : const SizedBox.shrink(key: ValueKey('ws-closed')),
            ),
            if (showChatPanel)
              ClipRect(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  builder: (context, t, child) => Align(alignment: Alignment.centerLeft, widthFactor: t, child: child),
                  child: SizedBox(width: panelW, height: double.infinity, child: const ChatRightPanel()),
                ),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.centerLeft,
              child: showCoworkPanel ? SizedBox(width: 320, child: CoworkPanel()) : const SizedBox.shrink(key: ValueKey('cowork-panel-closed')),
            ),
            if (state.sideChatOpen) SizedBox(width: 320, child: ChatSidePanel(state: state)),
          ],
        );
      },
    );
  }

  Widget _topBar(BuildContext context, AppState state, AppColors c) {
    if (state.sessionMode == 'code') return _codeTopBar(context, state, c);
    return _chatTopBar(context, state, c);
  }

  Widget _chatTopBar(BuildContext context, AppState state, AppColors c) {
    final conv = state.activeConversation;
    if (conv == null) return const SizedBox.shrink();
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.45))),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final showCenterPill = constraints.maxWidth >= 720 && !state.planPillDismissed;
          return Stack(
            alignment: Alignment.center,
            children: [
              Row(
                children: [
                  SizedBox(width: state.sidebarVisible ? 16 : 8),
                  if (!state.sidebarVisible) ...[
                    _topAction(
                      context,
                      icon: Icons.menu_rounded,
                      tooltip: 'Show sidebar',
                      onTap: () => state.setSidebarVisible(true),
                    ),
                    _topAction(context, icon: Icons.chevron_left_rounded, tooltip: 'Back', onTap: () => state.startNewChat()),
                    _topAction(context, icon: Icons.chevron_right_rounded, tooltip: 'Forward', onTap: null),
                    const SizedBox(width: 4),
                  ],
                  Flexible(
                    child: InkWell(
                      onTap: () => _renameConversation(context, state, conv.id, conv.title),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                        child: Text(conv.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text)),
                      ),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Conversation options',
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.muted),
                    onSelected: (v) async {
                      switch (v) {
                        case 'rename':
                          await _renameConversation(context, state, conv.id, conv.title);
                          break;
                        case 'branch':
                          if (!state.sending) await _branchConversation(context, state, conv.id);
                          break;
                        case 'sidechat':
                          state.toggleSideChat();
                          break;
                        case 'newchat':
                          state.startNewChat();
                          break;
                        case 'copy':
                          await _copyMarkdown(context, state, conv.id);
                          break;
                        case 'share':
                          await _shareConversation(context, state, conv.id);
                          break;
                        case 'delete':
                          final ok = await showDialog<bool>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: const Text('Delete chat?'),
                              content: Text('"${conv.title}" will be permanently deleted.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                                FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                              ],
                            ),
                          );
                          if (ok == true) {
                            try {
                              await state.deleteConversation(conv.id);
                              if (mounted) state.startNewChat();
                            } catch (e) {
                              if (context.mounted) showToast(context, '$e', error: true);
                            }
                          }
                          break;
                      }
                    },
                    itemBuilder: (ctx) => [
                      const PopupMenuItem(value: 'rename', height: 36, child: Text('Rename')),
                      PopupMenuItem(value: 'branch', height: 36, enabled: !state.sending, child: const Text('Branch chat')),
                      const PopupMenuItem(value: 'sidechat', height: 36, child: Text('Open side chat')),
                      const PopupMenuItem(value: 'newchat', height: 36, child: Text('New chat')),
                      const PopupMenuDivider(height: 8),
                      const PopupMenuItem(value: 'copy', height: 36, child: Text('Copy as Markdown')),
                      const PopupMenuItem(value: 'share', height: 36, child: Text('Share chat')),
                      const PopupMenuDivider(height: 8),
                      const PopupMenuItem(value: 'delete', height: 36, child: Text('Delete')),
                    ],
                  ),
                  const Spacer(),
                  _topAction(context, icon: Icons.content_copy_outlined, tooltip: 'Copy chat as Markdown', onTap: () => _copyMarkdown(context, state, conv.id)),
                  _topAction(context, icon: Icons.ios_share_rounded, tooltip: 'Share chat', onTap: () => _shareConversation(context, state, conv.id)),
                  if (state.sessionMode == 'cowork')
                    _topAction(
                      context,
                      icon: state.coworkPanelOpen ? Icons.view_sidebar_rounded : Icons.view_sidebar_outlined,
                      tooltip: state.coworkPanelOpen ? 'Close Cowork panel' : 'Open Cowork panel',
                      active: state.coworkPanelOpen,
                      onTap: () {
                        state.coworkPanelOpen = !state.coworkPanelOpen;
                        state.refresh();
                      },
                    ),
                  _topAction(
                    context,
                    icon: state.chatPanelOpen ? Icons.view_sidebar_rounded : Icons.view_sidebar_outlined,
                    tooltip: state.chatPanelOpen ? 'Close right panel' : 'Open right panel',
                    active: state.chatPanelOpen,
                    onTap: () => state.toggleChatPanel(),
                  ),
                  const SizedBox(width: 6),
                ],
              ),
              if (showCenterPill) _conversationPlanPill(context, state, c),
            ],
          );
        },
      ),
    );
  }

  Widget _conversationPlanPill(BuildContext context, AppState state, AppColors c) {
    final plan = _firstString(state.account, ['plan', 'tier', 'subscription'], 'Free');
    final linkColor = c.isDark ? const Color(0xFF8AB4FF) : const Color(0xFF2F6FEB);
    return Container(
      padding: const EdgeInsets.fromLTRB(11, 5, 6, 5),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border.withValues(alpha: 0.6)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.04), blurRadius: 8, offset: const Offset(0, 2))],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${_capitalize(plan)} plan', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
          Text(' · ', style: TextStyle(fontSize: 12.5, color: c.muted)),
          InkWell(
            onTap: () => state.openSettings('billing'),
            child: Text('Upgrade', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: linkColor)),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: state.dismissPlanPill,
            borderRadius: BorderRadius.circular(6),
            child: Padding(padding: const EdgeInsets.all(2), child: Icon(Icons.close_rounded, size: 14, color: c.muted)),
          ),
        ],
      ),
    );
  }

  Future<void> _renameConversation(BuildContext context, AppState state, String id, String current) async {
    final ctl = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename chat'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Chat title'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Rename')),
        ],
      ),
    );
    if (name != null && name.trim().isNotEmpty) {
      try {
        await state.renameConversation(id, name.trim());
      } catch (e) {
        if (context.mounted) showToast(context, '$e', error: true);
      }
    }
  }

  Widget _codeTopBar(BuildContext context, AppState state, AppColors c) {
    final conv = state.activeConversation;
    final project = state.projectById(state.activeProjectId ?? conv?.projectId);
    final isCode = state.sessionMode == 'code';
    final title = conv?.title ?? (isCode ? 'New Code session' : (project != null ? 'New chat in ${project.name}' : 'New chat'));
    final canShare = conv != null && !conv.incognito;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final showGit = isCode && width >= 540;
        final showStatusChips = isCode && width >= 720;
        return Container(
          height: 48,
          padding: EdgeInsets.symmetric(horizontal: isCode ? 14 : 18),
          decoration: BoxDecoration(
            color: c.surface,
            border: isCode ? Border(bottom: BorderSide(color: c.border.withValues(alpha: 0.7))) : null,
          ),
          child: Row(
            children: [
              if (state.sidebarVisible) ...[
                MainModeSwitch(active: (state.section == 'code' || state.sessionMode == 'code') ? 'code' : 'chat'),
                const SizedBox(width: 8),
                const VerticalDivider(width: 1, indent: 10, endIndent: 10),
                const SizedBox(width: 8),
              ] else ...[
                _topAction(context, icon: Icons.menu_rounded, tooltip: 'Show sidebar', onTap: () => state.setSidebarVisible(true)),
                const SizedBox(width: 4),
              ],
              if (state.isIncognito)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Pill('Incognito', color: c.muted, icon: Icons.visibility_off_outlined),
                ),
              if (isCode) ...[
                Expanded(
                  child: Row(
                    children: [
                      if (project != null) ...[
                        Icon(Icons.folder_outlined, size: 15, color: c.muted),
                        const SizedBox(width: 5),
                        Flexible(
                          flex: 2,
                          child: Text(
                            project.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12.5, color: c.muted, fontWeight: FontWeight.w500),
                          ),
                        ),
                        const SizedBox(width: 7),
                        Text('/', style: TextStyle(fontSize: 13, color: c.faint)),
                        const SizedBox(width: 7),
                      ],
                      Flexible(
                        flex: 3,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: c.text),
                        ),
                      ),
                    ],
                  ),
                ),
                if (showGit) ...[
                  const SizedBox(width: 8),
                  _CodeGitSummary(key: ValueKey('code-git:${state.workspacePath}'), state: state, path: state.workspacePath),
                ],
                if (showStatusChips) ...[
                  const SizedBox(width: 8),
                  _codeStatusChips(state, c),
                ],
              ] else ...[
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
              ],
              if (state.sessionMode == 'code' && !state.workspacePanelOpen)
                _topAction(
                  context,
                  icon: Icons.view_sidebar_outlined,
                  tooltip: 'Open workspace panel',
                  onTap: () {
                    state.workspacePanelOpen = true;
                    state.refresh();
                  },
                ),
              if (state.sessionMode == 'cowork')
                _topAction(
                  context,
                  icon: state.coworkPanelOpen ? Icons.view_sidebar_rounded : Icons.view_sidebar_outlined,
                  tooltip: state.coworkPanelOpen ? 'Close Cowork panel' : 'Open Cowork panel',
                  active: state.coworkPanelOpen,
                  onTap: () {
                    state.coworkPanelOpen = !state.coworkPanelOpen;
                    state.refresh();
                  },
                ),
              if (canShare) ...[
                _topAction(
                  context,
                  icon: Icons.ios_share_rounded,
                  tooltip: 'Copy chat as Markdown',
                  onTap: () => _copyMarkdown(context, state, conv.id),
                ),
                _topAction(
                  context,
                  icon: Icons.link_rounded,
                  tooltip: 'Share conversation',
                  onTap: () => _shareConversation(context, state, conv.id),
                ),
                _topAction(
                  context,
                  icon: Icons.call_split_rounded,
                  tooltip: state.sending ? 'Branch conversation (wait for response)' : 'Branch conversation',
                  onTap: state.sending ? null : () => _branchConversation(context, state, conv.id),
                ),
              ],
              _topAction(
                context,
                icon: Icons.forum_outlined,
                tooltip: state.sideChatOpen ? 'Close side chat' : 'Side chat',
                active: state.sideChatOpen,
                onTap: state.toggleSideChat,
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
      },
    );
  }

  Widget _codeStatusChips(AppState state, AppColors c) {
    final tabs = <String, int>{
      'Preview': 3,
      'Diff': 1,
      'Terminal': 2,
      'Plan': 5,
      'Tasks': 4,
    };
    final chips = <(String, IconData)>[
      ('Preview', Icons.visibility_outlined),
      ('Diff', Icons.difference_outlined),
      ('Terminal', Icons.terminal_rounded),
      ('Tasks', Icons.task_alt_rounded),
      ('Plan', Icons.checklist_rounded),
    ];
    void openWorkspace(String label) {
      state.workspaceTab = tabs[label] ?? 0;
      state.workspacePanelOpen = true;
      state.refresh();
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < chips.length; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Tooltip(
            message: 'Open ${chips[i].$1} in workspace panel',
            child: HoverBuilder(
              onTap: () => openWorkspace(chips[i].$1),
              builder: (context, hovering) {
                final active = state.workspacePanelOpen && state.workspaceTab == tabs[chips[i].$1];
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: active ? c.accentSoft : (hovering ? c.cardHover : c.card),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: active ? c.accent.withValues(alpha: 0.4) : (hovering ? c.border : c.border.withValues(alpha: 0.7))),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(chips[i].$2, size: 11, color: active ? c.accent : c.muted),
                      const SizedBox(width: 3),
                      Text(chips[i].$1, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: active ? c.accent : c.muted)),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _topAction(
    BuildContext context, {
    required IconData icon,
    required String tooltip,
    VoidCallback? onTap,
    bool active = false,
  }) {
    final c = AppColors.of(context);
    final color = active ? c.accent : (onTap == null ? c.faint.withValues(alpha: 0.5) : c.muted);
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: active ? c.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 18, color: color),
        ),
      ),
    );
  }

  Future<void> _copyMarkdown(BuildContext context, AppState state, String convId) async {
    try {
      final md = await state.exportConversationMarkdown(convId);
      await Clipboard.setData(ClipboardData(text: md));
      if (context.mounted) showToast(context, 'Chat copied as Markdown');
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }

  Future<void> _shareConversation(BuildContext context, AppState state, String convId) async {
    String? link;
    Object? error;
    try {
      link = await state.shareConversation(convId);
    } catch (e) {
      error = e;
    }
    if (!context.mounted) return;
    if (error != null || link == null || link.isEmpty) {
      showToast(context, error?.toString() ?? 'Could not create a share link', error: true);
      return;
    }
    final url = link;
    final name = _firstString(state.account, ['name', 'display_name'], state.settings.displayName.isEmpty ? 'You' : state.settings.displayName);
    final email = _firstString(state.account, ['email'], 'local@claude.local');
    final initial = name.isEmpty ? 'Y' : name.characters.first.toUpperCase();
    final emailCtl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final c = AppColors.of(ctx);
        return Dialog(
          backgroundColor: c.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('Share chat', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.text)),
                      const Spacer(),
                      InkWell(
                        onTap: () => Navigator.pop(ctx),
                        borderRadius: BorderRadius.circular(7),
                        child: Padding(padding: const EdgeInsets.all(4), child: Icon(Icons.close_rounded, size: 19, color: c.muted)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text('Only messages up until now will be shared', style: TextStyle(fontSize: 12.5, color: c.muted)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Container(
                          height: 36,
                          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9)),
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: TextField(
                            controller: emailCtl,
                            style: TextStyle(fontSize: 13, color: c.text),
                            decoration: InputDecoration(
                              filled: false,
                              isDense: true,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              contentPadding: EdgeInsets.zero,
                              hintText: 'Add people by email',
                              hintStyle: TextStyle(fontSize: 13, color: c.muted),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () {
                          if (emailCtl.text.trim().isEmpty) {
                            showToast(ctx, 'Enter an email address to invite someone.');
                          } else {
                            showToast(ctx, 'This local clone shares read-only links only. Copy the link below.');
                          }
                        },
                        borderRadius: BorderRadius.circular(9),
                        child: Container(
                          height: 36,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(9), border: Border.all(color: c.border.withValues(alpha: 0.7))),
                          alignment: Alignment.center,
                          child: Text('Invite', style: TextStyle(fontSize: 13, color: c.muted)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text('Who has access', style: TextStyle(fontSize: 12, color: c.muted)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(color: c.card, shape: BoxShape.circle, border: Border.all(color: c.border.withValues(alpha: 0.7))),
                        alignment: Alignment.center,
                        child: Icon(Icons.lock_outline_rounded, size: 15, color: c.muted),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text('Only people invited', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text))),
                      Icon(Icons.chevron_right_rounded, size: 18, color: c.muted),
                    ],
                  ),
                  const SizedBox(height: 4),
                  PopupMenuButton<String>(
                    tooltip: 'Access options',
                    offset: const Offset(0, 38),
                    color: c.surface,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    onSelected: (v) => showToast(ctx, v == 'anyone' ? 'Anyone with the link can view' : 'Only people invited'),
                    itemBuilder: (mctx) => const [
                      PopupMenuItem(value: 'invited', height: 36, child: Text('Only people invited')),
                      PopupMenuItem(value: 'anyone', height: 36, child: Text('Anyone with the link')),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: const BoxDecoration(color: Color(0xFF6C5DD3), shape: BoxShape.circle),
                            alignment: Alignment.center,
                            child: Text(initial, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('$name (you)', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text)),
                                Text(email, style: TextStyle(fontSize: 11.5, color: c.muted)),
                              ],
                            ),
                          ),
                          Text('Owner', style: TextStyle(fontSize: 11.5, color: c.muted)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    "Don't share personal information or third-party content without permission, and see our Usage Policy.",
                    style: TextStyle(fontSize: 11.8, color: c.muted, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  Container(height: 1, color: c.border.withValues(alpha: 0.6)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Spacer(),
                      InkWell(
                        onTap: () => showToast(ctx, 'Link settings use the local engine sharing defaults.'),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(8)),
                          alignment: Alignment.center,
                          child: Icon(Icons.settings_outlined, size: 16, color: c.muted),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () async {
                          await Clipboard.setData(ClipboardData(text: url));
                          if (ctx.mounted) showToast(ctx, 'Share link copied');
                        },
                        borderRadius: BorderRadius.circular(9),
                        child: Container(
                          height: 34,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(color: c.isDark ? c.accent : const Color(0xFF141413), borderRadius: BorderRadius.circular(9)),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.link_rounded, size: 15, color: Colors.white),
                              SizedBox(width: 6),
                              Text('Copy link', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Future<void> _branchConversation(BuildContext context, AppState state, String convId) async {
    try {
      final conv = await state.branchConversation(convId);
      if (context.mounted) showToast(context, 'Branched to "${conv.title}"');
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }

  Future<void> _openArtifact(BuildContext context, AppState state, String code, String language) async {
    try {
      final res = await state.openArtifact(
        title: 'Artifact',
        language: language.isEmpty ? 'text' : language,
        code: code,
      );
      if (!context.mounted) return;
      final opened = res['opened'] == true;
      final path = res['path']?.toString();
      if (opened) {
        showToast(context, 'Artifact opened in browser');
      } else if (path != null && path.isNotEmpty) {
        showToast(context, 'Artifact saved to $path');
      } else {
        showToast(context, 'Artifact ready');
      }
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    }
  }

  Widget _approvalPrompt(BuildContext context, AppState state, AppColors c) {
    final pending = state.pendingApproval!;
    final toolName = pending['tool']?.toString() ?? 'tool';
    final input = pending['input'];
    final display = toolDisplay(toolName);
    final badgeName = toolName.length > 28 ? '${toolName.substring(0, 25)}…' : toolName;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: c.warning.withValues(alpha: 0.55)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: c.isDark ? 0.25 : 0.06),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.8, color: c.warning),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Waiting for your approval',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: c.text),
                      ),
                    ),
                    Pill(badgeName, color: c.warning, icon: display.icon),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  'The assistant wants to run "${display.label}". Review the input below before approving.',
                  style: TextStyle(fontSize: 12.5, color: c.muted, height: 1.4),
                ),
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 170),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: c.codeBg,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: c.border),
                  ),
                  child: SingleChildScrollView(
                    child: SelectableText(
                      prettyJson(input),
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontFamilyFallback: kMonoFallback,
                        fontSize: 12,
                        height: 1.45,
                        color: c.text,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: _approvalBusy ? null : () => _resolveApproval(context, state, false),
                      child: const Text('Deny'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.icon(
                      onPressed: _approvalBusy ? null : () => _resolveApproval(context, state, true),
                      icon: _approvalBusy
                          ? const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 1.8, color: Colors.white))
                          : const Icon(Icons.check_rounded, size: 16),
                      label: const Text('Approve'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _resolveApproval(BuildContext context, AppState state, bool approved) async {
    if (_approvalBusy) return;
    setState(() => _approvalBusy = true);
    try {
      await state.resolveApproval(approved);
      if (context.mounted) showToast(context, approved ? 'Tool action approved' : 'Tool action denied');
    } catch (e) {
      if (context.mounted) showToast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _approvalBusy = false);
    }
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
    void openArtifact(String code, String language) {
      _openArtifact(context, state, code, language);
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
                      onOpenArtifact: openArtifact,
                    )
                  else if (msgs[i].role == 'tool')
                    ToolResultMessageView(message: msgs[i]),
                if (state.sending || state.live.active) LiveMessageView(live: state.live, onOpenArtifact: openArtifact),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _welcome(BuildContext context, AppState state, AppColors c) {
    if (state.sessionMode == 'cowork') return _coworkWelcome(context, state, c);
    if (state.sessionMode == 'code') return _codeWelcome(context, state, c);
    return _chatWelcome(context, state, c);
  }

  Widget _coworkWelcome(BuildContext context, AppState state, AppColors c) {
    final tasks = <(String, IconData, String)>[
      ('Create a file', Icons.description_outlined, 'Create a new document in my folder and fill it with a clear first draft.'),
      ('Crunch data', Icons.bar_chart_rounded, 'Analyze the data in my folder and summarize the key trends with a short report.'),
      ('Make a prototype', Icons.web_asset_outlined, 'Build a small working prototype webpage in my folder.'),
      ('Prep for the day', Icons.wb_sunny_outlined, 'Help me plan my day and prepare for what\'s ahead.'),
      ('Organize files', Icons.folder_open_rounded, 'Organize the files in my folder into a clean structure.'),
      ('Send a message', Icons.send_outlined, 'Draft a concise message for my team and save it to my folder.'),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(painter: _CoworkBackdropPainter(dark: c.isDark)),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 52, 24, 28),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: (constraints.maxHeight - 80).clamp(420.0, double.infinity)),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 700),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const ClaudeMark(size: 28),
                        const SizedBox(height: 12),
                        Text(
                          "Let's knock something off your list",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 30,
                            fontWeight: FontWeight.w500,
                            fontFamily: 'Georgia',
                            color: c.text,
                            letterSpacing: -0.5,
                            height: 1.2,
                          ),
                        ),
                        const SizedBox(height: 20),
                        ChatComposer(
                          controller: _controller,
                          focusNode: _focusNode,
                          onSend: _send,
                          onStop: () => state.stopGeneration(),
                        ),
                        if (state.isIncognito)
                          Padding(
                            padding: const EdgeInsets.only(top: 2, bottom: 4),
                            child: Text('Incognito chat · not saved', style: TextStyle(fontSize: 11.5, color: c.faint)),
                          ),
                        const SizedBox(height: 18),
                        LayoutBuilder(
                          builder: (context, grid) {
                            const spacing = 12.0;
                            final width = grid.maxWidth;
                            final columns = width >= 600 ? 3 : (width >= 400 ? 2 : 1);
                            final cardWidth = (width - spacing * (columns - 1)) / columns;
                            return Wrap(
                              spacing: spacing,
                              runSpacing: spacing,
                              alignment: WrapAlignment.center,
                              children: [
                                for (final t in tasks)
                                  SizedBox(
                                    width: cardWidth,
                                    child: _coworkTaskCard(context, c, t.$1, t.$2, t.$3),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(top: 8, left: 14, child: _welcomeLeftControl(context, state, c)),
            Positioned(
              top: 8,
              right: 12,
              child: Tooltip(
                message: state.coworkPanelOpen ? 'Close Cowork panel' : 'Open Cowork panel',
                child: HoverBuilder(
                  onTap: () {
                    state.coworkPanelOpen = !state.coworkPanelOpen;
                    state.refresh();
                  },
                  builder: (context, hovering) => AnimatedContainer(
                    duration: const Duration(milliseconds: 130),
                    width: 34,
                    height: 32,
                    decoration: BoxDecoration(
                      color: state.coworkPanelOpen ? c.accentSoft : (hovering ? c.cardHover : c.card.withValues(alpha: 0.8)),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: state.coworkPanelOpen ? c.accent.withValues(alpha: 0.4) : c.border.withValues(alpha: 0.7)),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.view_sidebar_outlined, size: 17, color: state.coworkPanelOpen ? c.accent : c.muted),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _coworkTaskCard(BuildContext context, AppColors c, String label, IconData icon, String prompt) {
    const tints = [
      (Color(0xFFF7DCCB), Color(0xFF9B4F2B)),
      (Color(0xFFDCE8FA), Color(0xFF2F5FA7)),
      (Color(0xFFCFEBD6), Color(0xFF2E7D43)),
      (Color(0xFFF6E8C8), Color(0xFF8A6824)),
      (Color(0xFFE6DFF7), Color(0xFF5B4B8A)),
      (Color(0xFFF7D6E0), Color(0xFF9C3C5A)),
    ];
    final idx = label.hashCode.abs() % tints.length;
    final tint = tints[idx];
    return HoverBuilder(
      onTap: () {
        _controller.text = prompt;
        _controller.selection = TextSelection.collapsed(offset: prompt.length);
        _focusNode.requestFocus();
      },
      builder: (context, hovering) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        transform: hovering ? Matrix4.translationValues(0, -1.5, 0) : null,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: hovering ? c.border : c.border.withValues(alpha: 0.65)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: c.isDark ? 0.22 : (hovering ? 0.08 : 0.04)),
              blurRadius: hovering ? 14 : 8,
              offset: Offset(0, hovering ? 4 : 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(color: c.isDark ? c.card : tint.$1, borderRadius: BorderRadius.circular(9)),
              alignment: Alignment.center,
              child: Icon(icon, size: 17, color: c.isDark ? c.muted : tint.$2),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.text),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 16, color: hovering ? c.text : c.faint),
          ],
        ),
      ),
    );
  }

  Widget _codeWelcome(BuildContext context, AppState state, AppColors c) {
    final project = state.projectById(state.activeProjectId);
    return Column(
      children: [
        Expanded(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const _PixelClaude(size: 72),
                const SizedBox(height: 18),
                Text(
                  project != null ? project.name : 'New Code session',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: c.muted),
                ),
              ],
            ),
          ),
        ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 800),
            child: ChatComposer(
              controller: _controller,
              focusNode: _focusNode,
              onSend: _send,
              onStop: () => state.stopGeneration(),
            ),
          ),
        ),
      ],
    );
  }

  Widget _chatWelcome(BuildContext context, AppState state, AppColors c) {
    final project = state.projectById(state.activeProjectId);
    final suggestions = <(String, IconData, String)>[
      ('Code', Icons.code_rounded, 'Build a small app or debug a tricky problem.'),
      ('Learn', Icons.school_outlined, 'Explain a concept step by step, with examples.'),
      ("Claude's choice", Icons.lightbulb_outline_rounded, 'Help me think through a decision and organize my next steps.'),
      ('Write', Icons.edit_outlined, 'Help me draft a clear, well-structured piece of writing.'),
      ('Life stuff', Icons.local_cafe_outlined, 'Help me plan something for everyday life.'),
    ];
    final name = _homeName(state);
    final greeting = project != null ? 'What should we build in ${project.name}?' : _greeting(name, state.greetingIndex);
    final still = state.settings.reduceMotion || state.homeMood == 2;

    return LayoutBuilder(
      builder: (context, constraints) {
        return Stack(
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: _bgController,
                builder: (context, _) => CustomPaint(
                  painter: _ClaudeBackdropPainter(
                    dark: c.isDark,
                    mood: state.homeMood,
                    phase: still ? 0 : _bgController.value,
                  ),
                ),
              ),
            ),
            Positioned(
              top: 38,
              left: 0,
              right: 0,
              child: Center(child: _planPill(context, state, c)),
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 74, 24, 28),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: (constraints.maxHeight - 102).clamp(360.0, double.infinity)),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 780),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const ClaudeMark(size: 30),
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                greeting,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w500,
                                  fontFamily: 'Georgia',
                                  color: c.text,
                                  letterSpacing: -0.7,
                                  height: 1.18,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        ChatComposer(
                          controller: _controller,
                          focusNode: _focusNode,
                          onSend: _send,
                          onStop: () => state.stopGeneration(),
                        ),
                        if (state.isIncognito)
                          Padding(
                            padding: const EdgeInsets.only(top: 2, bottom: 4),
                            child: Text('Incognito chat · not saved', style: TextStyle(fontSize: 11.5, color: c.faint)),
                          ),
                        if (state.selectedEndpoint == null || state.selectedModel.isEmpty) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: c.warning.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: c.warning.withValues(alpha: 0.35)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.warning_amber_rounded, size: 17, color: c.warning),
                                const SizedBox(width: 9),
                                Expanded(child: Text('No model selected. Add an endpoint and pick a model to start chatting.', style: TextStyle(fontSize: 13, color: c.text))),
                                TextButton(onPressed: () => state.setSection('customize'), child: const Text('Set up')),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          alignment: WrapAlignment.center,
                          children: suggestions.map((s) {
                            return HoverBuilder(
                              onTap: () {
                                _controller.text = s.$3;
                                _controller.selection = TextSelection.collapsed(offset: s.$3.length);
                                _focusNode.requestFocus();
                              },
                              builder: (context, hovering) => AnimatedContainer(
                                duration: const Duration(milliseconds: 120),
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                decoration: BoxDecoration(
                                  color: c.isDark ? (hovering ? c.cardHover : c.card) : (hovering ? const Color(0xFFE9E5DC) : const Color(0xFFF0EDE6)),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(s.$2, size: 15, color: c.text.withValues(alpha: 0.78)),
                                    const SizedBox(width: 6),
                                    Text(s.$1, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(top: 8, left: 14, child: _welcomeLeftControl(context, state, c)),
            Positioned(top: 8, right: 12, child: _MoodButton(state: state)),
          ],
        );
      },
    );
  }

  Widget _welcomeLeftControl(BuildContext context, AppState state, AppColors c) {
    if (state.sidebarVisible) return const MainModeSwitch(active: 'chat');
    return Tooltip(
      message: 'Show sidebar',
      child: HoverBuilder(
        onTap: () => state.setSidebarVisible(true),
        builder: (context, hovering) => Container(
          width: 34,
          height: 32,
          decoration: BoxDecoration(
            color: hovering ? c.cardHover : c.surface.withValues(alpha: 0.85),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: c.border.withValues(alpha: 0.65)),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.menu_rounded, size: 18, color: c.muted),
        ),
      ),
    );
  }

  Widget _planPill(BuildContext context, AppState state, AppColors c) {
    final plan = _firstString(state.account, ['plan', 'tier', 'subscription'], 'Free');
    final linkColor = c.isDark ? const Color(0xFF8AB4FF) : const Color(0xFF2F6FEB);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: c.isDark ? c.card : Colors.white.withValues(alpha: 0.86),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: c.border.withValues(alpha: 0.65)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: c.isDark ? 0.2 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('${_capitalize(plan)} plan', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: c.text)),
          Text(' · ', style: TextStyle(fontSize: 12.5, color: c.muted)),
          InkWell(
            onTap: () => state.openSettings('billing'),
            child: Text('Upgrade', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: linkColor)),
          ),
        ],
      ),
    );
  }

  String _greeting(String name, int index) {
    final named = name.isNotEmpty;
    final options = named
        ? ['Hello, $name', 'Up late, $name?', 'Welcome back, $name', 'Good to see you, $name']
        : ['Hello', 'Up late?', 'Welcome back', 'Good to see you'];
    return options[index % options.length];
  }

  String _homeName(AppState state) {
    final pref = state.settings.displayName.trim();
    if (pref.isNotEmpty && pref.toLowerCase() != 'there') return pref;
    final raw = (state.account['name'] ?? state.account['display_name'] ?? '').toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'there') return '';
    return raw;
  }

  String _firstString(Map<String, dynamic> m, List<String> keys, String fallback) {
    for (final k in keys) {
      final v = m[k];
      if (v != null && '$v'.trim().isNotEmpty) return '$v'.trim();
    }
    return fallback;
  }

  String _capitalize(String value) {
    if (value.isEmpty) return value;
    return value[0].toUpperCase() + value.substring(1);
  }
}

/// Compact git branch + change summary shown in the Code session header.
/// Silently falls back to "main" and never surfaces errors or toasts.
class _CodeGitSummary extends StatefulWidget {
  final AppState state;
  final String path;

  const _CodeGitSummary({super.key, required this.state, required this.path});

  @override
  State<_CodeGitSummary> createState() => _CodeGitSummaryState();
}

class _CodeGitSummaryState extends State<_CodeGitSummary> {
  bool _loading = true;
  String _branch = 'main';
  int _added = 0;
  int _deleted = 0;
  String _requestedPath = '';

  @override
  void initState() {
    super.initState();
    _scheduleLoad();
  }

  @override
  void didUpdateWidget(covariant _CodeGitSummary oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path) {
      _scheduleLoad();
    }
  }

  void _scheduleLoad() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final path = widget.path.trim();
    if (path.isEmpty) {
      if (mounted) {
        setState(() {
          _loading = false;
          _branch = 'main';
          _added = 0;
          _deleted = 0;
          _requestedPath = '';
        });
      }
      return;
    }
    if (_requestedPath == path) return;
    _requestedPath = path;
    if (mounted) {
      setState(() {
        _loading = true;
        _branch = 'main';
        _added = 0;
        _deleted = 0;
      });
    }
    try {
      final res = await widget.state.gitAction(path, 'status');
      if (!mounted || _requestedPath != path) return;
      var branch = 'main';
      var added = 0;
      var deleted = 0;
      final parsedRaw = res['parsed'];
      if (parsedRaw is Map) {
        final parsed = Map<String, dynamic>.from(parsedRaw);
        final rawBranch = (parsed['branch'] ?? '').toString().trim();
        if (rawBranch.isNotEmpty) branch = rawBranch;
        added = _asInt(parsed['additions'] ?? parsed['insertions'] ?? parsed['added']);
        deleted = _asInt(parsed['deletions'] ?? parsed['removed'] ?? parsed['deleted']);
        final filesRaw = parsed['files'];
        final files = filesRaw is List ? filesRaw.whereType<Map>().toList() : const <Map>[];
        var fileAdded = 0;
        var fileDeleted = 0;
        var hasPerFileStats = false;
        for (final f in files) {
          final fa = f['additions'] ?? f['insertions'] ?? f['added'];
          final fd = f['deletions'] ?? f['removed'] ?? f['deleted'];
          if (fa != null || fd != null) hasPerFileStats = true;
          fileAdded += _asInt(fa);
          fileDeleted += _asInt(fd);
        }
        if (added == 0 && deleted == 0 && hasPerFileStats) {
          added = fileAdded;
          deleted = fileDeleted;
        } else if (added == 0 && deleted == 0 && files.isNotEmpty) {
          final statuses = files.map((f) => (f['status'] ?? 'M').toString().toUpperCase()).toList();
          deleted = statuses.where((s) => s.contains('D')).length;
          added = files.length - deleted;
        }
      }
      if (!mounted || _requestedPath != path) return;
      setState(() {
        _loading = false;
        _branch = branch;
        _added = added;
        _deleted = deleted;
      });
    } catch (_) {
      if (!mounted || _requestedPath != path) return;
      setState(() {
        _loading = false;
        _branch = 'main';
        _added = 0;
        _deleted = 0;
      });
    }
  }

  int _asInt(Object? v) {
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final branchLabel = _branch.trim().isEmpty ? 'main' : _branch.trim();
    return Tooltip(
      message: _loading ? 'Checking git status…' : 'Git branch · $branchLabel  +$_added -$_deleted',
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.border.withValues(alpha: 0.75)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.call_split_rounded, size: 13, color: c.muted),
            const SizedBox(width: 4),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 84),
              child: Text(
                branchLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.text),
              ),
            ),
            const SizedBox(width: 5),
            if (_loading)
              SizedBox(width: 10, height: 10, child: CircularProgressIndicator(strokeWidth: 1.4, color: c.faint))
            else ...[
              Text('+$_added', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: c.success)),
              const SizedBox(width: 3),
              Text('-$_deleted', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: c.danger)),
            ],
          ],
        ),
      ),
    );
  }
}

class _PixelClaude extends StatelessWidget {
  final double size;
  const _PixelClaude({this.size = 64});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size * 0.78,
      child: CustomPaint(painter: _PixelClaudePainter()),
    );
  }
}

class _PixelClaudePainter extends CustomPainter {
  static const _pattern = <String>[
    '..X..X..',
    '.XXXXXX.',
    'XXXXXXX.',
    'X.XXXX.X',
    'XXXXXXXX',
    '.XX..XX.',
    '.X....X.',
  ];

  @override
  void paint(Canvas canvas, Size size) {
    const cols = 8;
    const rows = 7;
    final cell = (size.width / cols) < (size.height / rows) ? size.width / cols : size.height / rows;
    final ox = (size.width - cell * cols) / 2;
    final oy = (size.height - cell * rows) / 2;
    final paint = Paint()..color = const Color(0xFFD97757);
    final gap = cell * 0.06;
    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        if (_pattern[r][c] != 'X') continue;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(ox + c * cell + gap, oy + r * cell + gap, cell - gap * 2, cell - gap * 2),
            Radius.circular(cell * 0.16),
          ),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _MoodButton extends StatelessWidget {
  final AppState state;
  const _MoodButton({required this.state});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final active = state.homeMood != 2;
    return Tooltip(
      message: 'Change the mood',
      child: HoverBuilder(
        onTap: state.cycleHomeMood,
        builder: (context, hovering) => AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 34,
          height: 32,
          decoration: BoxDecoration(
            color: active ? (hovering ? c.card : c.card.withValues(alpha: 0.85)) : c.surface.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: hovering ? c.border : c.border.withValues(alpha: 0.55)),
          ),
          alignment: Alignment.center,
          child: ClaudeMark(size: 18, color: c.isDark ? c.text : const Color(0xFF514C44)),
        ),
      ),
    );
  }
}

/// Warm grid canvas with soft sage and sand blocks, inspired by Cowork.
class _CoworkBackdropPainter extends CustomPainter {
  final bool dark;
  const _CoworkBackdropPainter({required this.dark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = dark ? const Color(0xFF1B1A18) : const Color(0xFFF6F1E7),
    );
    // Faint grid
    final grid = Paint()
      ..color = (dark ? Colors.white : const Color(0xFF8E8374)).withValues(alpha: dark ? 0.05 : 0.10)
      ..strokeWidth = 1;
    for (var x = 0.0; x <= w; x += 28) {
      canvas.drawLine(Offset(x, 0), Offset(x, h), grid);
    }
    for (var y = 0.0; y <= h; y += 28) {
      canvas.drawLine(Offset(0, y), Offset(w, y), grid);
    }
    // Soft sage panel on the right
    final sage = Paint()..color = dark ? const Color(0xFF2B3A31).withValues(alpha: 0.6) : const Color(0xFFDCE7D8).withValues(alpha: 0.85);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.80, -h * 0.1, w * 0.34, h * 1.15), const Radius.circular(26)),
      sage,
    );
    final sand = Paint()..color = dark ? const Color(0xFF3A3228).withValues(alpha: 0.5) : const Color(0xFFEADFCB).withValues(alpha: 0.85);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(-w * 0.10, h * 0.68, w * 0.38, h * 0.6), const Radius.circular(28)),
      sand,
    );
    final blush = Paint()..color = dark ? const Color(0xFF3E2B31).withValues(alpha: 0.4) : const Color(0xFFF2DDE2).withValues(alpha: 0.65);
    canvas.drawCircle(Offset(w * 0.14, h * 0.14), 70, blush);
  }

  @override
  bool shouldRepaint(covariant _CoworkBackdropPainter oldDelegate) => oldDelegate.dark != dark;
}

/// Soft pale-blue watercolor waves and drifting blue particles from Claude's
/// home screen. [mood] 0 = waves + floating particles, 1 = falling particles
/// only, 2 = plain surface.
class _ClaudeBackdropPainter extends CustomPainter {
  final bool dark;
  final int mood;
  final double phase;

  _ClaudeBackdropPainter({required this.dark, this.mood = 0, this.phase = 0});

  @override
  void paint(Canvas canvas, Size size) {
    if (mood == 2) return;
    final w = size.width;
    final h = size.height;
    final t = phase * math.pi * 2;
    final baseBlue = dark ? const Color(0xFF2C3A4B) : const Color(0xFFD8E6F6);
    final lightBlue = dark ? const Color(0xFF24303E) : const Color(0xFFEAF2FC);
    final accentBlue = dark ? const Color(0xFF5C8ABF) : const Color(0xFF7FA8DB);

    void blob(Offset center, double rx, double ry, Color color, double alpha) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color.withValues(alpha: alpha), color.withValues(alpha: 0.0)],
          stops: const [0.0, 1.0],
        ).createShader(Rect.fromCenter(center: center, width: rx * 2, height: ry * 2));
      canvas.drawOval(Rect.fromCenter(center: center, width: rx * 2, height: ry * 2), paint);
    }

    if (mood == 0) {
      final drift = math.sin(t) * 12;
      final drift2 = math.cos(t * 0.8) * 10;
      // Layered soft clouds/waves in the lower corners.
      blob(Offset(w * 0.52 + drift, h * 0.80), w * 0.46, h * 0.26, baseBlue, dark ? 0.55 : 0.78);
      blob(Offset(w * 0.22 - drift2, h * 0.86), w * 0.32, h * 0.22, lightBlue, dark ? 0.45 : 0.88);
      blob(Offset(w * 0.86 + drift2, h * 0.86), w * 0.32, h * 0.26, baseBlue, dark ? 0.45 : 0.72);
      blob(Offset(w * 0.50 - drift, h * 0.97), w * 0.60, h * 0.20, baseBlue, dark ? 0.55 : 0.76);
      // A soft left-edge crest like the official wave backdrop.
      final crest = Path()
        ..moveTo(0, h * 0.84)
        ..cubicTo(w * 0.10, h * 0.72 + drift, w * 0.18, h * 0.82 - drift, w * 0.30, h * 0.96)
        ..lineTo(0, h * 0.96)
        ..close();
      canvas.drawPath(crest, Paint()..color = lightBlue.withValues(alpha: dark ? 0.35 : 0.8));
      canvas.save();
      canvas.clipPath(crest);
      final linePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = accentBlue.withValues(alpha: dark ? 0.22 : 0.36);
      for (var i = 0; i < 4; i++) {
        final p = Path();
        final yb = h * (0.82 + i * 0.03);
        final amp = h * (0.03 + i * 0.015);
        p.moveTo(0, yb);
        p.cubicTo(w * 0.08, yb - amp + drift, w * 0.10, yb + amp - drift, w * 0.26, yb + amp * 0.4);
        canvas.drawPath(p, linePaint);
      }
      canvas.restore();
      // Topographic contour lines across the bottom.
      final contourPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = accentBlue.withValues(alpha: dark ? 0.16 : 0.28);
      for (var i = 0; i < 6; i++) {
        final tt = i / 5.0;
        final path = Path();
        final yBase = h * (0.76 + tt * 0.06);
        final amp = h * (0.035 + tt * 0.02);
        path.moveTo(w * 0.26, h);
        path.cubicTo(
          w * (0.36 + tt * 0.03) + drift, yBase - amp,
          w * (0.48 + tt * 0.02), yBase + amp,
          w * (0.62 - tt * 0.02) - drift2, yBase - amp * 0.4,
        );
        path.cubicTo(
          w * (0.74 + tt * 0.02) + drift2, yBase - amp * 1.3,
          w * (0.86 - tt * 0.02), yBase + amp * 0.6,
          w * (0.96 - tt * 0.02), yBase - amp * 0.2,
        );
        canvas.drawPath(path, contourPaint);
      }
    }

    // Floating / falling blue particles.
    final count = 54;
    for (var i = 0; i < count; i++) {
      final seed = i * 7.31 + 1.7;
      final baseX = ((math.sin(seed * 12.9898) * 43758.5453) % 1).abs();
      final baseY = ((math.sin(seed * 78.233) * 12543.123) % 1).abs();
      double x;
      double y;
      if (mood == 1) {
        final fall = (baseY + phase) % 1.0;
        x = baseX * w + math.sin((fall + seed) * math.pi * 4) * 14;
        y = fall * h;
      } else {
        x = baseX * w + math.sin(t + seed) * 16;
        y = baseY * h + math.cos(t * 0.7 + seed) * 9 + math.sin(t * 0.3 + seed) * 4;
      }
      final radius = 1.4 + ((i * 13) % 5) * 0.42;
      final alpha = (dark ? 0.35 : 0.44) * (0.55 + 0.45 * math.sin(seed).abs());
      canvas.drawCircle(Offset(x, y), radius, Paint()..color = accentBlue.withValues(alpha: alpha.clamp(0.0, 1.0)));
    }
  }

  @override
  bool shouldRepaint(covariant _ClaudeBackdropPainter oldDelegate) =>
      oldDelegate.dark != dark || oldDelegate.mood != mood || oldDelegate.phase != phase;
}
